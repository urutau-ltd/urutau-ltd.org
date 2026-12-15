/**
 * Vite is built from the import map; no `npm:vite@8` pin in the task.
 *
 * vite >= 8.4 pulls in `is-wsl`, which stats `/proc/sys/fs/binfmt_misc/*` on
 * import. Deno only grants `/proc` with `--allow-all`, so answer that single
 * probe with "not WSL" and keep the narrow `build` permission set. Same fix as
 * vite-plugin-librejs commit 486dc09, whose e2e build hits the same probe.
 */
import fs from "node:fs";

const probes = new Set([
    "/proc/sys/fs/binfmt_misc/WSLInterop",
    "/run/WSL",
]);
const existsSync = fs.existsSync;
/** @param {Parameters<typeof existsSync>[0]} path */
const existsSyncProxy = (path) =>
    probes.has(String(path)) ? false : existsSync(path);
fs.existsSync = /** @type {typeof existsSync} */ (existsSyncProxy);

const { build } = await import("vite");
const { default: config } = await import("../vite.config.js");

// Inline config: skip Vite's config bundling, which writes to a temp directory.
await build({ ...config, configFile: false });
