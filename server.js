const ROOT = `${import.meta.dirname}/public`;
const PORT = Number(Deno.env.get("URUTAU_PORT") ?? "8000");
const HOST = Deno.env.get("URUTAU_HOST") ?? "127.0.0.1";
/** @type {Record<string, string>} */
const TYPES = {
    ".html": "text/html; charset=utf-8",
    ".css": "text/css",
    ".js": "text/javascript",
    ".png": "image/png",
    ".jpg": "image/jpeg",
    ".svg": "image/svg+xml",
    ".ico": "image/x-icon",
    ".woff2": "font/woff2",
    ".json": "application/json",
    ".txt": "text/plain; charset=utf-8",
    ".xml": "application/xml",
    ".rss": "application/rss+xml; charset=utf-8",
    ".webp": "image/webp",
};
/** @typedef {{ path: string, mtime: number, size: number }} ResolvedFile */

/** @typedef {{ mtime: number, size: number, raw: Uint8Array<ArrayBuffer>, reload?: Uint8Array<ArrayBuffer>, gzip?: Uint8Array<ArrayBuffer> }} CachedFile */

/** @param {string} p @returns {ResolvedFile | undefined} */
const resolve = (p) => {
    const clean = p.replace(/^\/+|\/+$/g, "");
    if (clean.split("/").includes("..")) return undefined;
    for (
        const candidate of [
            `${ROOT}/${clean}`,
            `${ROOT}/${clean}/index.html`,
        ]
    ) {
        try {
            const stat = Deno.statSync(candidate);
            if (stat.isFile) {
                return {
                    path: candidate,
                    mtime: stat.mtime?.getTime() ?? 0,
                    size: stat.size,
                };
            }
        } catch { /* next */ }
    }
    return undefined;
};

/** @type {Map<string, CachedFile>} */
const FILE_CACHE = new Map();

// Live reload is a development convenience: `maak dev` sets URUTAU_DEV=1 and the
// published tree stays untouched, so production never carries the script.
const DEV = Deno.env.get("URUTAU_DEV") === "1";
const RELOAD_PATH = "/__reload";
const RELOAD_SCRIPT_PATH = "/__reload.js";
const RELOAD_MARKER = `${ROOT}/.urutau-reload`;
const ENCODER = new TextEncoder();
const DECODER = new TextDecoder();
/** @type {Set<ReadableStreamDefaultController<Uint8Array>>} */
const CLIENTS = new Set();
const RELOAD_SCRIPT = `<script src="${RELOAD_SCRIPT_PATH}"></script>`;
// Served as a file, not inlined: LibreJS blocks inline scripts without a
// license notice, which would leave the page without reload.
const RELOAD_SOURCE =
    `// @license magnet:?xt=urn:btih:0b31508aeb0634b347b8270c7bee4d411b5d4109&dn=agpl-3.0.txt AGPL-3.0
const source = new EventSource("${RELOAD_PATH}");
source.addEventListener("message", () => location.reload());
`;

/** @returns {ReadableStream<Uint8Array>} */
const reloadStream = () => {
    /** @type {ReadableStreamDefaultController<Uint8Array> | undefined} */
    let controller;
    return new ReadableStream({
        start(c) {
            controller = c;
            CLIENTS.add(c);
        },
        cancel() {
            if (controller) CLIENTS.delete(controller);
        },
    });
};

const notifyReload = () => {
    const payload = ENCODER.encode("data: reload\n\n");
    for (const client of CLIENTS) {
        try {
            client.enqueue(payload);
        } catch {
            CLIENTS.delete(client);
        }
    }
};

// tools/dev.scm touches RELOAD_MARKER once after a successful publish. Watching
// that marker instead of all of public/ keeps one edit to one reload.
if (DEV) {
    (async () => {
        /** @type {ReturnType<typeof setTimeout> | undefined} */
        let timer;
        try {
            for await (const _event of Deno.watchFs(RELOAD_MARKER)) {
                if (timer !== undefined) clearTimeout(timer);
                timer = setTimeout(notifyReload, 100);
            }
        } catch (error) {
            console.error(
                `live reload watcher failed for ${RELOAD_MARKER}:`,
                error,
            );
        }
    })();
}

