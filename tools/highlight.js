/**
 * Build-time syntax highlighting, so code blocks keep their colours with
 * JavaScript disabled. Replaces the runtime `hljs.highlightAll()` that used to
 * live in `entry-client.js`.
 *
 * Mirrors v1's markup, which Lume's `codeHighlight` plugin produced by running
 * `hljs.highlightElement` over every `pre code` at build time: the original
 * `language-X` class stays, `hljs` is appended and tokens become `hljs-*`
 * spans. Unknown languages fall back to `highlightAuto`, as that plugin did
 * when no grammar matched.
 *
 * Entirely a string transformation: no DOM, no network, deterministic. Called
 * in batch by `tools/guile-publish.scm` after the Org markup has been rewritten
 * into `<pre><code class="language-X">` blocks.
 */
import hljs from "highlight.js";

/** Named entities Emacs emits inside code blocks, plus numeric ones below. */
/** @type {Record<string, string>} */
const NAMED = {
    amp: "&",
    apos: "'",
    gt: ">",
    lt: "<",
    nbsp: "\u00a0",
    quot: '"',
};

/**
 * @param {string} entity
 * @param {string} body
 * @returns {string}
 */
const decodeEntity = (entity, body) => {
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
};

/**
 * hljs expects raw code and escapes it itself, so the entities Emacs wrote must
 * be decoded first; skipping this step is what would double-escape the output.
 */
/** @param {string} text @returns {string} */
const decodeEntities = (text) =>
    text.replace(
        /&(#x[0-9a-f]+|#[0-9]+|[a-z][a-z0-9]*);/gi,
        decodeEntity,
    );

/**
 * @param {string} _match
 * @param {string} language
 * @param {string} code
 * @returns {string}
 */
const codeBlock = (_match, language, code) =>
    `<pre><code class="language-${language}">${code}</code></pre>`;

/**
 * Org emits two shapes: Emacs 31 wraps the body in `<code>`, Emacs 30 does
 * not. Normalise both into the `<pre><code class="language-X">` block that
 * `highlightHtml` rewrites.
 */
/** @param {string} html @returns {string} */
export const orgCodeBlocks = (html) =>
    html
        .replace(
            /<pre class="src src-([^"]+)">\s*<code>([\s\S]*?)<\/code><\/pre>/g,
            codeBlock,
        )
        .replace(
            /<pre class="src src-([^"]+)">([\s\S]*?)<\/pre>/g,
            codeBlock,
        );

/**
 * iptables has no grammar in highlight.js. The tutorial's blocks are either
 * `iptables-save` rules or shell invocations; this small grammar colours the
 * options, chains, targets and states without pulling another dependency.
 */
hljs.registerLanguage("iptables", () => ({
    name: "iptables",
    aliases: ["ip6tables"],
    keywords: {
        keyword: "iptables ip6tables iptables-save iptables-restore",
        built_in: "ACCEPT DROP REJECT RETURN LOG MASQUERADE SNAT DNAT",
    },
    contains: [
        hljs.COMMENT("#", "$"),
        { className: "meta", begin: /^\s*[:*][A-Za-z]+/ },
        { className: "attr", begin: /--?[A-Za-z][\w-]*/ },
        { className: "number", begin: /\b\d+\b/ },
        { className: "string", begin: /"/, end: /"/ },
        {
            className: "type",
            begin:
                /\b(INPUT|OUTPUT|FORWARD|PREROUTING|POSTROUTING|ESTABLISHED|RELATED|NEW|INVALID|tcp|udp|icmp)\b/,
        },
    ],
}));

const BLOCK =
    /<pre><code class="language-([^"\s]+)">([\s\S]*?)<\/code><\/pre>/g;

/** A bash block whose first command is iptables reads better with that grammar. */
/** @param {string} source @returns {boolean} */
const iptablesBlock = (source) => {
    const first =
        source.split("\n").find((line) =>
            line.trim() !== "" && !line.trim().startsWith("#")
        ) ?? "";
    return /^\s*(sudo\s+)?(ip6?tables|iptables-(save|restore))\b/.test(first);
};

/**
 * @param {string} _block
 * @param {string} language
 * @param {string} code
 * @returns {string}
 */
const highlightBlock = (_block, language, code) => {
    const source = decodeEntities(code);
    const grammar = language === "bash" && iptablesBlock(source)
        ? "iptables"
        : language;
    const value = hljs.getLanguage(grammar)
        ? hljs.highlight(source, {
            language: grammar,
            ignoreIllegals: true,
        }).value
        : hljs.highlightAuto(source).value;
    return `<pre><code class="language-${language} hljs">${value}</code></pre>`;
};

/**
 * Only the plain `language-X` form emitted by `tools/guile-publish.scm` matches: an
 * already-highlighted block carries `hljs` in the class and is left untouched,
 * which keeps the function idempotent.
 */
/** @param {string} html @returns {string} */
export const highlightHtml = (html) => html.replace(BLOCK, highlightBlock);

/** `#+begin_example` blocks become plain text code blocks. */
/** @param {string} html @returns {string} */
export const exampleBlocks = (html) =>
    html.replace(
        /<pre class="example">([\s\S]*?)<\/pre>/g,
        '<pre><code class="language-text">$1</code></pre>',
    );

/** Shared HTML code pass: Org blocks, optional examples, then highlighting. */
/** @param {string} html @param {boolean} [examples] @returns {string} */
export const codeHtml = (html, examples = true) =>
    highlightHtml(
        examples ? exampleBlocks(orgCodeBlocks(html)) : orgCodeBlocks(html),
    );

if (import.meta.main) {
    const args = Deno.args;
    const input = args.includes("--in") ? args[args.indexOf("--in") + 1] : "";
    const output = args.includes("--out")
        ? args[args.indexOf("--out") + 1]
        : "";
    if (input && output) {
        /** @type {Array<{ html: string, examples?: boolean }>} */
        const jobs = JSON.parse(await Deno.readTextFile(input));
        Deno.mkdirSync(output, { recursive: true });
        for (let i = 0; i < jobs.length; i++) {
            const job = jobs[i];
            await Deno.writeTextFile(
                `${output}/${i}.html`,
                codeHtml(job.html, job.examples ?? true),
            );
        }
    } else {
        console.error("highlight: usage: highlight.js --in FILE --out DIR");
        Deno.exit(2);
    }
}
