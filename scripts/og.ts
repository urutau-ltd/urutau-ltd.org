/**
 * Open Graph cards for the blog, byte-for-byte reproducible without a
 * rasteriser or network access at build time.
 *
 * v1 produced these with Lume's `ogImages` plugin (Satori + sharp) from
 * `src/_includes/layouts/og.tsx`. The served cards are the gold mark on
 * `#121210` with **no text at all** (the layout's text nodes end up below the
 * 600px canvas) and the mark cropped well past its bounds. This module keeps
 * the two brand colours, the mark and the size, drops the text that never
 * shipped, and draws the path with a small scanline filler so the build stays
 * dependency-free.
 *
 * Called by `scripts/publish.ts` once the `/posts/` copies exist, so the cards
 * land next to the HTML they belong to (`/posts/<type>/<slug>/index.png`) plus
 * one card for the archive itself (`/posts/index.png`).
 */

import { type Doc, docs, isPost, postPath, publicRoot } from "./site.ts";

/** Card size. Matches v1's `og:image` (1200x600), the ratio `summary_large_image` wants. */
const WIDTH: number = 1200;
const HEIGHT: number = 600;

/** Straight from `src/_includes/layouts/og.tsx`; `background` is `#121210`. */
const BACKGROUND: readonly [number, number, number] = [0x12, 0x12, 0x10];
const INK: readonly [number, number, number] = [0xe3, 0xaa, 0x19];

/** The bird mark: the `<path>` of v1's OG layout, unchanged. */
const MARK: string =
    "M123 263c-13-2-18-3-25-6-9-3-20-9-25-15-3-3-11-17-14-23-5-11-9-29-11-43a385 385 0 0 1 4-76c1-9 6-29 8-34q3-8 12-10 7-1 20 8c7 5 9 7 9 16l-1 11a280 280 0 0 0-7 47 80 80 0 0 0 13 48q8 11 16 15 3 2 9 2 10 1 16-6 14-12 18-36v-37l-5-40q0-7 2-10 4-7 11-12c8-4 19-6 24-3q6 3 8 10a326 326 0 0 1 5 126q-7 33-16 44-11 14-32 21l-13 2zm0-190q-8-3 5-31c10-22 11-23 16-28q8-8 16-8 7 0 13 5 4 4 6 11v10l-13 12-13 11a97 97 0 0 1-27 19z";

/** Mark height as a fraction of the card: a logo card, not a full-bleed crop. */
const MARK_HEIGHT: number = HEIGHT * 0.8;

type Point = readonly [number, number];

/* -------------------------------------------------------------------------- */
/* SVG path -> polygons                                                       */
/* -------------------------------------------------------------------------- */

type Token = { cmd: string; args: number[] };

/** Split path data into command runs; repeated arguments stay with their command. */
const tokenize = (d: string): Token[] => {
    const tokens: Token[] = [];
    const re =
        /([MmZzLlHhVvCcSsQqTtAa])|([-+]?(?:\d*\.\d+|\d+\.?)(?:[eE][-+]?\d+)?)/g;
    let current: Token | undefined;
    for (const match of d.matchAll(re)) {
        if (match[1]) {
            current = { cmd: match[1], args: [] };
            tokens.push(current);
        } else if (current) {
            current.args.push(Number(match[2]));
        }
    }
    return tokens;
};

/**
 * Endpoint-parameterised elliptical arc to cubic segments (SVG 1.1 F.6.5).
 * The mark's arcs are all circular, but the general form is the same length.
 */
