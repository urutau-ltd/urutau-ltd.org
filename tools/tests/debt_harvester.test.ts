import { assert, assertEquals } from "@std/assert";
import type { ParsedDebt } from "$urutau/types";
import {
    buildSkipPattern,
    parseDebtComment,
} from "$urutau/lib/debt_harvester.ts";

Deno.test("buildSkipPattern escapes dir names so '.' isn't a wildcard", (): void => {
    const re = buildSkipPattern(".opencode");
    assert(re.test("/some/.opencode/file.ts"));
    assert(!re.test("/some/Xopencode/file.ts"));
});

Deno.test("parseDebtComment - simple reason only", (): void => {
    const result: ParsedDebt = parseDebtComment("just a simple reason");
    assertEquals(result.reason, "just a simple reason");
    assertEquals(result.ceiling, undefined);
    assertEquals(result.upgrade, undefined);
    assertEquals(result.hasTrigger, false);
});

Deno.test("parseDebtComment - with ceiling", (): void => {
    const result: ParsedDebt = parseDebtComment(
        "Add caching. ceiling: 1000 items",
    );
    assertEquals(result.reason, "Add caching.");
    assertEquals(result.ceiling, "1000 items");
    assertEquals(result.upgrade, undefined);
    assertEquals(result.hasTrigger, false);
});

Deno.test("parseDebtComment - with upgrade", (): void => {
    const result: ParsedDebt = parseDebtComment(
        "Global lock inefficient. upgrade: per-account locking",
    );
    assertEquals(result.reason, "Global lock inefficient.");
    assertEquals(result.upgrade, "per-account locking");
    assertEquals(result.ceiling, undefined);
    assertEquals(result.hasTrigger, true);
});

Deno.test("parseDebtComment - with both ceiling and upgrade", (): void => {
    const result: ParsedDebt = parseDebtComment(
        "Naive O(n²) scan. ceiling: 10k items. upgrade: optimize when dataset grows",
    );
    assertEquals(result.reason, "Naive O(n²) scan.");
    assertEquals(result.ceiling, "10k items");
    assertEquals(result.upgrade, "optimize when dataset grows");
    assertEquals(result.hasTrigger, true);
});

Deno.test("parseDebtComment - upgrade: empty string means no trigger", (): void => {
    const result: ParsedDebt = parseDebtComment(
        "Something. upgrade: ",
    );
    assertEquals(result.hasTrigger, false);
});

Deno.test("parseDebtComment - case-insensitive keys", (): void => {
    const result: ParsedDebt = parseDebtComment(
        "Temp fix. CEILING: 5. UPGRADE: refactor later",
    );
    assertEquals(result.ceiling, "5");
    assertEquals(result.upgrade, "refactor later");
    assertEquals(result.hasTrigger, true);
});

Deno.test("parseDebtComment - whitespace handling", (): void => {
    const result: ParsedDebt = parseDebtComment(
        "  Reason  .  ceiling:  spaces  .  upgrade:  also spaces  ",
    );
    assertEquals(result.reason, "Reason  .");
    assertEquals(result.ceiling, "spaces");
    assertEquals(result.upgrade, "also spaces");
});
