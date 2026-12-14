/**
 * Markup for the Open Graph cards, kept free of Satori so the invariant test
 * can check the text without loading a native rasteriser.
 *
 * The fields and the layout follow v1's `src/_includes/layouts/og.tsx`: title,
 * description, author, date and URL on the gold mark, 1200x600. The first v2
 * port dropped the text and wrote eleven identical PNGs; this is the content
 * that makes each card belong to its post.
 */
import { SITE } from "./site.ts";

/** Card size. Matches v1's `og:image` (1200x600), the ratio `summary_large_image` wants. */
export const WIDTH: number = 1200;
export const HEIGHT: number = 600;

/** Straight from v1's layout. */
const BACKGROUND: string = "#121210";
const INK: string = "#e3aa19";
const BODY: string = "#8FBADC";
const MUTED: string = "#9ca3af";
const FAINT: string = "#6b7280";
const RULE: string = "#374151";
const PAPER: string = "#F8FAFB";

/** The bird mark: the `<path>` of v1's OG layout, unchanged. */
const MARK_PATH: string =
    "M123 263c-13-2-18-3-25-6-9-3-20-9-25-15-3-3-11-17-14-23-5-11-9-29-11-43a385 385 0 0 1 4-76c1-9 6-29 8-34q3-8 12-10 7-1 20 8c7 5 9 7 9 16l-1 11a280 280 0 0 0-7 47 80 80 0 0 0 13 48q8 11 16 15 3 2 9 2 10 1 16-6 14-12 18-36v-37l-5-40q0-7 2-10 4-7 11-12c8-4 19-6 24-3q6 3 8 10a326 326 0 0 1 5 126q-7 33-16 44-11 14-32 21l-13 2zm0-190q-8-3 5-31c10-22 11-23 16-28q8-8 16-8 7 0 13 5 4 4 6 11v10l-13 12-13 11a97 97 0 0 1-27 19z";

const MARK_URI: string = `data:image/svg+xml;base64,${
    btoa(
        `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 265 265"><path fill="${INK}" d="${MARK_PATH}"/></svg>`,
    )
}`;

/** What a card says; `date` is already `YYYY-MM-DD` or empty. */
export type CardData = {
    title: string;
    description: string;
    author: string;
    date?: string;
    url: string;
};

const escapeHtml = (value: string): string =>
    value.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
        .replace(/"/g, "&quot;");

/** Keep the footer from bleeding when a slug is unusually long. */
const shorten = (value: string, limit: number): string =>
    value.length > limit ? `${value.slice(0, limit - 1)}…` : value;

/** Satori clips at `lineClamp` without an ellipsis, so cut at a word first. */
const clamp = (value: string, limit: number): string => {
    if (value.length <= limit) return value;
    const cut = value.slice(0, limit - 1);
    const space = cut.lastIndexOf(" ");
    return `${(space > limit / 2 ? cut.slice(0, space) : cut).trimEnd()}…`;
};

export const cardMarkup = (card: CardData): string => {
    const title = escapeHtml(clamp(card.title, 100));
    const description = escapeHtml(clamp(card.description, 150));
    const author = escapeHtml(clamp(card.author, 48));
    const url = escapeHtml(shorten(`${SITE}${card.url}`, 64));
    const right = card.date
        ? `Publicado: ${escapeHtml(card.date)}`
        : "Todas las publicaciones";
    const titleSize = card.title.length > 64 ? 42 : 50;

    return `<div
        style="width:${WIDTH}px;height:${HEIGHT}px;box-sizing:border-box;display:flex;flex-direction:column;align-items:center;justify-content:center;background:${BACKGROUND};color:${PAPER};font-family:Lora;padding:44px 72px;">
        <img src="${MARK_URI}"
            style="width:188px;height:188px;margin-bottom:20px;" />
        <div
            style="display:flex;width:100%;font-size:${titleSize}px;font-weight:700;line-height:1.2;text-align:center;justify-content:center;lineClamp:2;overflow:hidden;">${title}</div>
        <div
            style="display:flex;width:100%;margin-top:16px;font-size:29px;font-weight:400;line-height:1.45;color:${BODY};text-align:center;justify-content:center;lineClamp:2;overflow:hidden;">${description}</div>
        <div
            style="display:flex;width:100%;margin-top:26px;padding-top:16px;border-top:2px solid ${RULE};justify-content:space-between;align-items:center;font-size:22px;color:${MUTED};">
            <div style="display:flex;flex-direction:column;">
                <span
                    style="font-weight:700;color:${PAPER};">Escrito por: ${author}</span>
                <span style="font-size:18px;color:${FAINT};">${url}</span>
            </div>
            <span style="font-size:20px;white-space:nowrap;">${right}</span>
        </div>
    </div>`;
};
