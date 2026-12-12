import { defineConfig } from "vite";
import { librejsPlugin } from "$urutau/lib/librejs/mod.ts";

export default defineConfig({
    plugins: [librejsPlugin({
        license: "AGPL-3.0",
        injectLicenseLink: false,
    })],
    build: {
        cssTarget: "esnext",
        outDir: "public/assets",
        // outDir sits inside the public directory; copying it into itself put a
        // duplicate site under /assets/. Vite 8 keeps the publicDir tefault even
        // when it is set to false, so opt out of the copy instead.
        copyPublicDir: false,
        emptyOutDir: true,
        manifest: false,
        rollupOptions: {
            input: "entry-client.ts",
            output: {
                entryFileNames: "site.js",
                assetFileNames: "site[extname]",
            },
        },
    },
});
