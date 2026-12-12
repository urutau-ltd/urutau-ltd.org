/**
 * Shared shapes for the debt harvester. Parsed entries carry the fields that
 * `parseDebtComment` returns.
 */
export interface DebtEntry {
    file: string;
    line: number;
    reason: string;
    ceiling?: string;
    upgrade?: string;
    hasTrigger: boolean;
}

/** One `DEBT:` comment after parsing, before it is tied to file and line. */
export interface ParsedDebt {
    reason: string;
    ceiling?: string;
    upgrade?: string;
    hasTrigger: boolean;
}
