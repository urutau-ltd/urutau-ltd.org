/**
 * Everything that runs after `emacs -Q --batch -l ./site.el`: post-processing
 * the HTML Emacs wrote, then generating the pages Org cannot express (archives,
 * tags, authors, feeds, search index, sitemap).
 *
 * One pass, in file order: every step reads what the previous step wrote, so no
 * step can be reordered without breaking the copies under `/posts/`.
 */
import { buildIndex, indexJson } from "./search.ts";
import { generateOg } from "./og.ts";
import { highlightHtml, orgCodeBlocks } from "./highlight.ts";
import { latestLastmod, sitemap, type SitemapEntry } from "./sitemap.ts";
import {
    anchorHeadings,
    barePage,
    byDateDesc,
    type Doc,
    docs,
    esc,
    feed,
    fixLinks,
    groupBy,
    isPost,
    labelTables,
    linkList,
    orgFiles,
    orgTitle,
    page,
    postPath,
    promoteHeadings,
    publicRoot,
    publishedPath,
    shortDate,
    SITE,
    slug,
    tryReadPublic,
    wrap,
    wrapPost,
    writePublic,
} from "./site.ts";

const includeDrafts = Deno.env.get("URUTAU_DRAFTS") === "include";
const all: Doc[] = docs().filter((doc) => includeDrafts || !doc.draft);
const posts: Doc[] = all.filter(isPost).sort(byDateDesc);

/** Every post fits on one page; the live archive prints this line anyway. */
const PAGINATION: string = `<p>Mostrando la página 1 de 1.</p>`;

/**
 * v1's Lume `readingInfo` counted word-like segments of the Markdown source at
 * 275 words per minute. v2 has no Markdown source, so count the rendered
 * article instead. The title heading is excluded because v1 kept the title in
 * front matter and never counted it.
 */
const readingSegmenter = new Intl.Segmenter("es", { granularity: "word" });

const countReadingWords = (html: string): number => {
    const text = html
        .replace(/<h1[^>]*class="title"[^>]*>[\s\S]*?<\/h1>/, " ")
        .replace(/<[^>]+>/g, " ")
        .replace(/&[#a-z0-9]+;/gi, " ");
    let words = 0;
    for (const segment of readingSegmenter.segment(text)) {
        if (segment.isWordLike) words++;
    }
    return words;
};

/** Inline outline where the Markdown source had `[[toc]]`. */
const injectToc = (html: string): string => {
    if (!html.includes("<!--TOC-->")) return html;
    const headings = [
        ...html.matchAll(
            /<h([2-6])[^>]*id="([^"]+)"[^>]*>([\s\S]*?)<\/h\1>/g,
        ),
    ].map((m) => ({
        level: Number(m[1]),
        id: m[2],
        text: m[3].replace(/<[^>]+>/g, "").replace(/^\s*§\s*/, "").trim(),
    }));
    if (headings.length === 0) return html.replace("<!--TOC-->", "");

    // Nested list, one <ul> per heading level, as v1's markdown-it toc emits.
    let list = "";
    const open: number[] = [];
    for (const heading of headings) {
        while (open.length > 0 && heading.level < open[open.length - 1]) {
            list += "</li></ul>";
            open.pop();
        }
        if (open.length > 0 && heading.level === open[open.length - 1]) {
            list += "</li>";
        } else {
            list += `<ul class="nested-list">`;
            open.push(heading.level);
        }
        list += `<li><a href="#${heading.id}">${heading.text}</a>`;
    }
    while (open.length > 0) {
        list += "</li></ul>";
        open.pop();
    }
    return html.replace(
        "<!--TOC-->",
        `<nav class="table-of-contents">${list}</nav>`,
    );
};

