/*
 * Copyright (C) 2025-2026 Urutaú Limited.
 *
 * SPDX-License-Identifier: AGPL-3.0-or-later
 *
 * Port of the live site's /js/feed.js (which imports its helpers from
 * /js/19.js). Only the behaviour that fires on [role=feed] is reproduced:
 * article bookkeeping and the six keyboard shortcuts. The live bundle has no
 * pagination, no "load more" and no comment loader, so none is added here.
 */

const sFeed = "[role=feed]";
const sScopedArticle = ":scope > article, :scope > [role=article]";
const sArticle = "article, [role=article]";
const sFocusable =
    ":is(a, area)[href], :is(button, details, embed, iframe, label, select, textarea):not([disabled]), :is(audio, video)[controls], :is(img, object)[usemap], [tabindex]:not([tabindex='-1'])";

const $ = (scope, selector) => scope.querySelector(selector);
const $$ = (scope, selector) => Array.from(scope.querySelectorAll(selector));

/** Element#focus only exists on HTMLElement; SVG articles cannot take focus. */
const asHtml = (element) => element instanceof HTMLElement ? element : null;

/**
 * Sibling-then-ancestor walk copied from v1's 19.js `traverse()`. Article
 * movement disables wrapping so PageUp/PageDown stop at the feed edges;
 * Ctrl+Home/Ctrl+End leave it on so focus can land outside the feed.
 */
const traverse = (direction, root, selector, current, { wrap = true } = {}) => {
    const advance = direction === "next"
        ? "nextElementSibling"
        : "previousElementSibling";

    const wrapAround = () => {
        if (!wrap) return null;
        return direction === "next"
            ? $(root, selector)
            : $$(root, selector).at(-1) ?? null;
    };

    if (!current) return wrapAround();

    let cursor = current;
    for (;;) {
        while (cursor[advance] === null) {
            cursor = cursor.parentElement;
            if (cursor === null || cursor === root) return wrapAround();
        }
        cursor = cursor[advance];
        const found = cursor.matches(selector) ? cursor : $(cursor, selector);
        if (found) return found;
    }
};

const nextMatching = (root, selector, current, options) =>
    traverse("next", root, selector, current, options);

const previousMatching = (root, selector, current, options) =>
    traverse("previous", root, selector, current, options);

const halt = (how, event) => {
    for (const token of how.split(" ")) {
        if (token === "default") event.preventDefault();
        if (token === "bubbling") event.stopPropagation();
        if (token === "propagation") event.stopImmediatePropagation();
    }
};

const halts = (how, handler) => (event) => {
    halt(how, event);
    handler(event);
};

const ALT = 0b0001;
const CTRL = 0b0010;
const META = 0b0100;
const SHIFT = 0b1000;
const MODIFIERS = { alt: ALT, ctrl: CTRL, meta: META, shift: SHIFT };

const modifiersOf = (event) =>
    (event.altKey ? ALT : 0) |
    (event.ctrlKey ? CTRL : 0) |
    (event.metaKey ? META : 0) |
    (event.shiftKey ? SHIFT : 0);

const parseHotkey = (spec) => {
    const tokens = spec.split("+");
    const key = tokens.pop();
    let modifiers = 0;
    for (const token of tokens) {
        modifiers |= MODIFIERS[token.toLowerCase()] ?? 0;
    }
    return [key, modifiers];
};

/** Exact key and modifier match; v1 ignores extra modifiers. */
const hotkey = (hotkeys) => {
    const handlers = new Map();
    for (const [spec, handler] of Object.entries(hotkeys)) {
        const [key, modifiers] = parseHotkey(spec);
        const byModifier = handlers.get(key) ?? new Map();
        byModifier.set(modifiers, handler);
        handlers.set(key, byModifier);
    }
    return (event) => handlers.get(event.key)?.get(modifiersOf(event))?.(event);
};

const on = (target, type, listener) => {
    target.addEventListener(type, listener);
};

const focusPreviousArticle = (feed, activeElement) =>
    asHtml(previousMatching(feed, sArticle, activeElement, { wrap: false }))
        ?.focus();

const focusNextArticle = (feed, activeElement) =>
    asHtml(
        nextMatching(
            feed,
            sArticle,
            activeElement?.closest(sArticle) ?? null,
            { wrap: false },
        ),
    )?.focus();

/** Alt+PageUp from a nested (reply) article lands on its enclosing article. */
const focusOutsideFeed = (article) => {
    const enclosing = article?.parentElement?.closest(sArticle);
    if (!enclosing) return;
    asHtml(enclosing)?.focus();
};

/** Alt+PageDown from an enclosing article lands on its first nested article. */
const focusInsideFeed = (activeElement) => {
    const enclosing = activeElement?.closest(sArticle);
    if (!enclosing) return;
    asHtml($(enclosing, sArticle))?.focus();
};

const focusBeforeFeed = (feed) =>
    asHtml(previousMatching(document.body, sFocusable, feed))?.focus();

const focusAfterFeed = (feed) =>
    asHtml(nextMatching(document.body, sFocusable, feed))?.focus();

/**
 * Runs once per feed, at module load. v1 has no MutationObserver, so articles
 * appended later are deliberately left without numbering or tab stops.
 */
const initialize = (feed, root) => {
    feed.setAttribute("aria-busy", "false");

    const items = $$(feed, sScopedArticle);
    items.forEach((article, index) => {
        article.setAttribute("tabindex", "0");
        article.setAttribute("aria-posinset", String(index + 1));
        article.setAttribute("aria-setsize", String(items.length));
        if (
            !article.hasAttribute("aria-labelledby") &&
            !article.hasAttribute("aria-label")
        ) {
            console.error(
                "Article",
                article,
                "has no accessible name (aria-label or aria-labelledby)",
            );
        }
    });

    on(
        feed,
        "keydown",
        hotkey({
            "PageUp": halts(
                "default propagation",
                () => focusPreviousArticle(feed, root.activeElement),
            ),
            "PageDown": halts(
                "default propagation",
                () => focusNextArticle(feed, root.activeElement),
            ),
            "Alt+PageUp": halts(
                "default",
                () => focusOutsideFeed(root.activeElement),
            ),
            "Alt+PageDown": halts(
                "default",
                () => focusInsideFeed(root.activeElement),
            ),
            "Ctrl+Home": halts(
                "default propagation",
                () => focusBeforeFeed(feed),
            ),
            "Ctrl+End": halts(
                "default propagation",
                () => focusAfterFeed(feed),
            ),
        }),
    );
};

const initialized = new WeakSet();

const applyFeed = (subtree = document) => {
    const root = subtree.getRootNode();
    $$(subtree, sFeed).forEach((feed) => {
        if (initialized.has(feed)) return;
        initialized.add(feed);
        initialize(feed, root);
    });
};

applyFeed(document);
