/**
 * `sitemap.xml` in the shape the v1 Lume build shipped: one `<url>` per page,
 * a `<lastmod>` on every entry, pretty-printed, sorted lexicographically by
 * URL, and `/404.html` deliberately absent.
 *
 * Ordering and timestamp serialisation are a contract with the live file, so
 * they live here and not in `publish.ts`; `sitemap()` takes the generated
 * pages (archive, tags, authors, jslicense, `/wiki/projects/` aliases) from
 * its caller because only `publish.ts` knows which of them it actually wrote.
 */
import { type Doc, esc, SITE, siteRoot } from "./site.ts";

export type SitemapEntry = {
    /** Site-relative URL, e.g. `/tags/guix/`. */
    url: string;
    /** Already serialised; see `orgMtime` and `latestLastmod`. */
    lastmod: string;
};

/**
 * v1 serialised `<lastmod>` with `Date#toISOString` (`2026-10-26T06:04:31.553Z`):
 * UTC, milliseconds, `Z`. A timestamp cannot say more than "this file changed",
 * so the Org file mtime is the honest source.
 *
 * @param org - path spelled as `Doc.org` holds it, e.g. `content/wiki/aile/routing.org`
 * @returns W3C datetime, e.g. `2026-10-26T06:04:31.553Z`
 */
export const orgMtime = (org: string): string => {
    const { mtime } = Deno.statSync(new URL(org, siteRoot));
    return (mtime ?? new Date(0)).toISOString();
};

/**
 * Lastmod for a page the build derives from a set of documents (archive, tag,
 * author): the newest source document. v1 used the build clock here, which
 * would make `sitemap.xml` differ on every rebuild for no content change.
 *
 * @param docs - the documents the generated page lists; empty yields the epoch
 * @returns W3C datetime
 */
export const latestLastmod = (docs: Doc[]): string =>
    new Date(
        docs.reduce((max, d) => Math.max(max, Date.parse(orgMtime(d.org))), 0),
    ).toISOString();

/** v1's sitemap plugin dropped error pages; `/offline.html` is listed. */
const UNLISTED: ReadonlySet<string> = new Set(["/404.html"]);

/**
 * @param docs - every document under `content/`, as `site.ts` returns them
 * @param extra - generated pages, already carrying their lastmod
 * @param mtime - resolver behind the default; tests pass a fake to stay I/O free
 * @returns the complete `sitemap.xml` body, no trailing newline
 */
export const sitemap = (
    docs: Doc[],
    extra: SitemapEntry[],
    mtime: (d: Doc) => string = (d) => orgMtime(d.org),
): string => {
    const entries: SitemapEntry[] = [
        ...docs.filter((d) => !UNLISTED.has(d.url)).map((d) => ({
            url: d.url,
            lastmod: mtime(d),
        })),
        ...extra,
    ].sort((a, b) => a.url < b.url ? -1 : a.url > b.url ? 1 : 0);

    // `xmlns:xhtml` is vestigial: v1 declared xhtml:link alternates but the
    // site is Spanish-only, so no alternate was ever emitted. Kept for parity.
    return `<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" xmlns:xhtml="http://www.w3.org/1999/xhtml">${
        entries.map((e) => `
  <url>
    <loc>${esc(SITE + e.url)}</loc>
    <lastmod>${esc(e.lastmod)}</lastmod>
  </url>`).join("")
    }
</urlset>`;
};
