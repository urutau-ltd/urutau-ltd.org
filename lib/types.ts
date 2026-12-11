/**
 * Shared shapes for the debt harvester. The Lume era had its own module; the
 * fields are the ones `parseDebtComment` returns.
 */
export interface DebtEntry {
    file: string;
    line: number;
    reason: string;
    ceiling?: string;
    upgrade?: string;
    hasTrigger: boolean;
}

/** The Lume page-data shape the taxonomy helpers still accept. */
export type Data = Record<string, unknown>;

declare global {
    namespace Lume {
        interface Data extends Record<string, unknown> {
            search?: { tags?: string[] };
        }
    }
}
