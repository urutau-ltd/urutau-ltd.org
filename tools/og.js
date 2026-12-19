/**
 * Open Graph cards for the blog, one per post plus the archive.
 *
 * v1 used Lume's `og_images` plugin (Satori 0.29 + sharp) with a layout that
 * carried the title, description, author, date and URL. The first v2 port drew
 * the bird mark with a hand-written PNG encoder and dropped every text node, so
 * all cards were identical. This module keeps the dynamic card and replaces the
 * encoder with Satori plus resvg: the same stack v1 used, with the site's own
 * Lora font and no network access at build time.
 *
 * Called by `tools/guile-publish.scm` via the OG manifest once the `/posts/`
 * copies exist, so the cards land next to the HTML they belong to, preserving
 * both post URL shapes (`/posts/<type>/<slug>/index.png` and
 * `/posts/<slug>/index.png`) plus one card for the archive itself
 * (`/posts/index.png`).
 */

/** @typedef {{ org: string, url: string, title: string, description: string, author: string, date: string }} OgDoc */

/** @typedef {{ title: string, description: string, author: string, date?: string, url: string }} CardData */

/** @typedef {import("satori").SatoriOptions["fonts"]} SatoriFonts */

/** Repository root, for the Org sources that feed each card. */
const REPO = new URL("../", import.meta.url);
const publicRoot = new URL("public/", REPO);
const SITE = "https://urutau-ltd.org";

