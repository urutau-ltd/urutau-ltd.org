/**
 * One-shot repair for `docs/`: an earlier conversion pass interleaved export
 * markers inside HTML blocks (`… <figcaption> #+end_export <small> …`). Inside
 * an export block those markers are literal text, so drop them and unwrap the
 * `@@html:` fragments that are already raw HTML.
 *
 * Run: deno run -A scripts/fix-exports.ts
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

const BEGIN = "#+begin_export html";
const END = "#+end_export";

let repaired = 0;

for (const file of files("")) {
    const lines = Deno.readTextFileSync(new URL(file, DOCS)).split("\n");
    let inside = false;
    let changed = false;
    const out: string[] = [];

    for (const line of lines) {
        const trimmed = line.trim();
        if (trimmed === BEGIN) {
            inside = true;
            out.push(line);
            continue;
        }
        if (trimmed === END) {
            inside = false;
            out.push(line);
            continue;
        }
        if (!line.includes(END) && !line.includes(BEGIN)) {
            out.push(line);
            continue;
        }

        // Mid-line marker: the block was split, keep the content raw and drop
        // the marker plus any now-meaningless inline export wrappers.
        const healed = line
            .replaceAll(END, "")
            .replaceAll(BEGIN, "")
            .replaceAll("@@html:", "")
            .replaceAll("@@", "")
            .replace(/[ \t]{2,}/g, " ")
            .trim();
        if (healed.length > 0) out.push(`${inside ? " " : ""}${healed}`);
        changed = true;
    }

    if (changed) {
        Deno.writeTextFileSync(new URL(file, DOCS), out.join("\n"));
        repaired++;
    }
}

console.log(`fix-exports: ${repaired} files`);
