// missing.css 1.3.0 switches themes with `.-dark-theme` / `.-no-dark-theme`
// on :root; there is no data-theme attribute. The inline script in the head
// applies the stored choice before the stylesheet paints, so there is no flash.
const KEY = "theme";
const root = document.documentElement;

const stored = () => {
    try {
        return localStorage.getItem(KEY);
    } catch {
        return null;
    }
};

const current = () =>
    root.classList.contains("-dark-theme") ||
        (!root.classList.contains("-no-dark-theme") &&
            matchMedia("(prefers-color-scheme: dark)").matches)
        ? "dark"
        : "light";

/** @param {string} value */
const apply = (value) => {
    root.classList.toggle("-dark-theme", value === "dark");
    root.classList.toggle("-no-dark-theme", value === "light");
    try {
        localStorage.setItem(KEY, value);
    } catch { /* storage disabled */ }
    sync();
};

const sync = () => {
    const button = document.getElementById("theme-toggle");
    if (!button) return;
    const next = current() === "dark" ? "claro" : "oscuro";
    button.setAttribute("aria-label", `Cambiar al tema ${next}`);
    button.setAttribute("title", `Cambiar al tema ${next}`);
    button.setAttribute("aria-pressed", String(current() === "dark"));
};

const button = document.getElementById("theme-toggle");
if (button) {
    sync();
    button.addEventListener(
        "click",
        () => apply(current() === "dark" ? "light" : "dark"),
    );
}

matchMedia("(prefers-color-scheme: dark)").addEventListener("change", () => {
    if (stored() === null) sync();
});
