// Client-side replacement for Pagefind's UI. tools/guile-publish.scm emits the
// index as /search.json; this file rebuilds Pagefind's DOM and interactions on
// top of it so the --pagefind-ui-* variables keep their meaning. No dependency
// and no request beyond the same-origin index.
//
// Matching lives in this file, not in a worker: the index for the whole site is
// one array, so a query is a linear pass over
// prefix-sorted token pairs and stays well under a frame.
//
// Loaded by entry-client.js. The stylesheet that goes with it is
// assets/search.css. The exported helpers are unused in the browser; they exist
// so the fixture can benchmark the same code the page runs.

/** @typedef {{ title: string, url: string, description: string, tags: string[], text: string }} SearchEntry */

/** @typedef {{ entry: SearchEntry, title: Array<[string, number, number]>, body: Array<[string, number, number]> }} SearchRow */

/** @typedef {{ row: SearchRow, titleHits: number, bodyHits: number, at: number }} SearchMatch */

const ENDPOINT = "/search.json";
const PAGE_SIZE = 5;
const WINDOW = 20;
const MAX_TERMS = 8;
const PLACEHOLDER = "Buscar";
const CLEAR_LABEL = "Limpiar";
const SEARCH_LABEL = "Buscar en este sitio";
const MORE_LABEL = "Ver más resultados";

// One token: a run of letters and digits. Punctuation and symbols split words,
// which is what a search box expects from "organización," or "(guix)".
const PART = /[\p{L}\p{N}]+/gu;

/**
 * Folding shared with the search index writer: lowercase, decompose, drop marks.
 *
 * @param {string} value
 * @returns {string}
 */
export const fold = (value) =>
    value.normalize("NFD").replace(/\p{M}/gu, "").toLowerCase();

/**
 * A light Spanish stemmer for the query side only. The matcher compares word
 * prefixes, so trimming "corriendo"/"correr" down to "corr" is enough for both
 * to meet, without changing the indexed text or the excerpt.
 *
 * @param {string} word
 * @returns {string}
 */
export const stem = (word) => {
    if (word.length <= 4) return word;
    const suffixes = [
        "amientos",
        "imientos",
        "aciones",
        "uciones",
        "mente",
        "iendo",
        "ando",
        "aron",
        "ieron",
        "aban",
        "ar",
        "er",
        "ir",
        "as",
        "es",
        "os",
        "s",
    ];
    for (const suffix of suffixes) {
        if (
            word.endsWith(suffix) &&
            word.length - suffix.length >= 3
        ) {
            return word.slice(0, -suffix.length);
        }
    }
    return word;
};

/**
 * @param {string} query
 * @returns {string[]}
 */
const terms = (query) => {
    const seen = new Set();
    for (const term of fold(query).split(/[^\p{L}\p{N}]+/u)) {
        if (term) seen.add(stem(term));
    }
    return [...seen].slice(0, MAX_TERMS);
};

/**
 * Prefix-sorted `[token, count, firstWordIndex]` triples. `firstWordIndex` is
 * the position of the token's first appearance in the whitespace-split text, so
 * an excerpt can be cut without rescanning the whole document on every key.
 *
 * @param {string} text
 * @returns {Array<[string, number, number]>}
 */
const tokenPairs = (text) => {
    /** @type {Map<string, [number, number]>} */
    const counts = new Map();
    // One fold for the whole document: it only drops marks and lowercases, so
    // whitespace and word positions survive and the word index stays aligned
    // with the excerpt's `text.split(/\s+/)`.
    const words = fold(text).split(/\s+/).filter(Boolean);
    for (let index = 0; index < words.length; index += 1) {
        for (const token of words[index].split(/[^\p{L}\p{N}]+/u)) {
            if (!token) continue;
            const seen = counts.get(token);
            if (seen) seen[0] += 1;
            else counts.set(token, [1, index]);
        }
    }
    return [...counts]
        .sort((a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : 0))
        .map(([token, [count, at]]) => [token, count, at]);
};

/**
 * Validates one fetched entry and precomputes its token pairs. Entries from an
 * older index (no `text`) still work: their title and description are indexed.
 *
 * @param {unknown} raw
 * @returns {SearchRow | null}
 */
