# Urutaú Limited Website

> v2.1.4 (Rain Dances)

Here lies the source code of the _Urutaú Limited_ pseudo-organization. This
website acts just as a _"formal"_ presentation card and it's used for blogging
and nothing more interesting than that.

> [!IMPORTANT]
> Since v2.0.0
> [bullshit generators](https://www.gnu.org/philosophy/words-to-avoid.html#ArtificialIntelligence)
> helped me migrate the whole harness, build process and development of this
> site into a more Emacs-centered experience after Cloudflare acquired Deno,
> which led to a shitshow in the ecosystem. Sadly, `lume` had to be ported to
> `node` due to the uncertainty of what will happen to the tool.
>
> This version still uses `deno` but with much less dependencies and leverages
> the power of `org-mode` and `guile` to create my own SSG.
>
> CloudFlare, fuck you ten thousand times.

## Features

- **Org mode** as the only content format, published by GNU Emacs (`site.el`)
- Vite 8 + TypeScript for the client bundle, built through Deno
- `missing.css` as the only CSS library, with a light/dark toggle
- Self-hosted variable fonts (Lora and Intel One Mono); no remote font,
  stylesheet or script
- Full-text search over a JSON index, with accent folding, prefix matching and
  light Spanish stemming; no Pagefind, no WASM
- **ZERO** tracking
- Licensed AGPL-3.0+ (where applicable) to ensure your freedom ;)
- Browser screenreader friendly, including labelled tables and landmarks
- LibreJS compatible through `/jslicense/`
  - Yes, you can read and audit and learn from most application logic! Enforce
    your rights!

## Layout

| Path                                     | Purpose                                                        |
| ---------------------------------------- | -------------------------------------------------------------- |
| `content/**/*.org`                       | Content: posts, wiki, pages                                    |
| `assets/static/`                         | Committed assets: fonts, images, js, pwa, manifest, robots     |
| `assets/`                                | Client CSS/JS source, bundled by Vite                          |
| `tools/`                                 | Publish pipeline, search index, highlighter, OG cards, sitemap |
| `site.el`                                | Org publisher; copies `assets/static/` into `public/`          |
| `server.ts`                              | Deno static server with gzip and canonical URLs                |
| `tools/bin/nyc.scm`, `tools/lib/nyc.scm` | Guile content manager and library                              |
| `tools/tests/`                           | SRFI-64 Guile tests and Deno tests                             |
| `public/`                                | Generated output, never edited                                 |

## Usage

There is one build system: `maak.scm`. It is the only task file in the
repository; there is no Makefile. Inside the Guix environment:

```sh
maak --list          # tasks and their documentation
maak env             # enter the Guix shell (Deno, Emacs, Guile, Podman)
maak build           # clean, publish Org, build client, validate
maak dev             # publish drafts, watch and live reload on :8000
maak watch           # republish on every Org change, drafts included
maak publish         # republish once, drafts included
maak clean           # remove the generated public/ tree
maak nyc -- ...         # content manager: add, list, doctor, draft, publish
maak genmail -- ...     # contact challenge encoder/decoder
maak harvest         # list every DEBT: comment as a Markdown ledger
maak ci              # nyc doctor, Guile tests, Deno check/lint/fmt/test
maak fmt             # deno fmt
maak lint            # deno lint
maak image           # Podman image
maak oci-run         # run the image on port 8000
maak compose-up      # Podman compose stack with Caddy
maak compose-down
maak compose-restart
maak push-image
```

`maak` is packaged for Guix inside `manifest.scm`. The CI workflows run the same
underlying steps directly from the table above, because GitHub runners do not
carry Guix.

## Development loop

```
maak env                                          # once per session
maak nyc -- add post "Title" --section essays
$EDITOR content/blog/articles/essays/title.org
```

The post starts as `#+draft: true`. One terminal is enough:

```sh
maak dev          # publishes with drafts, watches with inotify, serves 127.0.0.1:8000
```

Save any `.org` file under `content/`; the Guile/inotify orchestrator
(`tools/dev.scm`) republishes only that file and the page reloads when the
post-processing finishes. `site.el`, a new or removed source, and `assets/`
force a full export; changes under `tools/` only rerun the post-processing.
`maak dev` sets `URUTAU_DEV=1`, so `server.ts` injects `/__reload.js` and
disables caching; the generated tree in `public/` is untouched.

