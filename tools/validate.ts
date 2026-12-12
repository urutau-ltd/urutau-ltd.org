/**
 * Post-publish guard: the Org conversion has leaked `#+` markers and `@@html:`
 * fragments into published HTML more than once, and Org writes root-relative
 * links as `file:///path`. Catch any of them before the tree ships.
 *
 * It also resolves every internal `href`/`src` and every sitemap URL against
 * `public/`, so a page that links to a file the publisher never wrote fails the
 * build instead of shipping a 404.
 *
 * Run: deno run -A tools/validate.ts
 */
import { htmlFiles, publicRoot, readPublic } from "./site.ts";

const PATTERNS: Array<{ name: string; pattern: RegExp }> = [
    { name: "org block marker", pattern: /#\+(?:begin|end)_[a-z]+/ },
    { name: "inline export marker", pattern: /@@html:|@@[^@\s]+@@/ },
    { name: "file:// link", pattern: /(?:href|src)="file:\/\// },
    { name: "org subscript", pattern: /<sub>/ },
    { name: "raw org source block", pattern: /<pre class="src src-/ },
];

const HTML_LINK: RegExp = /(?:href|src)="([^"]*)"/g;
const SITEMAP_URL: RegExp = /<loc>https:\/\/urutau-ltd\.org([^<]*)<\/loc>/g;

/** The file under `public/` a site-relative URL should resolve to. */
const targetPath = (raw: string): string | undefined => {
    if (!raw.startsWith("/") || raw.startsWith("//")) return undefined;
    const url: string = raw.split("#")[0].split("?")[0];
    if (!url) return undefined;
    const path: string = decodeURIComponent(url.slice(1));
    if (!path) return "index.html";
    if (url.endsWith("/")) return `${path}index.html`;
    // Canonical pages are directories; extensionless links are the same page.
    if (/\.[a-z0-9]+$/i.test(path)) return path;
    return `${path}/index.html`;
};

const exists = (rel: string): boolean => {
    try {
        return Deno.statSync(new URL(rel, publicRoot)).isFile;
    } catch {
        return false;
    }
};

/** Links in published pages whose target is not in the tree. */
const missingLinks = (): string[] =>
    htmlFiles().flatMap((file: string): string[] => {
        const html: string = readPublic(file);
        const missing: string[] = [];
        for (const match of html.matchAll(HTML_LINK)) {
            const raw: string = match[1];
            if (!raw || raw === "#" || raw.startsWith("#")) continue;
            const target = targetPath(raw);
            if (target && !exists(target)) missing.push(`${file}: link ${raw}`);
        }
        return missing;
    });

/** Sitemap entries whose URL has no published page. */
const missingSitemap = (): string[] => {
    let xml: string = "";
    try {
        xml = readPublic("sitemap.xml");
    } catch {
        return ["sitemap.xml: missing"];
    }
    return [...xml.matchAll(SITEMAP_URL)]
        .map((match: RegExpExecArray): string => match[1])
        .filter((url: string): boolean => {
            const target = targetPath(url);
            return !target || !exists(target);
        })
        .map((url: string): string => `sitemap.xml: ${url}`);
};

/** `/sw.js` and every shell URL it precaches must exist in the tree. */
const missingShell = (): string[] => {
    let sw: string = "";
    try {
        sw = readPublic("sw.js");
    } catch {
        return ["sw.js: missing"];
    }
    const block = sw.match(/const APP_SHELL_URLS = \[([\s\S]*?)\];/)?.[1] ?? "";
    return [...block.matchAll(/"(\/[^"]*)"/g)]
        .map((match: RegExpExecArray): string => match[1])
        .filter((url: string): boolean => {
            const target = targetPath(url);
            return !target || !exists(target);
        })
        .map((url: string): string => `sw.js: ${url}`);
};

/** Every published file containing a conversion artefact or a dead link. */
export const validatePublic = (): string[] => [
    ...htmlFiles().flatMap((file) => {
        const html: string = readPublic(file);
        return PATTERNS.filter(({ pattern }) => pattern.test(html))
            .map(({ name }) => `${file}: ${name}`);
    }),
    ...missingLinks(),
    ...missingSitemap(),
    ...missingShell(),
];

if (import.meta.main) {
    const problems: string[] = validatePublic();
    if (problems.length > 0) {
        console.error(problems.join("\n"));
        console.error(
            `validate: ${problems.length} artefacts in ${publicRoot}`,
        );
        Deno.exit(1);
    }
    console.log(`validate: ${htmlFiles().length} pages clean`);
}