const rowOf = (raw) => {
    if (!raw || typeof raw !== "object") return null;
    const entry = /** @type {Record<string, unknown>} */ (raw);
    if (typeof entry.title !== "string" || typeof entry.url !== "string") {
        return null;
    }
    const description = typeof entry.description === "string"
        ? entry.description
        : "";
    const tags = Array.isArray(entry.tags)
        ? entry.tags.filter((tag) => typeof tag === "string")
        : [];
    const text = typeof entry.text === "string" && entry.text.trim()
        ? entry.text
        : `${entry.title} ${description} ${tags.join(" ")}`;
    return {
        entry: { title: entry.title, url: entry.url, description, tags, text },
        title: tokenPairs(entry.title),
        body: tokenPairs(text),
    };
};

/**
 * Turns the fetched JSON into the rows `search()` consumes. A missing or
 * malformed index yields no rows, which the UI renders as "no results".
 *
 * @param {unknown} payload
 * @returns {SearchRow[]}
 */
export const prepare = (payload) => {
    if (!Array.isArray(payload)) return [];
    const rows = [];
    for (const raw of payload) {
        const row = rowOf(raw);
        if (row) rows.push(row);
    }
    return rows;
};

/**
 * Occurrences of every token starting with `prefix`, plus the first word where
 * one appears. Binary search on the sorted pairs keeps long queries cheap.
 *
 * @param {Array<[string, number, number]>} pairs
 * @param {string} prefix
 * @returns {{ hits: number, first: number }}
 */
const prefixHits = (pairs, prefix) => {
    let low = 0;
    let high = pairs.length;
    while (low < high) {
        const mid = (low + high) >> 1;
        if (pairs[mid][0] < prefix) low = mid + 1;
        else high = mid;
    }
    let hits = 0;
    let first = -1;
    for (let i = low; i < pairs.length; i += 1) {
        const [token, count, at] = pairs[i];
        if (!token.startsWith(prefix)) break;
        hits += count;
        if (at >= 0 && (first < 0 || at < first)) first = at;
    }
    return { hits, first };
};

/**
 * Ranked matches. Every query term must occur somewhere; documents whose title
 * matches rank first, then the documents with more occurrences. Ties keep the
 * index order, so the ordering is reproducible.
 *
 * @param {SearchRow[]} rows
 * @param {string} query
 * @returns {SearchMatch[]}
 */
export const search = (rows, query) => {
    const words = terms(query);
    if (words.length === 0) return [];
    const found = [];
    for (const row of rows) {
        let titleHits = 0;
        let bodyHits = 0;
        let at = -1;
        let ok = true;
        for (const word of words) {
            const title = prefixHits(row.title, word);
            const body = prefixHits(row.body, word);
            if (title.hits + body.hits === 0) {
                ok = false;
                break;
            }
            titleHits += title.hits;
            bodyHits += body.hits;
            if (body.first >= 0 && (at < 0 || body.first < at)) at = body.first;
        }
        if (ok) found.push({ row, titleHits, bodyHits, at });
    }
    return found.sort((a, b) =>
        b.titleHits - a.titleHits ||
        (b.titleHits + b.bodyHits) - (a.titleHits + a.bodyHits)
    );
};

/**
 * How many UTF-16 units of `text` the folded `prefix` covers. Folding can drop
 * combining marks, so the marked span must be measured on the original string.
 *
 * @param {string} text
 * @param {string} prefix
 * @returns {number}
 */
const markLength = (text, prefix) => {
    let folded = "";
    let units = 0;
    for (const char of text) {
        if (folded.length >= prefix.length) break;
        folded += fold(char);
        units += char.length;
    }
    return folded.startsWith(prefix) ? units : 0;
};

/**
 * The word split into text and `<mark>` segments. Only the matched prefix is
 * marked, so "guix" in "guixsd" highlights "guix" and leaves "sd" plain.
 *
 * @param {string} word
 * @param {string[]} queryTerms
 * @returns {Array<{ text: string, mark?: boolean }>}
 */
const markWord = (word, queryTerms) => {
    const segments = [];
    let cursor = 0;
    for (const part of word.matchAll(PART)) {
        const text = part[0];
        const folded = fold(text);
        let width = 0;
        for (const term of queryTerms) {
            if (term.length > width && folded.startsWith(term)) {
                width = term.length;
            }
        }
        if (width === 0) continue;
        const start = part.index ?? 0;
        if (start > cursor) segments.push({ text: word.slice(cursor, start) });
        const length = markLength(text, folded.slice(0, width));
        segments.push({ text: text.slice(0, length), mark: true });
        if (length < text.length) segments.push({ text: text.slice(length) });
        cursor = start + text.length;
    }
    if (segments.length === 0) return [{ text: word }];
    if (cursor < word.length) segments.push({ text: word.slice(cursor) });
    return segments;
};

