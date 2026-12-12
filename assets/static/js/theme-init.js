// @license magnet:?xt=urn:btih:0b31508aeb0634b347b8270c7bee4d411b5d4109&dn=agpl-3.0.txt AGPL-3.0
// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright © 2026 Urutau-Ltd <softwarelibre@urutau-ltd.org>

// Applied before the stylesheets paint, so a stored theme never flashes.
(() => {
    try {
        const theme = localStorage.getItem("theme");
        if (theme === "dark") {
            document.documentElement.classList.add("-dark-theme");
        }
        if (theme === "light") {
            document.documentElement.classList.add("-no-dark-theme");
        }
    } catch {
        // Storage can be blocked; the system preference still applies.
    }
})();
// @license-end