/** Emacs publishes content only; add the chrome, metadata and the outline. */
for (const d of all) {
    const file = publishedPath(d);
    if (file.startsWith("blog/articles/")) continue;
    // Wiki pages get their own two-column layout below.
    if (/^wiki\/[^/]+\//.test(file)) continue;
    // Emacs skips unchanged sources, but the previous run already moved the
    // flat intermediate to its directory URL.  In that case the generated page
    // is current and there is nothing to re-wrap.
    const flat = tryReadPublic(file);
    if (flat === undefined) {
        const rel = file.replace(/\.html$/, "");
        const dir = rel.endsWith("/index") ? undefined : `${rel}/index.html`;
        if (dir && tryReadPublic(dir) !== undefined) continue;
        throw new Error(`publish: missing ${file}`);
    }
    let html = fixLinks(flat);
    // Lume suppresses the title heading when the page has its own sections, and
    // promotes the first section to h1. Posts keep the title as their h1.
    if (!isPost(d) && html.includes("<h2")) {
        html = promoteHeadings(
            html.replace(/<h1 class="title">[\s\S]*?<\/h1>/, ""),
        );
    }
    // Anchors run before the chrome: the sidebar contains `<h2>` inside a class
    // attribute, which the heading regex would otherwise rewrite.
    html = labelTables(highlightHtml(
        orgCodeBlocks(injectToc(anchorHeadings(html)))
            .replace(
                /<pre class="example">([\s\S]*?)<\/pre>/g,
                '<pre><code class="language-text">$1</code></pre>',
            ),
    ));
    writePublic(
        file,
        wrap(html, {
            title: d.title,
            description: d.description,
            url: d.url,
            type: isPost(d) ? "article" : "website",
        }),
    );
}

/** Per-project navigation and the two-column layout v1 used for wiki pages. */
const wikiProjects: Array<{
    slug: string;
    display: string;
    description: string;
    pages: Array<{ slug: string; title: string; url: string }>;
}> = [];

for (const project of Deno.readDirSync(new URL("wiki/", publicRoot))) {
    if (!project.isDirectory) continue;
    // `wiki/projects/` holds the legacy alias copies, not a project.
    if (project.name === "projects") continue;
    const pages = orgFiles()
        .filter((o) => {
            const rest = o.slice(`wiki/${project.name}/`.length);
            return o.startsWith(`wiki/${project.name}/`) && !rest.includes("/");
        })
        .map((o) => ({
            slug: o.slice(`wiki/${project.name}/`.length).replace(
                /\.org$/,
                "",
            ),
            title: orgTitle(o),
            doc: all.find((d) => d.org === `content/${o}`)!,
        }));
    const index = pages.find((p) => p.slug === "index");
    // v1's display name drops the trailing version suffix: "Aile v2" -> "Aile".
    const name = (index?.title ?? project.name).replace(/\s+v\d+$/i, "");
    // v1 lists the project pages sorted by title, not by directory order.
    const sorted = pages.slice().sort((a, b) =>
        a.title.localeCompare(b.title, "es")
    );
    const links = sorted.map((p) =>
        `<li>${
            p.slug === "index"
                ? `<strong><a href="/wiki/${project.name}/">${p.title}</a></strong>`
                : `<a href="/wiki/${project.name}/${p.slug}/">${p.title}</a>`
        }</li>`
    ).join("");
    for (const p of pages) {
        const file = `wiki/${project.name}/${p.slug}.html`;
        const raw = tryReadPublic(file);
        if (!raw) continue;
        const inner = fixLinks(
            raw
                .replace(/[\s\S]*<body[^>]*>/, "")
                .replace(/<\/body>[\s\S]*/, "")
                .replace("</h1>", `</h1><p>${esc(p.doc.description)}</p>`),
        );
        const content = labelTables(highlightHtml(
            orgCodeBlocks(anchorHeadings(inner, 2)),
        ));
        const body =
            `<nav class="breadcrumbs" aria-label="Breadcrumb"><ol><li><a href="/wiki/">Wiki</a></li><li><a href="/wiki/projects/${project.name}/">${name}</a></li><li><span aria-current="page">${p.doc.title}</span></li></ol></nav><section class="flex-switch" style="--f-switch-threshold:72ch"><article>${content}</article><aside class="flex-grow:1" aria-label="Páginas del proyecto"><div class="box"><h2>${name}</h2><p>Navegación interna del proyecto.</p><nav aria-label="Navegación del proyecto"><ul>${links}</ul></nav></div></aside></section>`;
        writePublic(
            file,
            injectToc(page(p.doc.title, p.doc.description, p.doc.url, body)),
        );
    }

    wikiProjects.push({
        slug: project.name,
        display: name,
        description: index?.doc.description ?? "",
        pages: sorted.map((p) => ({
            slug: p.slug,
            title: p.title,
            url: p.slug === "index"
                ? `/wiki/${project.name}/`
                : `/wiki/${project.name}/${p.slug}/`,
        })),
    });
}

/** `/wiki/` index: one card per project, as v1 generated from its data files. */
const projectCards = wikiProjects.map((p, index) =>
    `<article class="box flex-grow:1" aria-labelledby="project-${index}"><h2 id="project-${index}"><a href="/wiki/projects/${p.slug}/">${p.display}</a></h2><p><strong>${p.pages.length} páginas</strong></p><p>${
        esc(p.description)
    }</p><ul class="list-of-links">${
        p.pages.map((page) =>
            `<li><a href="${page.url}">${page.title}</a></li>`
        )
            .join("")
    }</ul></article>`
).join("");

writePublic(
    "wiki/index.html",
    page(
        "Wiki",
        "Bienvenid@ a la wiki de Urutaú Limited.",
        "/wiki/",
        `<div class="margin:auto"><div id="search"></div></div><section class="flex-switch" style="--f-switch-threshold:72ch"><article><h1>Wiki</h1><p>Bienvenid@ a la wiki de Urutaú Limited.</p><p>En esta página se encuentra toda la documentación de nuestros proyectos en formato wiki. Aquí actualizaremos los instructivos o guías de uso del software que hemos publicado.</p><div class="flex-switch"><section class="box"><h2>Proyectos</h2><div class="flex-column">${projectCards}</div></section></div></article></section>`,
    ),
);

/** Reading time, author, date and tags, plus the canonical `/posts/` copy. */
for (const d of posts) {
    const [type, name] = postPath(d)!;
    const source = `blog/articles/${type}/${name}.html`;
    const raw = tryReadPublic(source);
    if (!raw) continue;
    const html = labelTables(highlightHtml(
        orgCodeBlocks(
            injectToc(
                anchorHeadings(
                    fixLinks(wrapPost(raw, {
                        title: d.title,
                        description: d.description,
                        url: d.url,
                        type: "article",
                    })),
                    2,
                ),
            ),
        )
            .replace(
                /<pre class="example">([\s\S]*?)<\/pre>/g,
                '<pre><code class="language-text">$1</code></pre>',
            ),
    ));
    // v1 counted the source at build time. Migrated posts keep their frozen
    // values; new posts are counted from the rendered article.
    const words = d.readingWords || countReadingWords(raw);
    const minutes = d.readingMinutes ||
        Math.max(1, Math.ceil(words / 275));
    const tags = d.tags.map((t) =>
        `<chip class="info"><a href="/tags/${slug(t)}/">${t}</a></chip>`
    ).join("");
    const meta =
        `<p class="post-meta">${d.description}<br><strong>Escrito por</strong>: &nbsp;<chip><a href="/author/${
            slug(d.author)
        }/">${d.author}</a></chip>&nbsp; el: &nbsp; ${
            shortDate(d.date)
        }<br><strong>Tiempo de lectura: ${minutes} minutos | ${words} palabras.</strong></p><div class="container">Etiquetas:&nbsp;${tags}</div>`;
    const withMeta = html.includes("post-meta")
        ? html
        : html.replace(/<\/h1>/, `</h1>${meta}`);
    writePublic(source, withMeta);
    writePublic(`posts/${type}/${name}/index.html`, withMeta);
}

/** OG cards for the archive and every post URL, same mark, no text. */
const ogExists = (rel: string): boolean => {
    try {
        return Deno.statSync(new URL(rel, publicRoot)).isFile;
    } catch {
        return false;
    }
};
const ogTargets = [
    "posts/index.png",
    ...posts.flatMap((d) => {
        const p = postPath(d);
        return p ? [`posts/${p[0]}/${p[1]}/index.png`] : [];
    }),
];
// The card is identical for every post. In dev, skip the render when all are
// already on disk; production always regenerates so a mark change ships.
if (!includeDrafts || ogTargets.some((rel) => !ogExists(rel))) {
    await generateOg(posts);
}

/** Article body as it ships on the page, minus the injected metadata block. */
const feedBody = (d: Doc): string => {
    const [type, name] = postPath(d)!;
    const html = tryReadPublic(`posts/${type}/${name}/index.html`) ?? "";
    const body = html.match(/<main[^>]*>([\s\S]*?)<\/main>/)?.[1] ?? "";
    return body.replace(/<p class="post-meta">[\s\S]*?<\/p>/, "")
        .replace(/<div class="container">Etiquetas:[\s\S]*?<\/div>/, "");
};

writePublic(
    "index.html",
    page(
        "¡Bienvenid@!",
        "Portada de Urutaú Limited con acceso a publicaciones recientes y secciones principales del sitio.",
        "/",
        `<h1>¡Bienvenid@!</h1><p>Este sitio web es un espacio personal donde recopilaré diversos tipos de información, externa y propia.</p><p>Consulta las últimas publicaciones del blog aquí. Puedes usar la barra de navegación lateral para consultar otros lugares en el sitio web.<br><br>¡Gracias por tu visita!</p><div class="container margin"><div id="search"></div></div><section><div class="flex-row flex-wrap:wrap">${
            posts.slice(0, 3).map((d, i) =>
                `<article class="box flex-grow:2" aria-labelledby="home-${i}"><h2 id="home-${i}">${
                    esc(d.title)
                }</h2><h3>${
                    esc(d.description)
                }</h3><hr><div class="margin-block">Autor:&nbsp;<chip><a href="/author/${
                    slug(d.author)
                }/">${
                    esc(d.author)
                }</a></chip></div><div class="margin-block">${
                    d.tags.map((t) =>
                        `<chip class="info"><a href="/tags/${slug(t)}/">${
                            esc(t)
                        }</a></chip>`
                    ).join("")
                }</div><p>${
                    esc(d.sample || d.description)
                }</p><a href="${d.url}">Leer más...</a></article>`
            ).join("")
        }</div></section>`,
    ),
);

