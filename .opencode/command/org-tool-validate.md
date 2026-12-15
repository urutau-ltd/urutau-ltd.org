---
description: Run the full validation gate (nyc, Guile tests, Deno check/lint/fmt/test)
---

Run these commands in order. Report all failures verbatim:

1. `maak nyc -- doctor`
2. `guile -L tools/lib tools/tests/nyc-test.scm`
3. `deno check tools/assets.ts tools/debt_harvester.ts tools/fonts.ts tools/highlight.ts tools/og.ts tools/urutau_mcp.ts tools/lib/debt_harvester.ts tools/lib/librejs/mod.ts tools/lib/librejs/plugin.ts tools/lib/librejs/weblabels.ts tools/lib/librejs/licenses.ts tools/tests/debt_harvester.test.ts tools/tests/og.test.ts server.ts vite.config.ts entry-client.ts`
4. `deno lint`
5. `deno fmt --check`
6. `deno test`

If all six pass green, report: **Validation gate: PASS**.
