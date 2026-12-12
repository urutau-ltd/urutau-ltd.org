# Architecture — Urutaú Limited (v2)

## Pipeline

```
docs/**/*.org ──site.el──▶ public/*.html
                              │
static/ ──site.el ───────────▶ public/ (fonts, img, js, pwa, manifest…)
                              │
scripts/publish.ts ──────────▶ archives, tags, authors, wiki index, feeds,
                              search index, sitemap, OG cards, LibreJS page
                              │
scripts/validate.ts ─────────▶ refuses leaked Org markers / file:// links
                              │
assets/ + entry-client.ts ──Vite──▶ public/assets/site.{css,js}
```

`maak build` runs `deno task publish` (Emacs + publish.ts + validate.ts) and
then `deno task build` (Vite). `maak ci` runs `bin/nyc.scm doctor`, the Guile
tests, `deno check`, lint, fmt and `deno test`.

## Source tree

```
docs/                     Org content, the only content source
├── blog/articles/<type>/*.org
├── wiki/<project>/*.org
└── *.org, privacy-policy/index.org
static/                   Committed assets copied to public/ by site.el
site.el                   Publisher: Org export config + static copy
scripts/                  Deno/TypeScript generation
│   site.ts               Doc model, chrome, nav, anchors, tables, metadata
│   publish.ts            Generated pages, feeds, search, sitemap, OG, LibreJS
│   search.ts             Full-text index
│   highlight.ts          Build-time highlight.js
│   og.ts                 PNG cards
│   sitemap.ts            XML sitemap
│   validate.ts           Publish guard
│   assets.ts             Vite API entry
│   fonts.ts              Regenerates static/fonts and assets/fonts.css
assets/                   site.css, fonts.css, search.js, feed.js, theme.js
entry-client.ts           Vite entry
vite.config.ts            Vite 8, outDir public/assets, LibreJS plugin
lib/librejs/              Vendored LibreJS Vite plugin
lib/nyc.scm               Guile content library
bin/nyc.scm               Guile content manager
tests/                    nyc-test.scm (SRFI-64) + Deno tests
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

- `docs/index.org` no longer exists: the homepage is generated.
- `docs/blog/articles/<type>/<slug>.org` → `/posts/<type>/<slug>/`.
- `docs/<page>.org` and `docs/<dir>/index.org` → `/<page>/`.
- `404` and `offline` stay flat (`/404.html`, `/offline.html`).
- Anchors use markdown-it-anchor's slugify (lowercase, spaces to hyphens,
  percent-encoded punctuation).

## Commands

| Command                        | Effect                                            |
| ------------------------------ | ------------------------------------------------- |
| `maak build`                   | Publish Org, build client, validate               |
| `maak dev` / `maak serve`      | Publish + serve `public/` on `:8000`              |
| `maak ci`                      | nyc doctor, Guile tests, Deno check/lint/fmt/test |
| `maak image`                   | Podman image (Debian builder + Alpine runtime)    |
| `bin/nyc.scm add post "Title"` | New Org post                                      |