writePublic(
    "posts/index.html",
    barePage(
        "Archivo de publicación",
        "Archivo del blog de Urutaú Limited con todas las publicaciones ordenadas por fecha.",
        "/posts/",
        feed("Archivo de publicación", posts, PAGINATION),
    ),
);

const tags = groupBy(posts, (d) => d.tags.map(slug));
for (const [k, list] of tags) {
    const label = list[0].tags.find((t) => slug(t) === k) ?? k;
    const title = `Posts etiquetados como ${label}`;
    writePublic(
        `tags/${k}/index.html`,
        page(
            `Posts con la etiqueta: ${label}`,
            `Archivo de publicaciones etiquetadas como ${label}.`,
            `/tags/${k}/`,
            linkList(title, list),
        ),
    );
}

const authors = groupBy(posts, (d) => [slug(d.author)]);
for (const [k, list] of authors) {
    const title = `Artículos escritos por: ${list[0].author}`;
    writePublic(
        `author/${k}/index.html`,
        page(
            title,
            `Archivo de publicaciones escritas por ${list[0].author}.`,
            `/author/${k}/`,
            linkList(title, list),
        ),
    );
}

writePublic(
    "posts.rss",
    `<?xml version="1.0" encoding="UTF-8"?>
<rss xmlns:content="http://purl.org/rss/1.0/modules/content/" xmlns:wfw="http://wellformedweb.org/CommentAPI/" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:atom="http://www.w3.org/2005/Atom" xmlns:sy="http://purl.org/rss/1.0/modules/syndication/" xmlns:slash="http://purl.org/rss/1.0/modules/slash/" version="2.0">
  <channel>
    <link>${SITE}/</link>
    <atom:link href="${SITE}/posts.rss" rel="self" type="application/rss+xml"/>
    <lastBuildDate>${new Date().toUTCString()}</lastBuildDate>
    <language>es</language>
    <generator>Emacs</generator>
    <author>
      <name>FuncProgLinux</name>
    </author>${
        posts.map((d) =>
            `<item>
      <title>${esc(d.title)}</title>
      <link>${SITE}${d.url}</link>
      <guid isPermaLink="false">${SITE}${d.url}</guid>
      ${
                d.date
                    ? `<pubDate>${
                        new Date(`${d.date}T12:00:00`).toUTCString()
                    }</pubDate>`
                    : ""
            }
      <content:encoded>
        <![CDATA[${
                feedBody(d)
                    .replaceAll('href="#', `href="${SITE}${d.url}#`)
                    .replaceAll('src="/', `src="${SITE}/`)
            }]]>
      </content:encoded>
    </item>`
        ).join("\n    ")
    }
  </channel>
</rss>`,
);

