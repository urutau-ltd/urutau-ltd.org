/**
 * One-shot migration: the Markdown→Org conversion left literal HTML in the Org
 * bodies, and Org escapes it. Merge multi-line tags, then wrap HTML runs in
 * `#+begin_export html` blocks and single-line fragments in `@@html:…@@`.
 * Code and export blocks are left untouched.
 *
 * Run: deno run -A scripts/raw-html.ts
 */
const DOCS = new URL("../docs/", import.meta.url);

const files = (dir: string, out: string[] = []): string[] => {
    for (const e of Deno.readDirSync(new URL(dir, DOCS))) {
        const p = `${dir}${e.name}`;
        if (e.isDirectory) files(`${p}/`, out);
        else if (e.name.endsWith(".org")) out.push(p);
    }
    return out;
};

const BLOCK = /^\s*<\/?[a-zA-Z][^>]*>\s*$/;
const INLINE = /<[a-zA-Z][^<>]*>(?:[^<>]*)<\/[a-zA-Z]+>/g;
const VOID = new Set([
    "img",
    "br",
    "hr",
    "input",
    "meta",
    "link",
    "source",
    "area",
]);

/** True when the line opens an element that has not closed by end of line. */
const unclosed = (line: string): boolean => {
    const stack: string[] = [];
    for (const m of line.matchAll(/<([a-zA-Z][a-zA-Z0-9]*)\b[^>]*>/g)) {
        if (!VOID.has(m[1]) && !m[0].endsWith("/>")) stack.push(m[1]);
    }
    for (const m of line.matchAll(/<\/([a-zA-Z][a-zA-Z0-9]*)>/g)) {
        const at = stack.lastIndexOf(m[1]);
        if (at >= 0) stack.splice(at, 1);
    }
    return stack.length > 0;
};

const stripMarkers = (line: string): string =>
    line.replaceAll("@@html:", "").replaceAll("@@", "");

let blocks = 0;
let inlines = 0;

for (const file of files("")) {
    const raw = Deno.readTextFileSync(new URL(file, DOCS));
    const source = raw.split("\n");

    // Join tags and containers that span several lines into one line.
    const lines: string[] = [];
    for (let i = 0; i < source.length; i++) {
        let line = source[i];
        while (
            unclosed(line) &&
            i + 1 < source.length &&
            !/^#\+/.test(line)
        ) {
            line += " " + source[++i].trim();
        }
        lines.push(line);
    }

    const out: string[] = [];
    let inProtected = false;

    for (let i = 0; i < lines.length; i++) {
        const line = lines[i];
        if (/^#\+begin_(src|example|export)/i.test(line)) inProtected = true;
        if (/^#\+end_(src|example|export)/i.test(line)) inProtected = false;

        if (inProtected || !/</.test(line)) {
            out.push(line);
            continue;
        }

        // A run of HTML structure becomes one export block.
        if (BLOCK.test(line) || unclosed(line)) {
            const run: string[] = [];
            while (
                i < lines.length &&
                (BLOCK.test(lines[i]) || unclosed(lines[i]))
            ) {
                run.push(stripMarkers(lines[i++]));
            }
            i--;
            out.push("#+begin_export html", ...run, "#+end_export");
            blocks++;
            continue;
        }

        if (line.includes("@@html:")) {
            out.push(line);
            continue;
        }

        out.push(
            line.replace(INLINE, (match) => {
                inlines++;
                return `@@html:${match}@@`;
            }),
        );
    }

    Deno.writeTextFileSync(new URL(file, DOCS), out.join("\n"));
}

console.log(`raw-html: ${blocks} blocks, ${inlines} inline fragments`);
