/**
 * Build-time syntax highlighting, so code blocks keep their colours with
 * JavaScript disabled. Replaces the runtime `hljs.highlightAll()` that used to
 * live in `entry-client.ts`.
 *
 * Mirrors v1's markup, which Lume's `codeHighlight` plugin produced by running
 * `hljs.highlightElement` over every `pre code` at build time: the original
 * `language-X` class stays, `hljs` is appended and tokens become `hljs-*`
 * spans. Unknown languages fall back to `highlightAuto`, as that plugin did
 * when no grammar matched.
 *
 * Entirely a string transformation: no DOM, no network, deterministic. Call it
 * from `tools/publish.ts` after the Org markup has been rewritten into
 * `<pre><code class="language-X">` blocks.
 */
import hljs from "highlight.js";

/** Named entities Emacs emits inside code blocks, plus numeric ones below. */
const NAMED: Record<string, string> = {
    amp: "&",
    apos: "'",
    gt: ">",
    lt: "<",
    nbsp: "\u00a0",
    quot: '"',
};

/**
 * hljs expects raw code and escapes it itself, so the entities Emacs wrote must
 * be decoded first; skipping this step is what would double-escape the output.
 */
const decodeEntities = (text: string): string =>
    text.replace(
        /&(#x[0-9a-f]+|#[0-9]+|[a-z][a-z0-9]*);/gi,
        (entity: string, body: string): string => {
            if (body.startsWith("#")) {
                const hex = body[1] === "x" || body[1] === "X";
                const code = Number.parseInt(
                    body.slice(hex ? 2 : 1),
                    hex ? 16 : 10,
                );
                return Number.isInteger(code) && code >= 0 && code <= 0x10ffff
                    ? String.fromCodePoint(code)
                    : entity;
            }
            return NAMED[body.toLowerCase()] ?? entity;
        },
    );

/**
 * Org emits two shapes: Emacs 31 wraps the body in `<code>`, Emacs 30 does
 * not. Normalise both into the `<pre><code class="language-X">` block that
 * `highlightHtml` rewrites.
 */
export const orgCodeBlocks = (html: string): string =>
    html
        .replace(
            /<pre class="src src-([^"]+)">\s*<code>([\s\S]*?)<\/code><\/pre>/g,
            (_match: string, language: string, code: string): string =>
                `<pre><code class="language-${language}">${code}</code></pre>`,
        )
        .replace(
            /<pre class="src src-([^"]+)">([\s\S]*?)<\/pre>/g,
            (_match: string, language: string, code: string): string =>
                `<pre><code class="language-${language}">${code}</code></pre>`,
        );

/**
 * Only the plain `language-X` form emitted by `tools/publish.ts` matches: an
 * already-highlighted block carries `hljs` in the class and is left untouched,
 * which keeps the function idempotent.
 */
const BLOCK =
    /<pre><code class="language-([^"\s]+)">([\s\S]*?)<\/code><\/pre>/g;

export const highlightHtml = (html: string): string =>
    html.replace(
        BLOCK,
        (_block: string, language: string, code: string): string => {
            const source = decodeEntities(code);
            const value = hljs.getLanguage(language)
                ? hljs.highlight(source, {
                    language,
                    ignoreIllegals: true,
                }).value
                : hljs.highlightAuto(source).value;
            return `<pre><code class="language-${language} hljs">${value}</code></pre>`;
        },
    );
