/**
 * Single source of truth shared by the Deno post-processing scripts: where the
 * tree lives, how an Org file maps to a URL, and the page chrome that has to
 * match the Emacs publisher byte for byte.
 *
 * `site.el` owns `org-html-preamble` / `org-html-postamble`; NAV and FOOTER
 * here must stay identical to those, otherwise generated pages (tags, authors,
 * archive, feeds) drift from the published ones.
 */

const REPO: URL = new URL("../", import.meta.url);
const PUBLIC: URL = new URL("public/", REPO);
const DOCS: URL = new URL("content/", REPO);

export type Doc = {
    /** Path under `content/`, e.g. `content/wiki/aile/routing.org`. */
    org: string;
    /** Canonical URL, always with a trailing slash. */
    url: string;
    title: string;
    description: string;
    date: string;
    author: string;
    tags: string[];
    sample: string;
    image: string;
    draft: boolean;
    words: number;
    readingWords: number;
    readingMinutes: number;
};

export const siteRoot = REPO;
export const publicRoot = PUBLIC;
export const SITE = "https://urutau-ltd.org";

export const slug = (s: string): string =>
    s.trim().toLowerCase().normalize("NFKD")
        .replace(/[\u0300-\u036f]/g, "")
        .replace(/[^a-z0-9\s-]+/g, "")
        .replace(/\s+/g, "-")
        .replace(/-+/g, "-");