writePublic(
    "posts.json",
    JSON.stringify({
        version: "https://jsonfeed.org/version/1.1",
        home_page_url: `${SITE}/`,
        feed_url: `${SITE}/posts.json`,
        language: "es",
        authors: [{ name: "FuncProgLinux" }],
        items: posts.map((d) => ({
            id: `${SITE}${d.url}`,
            url: `${SITE}${d.url}`,
            title: d.title,
            language: "es",
            content_html: feedBody(d),
            date_published: d.date ? new Date(d.date).toISOString() : undefined,
            tags: d.tags,
        })),
    }),
);

/**
 * v1's Pagefind indexed every published page, so a post title matched the home
 * page, the archive, its tag pages and the author page.  Add those generated
 * pages to the index, with their own published text.
 */
const archiveDocs: Doc[] = [
    {
        url: "/",
        title: "¡Bienvenid@!",
        description:
            "Portada de Urutaú Limited con acceso a publicaciones recientes y secciones principales del sitio.",
        tags: [],
    },
    {
        url: "/posts/",
        title: "Archivo de publicación",
        description:
            "Archivo del blog de Urutaú Limited con todas las publicaciones ordenadas por fecha.",
        tags: [],
    },
    ...[...tags].map(([k, list]) => ({
        url: `/tags/${k}/`,
        title: `Posts etiquetados como ${
            list[0].tags.find((t) => slug(t) === k) ?? k
        }`,
        description: `Archivo de publicaciones etiquetadas como ${k}.`,
        tags: [],
    })),
    ...[...authors].map(([k, list]) => ({
        url: `/author/${k}/`,
        title: `Artículos escritos por: ${list[0].author}`,
        description: `Archivo de publicaciones escritas por ${list[0].author}.`,
        tags: [],
    })),
].map((partial) => ({
    org: "",
    date: "",
    author: "",
    sample: "",
    draft: false,
    words: 0,
    readingWords: 0,
    readingMinutes: 0,
    ...partial,
} as Doc));

