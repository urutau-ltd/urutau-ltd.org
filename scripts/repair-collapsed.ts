/**
 * One-shot repair for Org files where an earlier merge pass collapsed lines:
 * block markers and headings ended up mid-line, code followed its `#+begin_src`
 * on the same line, and export blocks lost their `#+end_export`.
 *
 * Run: deno run -A scripts/repair-collapsed.ts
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

const SPLIT = /\s+(?=#\+(?:begin|end)_[a-z]+|\*\s)/g;
/** `* Heading  text` -> heading line plus paragraph. */
const HEADING_TEXT = /^(\*+ [^ ].{0,70}?)\s{2,}(\S.*)$/;

const reflow = (text: string): string => {
    let current = "";
    while (current !== text) {
        current = text;
        text = text.split("\n").flatMap((line) => {
            const opener = /^#\+(begin_src\s+\S+|begin_export\s+html)\s+(.+)$/
                .exec(line);
            if (opener) return [`#+${opener[1]}`, opener[2]];
            const closer = /^#\+(end_(?:src|export|quote|example))\s+(.+)$/
                .exec(line);
            if (closer) return [`#+${closer[1]}`, closer[2]];
            const heading = HEADING_TEXT.exec(line);
            if (heading) return [heading[1], heading[2]];
            return line.includes("#+begin_") || line.includes("#+end_") ||
                    line.includes(" * ")
                ? line.replace(SPLIT, "\n").split("\n")
                : [line];
        }).join("\n");
    }
    return text;
};

/** Close an export block that swallowed the rest of the page. */
const balance = (text: string): string => {
    const lines = text.split("\n");
    const out: string[] = [];
    let inExport = false;
    for (const line of lines) {
        const startsBlock = /^\*+ /.test(line) ||
            /^#\+begin_(src|quote|example)/.test(line);
        if (inExport && startsBlock) {
            out.push("#+end_export");
            inExport = false;
        }
        if (/^#\+begin_export/.test(line)) inExport = true;
        if (/^#\+end_export/.test(line)) inExport = false;
        out.push(line);
    }
    if (inExport) out.push("#+end_export");
    return out.join("\n");
};

let repaired = 0;

for (const file of files("")) {
    const before = Deno.readTextFileSync(new URL(file, DOCS));
    const after = balance(reflow(before));
    if (after !== before) {
        Deno.writeTextFileSync(new URL(file, DOCS), after);
        repaired++;
        console.log(file);
    }
}

console.log(`repair-collapsed: ${repaired} files`);
