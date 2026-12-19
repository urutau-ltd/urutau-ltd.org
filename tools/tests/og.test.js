import { assert, assertEquals, assertNotEquals } from "@std/assert";
import { cardMarkup, HEIGHT, postPath, WIDTH } from "../og.js";

/** @param {string} title @returns {import("../og.js").CardData} */
const card = (title) => ({
    title,
    description: "Descripción de la entrada.",
    author: "FuncProgLinux",
    date: "2026-12-12",
    url: "/posts/tutorials/ejemplo/",
});

Deno.test("og card carries each post's metadata", () => {
    const one = cardMarkup(card("Primera entrada"));
    assert(one.includes("Primera entrada"));
    assert(one.includes("Descripción de la entrada."));
    assert(one.includes("https://urutau-ltd.org/posts/tutorials/ejemplo/"));
    assert(one.includes("Escrito por: FuncProgLinux"));
    assert(one.includes("Publicado: 2026-12-12"));
    assert(one.includes(`width:${WIDTH}px;height:${HEIGHT}px`));
    assertNotEquals(one, cardMarkup(card("Segunda entrada")));
});

Deno.test("og card escapes text and falls back without a date", () => {
    const markup = cardMarkup({
        ...card("A < B & C"),
        description: "x",
        date: undefined,
    });
    assert(markup.includes("A &lt; B &amp; C"));
    assert(markup.includes("Todas las publicaciones"));
});

Deno.test("og card paths follow sectioned and sectionless post URLs", () => {
    /** @type {import("../og.js").OgDoc} */
    const doc = {
        org: "content/blog/articles/ejemplo.org",
        url: "/posts/tutorials/ejemplo/",
        title: "Ejemplo",
        description: "Descripción",
        author: "FuncProgLinux",
        date: "2026-12-12",
    };
    assertEquals(
        postPath(doc),
        "posts/tutorials/ejemplo/index.png",
    );
    assertEquals(
        postPath({ ...doc, url: "/posts/ejemplo/" }),
        "posts/ejemplo/index.png",
    );
    assertEquals(postPath({ ...doc, url: "/posts/" }), undefined);
    assertEquals(postPath({ ...doc, url: "/posts/a/b/c/" }), undefined);
});
