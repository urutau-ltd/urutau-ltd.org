# CHANGELOG

## v2.1.5-rain-dances

- Quiet `maak dev` output: child commands are captured to `.cache/dev.log` and
  shown only when they fail, leaving the concise `[dev]` phase lines

## v2.1.4-rain-dances

- Merge the Guile sitemap, feed and search writers into one `guile-post.scm`
  process with a single Org tree walk; the four outputs stay byte-identical
- Cache extracted search text in `.cache/search/` by content hash, so an edit
  re-extracts only the changed page while rebuilding the same JSON
- Cache rendered OG cards in `.cache/og/` by card markup, template and font, so
  clean builds reuse `.cache/og` after `maak build` removes `public/`
- Speed up the Guile validator with literal checks, a link-target cache and a
  single read per page

## v2.1.3-rain-dances

- Replace the Modus Operandi/Vivendi code theme with a highlight.js port of
  missing.css's `missing-prism.css` variables; add an `iptables` grammar and use
  it for `bash` blocks whose first command is `iptables`
- Validate the published tree in Guile (`tools/validate.scm`), using only
  `ice-9` and SRFI modules; drop `tools/validate.ts`
- Build `search.json` in Guile (`tools/search.scm`) with byte-identical output
  on a clean tree; drop `tools/search.ts`
- Generate `sitemap.xml` without SXML, so every Guile script uses only `ice-9`,
  SRFI and the local `nyc` module
- Match Deno's filesystem order when validating pages

## v2.1.2-rain-dances

- Restore dynamic Open Graph cards: Satori + resvg render each post's title,
  description, author, date and URL on its 1200x600 PNG; the first v2 port wrote
  the same textless mark to all eleven paths
- Cache per-post cards by source, template and font mtime, so the dev loop does
  not re-render unchanged PNGs
- Clip long titles and descriptions at two lines and truncate the footer URL
  instead of letting them bleed past the canvas
- Add the pure `tools/og-card.ts` layout and its invariant test; keep
  `tools/og.ts` to the renderer and cache

## v2.1.1-rain-dances

- Generate `sitemap.xml`, `posts.rss` and `posts.json` with Guile instead of
  Deno; `tools/publish.ts` no longer writes them and `tools/sitemap.ts` is gone
- Keep the feeds byte-for-byte identical to the Deno output: same item order,
  CDATA link rewriting, RFC 822 dates and JSON key order
- Emit sitemap `lastmod` in UTC; the first Guile version formatted local time
  with a `Z` suffix

## v2.1.0-rain-dances

- Replace the `watchexec` dev loop with a Guile + libc inotify orchestrator: one
  changed Org file is published alone, bursts are coalesced, `site.el` and new
  or removed sources force a full export, `tools/` only reruns the post-process
  and `assets/` rebuilds Vite. It uses Guile's FFI, so there is no external
  `inotifywait`
- Cache a portable Emacs dump in `~/.cache/urutau/` to cut the cold-start cost
  without running a daemon
- Skip regenerating the identical OG cards in development when every card is
  already on disk
- Fix the v2.0.11 incremental publisher crash when a flat intermediate had
  already moved to its directory URL
- Refuse `#+INCLUDE`/`#+SETUPFILE` in content, disable babel evaluation during
  export, and check remote includes in `nyc doctor`
- Bind the dev server to `127.0.0.1` by default; the container sets
  `URUTAU_HOST=0.0.0.0`
- Skip symlinks when copying `assets/static` and quote the `maak env` PATH
  safely
- Harden the inotify loop: event bounds, non-UTF-8 names, `site.el` watch
  recovery, server reaping, `IN_CLOEXEC` and `IN_DONT_FOLLOW`
- Drop `--allow-scripts` from dependency installs: no Linux package in
  `deno.lock` declares install hooks (only macOS `fsevents` does), and stop
  bypassing TLS verification on image push

## v2.0.11-rain-dances

- Recompute reading time at build for posts without `#+reading_words` /
  `#+reading_minutes`, counting the rendered article at 275 words per minute;
  migrated posts keep their frozen values
- Re-export only changed Org files in the dev loop. `maak build`, `maak publish`
  and structural changes (new or removed sources, `site.el`) still force a full
  export; unchanged `assets/static` files are not copied again
- Serve the dev live-reload script as a licensed file and disable caching while
  developing
- Add the `urutau_mcp` Deno task and permissions
- Let the new-article command seed an outline and abstract, and block whole-tree
  git staging
- Refresh the project notice for the v2 migration and the current Deno/Lume
  situation

## v2.0.10-rain-dances

- Highlight code with the Modus palettes: Modus Operandi in light mode and Modus
  Vivendi in dark mode, via `light-dark()`, still following the theme toggle

