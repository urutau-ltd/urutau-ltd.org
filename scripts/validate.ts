/**
 * Post-publish guard: the Org conversion has leaked `#+` markers and `@@html:`
 * fragments into published HTML more than once, and Org writes root-relative
 * links as `file:///path`. Catch any of them before the tree ships.
 *
 * Run: deno run -A scripts/validate.ts
 */
import { htmlFiles, publicRoot, readPublic } from "./site.ts";

const PATTERNS: Array<{ name: string; pattern: RegExp }> = [
    { name: "org block marker", pattern: /#\+(?:begin|end)_[a-z]+/ },
    { name: "inline export marker", pattern: /@@html:|@@[^@\s]+@@/ },
    { name: "file:// link", pattern: /(?:href|src)="file:\/\// },
    { name: "org subscript", pattern: /<sub>/ },
];

/** Every published file containing a conversion artefact. */
export const validatePublic = (): string[] =>
    htmlFiles().flatMap((file) => {
        const html = readPublic(file);
        return PATTERNS.filter(({ pattern }) => pattern.test(html))
            .map(({ name }) => `${file}: ${name}`);
    });

if (import.meta.main) {
    const problems = validatePublic();
    if (problems.length > 0) {
        console.error(problems.join("\n"));
        console.error(
            `validate: ${problems.length} artefacts in ${publicRoot}`,
        );
        Deno.exit(1);
    }
    console.log(`validate: ${htmlFiles().length} pages clean`);
}
