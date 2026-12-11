/**
 * Everything that runs after `emacs -Q --batch -l ./site.el`: post-processing
 * the HTML Emacs wrote, then generating the pages Org cannot express (archives,
 * tags, authors, feeds, search index, sitemap).
 *
 * One pass, in file order: every step reads what the previous step wrote, so no
 * step can be reordered without breaking the copies under `/posts/`.
 */
import { highlightHtml } from "./highlight.ts";
import { latestLastmod, sitemap, type SitemapEntry } from "./sitemap.ts";
import {
    anchorHeadings,
    barePage,
    byDateDesc,
    type Doc,
    docs,
    esc,
    feed,
    groupBy,
    isPost,
    linkList,
    orgFiles,
    orgTitle,
    page,
    postPath,
    promoteHeadings,
    publicRoot,
    publishedPath,
    readPublic,
    shortDate,
    SITE,
    slug,
    tryReadPublic,
    wrap,
    wrapPost,
    writePublic,
} from "./site.ts";

const all: Doc[] = docs();
const posts: Doc[] = all.filter(isPost).sort(byDateDesc);

/** Every post fits on one page; the live archive prints this line anyway. */
const PAGINATION: string = `<p>Mostrando la página 1 de 1.</p>`;

/** Inline outline where the Markdown source had `[[toc]]`. */
const injectToc = (html: string): string => {
    if (!html.includes("<!--TOC-->")) return html;
    const headings = [
        ...html.matchAll(
            /<h([2-6])[^>]*id="([^"]+)"[^>]*>([\s\S]*?)<\/h\1>/g,
        ),
    ].map((m) => ({
        id: m[2],
        text: m[3].replace(/<[^>]+>/g, "").replace(/^\s*§\s*/, "").trim(),
    }));
    const toc = headings.length
        ? `<nav class="table-of-contents"><ul class="nested-list">${
            headings.map((h) => `<li><a href="#${h.id}">${h.text}</a></li>`)
                .join("")
        }</ul></nav>`
        : "";
    return html.replace("<!--TOC-->", toc);
};

/** Emacs publishes content only; add the chrome, metadata and the outline. */
for (const d of all) {
    const file = publishedPath(d);
    if (file.startsWith("blog/articles/")) continue;
    // Wiki pages get their own two-column layout below.
    if (/^wiki\/[^/]+\//.test(file)) continue;
    let html = readPublic(file);
    // Lume suppresses the title heading when the page has its own sections, and
    // promotes the first section to h1. Posts keep the title as their h1.
    if (!isPost(d) && html.includes("<h2")) {
        html = promoteHeadings(
            html.replace(/<h1 class="title">[\s\S]*?<\/h1>/, ""),
        );
    }
    // Anchors run before the chrome: the sidebar contains `<h2>` inside a class
    // attribute, which the heading regex would otherwise rewrite.
    html = injectToc(anchorHeadings(html));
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
for (const project of Deno.readDirSync(new URL("wiki/", publicRoot))) {
    if (!project.isDirectory) continue;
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
            doc: all.find((d) => d.org === `docs/${o}`)!,
        }));
    const index = pages.find((p) => p.slug === "index");
    // v1's display name drops the trailing version suffix: "Aile v2" -> "Aile".
    const name = (index?.title ?? project.name).replace(/\s+v\d+$/i, "");
    const links = pages.map((p) =>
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
        const inner = raw
            .replace(/[\s\S]*<body[^>]*>/, "")
            .replace(/<\/body>[\s\S]*/, "")
            .replace("</h1>", `</h1><p>${esc(p.doc.description)}</p>`);
        const content = highlightHtml(
            anchorHeadings(inner, 2).replace(
                /<pre class="src src-([^"]+)"><code>/g,
                '<pre><code class="language-$1">',
            ),
        );
        const body =
            `<nav aria-label="Breadcrumb"><p><a href="/wiki/">Wiki</a> / <a href="/wiki/projects/${project.name}/">${name}</a> / <span>${p.doc.title}</span></p></nav><section class="flex-switch" style="--f-switch-threshold:72ch"><article>${content}</article><aside class="flex-grow:1"><div class="box"><h2>${name}</h2><p>Navegación interna del proyecto.</p><ul>${links}</ul></div></aside></section>`;
        writePublic(
            file,
            injectToc(page(p.doc.title, p.doc.description, p.doc.url, body)),
        );
    }
}

/** Reading time, author, date and tags, plus the canonical `/posts/` copy. */
for (const d of posts) {
    const [type, name] = postPath(d)!;
    const source = `blog/articles/${type}/${name}.html`;
    const raw = tryReadPublic(source);
    if (!raw) continue;
    const html = highlightHtml(
        injectToc(
            anchorHeadings(wrapPost(raw, {
                title: d.title,
                description: d.description,
                url: d.url,
                type: "article",
            })),
        )
            .replace(
                /<pre class="src src-([^"]+)"><code>/g,
                '<pre><code class="language-$1">',
            )
            .replace(
                /<pre class="example">([\s\S]*?)<\/pre>/g,
                '<pre><code class="language-text">$1</code></pre>',
            ),
    );
    // v1's readingInfo numbers, frozen at conversion time (see scripts/reading-time.ts).
    const words = d.readingWords;
    const minutes = d.readingMinutes || Math.max(1, Math.ceil(words / 275));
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
            posts.slice(0, 3).map((d) =>
                `<article class="box flex-grow:2"><h2>${esc(d.title)}</h2><h3>${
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

writePublic(
    "search.json",
    JSON.stringify(
        all.map((d) => ({
            title: d.title,
            url: d.url,
            description: d.description,
        })),
    ),
);

/**
 * The plugin emits the LibreJS table into the built assets. Mirror it to
 * `/jslicense/`, which is the URL the live site and the `rel="jslicense"` link
 * use.
 */
const labels = tryReadPublic("assets/about/javascript.html");
if (labels) writePublic("jslicense/index.html", labels);

/** Legacy `/wiki/projects/<name>/` aliases kept from the Lume build. */
for (const project of Deno.readDirSync(new URL("wiki/", publicRoot))) {
    if (!project.isDirectory) continue;
    const html = tryReadPublic(`wiki/${project.name}/index.html`);
    if (html) writePublic(`wiki/projects/${project.name}/index.html`, html);
}

/** Pages Org cannot express; lastmod is the newest document each one lists. */
const generated: SitemapEntry[] = [
    { url: "/posts/", lastmod: latestLastmod(posts) },
    ...[...tags].map(([k, list]) => ({
        url: `/tags/${k}/`,
        lastmod: latestLastmod(list),
    })),
    ...[...authors].map(([k, list]) => ({
        url: `/author/${k}/`,
        lastmod: latestLastmod(list),
    })),
    ...(labels ? [{ url: "/jslicense/", lastmod: latestLastmod(all) }] : []),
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
    const rel = d.org.replace(/^docs\//, "").replace(/\.org$/, "");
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