## v2.0.9-rain-dances

- Normalise both Org source-block shapes: local Emacs 31 wraps the body in
  `<code>`, the Debian Emacs 30 used by CI does not, so the live site was
  shipping raw `<pre class="src src-go">` blocks without highlighting
- `validate.ts` rejects any surviving `<pre class="src src-` block

## v2.0.8-rain-dances

- Use missing.css's own `js/feed.js` module for the blog feed instead of a
  hand-ported copy; delete `assets/feed.js` and keep missing.css's BSD-2-Clause
  notice in the bundled `site.js`
- Syntax highlighting follows the theme toggle: the Atom One palette uses
  `light-dark()` instead of `prefers-color-scheme` alone

## v2.0.7-rain-dances

- Keep the footer release chip on one line: add a space after "reservados." and
  `white-space: nowrap` so narrow phones move it to the next line instead of
  splitting `v2.0.7-rain-dances` at a hyphen.
- Serve missing.css from npm again: `build.cssTarget: "esnext"` keeps
  `light-dark()` intact, so the vendored copy and its extra stylesheet link are
  gone.

## v2.0.6-rain-dances

- Add `<link rel="canonical">` to every page
- Declare `og:image:width` (1200), `og:image:height` (600) and `og:image:type`
  so social platforms render the card without a probe
- Move the theme bootstrap out of an inline `<script>` into licensed
  `/js/theme-init.js`; LibreJS no longer flags `localStorage`
- Tag the scripts as `AGPL-3.0`, the identifier LibreJS recognizes, instead of
  `AGPL-3.0-or-later`; list `theme-init.js` in `/jslicense/`

## v2.0.5-rain-dances

- Touch targets follow `(pointer: coarse)` as well as width: iPad Air/Pro in
  portrait (820-834px) and touch laptops keep the 44px sidebar rows that only
  the width rule covered below 801px.

## v2.0.4-rain-dances

- Mobile sidebar uses one row model: every link is a full-width 44px row,
  aligned left; the active page is the same row with the button surface instead
  of a centred bar.

## v2.0.3-rain-dances

- Load missing.css 1.3.0 as its own stylesheet instead of bundling it through
  Vite. Vite flattened `light-dark()` to the light value, so dark mode used the
  light palette; the raw sheet restores v1's colours.
- Mobile sidebar links keep their 44px tap target without becoming full-width
  blocks; the selected page is no longer a centred bar while the rest are left
  aligned.

## v2.0.2-rain-dances

- Footer version follows the release again
- `/wiki/projects/<name>/` aliases render v1's index page (title, intro and page
  list) instead of copying the project landing page
- `/jslicense/` uses v1's title, heading and description

## v2.0.1-rain-dances

- Publish every canonical URL as a directory: wiki and standalone pages now land
  in `<url>/index.html` instead of flat files, so the 25 URLs the sitemap listed
  no longer 404 on GitHub Pages
- Serve the navbar links with their canonical trailing slash
- Rename `register_sw.js` and `contact_reveal.js` to the hyphenated names the
  HTML and the service worker request, and delete the dead Pagefind init
- Ship `/sw.js` from the site root, where `register-sw.js` registers it; bump
  the cache version to `urutau-v2.0.1`
- Generate `/jslicense/` after the client build, so a clean build cannot skip it
- Validate every internal `href`/`src`, every sitemap URL and every precached
  shell URL at build time

## v2.0.0-rain-dances

- Replace Lume with an Org publisher: `site.el` exports `content/**/*.org`, and
  `tools/site.ts`/`tools/publish.ts` build the shared page layout and generate
  archives, tags, authors, feeds, sitemap, search index and OG cards
- Build the client with Vite 8 through Deno, keeping
  `@urutau-ltd/vite-plugin-librejs` vendored under `tools/lib/librejs`
- Serve the tree with `server.ts`: canonical trailing slashes, conditional
  redirects, gzip and correct content types for RSS and XML
- Self-host four variable font files (Lora and Intel One Mono) instead of 22
  unicode-range subsets, with no remote font, stylesheet or script
- Search the full text of every page, generated archives included, with accent
  folding, prefix matching, light Spanish stemming and `<mark>` excerpts
- Add a light/dark toggle that works with missing.css `.-dark-theme`, storing
  the choice and applying it before first paint
- Improve narrow and e-ink reading: stacked sidebar, 44 px tap targets, capped
  measure, code and tables that scroll inside their blocks
- Generate the wiki index, sort project pages, and restore the two-column wiki
  layout with breadcrumbs, project navigation and page counts
- Port the content checker: `tools/bin/nyc.scm` checks the Org sources and
  `tools/tests/nyc-test.scm` covers it with SRFI-64; `maak build` publishes
  before bundling assets