`tools/dev.scm` calls inotify through Guile's libc FFI, so no external
`inotifywait` is needed. The first dev run builds a small portable Emacs dump in
`~/.cache/urutau/site.pdump` and, in the background, a warmed image in
`~/.cache/urutau/site-warm.pdump` (about 40s). Edits use the small dump until
the warmed image is ready, then switch to it. Delete those files to force a
rebuild. New directories under `content/` are watched automatically.

Content must not use `#+INCLUDE` or `#+SETUPFILE`; the publisher refuses them,
babel evaluation is disabled, and `nyc doctor` rejects them.

If you prefer separate processes:

```sh
maak watch        # terminal 1: same inotify loop, no server
maak serve        # terminal 2: serves :8000
```

When the post is ready:

```sh
maak nyc -- publish content/blog/articles/essays/title.org
maak build        # production tree; #+draft: true is excluded
maak ci
git add content tools ... && git commit && git push
```

`#+draft: true` is excluded from `maak build`, the sitemap, the feeds and the
search index; `maak watch`, `maak publish` and `maak dev` include it for local
preview.

## Usage with Guix

> [!IMPORTANT]
> GNU Guix has no official Deno package. Some hacks had to be done inside this
> repository to ensure integration with the development environment. While not
> ideal, it was the only way to use Deno without resorting to the nonfree
> channel.

1. You **must** have a `deno` installation in your home directory. Any other
   directory than `$HOME/.deno/bin` won't work. See
   [this issue](https://github.com/denoland/deno/issues/2630) for details.
2. Open the development shell with `maak env`.
3. Build with `maak build`, develop with `maak dev`.

Emacs with Org is what publishes the site; `deno task publish` runs Emacs in
batch, then the TypeScript steps, then the Guile post-processor writes the
sitemap, feeds and search index. `maak build` then runs Vite, the LibreJS labels
and `tools/validate.scm`, which refuses any page that still contains Org markers
or `file:///` links.

## The `nyc` utility

`maak nyc` runs the Guile content manager (`tools/bin/nyc.scm`), which only
needs `guile`:

```sh
maak nyc -- add post "Title" --section essays --tag Guix
maak nyc -- list --type post --drafts
maak nyc -- info content/blog/articles/essays/title.org
maak nyc -- draft   content/blog/articles/essays/title.org
maak nyc -- publish content/blog/articles/essays/title.org
maak nyc -- doctor
maak nyc -- rm content/blog/articles/essays/title.org
```

`doctor` checks titles, post dates, draft flags, canonical keyword order,
description presence, plaintext e-mails and taxonomy collisions. `maak ci` runs
it too. `--dry-run`, `--yes`, `--root` and `--json` are available.

## Building on Podman

`maak image` builds the runtime image: Deno's Debian image with Emacs as
builder, an Alpine runtime serving `public/` on port 8000. `maak oci-run` starts
it locally, and `maak compose-up` brings up the stack with Caddy.

## The `genmail` tool

The contact page (`content/contact.org`) ships an encoded address assembled in
the browser. `tools/genmail.scm` encodes, decodes and verifies those challenges;
`maak genmail` forwards its arguments:

```sh
GENMAIL_TARGET=someone@example.org maak genmail
maak genmail --email someone@example.org
maak genmail --decode --challenge 'u2.17.part1.part2.part3.part4'
maak genmail --verify-challenge --challenge 'u2.17.part1.part2.part3.part4' \
  --email someone@example.org
```

For people and tools that care about policy files, the site also ships
`/.well-known/security.txt`, `/llms.txt` and `/jslicense/`.

## Browser debugging

`tools/launch-flatpak.scm` launches the ungoogled-chromium flatpak with the
Chrome DevTools Protocol endpoint on port 9222 so the `chrome-devtools` MCP
server configured in `opencode.jsonc` can attach. It skips the launch when an
endpoint is already listening, and removes the throwaway profile
(`/tmp/urutau-debug`) once chromium exits.

## Deploy

It's a static site: `maak build` leaves the tree in `public/`, and `server.ts`
serves it with gzip and canonical URLs. There is no application server.

## Stance on LLM contributions

While we do use LLM's this project is actively unwelcoming to any LLM
contributions whatsoever. This stance exists because a tool marketed as
reasoning or building trust costs maintainers real money and real time with
sometimes no recourse. This exclusion is the recourse.
