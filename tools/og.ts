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
 * Called by `tools/publish.ts` once the `/posts/` copies exist, so the cards
 * land next to the HTML they belong to (`/posts/<type>/<slug>/index.png`) plus
 * one card for the archive itself (`/posts/index.png`).
 */

import satori, { type SatoriOptions } from "satori";
import { Resvg } from "@resvg/resvg-js";
import { html } from "satori-html";
import { type Doc, docs, isPost, postPath, publicRoot } from "./site.ts";
import { type CardData, cardMarkup, HEIGHT, WIDTH } from "./og-card.ts";

const FONT = new URL(
    "../assets/static/fonts/lora-normal-latin.woff2",
    import.meta.url,
);

let fonts: Promise<SatoriOptions["fonts"]> | undefined;

/**
 * Satori wants one entry per weight. Lora is a variable font, so the same file
 * covers the title and the body; read it once per process.
 */
const loadFonts = (): Promise<SatoriOptions["fonts"]> => {
    fonts ??= Deno.readFile(FONT).then((data) => {
        const buffer = data.buffer.slice(
            data.byteOffset,
            data.byteOffset + data.byteLength,
        ) as ArrayBuffer;
        return [
            { name: "Lora", data: buffer, weight: 400, style: "normal" },
            { name: "Lora", data: buffer, weight: 700, style: "normal" },
        ];
    });
    return fonts;
};

/** One PNG for one card. Exported so tests can call the full renderer. */
export const renderCard = async (card: CardData): Promise<Uint8Array> => {
    const svg = await satori(html(cardMarkup(card)), {
        width: WIDTH,
        height: HEIGHT,
        fonts: await loadFonts(),
    });
    return new Resvg(svg).render().asPng();
};

const write = (root: URL, rel: string, bytes: Uint8Array): void => {
    const url = new URL(rel, root);
    Deno.mkdirSync(url.pathname.slice(0, url.pathname.lastIndexOf("/")), {
        recursive: true,
    });
    Deno.writeFileSync(url, bytes);
};

const cardFor = (doc: Doc): CardData => ({
    title: doc.title,
    description: doc.description,
    author: doc.author,
    date: doc.date || undefined,
    url: doc.url,
});

const ARCHIVE: CardData = {
    title: "Archivo de publicación",
    description:
        "Archivo del blog de Urutaú Limited con todas las publicaciones ordenadas por fecha.",
    author: "FuncProgLinux",
    url: "/posts/",
};

/** Repository root, for the Org sources that feed each card. */
const REPO = new URL("../", import.meta.url);

/** Persistent card cache: survives `maak build` cleaning public/. */
const CACHE_DIR = new URL(".cache/og/", REPO);

/** A card is stale when its source, the template or the font is newer. */
const SOURCES: URL[] = [
    new URL(import.meta.url),
    new URL("./site.ts", import.meta.url),
    FONT,
];

const mtime = (url: URL): number => {
    try {
        return Deno.statSync(url).mtime?.getTime() ?? 0;
    } catch {
        return 0;
    }
};

const needsRender = (png: URL, sources: URL[]): boolean => {
    const target = mtime(png);
    return target === 0 || sources.some((source) => mtime(source) > target);
};

const sha256 = async (value: string): Promise<string> => {
    const digest = await crypto.subtle.digest(
        "SHA-256",
        new TextEncoder().encode(value),
    );
    return Array.from(
        new Uint8Array(digest),
        (b) => b.toString(16).padStart(2, "0"),
    ).join("");
};

/** Read the card from the persistent cache, rendering and storing it on miss. */
const renderCached = async (card: CardData): Promise<Uint8Array> => {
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
 * is the filtered `Doc[]`; `root` exists for tests, which point it at a scratch
 * dir.
 */
export const generateOg = async (
    posts: Doc[],
    root: URL = publicRoot,
): Promise<void> => {
    const archive = new URL("posts/index.png", root);
    if (needsRender(archive, SOURCES)) {
        write(root, "posts/index.png", await renderCached(ARCHIVE));
    }
    for (const doc of posts) {
        const path = postPath(doc);
        if (!path) continue;
        const rel = `posts/${path[0]}/${path[1]}/index.png`;
        const png = new URL(rel, root);
        const sources = [...SOURCES, new URL(doc.org, REPO)];
        if (!needsRender(png, sources)) continue;
        write(root, rel, await renderCached(cardFor(doc)));
    }
};

if (import.meta.main) {
    const flag = Deno.args.indexOf("--out");
    const outArg = flag >= 0 ? Deno.args[flag + 1] : undefined;
    const out = outArg
        ? new URL(
            outArg.endsWith("/") ? outArg : `${outArg}/`,
            `file://${Deno.cwd()}/`,
        )
        : publicRoot;
    const posts = docs().filter(isPost);
    await generateOg(posts, out);
    console.log(`og: ${posts.length + 1} cards at ${out}`);
}
