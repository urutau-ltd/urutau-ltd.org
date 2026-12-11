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
        interface Search {
            values(field: string, query?: string): unknown[];
            pages(query: string, sort?: string): Data[];
        }

        interface Data extends Record<string, unknown> {
            search: Search;
        }
    }
}
