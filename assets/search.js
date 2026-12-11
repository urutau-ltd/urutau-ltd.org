// Client-side replacement for Pagefind's UI. scripts/publish.ts emits the index
// as /search.json; this file rebuilds Pagefind's DOM and interactions on top of
// it so the --pagefind-ui-* variables keep their meaning. No dependency and no
// request beyond the same-origin index.
//
// Loaded by entry-client.ts. The stylesheet that goes with it is
// assets/search.css.

const ENDPOINT = "/search.json";
const PAGE_SIZE = 5;
const PLACEHOLDER = "Buscar";
const CLEAR_LABEL = "Limpiar";
const SEARCH_LABEL = "Buscar en este sitio";
const MORE_LABEL = "Ver más resultados";

/**
 * @param {string} tag
 * @param {string} [className]
 * @returns {HTMLElement}
 */
const make = (tag, className) => {
    const node = document.createElement(tag);
    if (className) node.className = className;
    return node;
};

/** @param {number} total @returns {string} */
const formatCount = (total) => new Intl.NumberFormat("es").format(total);

/**
 * Pagefind's Spanish templates, copied from pagefind-ui.js so the copy matches
 * v1 word for word.
 *
 * @param {number} total
 * @param {string} term
 * @returns {string}
 */
const summary = (total, term) => {
    if (total === 0) return `No se encontraron resultados para ${term}`;
    if (total === 1) return `1 resultado encontrado para ${term}`;
    return `${formatCount(total)} resultados encontrados para ${term}`;
};

const container = document.getElementById("search");

if (container) {
    const ui = make("div", "pagefind-ui");

    const form = make("form", "pagefind-ui__form");
    form.setAttribute("role", "search");
    form.setAttribute("aria-label", SEARCH_LABEL);
    form.setAttribute("action", "javascript:void(0);");

    const input = make("input", "pagefind-ui__search-input");
    input.type = "text";
    input.placeholder = PLACEHOLDER;
    input.title = PLACEHOLDER;
    input.setAttribute("autocapitalize", "none");
    input.setAttribute("enterkeyhint", "search");

    const clear = make(
        "button",
        "pagefind-ui__search-clear pagefind-ui__suppressed",
    );
    clear.type = "button";
    clear.textContent = CLEAR_LABEL;
    clear.tabIndex = -1;

    const drawer = make("div", "pagefind-ui__drawer pagefind-ui__hidden");
    const area = make("div", "pagefind-ui__results-area");
    const message = make("p", "pagefind-ui__message");
    const list = make("ol", "pagefind-ui__results");

    const more = make("button", "pagefind-ui__button");
    more.type = "button";
    more.textContent = MORE_LABEL;
    more.hidden = true;

    area.append(message, list, more);
    drawer.append(area);
    form.append(input, clear, drawer);
    ui.append(form);
    container.append(ui);

    /**
     * The index once fetched. null while the request is in flight, [] after a
     * failure so a broken /search.json reads as "no results".
     *
     * @type {Array<{ title: string, url: string, description: string }> | null}
     */
    let index = null;
    /** @type {Array<{ title: string, url: string, description: string }>} */
    let matches = [];
    let shown = 0;
    let term = "";

    const setChrome = () => {
        const active = input.value.trim() !== "";
        clear.classList.toggle("pagefind-ui__suppressed", !active);
        clear.tabIndex = active ? 0 : -1;
        drawer.classList.toggle("pagefind-ui__hidden", !active);
    };

    /**
     * @param {{ title: string, url: string, description: string }} entry
     * @returns {HTMLLIElement}
     */
    const card = (entry) => {
        const item = make("li", "pagefind-ui__result");
        const inner = make("div", "pagefind-ui__result-inner");
        const title = make("p", "pagefind-ui__result-title");
        const link = make("a", "pagefind-ui__result-link");
        const excerpt = make("p", "pagefind-ui__result-excerpt");

        link.href = entry.url;
        link.textContent = entry.title;
        excerpt.textContent = entry.description;
        title.append(link);
        inner.append(title, excerpt);
        item.append(inner);
        return item;
    };

    const render = () => {
        list.replaceChildren();
        for (const entry of matches.slice(0, shown)) list.append(card(entry));
        message.textContent = summary(matches.length, term);
        more.hidden = matches.length <= shown;
    };

    /**
     * Query words are matched one at a time and all must occur. Title hits are
     * sorted first; the order within equal scores stays the index order.
     *
     * @param {string} query
     * @returns {Array<{ title: string, url: string, description: string }>}
     */
    const lookup = (query) => {
        const tokens = query.toLocaleLowerCase("es").split(/\s+/u).filter(
            Boolean,
        );
        const rows = (index ?? []).map((entry) => {
            const title = entry.title.toLocaleLowerCase("es");
            return {
                entry,
                title,
                body: `${title} ${entry.description.toLocaleLowerCase("es")}`,
            };
        });
        const titleHits = (row) =>
            tokens.reduce(
                (hits, token) => hits + (row.title.includes(token) ? 1 : 0),
                0,
            );

        return rows
            .filter((row) => tokens.every((token) => row.body.includes(token)))
            .sort((a, b) => titleHits(b) - titleHits(a))
            .map((row) => row.entry);
    };

    const update = () => {
        term = input.value.trim();
        setChrome();

        if (!term) {
            matches = [];
            shown = 0;
            list.replaceChildren();
            message.textContent = "";
            more.hidden = true;
            return;
        }

        if (index === null) {
            list.replaceChildren();
            message.textContent = `Buscando ${term}...`;
            more.hidden = true;
            return;
        }

        matches = lookup(term);
        shown = PAGE_SIZE;
        render();
    };

    const reset = () => {
        input.value = "";
        matches = [];
        shown = 0;
        term = "";
        list.replaceChildren();
        message.textContent = "";
        more.hidden = true;
        setChrome();
    };

    input.addEventListener("input", update);
    input.addEventListener("keydown", (event) => {
        if (event.key === "Escape") {
            event.preventDefault();
            reset();
            input.blur();
            return;
        }
        if (event.key === "Enter") event.preventDefault();
    });

    form.addEventListener("submit", (event) => {
        event.preventDefault();
    });

    clear.addEventListener("click", () => {
        reset();
        input.blur();
    });

    more.addEventListener("click", () => {
        shown += PAGE_SIZE;
        render();
    });

    fetch(ENDPOINT)
        .then((response) => {
            if (!response.ok) throw new Error("search index unavailable");
            return response.json();
        })
        .then((entries) => {
            if (!Array.isArray(entries)) {
                throw new Error("malformed search index");
            }
            index = entries
                .filter((entry) =>
                    entry && typeof entry.title === "string" &&
                    typeof entry.url === "string"
                )
                .map((entry) => ({
                    title: entry.title,
                    url: entry.url,
                    description: typeof entry.description === "string"
                        ? entry.description
                        : "",
                }));
        })
        .catch(() => {
            // A missing index must look like an empty search, not like a
            // console error.
            index = [];
        })
        .finally(() => {
            if (input.value.trim()) update();
        });
}
