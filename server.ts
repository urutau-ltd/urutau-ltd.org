const ROOT: string = `${import.meta.dirname}/public`;
const PORT: number = Number(Deno.env.get("URUTAU_PORT") ?? "8000");
const HOST: string = Deno.env.get("URUTAU_HOST") ?? "127.0.0.1";
const TYPES: Record<string, string> = {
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
const resolve = (p: string): string | undefined => {
    const clean: string = p.replace(/^\/+|\/+$/g, "");
    if (clean.split("/").includes("..")) return undefined;
    for (
        const candidate of [
            `${ROOT}/${clean}`,
            `${ROOT}/${clean}/index.html`,
        ]
    ) {
        try {
            if (Deno.statSync(candidate).isFile) return candidate;
        } catch { /* next */ }
    }
    return undefined;
};

// Live reload is a development convenience: `maak dev` sets URUTAU_DEV=1 and the
// published tree stays untouched, so production never carries the script.
const DEV: boolean = Deno.env.get("URUTAU_DEV") === "1";
const RELOAD_PATH: string = "/__reload";
const RELOAD_SCRIPT_PATH: string = "/__reload.js";
const ENCODER: TextEncoder = new TextEncoder();
const CLIENTS: Set<ReadableStreamDefaultController<Uint8Array>> = new Set();
const RELOAD_SCRIPT: string = `<script src="${RELOAD_SCRIPT_PATH}"></script>`;
// Served as a file, not inlined: LibreJS blocks inline scripts without a
// license notice, which would leave the page without reload.
const RELOAD_SOURCE: string =
    `// @license magnet:?xt=urn:btih:0b31508aeb0634b347b8270c7bee4d411b5d4109&dn=agpl-3.0.txt AGPL-3.0
const source = new EventSource("${RELOAD_PATH}");
source.addEventListener("message", () => location.reload());
`;

const reloadStream = (): ReadableStream<Uint8Array> => {
    let controller: ReadableStreamDefaultController<Uint8Array> | undefined;
    return new ReadableStream<Uint8Array>({
        start(c: ReadableStreamDefaultController<Uint8Array>): void {
            controller = c;
            CLIENTS.add(c);
        },
        cancel(): void {
            if (controller) CLIENTS.delete(controller);
        },
    });
};

const notifyReload = (): void => {
    const payload: Uint8Array = ENCODER.encode("data: reload\n\n");
    for (const client of CLIENTS) {
        try {
            client.enqueue(payload);
        } catch {
            CLIENTS.delete(client);
        }
    }
};

/** Publish writes many files in a burst; reload once the burst is over. */
if (DEV) {
    (async (): Promise<void> => {
        let timer: ReturnType<typeof setTimeout> | undefined;
        for await (const _event of Deno.watchFs(ROOT, { recursive: true })) {
            if (timer !== undefined) clearTimeout(timer);
            timer = setTimeout(notifyReload, 600);
        }
    })();
}

const withReload = (body: Uint8Array<ArrayBuffer>): Uint8Array<ArrayBuffer> => {
    if (!DEV) return body;
    const text: string = new TextDecoder().decode(body);
    if (!text.includes("</body>")) return body;
    return ENCODER.encode(text.replace("</body>", `${RELOAD_SCRIPT}</body>`));
};

Deno.serve({ port: PORT, hostname: HOST }, (req: Request): Response => {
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
    const file: string | undefined = resolve(pathname);
    const headers: Headers = new Headers({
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
        file?.endsWith("/index.html") && !pathname.endsWith("/") &&
        !/\.[a-z0-9]+$/i.test(pathname)
    ) {
        return Response.redirect(new URL(`${pathname}/`, req.url), 301);
    }
    if (!file) {
        try {
            const nf: Uint8Array<ArrayBuffer> = withReload(
                Deno.readFileSync(`${ROOT}/404.html`),
            );
            headers.set("content-type", "text/html; charset=utf-8");
            return new Response(nf, { status: 404, headers });
        } catch {
            return new Response("Not Found", { status: 404, headers });
        }
    }
    const ext: string = file.slice(file.lastIndexOf("."));
    headers.set("content-type", TYPES[ext] ?? "application/octet-stream");

    // Text assets are worth compressing on the fly: search.json is 324 KiB raw
    // and 110 KiB gzipped.
    let body: Uint8Array<ArrayBuffer> = Deno.readFileSync(file);
    if (DEV && ext === ".html") body = withReload(body);
    const compressible: boolean =
        /^(text\/|application\/(json|xml|rss\+xml|javascript))/
            .test(headers.get("content-type") ?? "");
    const acceptsGzip: boolean = (req.headers.get("accept-encoding") ?? "")
        .includes(
            "gzip",
        );
    if (compressible && body.byteLength > 1024 && acceptsGzip) {
        headers.set("content-encoding", "gzip");
        headers.set("vary", "accept-encoding");
        return new Response(
            new Blob([body]).stream().pipeThrough(
                new CompressionStream("gzip"),
            ),
            { headers },
        );
    }
    return new Response(body, { headers });
});
console.log(`listening on ${PORT}`);
