# Architecture — Urutaú Limited (v2)

## Pipeline

```
content/**/*.org ──site.el──▶ public/*.html
                              │
assets/static/ ──site.el ───────────▶ public/ (fonts, img, js, pwa, manifest…)
                              │
tools/publish.ts ──────────▶ archives, tags, authors, wiki index,
                              OG cards, LibreJS page
tools/guile-post.scm (Guile) ▶ sitemap.xml, posts.rss, posts.json
tools/search.scm (Guile) ──▶ search.json
                              │
tools/validate.scm (Guile) ▶ refuses leaked Org markers / file:// links
                              │
assets/ + entry-client.ts ──Vite──▶ public/assets/site.{css,js}
```

`maak build` runs `deno task publish` (Emacs + publish.ts + guile-post.scm),
then `deno task build` (Vite), `deno task labels` and `deno task verify`
(`tools/validate.scm`). `maak ci` runs `maak nyc doctor`, the Guile tests,
`deno check`, lint, fmt and `deno test`.

## Source tree

```
content/                     Org content, the only content source
├── blog/articles/<type>/*.org
├── wiki/<project>/*.org
└── *.org, privacy-policy/index.org
assets/static/                   Committed assets copied to public/ by site.el
site.el                   Publisher: Org export config + static copy
tools/                  Deno/TypeScript generation plus Guile tools
│   site.ts               Doc model, chrome, nav, anchors, tables, metadata
│   publish.ts            Generated pages, OG, LibreJS
│   search.scm            Full-text index (Guile)
│   highlight.ts          Build-time highlight.js
│   og.ts                 Renders OG cards (Satori + resvg)
│   og-card.ts            OG card text and 1200x600 layout
│   guile-post.scm        XML sitemap and feeds (Guile)
│   validate.scm          Publish guard (Guile)
│   assets.ts             Vite API entry
│   fonts.ts              Regenerates assets/static/fonts and assets/fonts.css
assets/                   site.css, fonts.css, search.js, theme.js
entry-client.ts           Vite entry
vite.config.ts            Vite 8, outDir public/assets, LibreJS plugin
tools/lib/librejs/              Vendored LibreJS Vite plugin
tools/lib/nyc.scm               Guile content library
tools/bin/nyc.scm               Guile content manager
tools/tests/                    nyc-test.scm (SRFI-64) + Deno tests
server.ts                 Deno static server (gzip, canonical URLs)
public/                   Generated output, never edited
```

## Org front matter

Posts and pages are Org keywords at the top of the file, in this order:

```org
#+title: Título
#+description: Descripción para SEO y tarjetas
#+date: 2026-01-15          # posts
#+author: FuncProgLinux     # posts
#+keywords: Guix, Org       # posts
#+sample: Extracto de portada
#+reading_words: 1234       # frozen readingInfo word count
#+reading_minutes: 5
#+draft: false
```

Raw HTML goes in `#+begin_export html … #+end_export`; inline HTML only as
`@@html:…@@` and never inside `~code~`. Tables need a `|---+---|` rule row.
Top-level sections use `*` (the first becomes the page `h1`), subsections `**`.

## URL rules

- `content/index.org` no longer exists: the homepage is generated.
- `content/blog/articles/<type>/<slug>.org` → `/posts/<type>/<slug>/`.
- `content/<page>.org` and `content/<dir>/index.org` → `/<page>/`.
- `404` and `offline` stay flat (`/404.html`, `/offline.html`).
- Anchors use markdown-it-anchor's slugify (lowercase, spaces to hyphens,
  percent-encoded punctuation).

## Commands

| Command                     | Effect                                            |
| --------------------------- | ------------------------------------------------- |
| `maak build`                | Publish Org, build client, validate               |
| `maak dev` / `maak publish` | Publish with drafts, serve `public/` on `:8000`   |
| `maak ci`                   | nyc doctor, Guile tests, Deno check/lint/fmt/test |
| `maak image`                | Podman image (Debian builder + Alpine runtime)    |
| `maak nyc add post "Title"` | New Org post                                      |
