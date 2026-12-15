# Testing — Urutaú Limited (v2)

## Two suites

| Suite           | Runner                      | Location                             | Assertions |
| --------------- | --------------------------- | ------------------------------------ | ---------- |
| Content manager | GNU Guile + SRFI-64         | `tools/tests/nyc-test.scm`           | 13         |
| Deno utilities  | `Deno.test` + `@std/assert` | `tools/tests/debt_harvester.test.ts` | 8          |

`maak ci` runs both, plus `maak nyc doctor`, `deno check`, `deno lint` and
`deno fmt --check`. The CI workflow installs `guile-3.0` and runs
`deno install --allow-scripts` before `maak ci`.

## Guile suite

```
guile -L tools/lib tools/tests/nyc-test.scm
```

- Import the library with `(use-modules (nyc))`; it exports the API the CLI
  uses.
- `test-begin` / `test-equal` / `test-assert` / `test-end`; exit code is the
  failure count check on `(test-runner-current)`.
- Cover parsing, keyword writing, slugification, body extraction, front matter
  checks and e-mail detection.

## Deno suite

```
deno test
deno test tools/tests/debt_harvester.test.ts
```

- Flat `Deno.test` functions, no describe/it, no fixtures.
- Import shared helpers through `$urutau/` (mapped to the repository root) or
  `@std/*`.

## What is not tested

`tools/lib/search.scm`, `tools/validate.scm`, `tools/highlight.ts`,
`tools/og.ts` and the publish pipeline have no committed tests; verify them with
`maak build` plus a page check, or add a test file under `tools/tests/`.
