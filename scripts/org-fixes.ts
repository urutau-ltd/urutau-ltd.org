/**
 * One-shot content fixes for the Org conversion: Markdown table separators
 * (`| --- | --- |`) predate Org's `|---+---|` rule, so Org rendered them as
 * text, and bare HTML comments are escaped into visible prose.
 *
 * Run: deno run -A scripts/org-fixes.ts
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

const SEPARATOR = /^\|(\s*:?-{2,}:?\s*\|)+$/;
const COMMENT = /^\s*<!--.*-->\s*$/;

let tables = 0;
let comments = 0;

for (const file of files("")) {
    const lines = Deno.readTextFileSync(new URL(file, DOCS)).split("\n");
    let inProtected = false;
    let changed = false;

    const out = lines.map((line) => {
        if (/^#\+begin_(src|example|export)/i.test(line)) inProtected = true;
        if (/^#\+end_(src|example|export)/i.test(line)) inProtected = false;
        if (inProtected) return line;

        if (SEPARATOR.test(line.trim())) {
            const columns = line.split("|").length - 2;
            tables++;
            changed = true;
            return `|${"---+".repeat(columns).slice(0, -1)}|`;
        }
        if (COMMENT.test(line)) {
            comments++;
            changed = true;
            return `#+begin_export html\n${line.trim()}\n#+end_export`;
        }
        return line;
    });

    if (changed) {
        Deno.writeTextFileSync(new URL(file, DOCS), out.join("\n"));
    }
}

console.log(`org-fixes: ${tables} tables, ${comments} comments`);
