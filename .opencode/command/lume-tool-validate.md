---
description: Run the full validation gate (nyc, Guile tests, Deno check/lint/fmt/test)
---

Run these commands in order. Report all failures verbatim:

1. `tools/bin/nyc.scm doctor`
2. `guile -L tools/lib tools/tests/nyc-test.scm`
3. `deno check tools/assets.ts tools/fonts.ts tools/highlight.ts tools/og.ts tools/publish.ts tools/search.ts tools/site.ts tools/sitemap.ts tools/validate.ts server.ts vite.config.ts entry-client.ts`
4. `deno lint`
5. `deno fmt --check`
6. `deno test`

If all six pass green, report: **Validation gate: PASS**.