const arcToCubics = (
    from: Point,
    rx: number,
    ry: number,
    rotation: number,
    largeArc: number,
    sweep: number,
    to: Point,
): number[][] => {
    if (!rx || !ry) return [];
    const phi = (rotation * Math.PI) / 180;
    const cos = Math.cos(phi);
    const sin = Math.sin(phi);
    const [x0, y0] = from;
    const [x1, y1] = to;
    const dx = (x0 - x1) / 2;
    const dy = (y0 - y1) / 2;
    const xp = cos * dx + sin * dy;
    const yp = -sin * dx + cos * dy;
    rx = Math.abs(rx);
    ry = Math.abs(ry);
    const scale = Math.sqrt(
        (xp * xp) / (rx * rx) + (yp * yp) / (ry * ry),
    );
    if (scale > 1) {
        rx *= scale;
        ry *= scale;
    }
    const numerator = rx * rx * ry * ry - rx * rx * yp * yp -
        ry * ry * xp * xp;
    const denominator = rx * rx * yp * yp + ry * ry * xp * xp;
    const factor = (largeArc === sweep ? -1 : 1) *
        Math.sqrt(Math.max(0, numerator / denominator));
    const cxp = (factor * rx * yp) / ry;
    const cyp = (-factor * ry * xp) / rx;
    const cx = cos * cxp - sin * cyp + (x0 + x1) / 2;
    const cy = sin * cxp + cos * cyp + (y0 + y1) / 2;
    const angle = (ux: number, uy: number, vx: number, vy: number): number => {
        const len = Math.hypot(ux, uy) * Math.hypot(vx, vy);
        const a = Math.acos(
            Math.min(1, Math.max(-1, (ux * vx + uy * vy) / len)),
        );
        return ux * vy - uy * vx < 0 ? -a : a;
    };
    const start = angle(1, 0, (xp - cxp) / rx, (yp - cyp) / ry);
    let delta = angle(
        (xp - cxp) / rx,
        (yp - cyp) / ry,
        (-xp - cxp) / rx,
        (-yp - cyp) / ry,
    );
    if (!sweep && delta > 0) delta -= 2 * Math.PI;
    if (sweep && delta < 0) delta += 2 * Math.PI;
    const steps = Math.ceil(Math.abs(delta) / (Math.PI / 2));
    const step = delta / steps;
    const handle = (4 / 3) * Math.tan(step / 4);
    const map = (u: number, v: number): Point => [
        cos * rx * u - sin * ry * v + cx,
        sin * rx * u + cos * ry * v + cy,
    ];
    const cubics: number[][] = [];
    let theta = start;
    for (let i = 0; i < steps; i++) {
        const c1 = map(
            Math.cos(theta) - handle * Math.sin(theta),
            Math.sin(theta) + handle * Math.cos(theta),
        );
        const next = theta + step;
        const c2 = map(
            Math.cos(next) + handle * Math.sin(next),
            Math.sin(next) - handle * Math.cos(next),
        );
        const end = map(Math.cos(next), Math.sin(next));
        cubics.push([c1[0], c1[1], c2[0], c2[1], end[0], end[1]]);
        theta = next;
    }
    return cubics;
};

/** Curve resolution. 24 chords per cubic is flat to well under a pixel at card scale. */
const CURVE_STEPS: number = 24;