/**
 * @param {string[]} words
 * @param {number} start
 * @param {number} end
 * @param {string[]} queryTerms
 * @returns {Array<{ text: string, mark?: boolean }>}
 */
const windowSegments = (words, start, end, queryTerms) => {
    const segments = [];
    if (start > 0) segments.push({ text: "… " });
    for (let i = start; i < end; i += 1) {
        if (i > start) segments.push({ text: " " });
        segments.push(...markWord(words[i], queryTerms));
    }
    if (end < words.length) segments.push({ text: " …" });
    return segments;
};

/**
 * Excerpt for one match: twenty words around the first body hit, or the
 * description when the only hit is in the title. Segments are plain text plus
 * `mark` flags, never HTML, so rendering builds nodes instead of injecting
 * markup from the index.
 *
 * @param {{ row: SearchRow, at: number }} result
 * @param {string} query
 * @returns {Array<{ text: string, mark?: boolean }>}
 */
export const excerpt = (result, query) => {
    const queryTerms = terms(query);
    const entry = result.row.entry;
    const body = entry.text.split(/\s+/).filter(Boolean);
    if (result.at < 0 || result.at >= body.length) {
        const fallback = entry.description.trim()
            ? entry.description.split(/\s+/).filter(Boolean)
            : body.slice(0, WINDOW);
        return windowSegments(fallback, 0, fallback.length, queryTerms);
    }
    let start = Math.max(0, result.at - Math.floor(WINDOW / 2));
    const end = Math.min(body.length, start + WINDOW);
    start = Math.max(0, end - WINDOW);
    return windowSegments(body, start, end, queryTerms);
};

/**
 * @template {keyof HTMLElementTagNameMap} T
 * @param {T} tag
 * @param {string} [className]
 * @returns {HTMLElementTagNameMap[T]}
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

const container = typeof document === "undefined"
    ? null
    : document.getElementById("search");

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
    input.setAttribute("aria-label", SEARCH_LABEL);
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
     * Prepared rows once fetched. null while the request is in flight, [] after
     * a failure so a broken /search.json reads as "no results".
     *
     * @type {SearchRow[] | null}
     */
    let rows = null;
    /** @type {SearchMatch[]} */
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
     * @param {{ text: string, mark?: boolean }[]} segments
     * @returns {HTMLElement}
     */
    const excerptNode = (segments) => {
        const node = make("p", "pagefind-ui__result-excerpt");
        for (const segment of segments) {
            if (segment.mark) {
                const mark = make("mark");
                mark.textContent = segment.text;
                node.append(mark);
            } else {
                node.append(document.createTextNode(segment.text));
            }
        }
        return node;
    };

    /**
     * @param {{ row: SearchRow, at: number }} result
     * @returns {HTMLLIElement}
     */
    const card = (result) => {
        const entry = result.row.entry;
        const item = make("li", "pagefind-ui__result");
        const inner = make("div", "pagefind-ui__result-inner");
        const title = make("p", "pagefind-ui__result-title");
        const link = make("a", "pagefind-ui__result-link");

        link.href = entry.url;
        link.textContent = entry.title;
        title.append(link);
        inner.append(title, excerptNode(excerpt(result, term)));
        item.append(inner);
        return item;
    };

    const render = () => {
        list.replaceChildren();
        for (const result of matches.slice(0, shown)) list.append(card(result));
        message.textContent = summary(matches.length, term);
        more.hidden = matches.length <= shown;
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

        if (rows === null) {
            list.replaceChildren();
            message.textContent = `Buscando ${term}...`;
            more.hidden = true;
            return;
        }

        matches = search(rows, term);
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

    /**
     * The index is 110 kB gzipped; fetch it on first focus or keystroke, not on
     * page load, so visitors who never search never pay for it.
     */
    let started = false;
    const load = () => {
        if (started) return;
        started = true;
        fetch(ENDPOINT)
            .then((response) => {
                if (!response.ok) throw new Error("search index unavailable");
                return response.json();
            })
            .then((payload) => {
                rows = prepare(payload);
            })
            .catch(() => {
                // A missing index must look like an empty search, not like a
                // console error.
                rows = [];
            })
            .finally(() => {
                if (input.value.trim()) update();
            });
    };

    input.addEventListener("focus", load);
    input.addEventListener("input", load);
}
