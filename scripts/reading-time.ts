/**
 * Copies Lume's readingInfo tokenisation (plugins/reading_info.ts, v3.3.3):
 * Intl.Segmenter with granularity "word", counting isWordLike segments of the
 * Markdown source, 275 words per minute and minutes rounded up from two
 * decimals. The count is frozen into each Org file so the Org sources produce
 * the same byline numbers as the Markdown originals.
 *
 * Run: deno run -A scripts/reading-time.ts
 */
const REPO = new URL("../", import.meta.url);

const walk = (dir: string, out: string[] = []): string[] => {
    for (const e of Deno.readDirSync(new URL(dir, REPO))) {
        const p = `${dir}${e.name}`;
        if (e.isDirectory) walk(`${p}/`, out);
        else if (e.name.endsWith(".md")) out.push(p);
    }
    return out;
};

const segmenter = new Intl.Segmenter("es", { granularity: "word" });

const readingInfo = (content: string): { words: number; minutes: number } => {
    let words = 0;
    for (const segment of segmenter.segment(content)) {
        if (segment.isWordLike) words++;
    }
    const minutes = Math.ceil(parseFloat((words / 275).toFixed(2)));
    return { words, minutes };
};

let updated = 0;

for (const md of walk("src/posts/")) {
    const raw = Deno.readTextFileSync(new URL(md, REPO));
    const content = raw.replace(/^---\r?\n[\s\S]*?\r?\n---\r?\n?/, "");
    const { words, minutes } = readingInfo(content);

    const org = new URL(
        `docs/blog/articles/${
            md.replace(/^src\/posts\//, "").replace(/\.md$/, ".org")
        }`,
        REPO,
    );
    let text = Deno.readTextFileSync(org);
    text = text
        .replace(/^#\+reading_words:.*\n/m, "")
        .replace(/^#\+reading_minutes:.*\n/m, "")
        .replace(
            /^(#\+keywords:.*)$/m,
            `$1\n#+reading_words: ${words}\n#+reading_minutes: ${minutes}`,
        );
    Deno.writeTextFileSync(org, text);
    updated++;
    console.log(`${md}: ${words} words, ${minutes} min`);
}

console.log(`reading-time: ${updated} posts`);
