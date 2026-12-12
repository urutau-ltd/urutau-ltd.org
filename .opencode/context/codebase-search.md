# Codebase Search — MCP Tools

The urutau MCP server exposes structured symbol lookup and lives at
`tools/urutau_mcp.ts`; it is wired through `opencode.jsonc` and can run
standalone with `deno task urutau_mcp`.

## Tools

### where_is(name)

Find every exported definition matching name. Returns file, line, kind and text
for each match.

### outline(module)

List every exported symbol of one file with its declaration kind and line.
Module accepts a relative path, full path, or basename. `.ts` and `.tsx` are
tried automatically.

### references_to(name)

Find every line where name appears as a word-boundary match. Skips comment-only
lines. Text-based, not AST.

## When to use each

| Task                             | Tool            |
| -------------------------------- | --------------- |
| Does a function named `X` exist? | `where_is`      |
| What does module `Y` export?     | `outline`       |
| Who calls this function?         | `references_to` |

## Scope

Searches `tools/lib/`, `tools/`, `tools/tests/` and `assets/static/`; excludes
`public/`, `_cache/`, `.git/`, `.opencode/` and dependency directories. Only
`.ts`, `.tsx`, `.js` and `.jsx` files. Guile and Org files are read directly,
not through this server.
