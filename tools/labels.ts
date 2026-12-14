/**
 * Writes `/jslicense/` from the web labels table the Vite LibreJS plugin emits.
 *
 * The table only exists after `deno task build`, so this runs after the client
 * build and before `tools/validate.scm`; doing it inside `tools/publish.ts`
 * would read a file the clean build has not produced yet.
 */
import { page, tryReadPublic, writePublic } from "./site.ts";

const TABLE = "assets/about/javascript.html";

/** @returns false when the client build has not emitted the table yet. */
export const writeLabels = (): boolean => {
    const labels = tryReadPublic(TABLE);
    if (!labels) return false;
    // The plugin writes a fragment for its own outDir; serve it as a page with
    // absolute links, the way v1's LibreJS table did.
    const table = labels.match(/<table[\s\S]*?<\/table>/)?.[0] ?? "";
    const row = (path: string): string =>
        `<tr><td><a href="${path}">${
            path.split("/").pop()
        }</a></td><td><a rel="license" href="https://www.gnu.org/licenses/agpl-3.0.html">GNU Affero General Public License version 3 or later</a></td><td><a href="${path}">Source</a></td></tr>`;
    const extra = [
        "/js/theme-init.js",
        "/js/register-sw.js",
        "/js/contact-reveal.js",
    ].map(row)
        .join("");
    const fixed = table
        .replaceAll('href="../site.js"', 'href="/assets/site.js"')
        .replaceAll(
            "<td></td>",
            '<td><a href="/assets/site.js">Source</a></td>',
        )
        .replaceAll(
            '<td><a href="https://www.gnu.org/licenses/agpl-3.0.html">',
            '<td><a rel="license" href="https://www.gnu.org/licenses/agpl-3.0.html">',
        )
        // The other two scripts are separate files, so LibreJS needs rows.
        .replace("</tbody>", `${extra}</tbody>`);
    writePublic(
        "jslicense/index.html",
        page(
            "JavaScript License Information",
            "Información de licencias y código fuente de los archivos JavaScript usados en el sitio.",
            "/jslicense/",
            `<h1>JavaScript License Information</h1>${fixed}`,
        ),
    );
    return true;
};

if (import.meta.main) {
    if (!writeLabels()) {
        console.error(`labels: ${TABLE} missing; run deno task build first`);
        Deno.exit(1);
    }
    console.log("labels: jslicense written");
}
