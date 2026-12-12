/**
 * Builds the static full-text index consumed by `assets/search.js`.
 *
 * The index is one JSON array holding, for every document, its metadata and the
 * plain text of the published `<main>`. No HTML reaches the client: the script
 * extracts text at build time, so the browser only folds strings and compares
 * prefixes. `indexJson` therefore emits a single payload the search widget
 * fetches once per page load.
 *
 * Folding (lowercase, NFD, strip combining marks) happens here and again in
 * `assets/search.js`, because the browser needs the folded text to highlight a
 * prefix inside the original, accented excerpt. Both implementations must stay
 * in step; `fold` below is the reference.
 *
 * @module
 */
import type { Doc } from "./site.ts";

/** The metadata a document contributes; `docs()` from `site.ts` satisfies it. */
export type IndexSource = Pick<
    Doc,
    "url" | "title" | "description" | "tags"
>;

/** One document as it travels to the browser. */
export type IndexEntry = {
    title: string;
    url: string;
    description: string;
    tags: string[];
    text: string;
};

/** The whole index: ordered like `docs()`, so ties keep the site's order. */
export type SearchIndex = IndexEntry[];

/**
 * Reads a file relative to `public/`; `tryReadPublic` from `site.ts` is the
 * intended implementation. Returning `undefined` (page not published yet)
 * degrades the entry to its description instead of failing the build.
 */
export type ReadHtml = (published: string) => string | undefined;

/** Named entities Emacs and Org emit in running text. */
const ENTITIES: Record<string, string> = {
    amp: "&",
    lt: "<",
    gt: ">",
    quot: '"',
    apos: "'",
    nbsp: " ",
    laquo: "«",
    raquo: "»",
    hellip: "…",
    mdash: "—",
    ndash: "–",
    lsquo: "‘",
    rsquo: "’",
    ldquo: "“",
    rdquo: "”",
    times: "×",
    middot: "·",
    bull: "•",
    rarr: "→",
    larr: "←",
    deg: "°",
};

/**
 * Matching form of a string: lowercase with diacritics removed, so
 * `organizacion` and `organización` compare equal. Word boundaries survive
 * because no whitespace or punctuation is touched.
 */
export const fold = (value: string): string =>
    value.normalize("NFD").replace(/\p{M}/gu, "").toLowerCase();

/** Decodes the entities that survive tag stripping, leaving unknowns alone. */
export const decodeEntities = (value: string): string =>
    value.replace(
        /&(#\d+|#x[0-9a-f]+|[a-z][a-z0-9]*);/gi,
        (match: string, body: string): string => {
            if (body.startsWith("#")) {
                const hex = body[1] === "x" || body[1] === "X";
                const code = Number.parseInt(
                    body.slice(hex ? 2 : 1),
                    hex ? 16 : 10,
                );
                return Number.isFinite(code)
                    ? String.fromCodePoint(code)
                    : match;
            }
            return ENTITIES[body.toLowerCase()] ?? match;
        },
    );

/**
 * The page body as one line of plain text. `<main>` is the only region shared
 * by every published layout; navigation, header and footer live outside it.
 */
export const textOf = (html: string): string => {
    const main = html.match(/<main\b[^>]*>([\s\S]*?)<\/main\s*>/i)?.[1] ?? "";
    return decodeEntities(
        main
            .replace(/<!--[\s\S]*?-->/g, " ")
            .replace(
                /<(script|style|template)\b[^>]*>[\s\S]*?<\/\1\s*>/gi,
                " ",
            )
            // Chrome that lives inside <main> but is not page content: the wiki
            // breadcrumb, the post byline, its tag list and the outline.
            .replace(
                /<nav\b[^>]*aria-label="Breadcrumb"[^>]*>[\s\S]*?<\/nav\s*>/gi,
                " ",
            )
            .replace(/<p class="post-meta">[\s\S]*?<\/p>/gi, " ")
            .replace(
                /<div class="container">Etiquetas:[\s\S]*?<\/div>/gi,
                " ",
            )
            .replace(
                /<nav class="table-of-contents">[\s\S]*?<\/nav\s*>/gi,
                " ",
            )
            .replace(/<[^>]*>/g, " "),
    )
        // `anchorHeadings` writes a "§" link before every heading.
        .replace(/§/g, " ")
        .replace(/\s+/g, " ")
        .trim();
};

/**
 * Where `publish.ts` leaves a document: directory URLs keep `index.html`, while
 * the 404 and offline pages stay flat (`/404.html`).
 */
export const publishedFile = (url: string): string => {
    const clean = url.replace(/^\/+/, "");
    if (!clean) return "index.html";
    return url.endsWith("/") ? `${clean}index.html` : clean;
};

/**
 * Called once per publish; `readHtml` is `tryReadPublic`, so a document whose
 * page Emacs has not written yet still gets an entry (its description).
 */
export const buildIndex = (
    docs: readonly IndexSource[],
    readHtml: ReadHtml,
): SearchIndex =>
    docs.map((doc) => {
        const description = doc.description.trim();
        const text = textOf(readHtml(publishedFile(doc.url)) ?? "");
        return {
            title: doc.title.trim(),
            url: doc.url,
            description,
            tags: doc.tags.map((tag) => tag.trim()).filter(Boolean),
            text: text || description,
        };
    });

/** The exact bytes `publish.ts` should write to `public/search.json`. */
export const indexJson = (index: SearchIndex): string => JSON.stringify(index);
