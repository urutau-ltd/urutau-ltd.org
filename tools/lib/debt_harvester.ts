import { escape } from "@std/regexp/escape";

// Shared with tools/urutau_mcp.ts and tools/debt_harvester.ts.
export const SKIPPED_DIRS: string[] = [
    "node_modules",
    ".git",
    "output",
    "public",
    "vendor",
    "_cache",
    ".opencode",
];

export const buildSkipPattern = (dir: string): RegExp =>
    new RegExp(`(/|\\\\)${escape(dir)}(/|\\\\|$)`);

// Should work for "#" and "//" debt comments.
// DEBT: Make this work for multilined JS/TS Comments (*)
export const DEBT_REGEX: RegExp = /(?:#|\/\/)\s*DEBT:\s*(.+)$/i;

/** One `DEBT:` comment after parsing, before it is tied to file and line. */
export interface ParsedDebt {
    reason: string;
    ceiling?: string;
    upgrade?: string;
    hasTrigger: boolean;
}

/** A parsed marker tied to its source file and line. */
export interface DebtEntry extends ParsedDebt {
    file: string;
    line: number;
}

/**
 * Parse a DEBT comment's raw text to extract reason, ceiling, upgrade, and trigger status.
 *
 * Pattern: "<what was simplified>. ceiling: <limit>. upgrade: <trigger>"
 *
 * @param rawComment - The matched comment text (without DEBT: prefix)
 * @returns Parsed metadata with reason, optional ceiling/upgrade, and hasTrigger flag
 */
export const parseDebtComment = (rawComment: string): ParsedDebt => {
    const upgrade = rawComment.match(/upgrade:\s*([^.]+)/i)?.[1].trim();
    const ceiling = rawComment.match(/ceiling:\s*([^.]+)/i)?.[1].trim();
    const reason = rawComment
        .replace(/ceiling:\s*[^.]+\.?/i, "")
        .replace(/upgrade:\s*[^.]+\.?/i, "")
        .trim();

    return {
        reason,
        ceiling,
        upgrade,
        hasTrigger: Boolean(upgrade),
    };
};
