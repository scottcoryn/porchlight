import { assertEquals } from "jsr:@std/assert";
import { effectiveCurfewAt } from "../functions/_shared/curfew.ts";
import { nightDateFor, zonedLocalToUtc, zonedParts } from "../functions/_shared/time.ts";
import { baseSnapshot } from "./helpers.ts";

function wallClock(date: Date, timeZone: string): string {
  const parts = zonedParts(date, timeZone);
  return `${parts.year}-${String(parts.month).padStart(2, "0")}-${String(parts.day).padStart(2, "0")} ${String(parts.hour).padStart(2, "0")}:${String(parts.minute).padStart(2, "0")}`;
}

function deadline(nightDate: string, clock: string, timeZone: string): Date {
  return zonedLocalToUtc(nightDate, clock, timeZone);
}

Deno.test("Indianapolis 22:00 is 03:00 UTC in winter and 02:00 UTC in summer", () => {
  const winter = deadline("2026-12-24", "22:00", "America/Indianapolis");
  const summer = deadline("2026-07-15", "22:00", "America/Indianapolis");
  assertEquals(winter.toISOString(), "2026-12-25T03:00:00.000Z");
  assertEquals(summer.toISOString(), "2026-07-16T02:00:00.000Z");
  assertEquals(wallClock(winter, "America/Indianapolis"), "2026-12-24 22:00");
  assertEquals(wallClock(summer, "America/Indianapolis"), "2026-07-15 22:00");
});

Deno.test("Los Angeles, Phoenix, and UTC 22:00 resolve with IANA offsets", () => {
  assertEquals(deadline("2026-12-24", "22:00", "America/Los_Angeles").toISOString(), "2026-12-25T06:00:00.000Z");
  assertEquals(deadline("2026-07-15", "22:00", "America/Los_Angeles").toISOString(), "2026-07-16T05:00:00.000Z");
  assertEquals(deadline("2026-12-24", "22:00", "America/Phoenix").toISOString(), "2026-12-25T05:00:00.000Z");
  assertEquals(deadline("2026-07-15", "22:00", "America/Phoenix").toISOString(), "2026-07-16T05:00:00.000Z");
  assertEquals(deadline("2026-12-24", "22:00", "UTC").toISOString(), "2026-12-24T22:00:00.000Z");
});

Deno.test("DST spring-forward and fall-back nights keep a 22:00 wall-clock deadline", () => {
  const spring = deadline("2026-03-08", "22:00", "America/New_York");
  const fall = deadline("2026-11-01", "22:00", "America/New_York");
  assertEquals(spring.toISOString(), "2026-03-09T02:00:00.000Z");
  assertEquals(fall.toISOString(), "2026-11-02T03:00:00.000Z");
  assertEquals(wallClock(spring, "America/New_York"), "2026-03-08 22:00");
  assertEquals(wallClock(fall, "America/New_York"), "2026-11-01 22:00");
});

Deno.test("midnight-crossing 00:30 belongs to the next morning, unlike 22:00", () => {
  const evening = deadline("2026-12-23", "22:00", "America/Indianapolis");
  const afterMidnight = deadline("2026-12-23", "00:30", "America/Indianapolis");
  assertEquals(evening.toISOString(), "2026-12-24T03:00:00.000Z");
  assertEquals(afterMidnight.toISOString(), "2026-12-24T05:30:00.000Z");
  assertEquals(wallClock(afterMidnight, "America/Indianapolis"), "2026-12-24 00:30");
  assertEquals(nightDateFor(new Date("2026-12-24T05:30:00.000Z"), "America/Indianapolis"), "2026-12-23");
});

Deno.test("countdown from 11:29 Indianapolis agrees with the 22:00 execution instant", () => {
  const now = new Date("2026-12-24T16:29:00.000Z"); // 11:29 AM America/Indianapolis
  const curfew = effectiveCurfewAt(
    baseSnapshot({
      now,
      timezone: "America/Indianapolis",
      weeknightCurfew: "22:00",
    }),
    nightDateFor(now, "America/Indianapolis"),
  );
  assertEquals(nightDateFor(now, "America/Indianapolis"), "2026-12-24");
  assertEquals(curfew.toISOString(), "2026-12-25T03:00:00.000Z");
  assertEquals(wallClock(curfew, "America/Indianapolis"), "2026-12-24 22:00");
  assertEquals(wallClock(curfew, "America/Los_Angeles"), "2026-12-24 19:00");
  const remainingMinutes = Math.round((curfew.getTime() - now.getTime()) / 60_000);
  assertEquals(remainingMinutes, 10 * 60 + 31);
});

Deno.test("evaluateNight uses the family timezone deadline for the 15-minute nudge", () => {
  const now = new Date("2026-12-25T02:45:00.000Z"); // 21:45 America/Indianapolis
  const snapshot = baseSnapshot({
    now,
    timezone: "America/Indianapolis",
    weeknightCurfew: "22:00",
    lastHeartbeatAt: now,
  });
  const curfew = effectiveCurfewAt(snapshot, nightDateFor(now, snapshot.timezone));
  assertEquals(curfew.toISOString(), "2026-12-25T03:00:00.000Z");
  assertEquals(Math.round((curfew.getTime() - now.getTime()) / 60_000), 15);
});