writePublic(
    "search.json",
    indexJson(buildIndex([...all, ...archiveDocs], tryReadPublic)),
);

/**
 * `/jslicense/` is written by `tools/labels.ts` after the client build, because
 * the LibreJS table comes from the Vite plugin's output.
 */

/** Legacy `/wiki/projects/<name>/` aliases kept from the Lume build. */
for (const project of wikiProjects) {
    const title = `Wiki del proyecto: ${project.display}`;
    const description =
        `Índice de páginas wiki disponibles para ${project.display}.`;
    const list = project.pages
        .map((p) => `<li><a href="${p.url}">${esc(p.title)}</a></li>`)
        .join("");
    writePublic(
        `wiki/projects/${project.slug}/index.html`,
        page(
            title,
            description,
            `/wiki/projects/${project.slug}/`,
            `<h1>${esc(title)}</h1><p>${esc(description)}</p><ul>${list}</ul>`,
        ),
    );
}

/** Pages Org cannot express; lastmod is the newest document each one lists. */
const generated: SitemapEntry[] = [
    { url: "/", lastmod: latestLastmod(posts) },
    { url: "/posts/", lastmod: latestLastmod(posts) },
    { url: "/wiki/", lastmod: latestLastmod(all) },
    ...[...tags].map(([k, list]) => ({
        url: `/tags/${k}/`,
        lastmod: latestLastmod(list),
    })),
    ...[...authors].map(([k, list]) => ({
        url: `/author/${k}/`,
        lastmod: latestLastmod(list),
    })),
    { url: "/jslicense/", lastmod: latestLastmod(all) },
    ...all.flatMap((d) => {
        const m = d.url.match(/^\/wiki\/([^/]+)\/$/);
        return m
            ? [{ url: `/wiki/projects/${m[1]}/`, lastmod: latestLastmod(all) }]
            : [];
    }),
];

writePublic("sitemap.xml", sitemap(all, generated));

/**
 * The live site serves directory URLs, not flat files: `about/index.html`, not
 * `about.html`. The 404 and offline pages stay flat because the service worker
 * asks for them by name.
 */
const FLAT = new Set(["404", "offline"]);
for (const d of all) {
    if (d.url === "/") continue;
    const post = postPath(d);
    if (post) {
        try {
            Deno.removeSync(
                new URL(`blog/articles/${post[0]}/${post[1]}.html`, publicRoot),
            );
        } catch { /* already moved */ }
        continue;
    }
    const rel = d.org.replace(/^content\//, "").replace(/\.org$/, "");
    if (FLAT.has(rel) || rel.endsWith("/index")) continue;
    const flat = new URL(`${rel}.html`, publicRoot);
    try {
        writePublic(`${rel}/index.html`, Deno.readTextFileSync(flat));
        Deno.removeSync(flat);
    } catch { /* not published */ }
}

// Pages earlier builds of this port served that the live site does not.
for (
    const stale of ["tags/index.html", "blog", "about/javascript.html"]
) {
    try {
        Deno.removeSync(new URL(stale, publicRoot), { recursive: true });
    } catch { /* already gone */ }
}

console.log(
    `publish: ${all.length} documents, ${posts.length} articles, ${tags.size} tags`,
);