/** Flatten the path into closed polygons, one per subpath. */
const flattenPath = (d: string): Point[][] => {
    const polygons: Point[][] = [];
    let points: Point[] = [];
    let x = 0;
    let y = 0;
    let startX = 0;
    let startY = 0;
    let previous = "";

    const lineTo = (px: number, py: number): void => {
        x = px;
        y = py;
        points.push([px, py]);
    };
    const cubicTo = (
        c1x: number,
        c1y: number,
        c2x: number,
        c2y: number,
        ex: number,
        ey: number,
    ): void => {
        const x0 = x;
        const y0 = y;
        for (let i = 1; i <= CURVE_STEPS; i++) {
            const t = i / CURVE_STEPS;
            const u = 1 - t;
            points.push([
                u * u * u * x0 + 3 * u * u * t * c1x + 3 * u * t * t * c2x +
                t * t * t * ex,
                u * u * u * y0 + 3 * u * u * t * c1y + 3 * u * t * t * c2y +
                t * t * t * ey,
            ]);
        }
        x = ex;
        y = ey;
    };
    const close = (): void => {
        if (points.length) {
            points.push([startX, startY]);
            polygons.push(points);
            points = [[startX, startY]];
        }
        x = startX;
        y = startY;
    };

    for (const token of tokenize(d)) {
        // Implicit repeats: a bare argument list after `M` means `L` (or `l`).
        const cmd = token.cmd ??
            (previous === "M" ? "L" : previous === "m" ? "l" : previous);
        const args = token.args;
        const relative = cmd === cmd.toLowerCase();
        const upper = cmd.toUpperCase();
        if (upper === "Z") {
            close();
            previous = cmd;
            continue;
        }
        let i = 0;
        let first = true;
        while (i < args.length) {
            const ox = relative ? x : 0;
            const oy = relative ? y : 0;
            switch (upper) {
                case "M": {
                    const px = args[i] + ox;
                    const py = args[i + 1] + oy;
                    if (first) {
                        if (points.length > 1) polygons.push(points);
                        points = [[px, py]];
                        startX = px;
                        startY = py;
                        x = px;
                        y = py;
                    } else {
                        lineTo(px, py);
                    }
                    i += 2;
                    break;
                }
                case "L":
                    lineTo(args[i] + ox, args[i + 1] + oy);
                    i += 2;
                    break;
                case "H":
                    lineTo(args[i] + ox, y);
                    i += 1;
                    break;
                case "V":
                    lineTo(x, args[i] + oy);
                    i += 1;
                    break;
                case "C":
                    cubicTo(
                        args[i] + ox,
                        args[i + 1] + oy,
                        args[i + 2] + ox,
                        args[i + 3] + oy,
                        args[i + 4] + ox,
                        args[i + 5] + oy,
                    );
                    i += 6;
                    break;
                case "Q": {
                    const qx = args[i] + ox;
                    const qy = args[i + 1] + oy;
                    const ex = args[i + 2] + ox;
                    const ey = args[i + 3] + oy;
                    cubicTo(
                        x + (2 / 3) * (qx - x),
                        y + (2 / 3) * (qy - y),
                        ex + (2 / 3) * (qx - ex),
                        ey + (2 / 3) * (qy - ey),
                        ex,
                        ey,
                    );
                    i += 4;
                    break;
                }
                case "A": {
                    const ex = args[i + 5] + ox;
                    const ey = args[i + 6] + oy;
                    for (
                        const c of arcToCubics(
                            [x, y],
                            args[i],
                            args[i + 1],
                            args[i + 2],
                            args[i + 3],
                            args[i + 4],
                            [ex, ey],
                        )
                    ) cubicTo(c[0], c[1], c[2], c[3], c[4], c[5]);
                    x = ex;
                    y = ey;
                    i += 7;
                    break;
                }
                default:
                    throw new Error(`og: unsupported path command "${cmd}"`);
            }
            first = false;
        }
        previous = cmd;
    }
    if (points.length > 1) polygons.push(points);
    return polygons;
};

/* -------------------------------------------------------------------------- */
/* Scanline fill                                                              */
/* -------------------------------------------------------------------------- */

/** Vertical sub-samples per pixel. Horizontal coverage is exact. */
const SUBSAMPLES: number = 4;

/**
 * Nonzero-winding fill into a coverage buffer, positioned by `scale` + offsets.
 * Straight scanline fill: each sub-row collects edge crossings, sorts them and
 * adds the covered span, so no per-pixel point-in-polygon work is needed.
 */