export const esc = (s: string): string =>
    s.replace(/&/g, "&amp;").replace(/</g, "&lt;")
        .replace(/>/g, "&gt;").replace(/"/g, "&quot;");

export const formatDate = (d: string): string => {
    const date = new Date(`${d}T12:00:00`);
    return Number.isNaN(date.getTime()) ? d : date.toLocaleDateString("es-ES", {
        year: "numeric",
        month: "long",
        day: "numeric",
    });
};

/** URL of a published file, e.g. `tags/guix/index.html` under `public/`. */
export const outUrl = (rel: string): URL => new URL(rel, PUBLIC);

export const writePublic = (rel: string, text: string): void => {
    const u = outUrl(rel);
    Deno.mkdirSync(u.pathname.slice(0, u.pathname.lastIndexOf("/")), {
        recursive: true,
    });
    Deno.writeTextFileSync(u, text);
};

export const readPublic = (rel: string): string =>
    Deno.readTextFileSync(outUrl(rel));

/** `undefined` instead of throwing: Emacs may not have published the page. */
export const tryReadPublic = (rel: string): string | undefined => {
    try {
        return readPublic(rel);
    } catch {
        return undefined;
    }
};

/** Every `.html` file under `public/`, relative to it. */
export const htmlFiles = (dir = "", found: string[] = []): string[] => {
    for (const e of Deno.readDirSync(new URL(dir, PUBLIC))) {
        const p = `${dir}${e.name}`;
        if (e.isDirectory) htmlFiles(`${p}/`, found);
        else if (e.name.endsWith(".html")) found.push(p);
    }
    return found;
};

/** Every `.org` file under `content/`, relative to it. */
export const orgFiles = (dir = "", found: string[] = []): string[] => {
    for (const e of Deno.readDirSync(new URL(dir, DOCS))) {
        const p = `${dir}${e.name}`;
        if (e.isDirectory) orgFiles(`${p}/`, found);
        else if (e.name.endsWith(".org")) found.push(p);
    }
    return found;
};

const field = (raw: string, key: string): string =>
    (raw.match(new RegExp(`^#\\+${key}:\\s*(.*)$`, "m")) ?? [, ""])[1].trim();

export const readOrg = (org: string): string =>
    Deno.readTextFileSync(new URL(org, DOCS));

export const orgTitle = (org: string): string =>
    field(readOrg(org), "title") || org.replace(/\.org$/, "");

/**
 * `/posts/<type>/<slug>/` is canonical; `content/blog/articles/...` keeps the
 * published HTML at its Org path so Emacs can own the writing.
 */
const urlOf = (org: string): string => {
    if (org === "index.org") return "/";
    // Served as flat files: the service worker fetches them by name.
    if (org === "404.org") return "/404.html";
    if (org === "offline.org") return "/offline.html";
    const post = org.match(/^blog\/articles\/([^/]+)\/([^/]+)\.org$/);
    if (post) return `/posts/${post[1]}/${post[2]}/`;
    // `…/index.org` is the directory page, not a child of `/index/`.
    return `/${org.replace(/\.org$/, "").replace(/\/index$/, "")}/`;
};

export const docs = (): Doc[] =>
    orgFiles().map((org) => {
        const raw = readOrg(org);
        return {
            org: `content/${org}`,
            url: urlOf(org),
            title: field(raw, "title"),
            description: field(raw, "description"),
            date: field(raw, "date"),
            author: field(raw, "author") || "FuncProgLinux",
            tags: field(raw, "keywords").split(",").map((t) => t.trim())
                .filter(Boolean),
            sample: field(raw, "sample"),
            image: field(raw, "image"),
            draft: field(raw, "draft").toLowerCase() === "true",
            words: raw.split(/\s+/).length,
            readingWords: Number(field(raw, "reading_words")) || 0,
            readingMinutes: Number(field(raw, "reading_minutes")) || 0,
        };
    });

export const isPost = (d: Doc): boolean =>
    /^\/posts\/[^/]+\/[^/]+\/$/.test(d.url);

/** `["essays", "taumaturgos"]` for a post, `undefined` otherwise. */
export const postPath = (d: Doc): [string, string] | undefined => {
    const m = d.url.match(/^\/posts\/([^/]+)\/([^/]+)\/$/);
    return m ? [m[1], m[2]] : undefined;
};

export const byDateDesc = (a: Doc, b: Doc): number =>
    new Date(b.date).getTime() - new Date(a.date).getTime();

export const groupBy = (
    docs: Doc[],
    key: (d: Doc) => string[],
): Map<string, Doc[]> => {
    const groups = new Map<string, Doc[]>();
    for (const d of docs) {
        for (const k of key(d)) {
            groups.set(k, [...(groups.get(k) ?? []), d]);
        }
    }
    return groups;
};

export const HEAD: string =
    `<script src="/js/theme-init.js"></script><meta name="viewport" content="width=device-width, initial-scale=1, shrink-to-fit=no"><meta name="referrer" content="no-referrer"><meta name="author" content="FuncProgLinux"><meta name="theme-color" content="#A5D8FF"><meta name="application-name" content="Urutaú Limited"><link rel="stylesheet" href="/assets/site.css"><script type="module" src="/assets/site.js"></script><script defer src="/js/register-sw.js"></script><script defer src="/js/contact-reveal.js"></script><link rel="jslicense" href="/jslicense/"><link rel="icon" sizes="32x32" href="/favicon.ico"><link rel="apple-touch-icon" sizes="180x180" href="/apple-touch-icon.png"><link rel="icon" sizes="any" href="/img/favicon.svg" type="image/svg+xml"><link rel="manifest" href="/manifest.json">`;

/** Posts and the archive ship a generated card; other pages keep the site card. */
const ogImage = (url: string): string =>
    url === "/posts/" || /^\/posts\/[^/]+\/[^/]+\/$/.test(url)
        ? `${SITE}${url}index.png`
        : `${SITE}/img/urutau-ltd-og.png`;

/**
 * Social and search metadata, matching what Lume's metas plugin emitted. Every
 * generated page passes its own title/description/url so og:* is never empty.
 */
const metas = (
    title: string,
    description: string,
    url: string,
    type = "website",
): string => {
    // v1 fell back to this sentence for pages without a description.
    const desc = description || "Una instalación perdida en tu oído";
    return `<title>${esc(title)}</title><meta name="title" content="${
        esc(title)
    }"><meta name="robots" content="index, follow"><meta name="language" content="Spanish"><meta name="description" content="${
        esc(desc)
    }"><meta property="og:type" content="${type}"><meta property="og:locale" content="es"><meta property="og:site_name" content="Urutaú Limited"><meta property="og:title" content="${
        esc(title)
    }"><meta property="og:description" content="${
        esc(desc)
    }"><meta property="og:url" content="${SITE}${url}"><link rel="canonical" href="${SITE}${url}"><meta property="og:image" content="${
        ogImage(url)
    }"><meta property="og:image:width" content="1200"><meta property="og:image:height" content="600"><meta property="og:image:type" content="image/png"><meta name="twitter:card" content="summary_large_image"><meta name="twitter:image" content="${
        ogImage(url)
    }">`;
};

export type SchemaMeta = {
    title: string;
    description: string;
    url: string;
    date?: string;
    author?: string;
    image?: string;
    kind?: "website" | "post" | "wiki";
};

const absoluteUrl = (value: string): string =>
    /^https?:\/\//.test(value)
        ? value
        : `${SITE}${value.startsWith("/") ? value : `/${value}`}`;

/**
 * JSON-LD matching v1.5.2: WebSite for default pages, BlogPosting for posts
 * (from `src/posts/_data.ts`) and TechArticle for wiki pages.
 */
const schema = (meta: SchemaMeta): string => {
    const kind = meta.kind ?? "website";
    let object: Record<string, unknown>;
    if (kind === "post") {
        const date = meta.date ? new Date(meta.date) : undefined;
        object = {
            "@context": "https://schema.org",
            "@type": "BlogPosting",
            headline: meta.title,
            description: meta.description,
            image: absoluteUrl(meta.image || "/posts/index.png"),
            ...(date && !Number.isNaN(date.getTime())
                ? { datePublished: date.toISOString() }
                : {}),
            inLanguage: "es",
            author: {
                "@type": "Person",
                name: meta.author || "FuncProgLinux",
            },
        };
    } else if (kind === "wiki") {
        object = {
            "@context": "https://schema.org",
            "@type": "TechArticle",
            headline: meta.title,
            description: meta.description,
            inLanguage: "es",
            author: {
                "@type": "Organization",
                name: "Urutaú Limited",
                url: `${SITE}/`,
            },
        };
    } else {
        object = {
            "@context": "https://schema.org",
            "@type": "WebSite",
            name: "Urutaú Limited",
            url: `${SITE}/`,
            description: meta.description ||
                "Una instalación perdida en tu oído",
            inLanguage: "es",
            author: {
                "@type": "Organization",
                name: "Urutaú Limited",
                url: `${SITE}/`,
            },
        };
    }
    return `<script type="application/ld+json">${
        JSON.stringify(object)
    }</script>`;
};

/** Same rule as v1's siteNavbar.tsx: exact match, or a child path. */
const isActive = (current: string, target: string): boolean => {
    if (target === "/") return current === "/";
    if (!current.startsWith(target)) return false;
    if (current === target) return true;
    return current.charAt(target.length) === "/";
};

const navItem = (current: string, href: string, text: string): string => {
    const on = isActive(current, href);
    const link = `<a href="${href}" class="${on ? "<button>" : ""}"${
        on ? ' aria-current="page"' : ""
    }>${text}</a>`;
    return `<li>${on ? `<strong>${link}</strong>` : link}</li>`;
};

const EXTERNAL: string =
    `<li><strong><a href="https://forge.urutau-ltd.org/" class="<button> inline-size:100%" target="_blank" rel="noopener noreferrer">IT-Tools<v-h>(Abrir en una pestaña nueva)</v-h> ↗︎</a></strong></li><li><strong><a href="https://tool.urutau-ltd.org/" class="<button> inline-size:100%" target="_blank" rel="noopener noreferrer">CyberChef<v-h>(Abrir en una pestaña nueva)</v-h> ↗︎</a></strong></li><li><strong><a href="https://siren.urutau-ltd.org/" class="<button> inline-size:100%" target="_blank" rel="noopener noreferrer">Mermaid Editor<v-h>(Abrir en una pestaña nueva)</v-h> ↗︎</a></strong></li>`;

export const nav = (current: string): string =>
    `<div class="sidebar-layout"><header><img class="urutau-logo" alt="Logitipo de Urutaú Limited mostrando una caricatura de un ave Nyctibius" src="/img/urutau.png" fetchpriority="high"><p class="<h2>"><strong>Urutaú Limited</strong></p><nav aria-label="Principal"><ul role="list" class="list-of-links"><li></li>${
        navItem(current, "/", "Inicio")
    }<li></li>${
        navItem(current, "/posts/", "Blog")
    }<li><p><b>Organización</b></p><ul role="list" class="margin"><li></li>${
        navItem(current, "/about/", "Nosotros")
    }<li></li>${navItem(current, "/contact/", "Contacto")}<li></li>${
        navItem(current, "/recommends/", "Recomendados")
    }<li></li>${navItem(current, "/wiki/", "Wiki")}<li></li>${
        navItem(current, "/software/", "Software")
    }</ul></li><li><p><b>Legal</b></p><ul role="list" class="margin list-of-links"><li></li>${
        navItem(current, "/privacy-policy/", "Política de Privacidad")
    }<li></li>${
        navItem(current, "/libre-licenses/", "Licencias de código libre")
    }<li></li>${
        navItem(current, "/llm-policy/", "Política de uso de LLM's")
    }</ul></li>${EXTERNAL}</ul></nav></header><div><main style="--line-length: 60rem">`;

/** Archive pages drop the sidebar for a full-width reading column. */
export const NAVBAR: string =
    `<header class="navbar"><nav aria-label="Navegación"><ul role="list"><li><a href="/">← Regresar al inicio</a></li></ul></nav></header>`;

/**
 * The site launched in 2025; the end year follows the build clock so the footer
 * does not need a manual bump every January.
 */
const COPYRIGHT_YEARS = `2025 - ${new Date().getFullYear()}`;

export const FOOTER_INNER: string = `<footer>
<p><small>© ${COPYRIGHT_YEARS} Urutaú Limited. (Casi) todos los derechos reservados. <chip>v2.1.5-rain-dances</chip></small> <button class="<button>" type="button" id="theme-toggle" aria-label="Cambiar al tema oscuro" aria-pressed="false">🌓</button></p>
<p>Suscribirse via: <a href="/posts.rss">RSS 🔔</a> <a href="/posts.json">JSON 📣</a></p>
<p>Excepto donde se indique lo contrario, el trabajo escrito, publicaciones, opiniones y parte del contenio visual se encuentran bajo la licencia <a href="https://creativecommons.org/licenses/by-nd/4.0/deed.es" target="_blank" rel="noopener noreferrer">Creative Commons Atribución/Reconocimiento-SinDerivados 4.0 Internacional (CC-BY-ND 4.0)</a>.<br><br>El <a href="https://sl.urutau-ltd.org/urutau-ltd/urutau-ltd.org" target="_blank" rel="noopener noreferrer">código fuente</a> de este sitio web se encuentra bajo la licencia &nbsp; <a href="https://spdx.org/licenses/AGPL-3.0-or-later.html" target="_blank" rel="noopener noreferrer">GNU Affero General Public License v3.0</a>&nbsp; o a tu elección, cualquier versión posterior de la misma licencia.</p>
<p>Este sitio es compatible con LibreJS</p>
<p>Hecho con <span class="heart-emoji">🧉</span> en <a href="https://gnu.org/software/emacs" target="_blank" rel="noopener noreferrer">GNU Emacs</a>, <a href="https://guix.gnu.org" target="_blank" rel="noopener noreferrer">GNU Guix</a> y <a href="https://missing.style" target="_blank" rel="noopener noreferrer">missing.css</a>.<br></p>
</footer>`;

export const page = (
    title: string,
    description: string,
    url: string,
    body: string,
    meta: Partial<SchemaMeta> = {},
): string =>
    `<!DOCTYPE html><html lang="es"><head><meta charset="utf-8">${HEAD}${
        metas(title, description, url)
    }${schema({ ...meta, title, description, url })}</head><body>${
        nav(url)
    }${body}</main>${FOOTER_INNER}</div></div></body></html>`;

export const barePage = (
    title: string,
    description: string,
    url: string,
    body: string,
    meta: Partial<SchemaMeta> = {},
): string =>
    `<!DOCTYPE html><html lang="es"><head><meta charset="utf-8">${HEAD}${
        metas(title, description, url)
    }${
        schema({ ...meta, title, description, url })
    }</head><body>${NAVBAR}<div class="container margin:auto" style="--line-length: 60rem"><div id="search"></div></div><main style="--line-length: 60rem">${body}</main>${FOOTER_INNER}</body></html>`;

/**
 * Emacs publishes content with an empty preamble and no chrome; this adds the
 * sidebar, footer, head links and page metadata.
 */
export const wrap = (
    html: string,
    doc: SchemaMeta & { type?: string },
): string => {
    if (html.includes('class="sidebar-layout"')) return html;
    return html
        .replace(
            "</head>",
            `${HEAD}${metas(doc.title, doc.description, doc.url, doc.type)}${
                schema(doc)
            }</head>`,
        )
        .replace("<body>", `<body>${nav(doc.url)}`)
        .replace("</body>", `</main>${FOOTER_INNER}</div></div></body>`);
};

/** Where Emacs writes a document: `content/a/b.org` → `a/b.html`. */
export const publishedPath = (d: Doc): string =>
    d.org.replace(/^content\//, "").replace(/\.org$/, ".html");

/** Articles use the same full-width chrome as the archive, not the sidebar. */
export const wrapPost = (
    html: string,
    doc: SchemaMeta & { type?: string },
): string => {
    if (html.includes('class="navbar"')) return html;
    return html
        .replace(
            "</head>",
            `${HEAD}${metas(doc.title, doc.description, doc.url, doc.type)}${
                schema({ ...doc, kind: "post" })
            }</head>`,
        )
        .replace(
            "<body>",
            `<body>${NAVBAR}<main style="--line-length: 50rem"><article>`,
        )
        .replace("</body>", `</article></main>${FOOTER_INNER}</body>`);
};

/**
 * The live build anchors every section heading with a `§` link and a slug id
 * derived from the heading text, percent-encoded.
 */
export const anchorHeadings = (html: string, from = 1): string =>
    html.replace(
        new RegExp(`<h([${from}-6])(?:[^>]*)>([\\s\\S]*?)</h\\1>`, "g"),
        (_match, level: string, inner: string) => {
            const text = inner.trim();
            const plain = text.replace(/<[^>]+>/g, "").trim();
            // markdown-it-anchor's slugify: lowercase, spaces to hyphens, then
            // percent-encode everything else, punctuation included.
            const id = encodeURIComponent(
                plain.trim().toLowerCase().replace(/\s+/g, "-"),
            );
            return `<h${level} id="${id}" tabindex="-1"><a class="text-decoration-none" href="#${id}">§</a> ${text}</h${level}>`;
        },
    );

/** Wording of the article byline date: `jue, 30 de jul de 2026`. */
export const shortDate = (date: string): string => {
    const parsed = new Date(`${date}T12:00:00`);
    if (Number.isNaN(parsed.getTime())) return date;
    const parts = new Intl.DateTimeFormat("es-ES", {
        weekday: "short",
        day: "numeric",
        month: "short",
        year: "numeric",
    }).formatToParts(parsed);
    const at = (type: string): string =>
        parts.find((p) => p.type === type)?.value ?? "";
    return `${at("weekday")}, ${at("day")} de ${at("month")} de ${at("year")}`;
};

/** `h2…h6` become `h1…h5`; used after dropping the redundant title heading. */
export const promoteHeadings = (html: string): string => {
    let promoted = false;
    return html.replace(
        /<h([2-6])((?:[^>]*))>([\s\S]*?)<\/h\1>/g,
        (match, level: string, attrs: string, inner: string) => {
            if (promoted) return match;
            promoted = true;
            return `<h${Number(level) - 1}${attrs}>${inner}</h${
                Number(level) - 1
            }>`;
        },
    );
};

/** Org writes root-relative links as `file:///path`; the browser needs `/path`. */
export const fixLinks = (html: string): string =>
    html.replaceAll('href="file:///', 'href="/').replaceAll(
        'src="file:///',
        'src="/',
    )
        // ox-html turns prose `...` into an ellipsis entity; v1 kept three dots.
        .replaceAll("&hellip;", "...");

/**
 * Every table gets an accessible name from the closest heading above it; no
 * page ships a bare `<table>` to a screen reader.
 */
export const labelTables = (html: string): string => {
    const headings = [...html.matchAll(/<h[1-6][^>]*>([\s\S]*?)<\/h[1-6]>/g)]
        .map((match) => ({
            at: match.index ?? 0,
            text: match[1].replace(/<[^>]+>/g, "").replace(/^§\s*/, "")
                .trim(),
        }));
    return html.replace(
        /<table\b([^>]*)>/g,
        (match: string, attrs: string, offset: number) => {
            if (/aria-label=/.test(match)) return match;
            const before = headings.filter((heading) => heading.at < offset);
            const label = before.length > 0
                ? before[before.length - 1].text
                : "Tabla";
            return `<table aria-label="${esc(label)}"${attrs}>`;
        },
    );
};

export const textWords = (html: string): number =>
    html.replace(/<[^>]+>/g, " ").split(/\s+/).filter((w) =>
        /[\p{L}\p{N}]/u.test(w)
    ).length;

export const card = (d: Doc, i: number): string =>
    `<article class="crowded box" aria-labelledby="post-${i}"><h3 id="post-${i}"><a href="${d.url}">${
        esc(d.title)
    }</a></h3>${
        d.date
            ? `<time datetime="${
                new Date(d.date).toISOString()
            }">Publicado el: ${formatDate(d.date)}</time> `
            : ""
    }<div class="container margin">${
        d.tags.map((t) =>
            `<chip class="info"><a href="/tags/${slug(t)}/">${
                esc(t)
            }</a></chip>`
        ).join(" ")
    }</div><p class="bold">${esc(d.description)}</p></article>`;
export const feed = (title: string, list: Doc[], note = ""): string =>
    `<h1>${
        esc(title)
    }</h1><h2 id="feed-label">El blog actual contiene: ${list.length} artículos disponibles</h2>${note}<section role="feed" aria-labelledby="feed-label" aria-busy="false">${
        list.map(card).join("")
    }</section>`;

/** Category pages are plain link lists on the live site, not card feeds. */
export const linkList = (title: string, list: Doc[]): string =>
    `<h1>${esc(title)}</h1><ul>${
        list.map((d) => `<li><a href="${d.url}">${esc(d.title)}</a></li>`).join(
            "",
        )
    }</ul>`;
