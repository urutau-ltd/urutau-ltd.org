import { defineConfig } from "vite";
import { librejsPlugin } from "@urutau-ltd/vite-plugin-librejs";

// The bundle includes missing.css's feed module, BSD-2-Clause; keep its notice
// with the distributed bytes, below the LibreJS magnet the other plugin adds.
const MISSING_NOTICE =
    `/*! missing.css feed module, BSD-2-Clause\nCopyright (c) 2022, Big Sky Software\nAll rights reserved.\n\nRedistribution and use in source and binary forms, with or without modification, are permitted provided that the following conditions are met:\n1. Redistributions of source code must retain the above copyright notice, this list of conditions and the following disclaimer.\n2. Redistributions in binary form must reproduce the above copyright notice, this list of conditions and the following disclaimer in the documentation and/or other materials provided with the distribution.\n\nTHIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE. */`;

/** @type {import("vite").Plugin} */
const missingNotice = {
    name: "missing-feed-license",
    generateBundle(_options, bundle) {
        for (const chunk of Object.values(bundle)) {
            if (chunk.type === "chunk" && chunk.fileName.endsWith("site.js")) {
                chunk.code = `${MISSING_NOTICE}\n${chunk.code}`;
            }
        }
    },
};

export default defineConfig({
    plugins: [
        missingNotice,
        librejsPlugin({
            license: "AGPL-3.0",
            injectLicenseLink: false,
        }),
    ],
    build: {
        cssTarget: "esnext",
        outDir: "public/assets",
        // outDir sits inside the public directory; copying it into itself put a
        // duplicate site under /assets/. Vite 8 keeps the publicDir default even
        // when it is set to false, so opt out of the copy instead.
        copyPublicDir: false,
        emptyOutDir: true,
        manifest: false,
        rollupOptions: {
            input: "entry-client.js",
            output: {
                entryFileNames: "site.js",
                assetFileNames: "site[extname]",
            },
        },
    },
});
