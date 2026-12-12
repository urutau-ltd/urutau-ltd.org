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
