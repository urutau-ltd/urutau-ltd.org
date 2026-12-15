---
description: Run the full validation gate (nyc, Guile tests, Deno check/lint/fmt/test)
---

Run these commands in order. Report all failures verbatim:

1. `maak nyc -- doctor`
2. `guile -L tools/lib tools/tests/nyc-test.scm`
3. `deno check tools/assets.js tools/fonts.js tools/highlight.js tools/og.js tools/tests/og.test.js server.js vite.config.js entry-client.js`
4. `deno lint`
5. `deno fmt --check`
6. `deno test`

If all six pass green, report: **Validation gate: PASS**.