const fill = (
    polygons: Point[][],
    width: number,
    height: number,
    scale: number,
    offsetX: number,
    offsetY: number,
): Float32Array => {
    const coverage = new Float32Array(width * height);
    const edges: number[][] = [];
    for (const polygon of polygons) {
        for (let i = 0; i < polygon.length - 1; i++) {
            const [x0, y0] = polygon[i];
            const [x1, y1] = polygon[i + 1];
            const ya = y0 * scale + offsetY;
            const yb = y1 * scale + offsetY;
            if (ya === yb) continue;
            edges.push([x0 * scale + offsetX, ya, x1 * scale + offsetX, yb]);
        }
    }
    const row = new Float32Array(width + 1);
    const crossings: Array<[number, number]> = [];
    for (let y = 0; y < height; y++) {
        row.fill(0);
        for (let s = 0; s < SUBSAMPLES; s++) {
            const scan = y + (s + 0.5) / SUBSAMPLES;
            crossings.length = 0;
            for (const [x0, y0, x1, y1] of edges) {
                if ((y0 <= scan && y1 > scan) || (y1 <= scan && y0 > scan)) {
                    crossings.push([
                        x0 + ((scan - y0) / (y1 - y0)) * (x1 - x0),
                        y1 > y0 ? 1 : -1,
                    ]);
                }
            }
            if (crossings.length < 2) continue;
            crossings.sort((a, b) => a[0] - b[0]);
            let winding = 0;
            for (let i = 0; i < crossings.length - 1; i++) {
                winding += crossings[i][1];
                if (winding === 0) continue;
                let from = crossings[i][0];
                let to = crossings[i + 1][0];
                if (to <= 0 || from >= width) continue;
                from = Math.max(0, from);
                to = Math.min(width, to);
                const first = Math.floor(from);
                const last = Math.floor(to);
                if (first === last) {
                    row[first] += (to - from) / SUBSAMPLES;
                    continue;
                }
                row[first] += (first + 1 - from) / SUBSAMPLES;
                for (let px = first + 1; px < last; px++) {
                    row[px] += 1 / SUBSAMPLES;
                }
                row[last] += (to - last) / SUBSAMPLES;
            }
        }
        const base = y * width;
        for (let x = 0; x < width; x++) {
            coverage[base + x] = Math.min(1, row[x]);
        }
    }
    return coverage;
};

/* -------------------------------------------------------------------------- */
/* PNG                                                                        */
/* -------------------------------------------------------------------------- */

const crcTable: Uint32Array = (() => {
    const table = new Uint32Array(256);
    for (let n = 0; n < 256; n++) {
        let c = n;
        for (let k = 0; k < 8; k++) {
            c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
        }
        table[n] = c >>> 0;
    }
    return table;
})();

const crc32 = (bytes: Uint8Array): number => {
    let c = 0xffffffff;
    for (const byte of bytes) c = crcTable[(c ^ byte) & 0xff] ^ (c >>> 8);
    return (c ^ 0xffffffff) >>> 0;
};

const chunk = (type: string, data: Uint8Array): Uint8Array => {
    const out = new Uint8Array(12 + data.length);
    const view = new DataView(out.buffer);
    view.setUint32(0, data.length);
    for (let i = 0; i < 4; i++) out[4 + i] = type.charCodeAt(i);
    out.set(data, 8);
    view.setUint32(8 + data.length, crc32(out.subarray(4, 8 + data.length)));
    return out;
};

/** 8-bit truecolour PNG; the card is opaque, so no alpha channel is emitted. */
const encodePng = async (
    rgb: Uint8Array,
    width: number,
    height: number,
): Promise<Uint8Array> => {
    const header = new Uint8Array(13);
    const headerView = new DataView(header.buffer);
    headerView.setUint32(0, width);
    headerView.setUint32(4, height);
    header[8] = 8; // bit depth
    header[9] = 2; // colour type: truecolour
    // 10..12: deflate, adaptive filtering, no interlace — all zero.

    const stride = width * 3;
    const raw = new Uint8Array((stride + 1) * height);
    for (let y = 0; y < height; y++) {
        const dst = y * (stride + 1);
        const src = y * stride;
        // "Sub" is what a mostly flat card wants: long runs collapse to zeros.
        raw[dst] = 1;
        for (let i = 0; i < stride; i++) {
            raw[dst + 1 + i] =
                (rgb[src + i] - (i >= 3 ? rgb[src + i - 3] : 0)) & 0xff;
        }
    }
    // `CompressionStream` is the platform zlib, not a dependency; the wrapper
    // matters, PNG expects the zlib stream that "deflate" emits.
    const deflated = new Uint8Array(
        await new Response(
            new Blob([raw]).stream().pipeThrough(
                new CompressionStream("deflate"),
            ),
        ).arrayBuffer(),
    );

    const parts = [
        new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
        chunk("IHDR", header),
        chunk("IDAT", deflated),
        chunk("IEND", new Uint8Array(0)),
    ];
    const out = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
    let offset = 0;
    for (const part of parts) {
        out.set(part, offset);
        offset += part.length;
    }
    return out;
};