/**
 * @param {Uint8Array<ArrayBuffer>} body
 * @returns {Uint8Array<ArrayBuffer>}
 */
const withReload = (body) => {
    if (!DEV) return body;
    const text = DECODER.decode(body);
    if (!text.includes("</body>")) return body;
    return ENCODER.encode(text.replace("</body>", `${RELOAD_SCRIPT}</body>`));
};

Deno.serve({ port: PORT, hostname: HOST }, async (req) => {
    const { pathname } = new URL(req.url);
    if (DEV && pathname === RELOAD_PATH) {
        return new Response(reloadStream(), {
            headers: {
                "content-type": "text/event-stream",
                "cache-control": "no-store",
                "connection": "keep-alive",
            },
        });
    }
    if (DEV && pathname === RELOAD_SCRIPT_PATH) {
        return new Response(RELOAD_SOURCE, {
            headers: {
                "content-type": "text/javascript; charset=utf-8",
                "cache-control": "no-store",
            },
        });
    }
    const file = resolve(pathname);
    const headers = new Headers({
        "x-content-type-options": "nosniff",
        "x-frame-options": "DENY",
        "referrer-policy": "strict-origin-when-cross-origin",
        "permissions-policy":
            "geolocation=(), camera=(), microphone=(), payment=(), usb=()",
    });
    // Nothing under /public is worth a cache hit while editing.
    if (DEV) headers.set("cache-control", "no-store");
    // Canonical URLs end in a slash, as on the live site. Files keep theirs.
    if (
        file?.path.endsWith("/index.html") && !pathname.endsWith("/") &&
        !/\.[a-z0-9]+$/i.test(pathname)
    ) {
        return Response.redirect(new URL(`${pathname}/`, req.url), 301);
    }
    if (!file) {
        try {
            const nf = withReload(
                Deno.readFileSync(`${ROOT}/404.html`),
            );
            headers.set("content-type", "text/html; charset=utf-8");
            return new Response(nf, { status: 404, headers });
        } catch {
            return new Response("Not Found", { status: 404, headers });
        }
    }
    const ext = file.path.slice(file.path.lastIndexOf("."));
    headers.set("content-type", TYPES[ext] ?? "application/octet-stream");

    let cached = FILE_CACHE.get(file.path);
    if (!cached || cached.mtime !== file.mtime || cached.size !== file.size) {
        cached = {
            mtime: file.mtime,
            size: file.size,
            raw: Deno.readFileSync(file.path),
        };
        FILE_CACHE.set(file.path, cached);
    }

    // Text assets are worth compressing on the fly: search.json is 324 KiB raw
    // and 110 KiB gzipped. Reuse the cached body/gzip bytes until the file's
    // mtime or size changes, instead of recompressing every request.
    let body = cached.raw;
    if (DEV && ext === ".html") {
        cached.reload ??= withReload(cached.raw);
        body = cached.reload;
    }
    const compressible = /^(text\/|application\/(json|xml|rss\+xml|javascript))/
        .test(headers.get("content-type") ?? "");
    const acceptsGzip = (req.headers.get("accept-encoding") ?? "")
        .includes("gzip");
    if (compressible && body.byteLength > 1024 && acceptsGzip) {
        if (!cached.gzip) {
            cached.gzip = new Uint8Array(
                await new Response(
                    new Blob([body]).stream().pipeThrough(
                        new CompressionStream("gzip"),
                    ),
                ).arrayBuffer(),
            );
        }
        headers.set("content-encoding", "gzip");
        headers.set("vary", "accept-encoding");
        return new Response(cached.gzip, { headers });
    }
    return new Response(body, { headers });
});
console.log(`listening on ${PORT}`);