- Highlight code at build time, validate published HTML for conversion
  artefacts, and serve the LibreJS table as a real page

## v1.5.2-first-light

- Expand the wiki with documentation for Aile, Bellbird, Vexilo, forge-cli and
  vite-plugin-librejs
- Add verification, diagnostic and workflow pages that go beyond the project
  READMEs
- Improve the wiki index with project descriptions and accurate page counts
- Move Gavia to the discontinued archive and add forge-cli and
  vite-plugin-librejs to the software catalog
- Remove the Nyctibius wiki page and update its software entry
- Bump the service worker cache version to invalidate the old application shell

## v1.5.1-first-light

- Add `scripts/launch-flatpak.scm` to launch the ungoogled-chromium flatpak with
  the Chrome DevTools Protocol debug port for the `chrome-devtools` MCP server
- Add experimental maak support porting the Makefile targets to `maak.scm`
- Add a `maak` package (v0.8.3) to the Guix manifest
- Fill the missing Guix development shell tools: `findutils`, `grep`, `sed`,
  `gawk`, `diffutils`, `perl-readonly`, `flatpak` and `nix`
- Replace the deprecated `perltidy` with `perl-tidy`
- Complete the service worker shell precache and skip the first-install reload
- Fix the Docker image build and align the version label with v1.5.1
- Fix `make fmt` calling the removed `pfmt.pl`
- Emit `/.well-known/` at the correct path by limiting `slugifyUrls` to HTML
- Drop the broken Windows PWA icon entries from the manifest
- Add the missing.css scripts to the LibreJS table
- Move the unpublished essay to `drafts/`
- Fix the OpenCode article and review commands
- Update to Lume 3.3.3, bump the Deno image to 2.9.8, `markdown-it-anchor` to 10
  and the TOC plugin to 1.0.8

## v1.5.0-first-light

- Improve built in MCP server security/quality of life
- Add a better monospaced font for code examples
- Integrate Missing.CSS JavaScript tools for ARIA patterns
- Update to Lume 3.3.1
  - Replace `markdown-it-toc-done-right` for my revived plugin
    `markdown-it-toc-revived` to match the new Lume types.
- Add Reading information to articles via `readingInfo` Lume Plugin
- Use correct practices for `llms.txt` file

## v1.4.0-first-light

- Replace some logic with brand new Lume plugins
- Add a provisional server for Docker migration
- Improve deno @std/ support
- Fix a bug on the `debt_harverster` script where a leading `.` would be a
  mistaken incorporation into the RegExp for `SKIPPED_DIRS` map.
- Add a theme switcher
- Improved legibility and styles
- Improved ARIA patterns

## v1.3.1-first-light

- Improve bs generator support via OpenCode
- Upgrade to Lume v3.3.0
- Fixed type declarations and updated dependencies

## v1.3.0-first-light

- Moved the software page into its own folder to prepare the site for wiki-style
  growth
- Added a dedicated wiki section with project indexes for site search
- Added a dedicated wiki layout with project navigation, breadcrumbs and search
- Documentation version bump
- Took ages to do
- Testing robot adoption
- Migrated to _"Lora"_ font for better reading experience

## v1.2.1-first-light

- Fixed public website email bugs
- Improved PWA service worker for a better offline experience
- Improved `llm.txt`
- Add more software and recommends

## v1.2.0-first-light

- Deterministic OG images
- Better contact obfuscation for the public website email
- Add `security.txt`, `/.well-known/security.txt`, `llm.txt` and `/jslicense/`
- Externalize site scripts and improve partial LibreJS compatibility
- Service worker caching cleaned up a bit
- Removed the recursive OG patcher build noise by fixing the source path instead

### Internal tools

- `nyc doctor` now catches metadata mistakes, taxonomy collisions and obvious
  public email leaks
- `nyc add` now writes the correct OG image path for new posts
- Tag/author generation shares one deduplicated taxonomy pipeline

## v1.1.2-first-light

- Fix 404 on 404 error page (yes, as absurd as it sounds)
- Add OG Images for non blog posts

## v1.1.1-first-light

- Add a table of contents for posts
- Documentation improvements
- Look and spacing removed (had to delete `class="airy"`)
- Added RSS/JSON subscription links
- Fixed OG images in some entries

### Internal tools

- `nyc` tool is now `v2.0.0`
- `genmail.sh` is now `genmail.pl` at `v1.0.0`

## v1.1.0-first-light

- Assets improved
- OpenGraph images + patcher script
- PWA Capabilities
- `nyc` CLI bug fixes
- Improved error 404 look
- Internal library + unit testing
- JSX Components for easier building/reading
- Autogenerators for `tags` and `author` posts

## v1.0.0-first-light

- Stable site deployed
