// Client-side search over /search.json, which scripts/publish.ts generates.
// Pagefind was part of the Lume build; this replaces it without a dependency.
const container = document.getElementById("search");

if (container) {
    const input = document.createElement("input");
    input.type = "search";
    input.id = "search-input";
    input.name = "q";
    input.placeholder = "Buscar";
    input.setAttribute("aria-label", "Buscar en el sitio");

    const results = document.createElement("ul");
    results.className = "list-of-links";
    container.append(input, results);

    let index = [];

    input.addEventListener("input", () => {
        const query = input.value.trim().toLowerCase();
        results.replaceChildren();
        if (!query) return;
        const matches = index.filter((entry) =>
            `${entry.title} ${entry.description}`.toLowerCase().includes(query)
        ).slice(0, 10);
        for (const entry of matches) {
            const item = document.createElement("li");
            const link = document.createElement("a");
            link.href = entry.url;
            link.textContent = entry.title;
            item.append(link);
            results.append(item);
        }
    });

    fetch("/search.json")
        .then((response) => response.json())
        .then((entries) => {
            index = entries;
        })
        .catch(() => {});
}