/* -------------------------------------------------------------------------- */
/* Card                                                                       */
/* -------------------------------------------------------------------------- */

const boundsOf = (polygons: Point[][]): [number, number, number, number] => {
    let minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity;
    for (const polygon of polygons) {
        for (const [x, y] of polygon) {
            if (x < minX) minX = x;
            if (x > maxX) maxX = x;
            if (y < minY) minY = y;
            if (y > maxY) maxY = y;
        }
    }
    return [minX, minY, maxX, maxY];
};

/**
 * Render the card once per process. The mark is centred and sized by height so
 * the whole bird reads at thumbnail size. v1's cards are a hard crop of this
 * mark with every text node off-canvas, and the crop does not follow from the
 * layout source (measured against the served PNG), so pixel parity is off the
 * table; the colours, the mark and the size are not.
 */
const renderCard = async (): Promise<Uint8Array> => {
    const polygons = flattenPath(MARK);
    const [minX, minY, maxX, maxY] = boundsOf(polygons);
    const scale = MARK_HEIGHT / (maxY - minY);
    const coverage = fill(
        polygons,
        WIDTH,
        HEIGHT,
        scale,
        WIDTH / 2 - ((minX + maxX) / 2) * scale,
        HEIGHT / 2 - ((minY + maxY) / 2) * scale,
    );

    const stride = WIDTH * 3;
    const rgb = new Uint8Array(stride * HEIGHT);
    const [br, bg, bb] = BACKGROUND;
    const [ir, ig, ib] = INK;
    for (let i = 0; i < coverage.length; i++) {
        const alpha = coverage[i];
        const at = i * 3;
        rgb[at] = Math.round(br + (ir - br) * alpha);
        rgb[at + 1] = Math.round(bg + (ig - bg) * alpha);
        rgb[at + 2] = Math.round(bb + (ib - bb) * alpha);
    }
    return await encodePng(rgb, WIDTH, HEIGHT);
};

/* -------------------------------------------------------------------------- */
/* Entry points                                                               */
/* -------------------------------------------------------------------------- */

const write = (url: URL, bytes: Uint8Array): void => {
    Deno.mkdirSync(url.pathname.slice(0, url.pathname.lastIndexOf("/")), {
        recursive: true,
    });
    Deno.writeFileSync(url, bytes);
};

/**
 * Write one card per post plus the archive card. `posts` is the filtered
 * `Doc[]` from `site.ts`; anything without a `/posts/<type>/<slug>/` URL is
 * skipped. `root` exists for tests, which point it at a scratch directory.
 */
export const generateOg = async (
    posts: Doc[],
    root: URL = publicRoot,
): Promise<void> => {
    const card = await renderCard();
    write(new URL("posts/index.png", root), card);
    for (const doc of posts) {
        const path = postPath(doc);
        if (!path) continue;
        write(new URL(`posts/${path[0]}/${path[1]}/index.png`, root), card);
    }
};

if (import.meta.main) {
    const flag = Deno.args.indexOf("--out");
    const outArg = flag >= 0 ? Deno.args[flag + 1] : undefined;
    let out: URL | undefined;
    if (outArg) {
        const absolute = outArg.startsWith("/")
            ? outArg
            : `${Deno.cwd()}/${outArg}`;
        out = new URL("file:///");
        // The pathname setter percent-encodes; string concatenation would not.
        out.pathname = absolute.replace(/\/*$/, "/");
    }
    const posts = docs().filter(isPost);
    await generateOg(posts, out);
    console.log(`og: ${posts.length + 1} cards at ${out ?? publicRoot}`);
}
