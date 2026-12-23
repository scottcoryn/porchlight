import { assertEquals } from "jsr:@std/assert";
import {
  morningReportCopy,
  morningReportNightDate,
  shouldDispatchMorningReport,
} from "../functions/_shared/morning_report.ts";

const ZONE = "America/Los_Angeles";
const SEVEN_AM_PT = new Date("2026-12-24T15:00:00.000Z"); // 07:00 PT
const SIX_THIRTY_AM_PT = new Date("2026-12-24T14:30:00.000Z"); // 06:30 PT
const TWO_AM_PT = new Date("2026-12-24T10:00:00.000Z"); // 02:00 PT

Deno.test("morning report covers the night that ended at 5am", () => {
  assertEquals(morningReportNightDate(SEVEN_AM_PT, ZONE), "2026-12-23");
  assertEquals(morningReportNightDate(TWO_AM_PT, ZONE), "2026-12-23");
});

Deno.test("morning report waits until the parent delivery time and stays optional", () => {
  assertEquals(shouldDispatchMorningReport(SIX_THIRTY_AM_PT, ZONE, "07:00", true), false);
  assertEquals(shouldDispatchMorningReport(SEVEN_AM_PT, ZONE, "07:00", true), true);
  assertEquals(shouldDispatchMorningReport(SEVEN_AM_PT, ZONE, "07:00", false), false);
  assertEquals(shouldDispatchMorningReport(TWO_AM_PT, ZONE, "07:00", true), false);
});

Deno.test("all on-time arrivals use the everyone-home-safe summary", () => {
  const copy = morningReportCopy([
    { displayName: "Maya", status: "arrived_on_time", arrivedAt: "2026-12-24T05:42:00.000Z" },
    { displayName: "Noah", status: "arrived_during_grace", arrivedAt: "2026-12-24T06:48:00.000Z" },
  ], ZONE);
  assertEquals(copy.allSafe, true);
  assertEquals(copy.title, "Porchlight Morning Report");
  assertEquals(copy.body.startsWith("Everyone home safe and on time"), true);
  assertEquals(copy.body.includes("Maya"), true);
  assertEquals(copy.body.includes("Noah"), true);
});

Deno.test("mixed arrivals summarize how many teens were home on time", () => {
  const copy = morningReportCopy([
    { displayName: "Maya", status: "arrived_on_time", arrivedAt: "2026-12-24T05:42:00.000Z" },
    { displayName: "Noah", status: "arrived_late", arrivedAt: "2026-12-24T07:10:00.000Z" },
  ], ZONE);
  assertEquals(copy.allSafe, false);
  assertEquals(copy.body.startsWith("1 of 2 home on time"), true);
});
