const ROOT = `${import.meta.dirname}/public`;
const PORT = Number(Deno.env.get("URUTAU_PORT") ?? "8000");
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
    const clean = p.replace(/^\/+|\/+$/g, "");
    // LibreJS table lives in the built assets; `/jslicense/` is its public URL.
    if (clean === "jslicense") {
        return `${ROOT}/assets/about/javascript.html`;
    }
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
Deno.serve({ port: PORT }, (req) => {
    const { pathname } = new URL(req.url);
    const file = resolve(pathname);
    const headers = new Headers({
        "x-content-type-options": "nosniff",
        "x-frame-options": "DENY",
        "referrer-policy": "strict-origin-when-cross-origin",
        "permissions-policy":
            "geolocation=(), camera=(), microphone=(), payment=(), usb=()",
    });
    // Canonical URLs end in a slash, as on the live site. Files keep theirs.
    if (
        file?.endsWith("/index.html") && !pathname.endsWith("/") &&
        !/\.[a-z0-9]+$/i.test(pathname)
    ) {
        return Response.redirect(new URL(`${pathname}/`, req.url), 301);
    }
    if (!file) {
        try {
            const nf = Deno.readFileSync(`${ROOT}/404.html`);
            headers.set("content-type", "text/html; charset=utf-8");
            return new Response(nf, { status: 404, headers });
        } catch {
            return new Response("Not Found", { status: 404, headers });
        }
    }
    const ext = file.slice(file.lastIndexOf("."));
    headers.set("content-type", TYPES[ext] ?? "application/octet-stream");

    // Text assets are worth compressing on the fly: search.json is 324 KiB raw
    // and 110 KiB gzipped.
    const body = Deno.readFileSync(file);
    const compressible = /^(text\/|application\/(json|xml|rss\+xml|javascript))/
        .test(headers.get("content-type") ?? "");
    const acceptsGzip = (req.headers.get("accept-encoding") ?? "").includes(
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
