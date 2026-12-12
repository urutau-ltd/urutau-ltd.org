---
description: Run the full validation gate (nyc, Guile tests, Deno check/lint/fmt/test)
---

Run these commands in order. Report all failures verbatim:

1. `bin/nyc.scm doctor`
2. `guile -L lib tests/nyc-test.scm`
3. `deno check scripts/assets.ts scripts/fonts.ts scripts/highlight.ts scripts/og.ts scripts/publish.ts scripts/search.ts scripts/site.ts scripts/sitemap.ts scripts/validate.ts server.ts vite.config.ts entry-client.ts`
4. `deno lint`
5. `deno fmt --check`
6. `deno test`

If all six pass green, report: **Validation gate: PASS**.