/** @param {string} s @returns {string} */
const esc = (s) =>
    s.replace(/&/g, "&amp;").replace(/</g, "&lt;")
        .replace(/>/g, "&gt;").replace(/"/g, "&quot;");

/**
 * Relative PNG path for one post card. Keeps the URL's directory shape so
 * sectioned and sectionless posts each get a card next to their `index.html`;
 * `/posts/` (the archive) and deeper paths are skipped.
 * @param {OgDoc} doc
 * @returns {string | undefined}
 */
export const postPath = (doc) => {
    const m = doc.url.match(/^\/posts\/(?:([^/]+)\/)?([^/]+)\/$/);
    if (!m) return undefined;
    return `posts/${m[1] ? `${m[1]}/` : ""}${m[2]}/index.png`;
};

/** Card size. Matches v1's `og:image` (1200x600), the ratio `summary_large_image` wants. */
export const WIDTH = 1200;
export const HEIGHT = 600;

/** Straight from v1's layout. */
const BACKGROUND = "#121210";
const INK = "#e3aa19";
const BODY = "#8FBADC";
const MUTED = "#9ca3af";
const FAINT = "#6b7280";
const RULE = "#374151";
const PAPER = "#F8FAFB";

/** The bird mark: the `<path>` of v1's OG layout, unchanged. */
const MARK_PATH =
    "M123 263c-13-2-18-3-25-6-9-3-20-9-25-15-3-3-11-17-14-23-5-11-9-29-11-43a385 385 0 0 1 4-76c1-9 6-29 8-34q3-8 12-10 7-1 20 8c7 5 9 7 9 16l-1 11a280 280 0 0 0-7 47 80 80 0 0 0 13 48q8 11 16 15 3 2 9 2 10 1 16-6 14-12 18-36v-37l-5-40q0-7 2-10 4-7 11-12c8-4 19-6 24-3q6 3 8 10a326 326 0 0 1 5 126q-7 33-16 44-11 14-32 21l-13 2zm0-190q-8-3 5-31c10-22 11-23 16-28q8-8 16-8 7 0 13 5 4 4 6 11v10l-13 12-13 11a97 97 0 0 1-27 19z";

const MARK_URI = `data:image/svg+xml;base64,${
    btoa(
        `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 265 265"><path fill="${INK}" d="${MARK_PATH}"/></svg>`,
    )
}`;

/**
 * @param {string} value
 * @param {number} limit
 * @returns {string}
 */
const shorten = (value, limit) =>
    value.length > limit ? `${value.slice(0, limit - 1)}…` : value;

/**
 * Satori clips at `lineClamp` without an ellipsis, so cut at a word first.
 * @param {string} value
 * @param {number} limit
 * @returns {string}
 */
const clamp = (value, limit) => {
    if (value.length <= limit) return value;
    const cut = value.slice(0, limit - 1);
    const space = cut.lastIndexOf(" ");
    return `${(space > limit / 2 ? cut.slice(0, space) : cut).trimEnd()}…`;
};

/** @param {CardData} card @returns {string} */
export const cardMarkup = (card) => {
    const title = esc(clamp(card.title, 100));
    const description = esc(clamp(card.description, 150));
    const author = esc(clamp(card.author, 48));
    const url = esc(shorten(`${SITE}${card.url}`, 64));
    const right = card.date
        ? `Publicado: ${esc(card.date)}`
        : "Todas las publicaciones";
    const titleSize = card.title.length > 64 ? 42 : 50;

    return `<div
        style="width:${WIDTH}px;height:${HEIGHT}px;box-sizing:border-box;display:flex;flex-direction:column;align-items:center;justify-content:center;background:${BACKGROUND};color:${PAPER};font-family:Lora;padding:44px 72px;">
        <img src="${MARK_URI}"
            style="width:188px;height:188px;margin-bottom:20px;" />
        <div
            style="display:flex;width:100%;font-size:${titleSize}px;font-weight:700;line-height:1.2;text-align:center;justify-content:center;lineClamp:2;overflow:hidden;">${title}</div>
        <div
            style="display:flex;width:100%;margin-top:16px;font-size:29px;font-weight:400;line-height:1.45;color:${BODY};text-align:center;justify-content:center;lineClamp:2;overflow:hidden;">${description}</div>
        <div
            style="display:flex;width:100%;margin-top:26px;padding-top:16px;border-top:2px solid ${RULE};justify-content:space-between;align-items:center;font-size:22px;color:${MUTED};">
            <div style="display:flex;flex-direction:column;">
                <span
                    style="font-weight:700;color:${PAPER};">Escrito por: ${author}</span>
                <span style="font-size:18px;color:${FAINT};">${url}</span>
            </div>
            <span style="font-size:20px;white-space:nowrap;">${right}</span>
        </div>
    </div>`;
};

const FONT = new URL(
    "../assets/static/fonts/lora-normal-latin.woff2",
    import.meta.url,
);

/** @type {Promise<SatoriFonts> | undefined} */
let fonts;

/**
 * Satori wants one entry per weight. Lora is a variable font, so the same file
 * covers the title and the body; read it once per process.
 * @returns {Promise<SatoriFonts>}
 */
const loadFonts = () => {
    fonts ??= Deno.readFile(FONT).then((data) => {
        const buffer = /** @type {ArrayBuffer} */ (
            data.buffer.slice(
                data.byteOffset,
                data.byteOffset + data.byteLength,
            )
        );
        return [
            { name: "Lora", data: buffer, weight: 400, style: "normal" },
            { name: "Lora", data: buffer, weight: 700, style: "normal" },
        ];
    });
    return fonts;
};

/**
 * One PNG for one card. Exported so tests can call the full renderer.
 * Satori and resvg load lazily so importing `cardMarkup` needs no native addon.
 * @param {CardData} card
 * @returns {Promise<Uint8Array>}
 */
export const renderCard = async (card) => {
    const [{ default: satori }, { Resvg }, { html }] = await Promise.all([
        import("satori"),
        import("@resvg/resvg-js"),
        import("satori-html"),
    ]);
    const svg = await satori(html(cardMarkup(card)), {
        width: WIDTH,
        height: HEIGHT,
        fonts: await loadFonts(),
    });
    return new Resvg(svg).render().asPng();
};

/**
 * @param {URL} root
 * @param {string} rel
 * @param {Uint8Array} bytes
 */
const write = (root, rel, bytes) => {
    const url = new URL(rel, root);
    Deno.mkdirSync(new URL(".", url), { recursive: true });
    Deno.writeFileSync(url, bytes);
};

/** @param {OgDoc} doc @returns {CardData} */
const cardFor = (doc) => ({
    title: doc.title,
    description: doc.description,
    author: doc.author,
    date: doc.date || undefined,
    url: doc.url,
});

/** @type {CardData} */
const ARCHIVE = {
    title: "Archivo de publicación",
    description:
        "Archivo del blog de Urutaú Limited con todas las publicaciones ordenadas por fecha.",
    author: "FuncProgLinux",
    url: "/posts/",
};

/** Persistent card cache: survives `maak build` cleaning public/. */
const CACHE_DIR = new URL(".cache/og/", REPO);

/** A card is stale when its source, the template or the font is newer. */
/** @type {URL[]} */
const SOURCES = [
    new URL(import.meta.url),
    FONT,
];

/** @param {URL} url @returns {number} */
const mtime = (url) => {
    try {
        return Deno.statSync(url).mtime?.getTime() ?? 0;
    } catch {
        return 0;
    }
};

/** @param {URL} png @param {URL[]} sources @returns {boolean} */
const needsRender = (png, sources) => {
    const target = mtime(png);
    return target === 0 || sources.some((source) => mtime(source) > target);
};

/** @param {string} value @returns {Promise<string>} */
const sha256 = async (value) => {
    const digest = await crypto.subtle.digest(
        "SHA-256",
        new TextEncoder().encode(value),
    );
    return Array.from(
        new Uint8Array(digest),
        (b) => b.toString(16).padStart(2, "0"),
    ).join("");
};

/**
 * Read the card from the persistent cache, rendering and storing it on miss.
 * @param {CardData} card
 * @returns {Promise<Uint8Array>}
 */
const renderCached = async (card) => {
    const key = await sha256(
        `og-v1\n${mtime(new URL(import.meta.url))}\n${mtime(FONT)}\n${
            cardMarkup(card)
        }`,
    );
    const cache = new URL(`${key}.png`, CACHE_DIR);
    try {
        return await Deno.readFile(cache);
    } catch { /* cache miss */ }
    const png = await renderCard(card);
    try {
        Deno.mkdirSync(CACHE_DIR, { recursive: true });
        Deno.writeFileSync(cache, png);
    } catch { /* read-only cache is fine */ }
    return png;
};

/**
 * Write one card per post plus the archive card, skipping cards whose sources
 * have not changed since the PNG was written. `maak build` cleans `public/`,
 * so a clean build falls back to `.cache/og/` and only renders misses. `posts`
 * is the filtered list from the Guile OG manifest; `root` exists for tests,
 * which point it at a scratch dir.
 * @param {OgDoc[]} posts
 * @param {URL} [root]
 * @returns {Promise<void>}
 */
export const generateOg = async (posts, root = publicRoot) => {
    const archive = new URL("posts/index.png", root);
    if (needsRender(archive, SOURCES)) {
        write(root, "posts/index.png", await renderCached(ARCHIVE));
    }
    for (const doc of posts) {
        const rel = postPath(doc);
        if (!rel) continue;
        const png = new URL(rel, root);
        const sources = [...SOURCES, new URL(doc.org, REPO)];
        if (!needsRender(png, sources)) continue;
        write(root, rel, await renderCached(cardFor(doc)));
    }
};

if (import.meta.main) {
    const args = Deno.args;
    const flag = args.indexOf("--out");
    const outArg = flag >= 0 ? args[flag + 1] : undefined;
    const out = outArg
        ? new URL(
            outArg.endsWith("/") ? outArg : `${outArg}/`,
            `file://${Deno.cwd()}/`,
        )
        : publicRoot;
    const manifestFlag = args.indexOf("--manifest");
    const manifest = manifestFlag >= 0 ? args[manifestFlag + 1] : undefined;
    if (!manifest) {
        console.error("og: usage: og.js --manifest FILE [--out DIR]");
        Deno.exit(2);
    }
    /** @type {OgDoc[]} */
    const posts = JSON.parse(await Deno.readTextFile(manifest));
    await generateOg(posts, out);
    console.log(`og: ${posts.length + 1} cards at ${out}`);
}
