import { assertEquals, assert } from "jsr:@std/assert";
import { evaluateNight } from "../functions/_shared/curfew.ts";
import { haversineMeters, isHeadingHome } from "../functions/_shared/geo.ts";
import { nightDateFor } from "../functions/_shared/time.ts";
import {
  HOME,
  WED_2120_PT,
  WED_2140_PT,
  WED_2150_PT,
  WED_2200_PT,
  WED_2203_PT,
  WED_2205_PT,
  WED_2210_PT,
  awayLocation,
  baseSnapshot,
  emptyEscalation,
  headingHomeLocation,
  homeLocation,
} from "./helpers.ts";

Deno.test("night date uses the family timezone and rolls at 5am local", () => {
  assertEquals(nightDateFor(WED_2150_PT, "America/Los_Angeles"), "2026-12-23");
  const afterMidnight = new Date("2026-12-24T08:30:00.000Z"); // 00:30 PT on Dec 24
  assertEquals(nightDateFor(afterMidnight, "America/Los_Angeles"), "2026-12-23");
});

Deno.test("on-time arrival logs quietly with no parent overnight alerts", () => {
  const arrivedAt = new Date("2026-12-24T05:42:00.000Z"); // 21:42 PT
  const result = evaluateNight(
    baseSnapshot({
      now: WED_2150_PT,
      location: homeLocation(WED_2150_PT),
      arrivedAt,
    }),
  );
  assertEquals(result.nextStatus, "arrived_on_time");
  assertEquals(result.quietArrival, true);
  assertEquals(result.actions, []);
});

Deno.test("entering the home geofence before curfew emits a quiet arrival log", () => {
  const result = evaluateNight(
    baseSnapshot({
      now: WED_2150_PT,
      location: homeLocation(WED_2150_PT),
    }),
  );
  assertEquals(result.isHome, true);
  assertEquals(result.nextStatus, "arrived_on_time");
  assertEquals(result.quietArrival, true);
  assertEquals(result.actions.map((a) => a.type), ["log_quiet_arrival"]);
});

Deno.test("pre-curfew nudge fires 15 minutes before curfew when the teen is away", () => {
  const result = evaluateNight(
    baseSnapshot({
      now: WED_2150_PT,
      location: awayLocation(WED_2150_PT),
    }),
  );
  assertEquals(result.actions.map((a) => a.type), ["send_teen_nudge"]);
  assertEquals(result.nextStatus, "nudge_sent");
});

Deno.test("pre-curfew nudge does not fire earlier than 15 minutes", () => {
  const result = evaluateNight(
    baseSnapshot({
      now: WED_2140_PT,
      location: awayLocation(WED_2140_PT),
      lastHeartbeatAt: WED_2140_PT,
    }),
  );
  assertEquals(result.actions, []);
  assertEquals(result.nextStatus, "pending");
});

Deno.test("tonight override replaces the default curfew for that night only", () => {
  const result = evaluateNight(
    baseSnapshot({
      now: WED_2150_PT,
      override: { nightDate: "2026-12-23", curfew: "23:30" },
      location: awayLocation(WED_2150_PT),
    }),
  );
  assertEquals(result.actions, []);
  assertEquals(result.effectiveCurfewAt.toISOString(), "2026-12-24T07:30:00.000Z");
});

Deno.test("approved +15 extension delays the effective curfew", () => {
  const result = evaluateNight(
    baseSnapshot({
      now: WED_2200_PT,
      extensionMinutes: 15,
      nudgeSentAt: WED_2150_PT,
      location: awayLocation(WED_2200_PT),
      lastHeartbeatAt: WED_2200_PT,
    }),
  );
  assertEquals(result.effectiveCurfewAt.toISOString(), "2026-12-24T06:15:00.000Z");
  assertEquals(result.actions, []);
  assertEquals(result.nextStatus, "nudge_sent");
});

Deno.test("heading-home grace buffer holds escalation when within 1 mile and moving home", () => {
  const location = headingHomeLocation(WED_2200_PT);
  assert(haversineMeters(location, HOME) < 1609.344);
  assert(isHeadingHome(location, HOME));

  const result = evaluateNight(
    baseSnapshot({
      now: WED_2200_PT,
      nudgeSentAt: WED_2150_PT,
      location,
      lastHeartbeatAt: WED_2200_PT,
    }),
  );
  assertEquals(result.actions.map((a) => a.type), ["start_grace"]);
  assertEquals(result.nextStatus, "grace_hold");
});

Deno.test("grace window continues to hold until the configured minutes elapse", () => {
  const result = evaluateNight(
    baseSnapshot({
      now: WED_2205_PT,
      nudgeSentAt: WED_2150_PT,
      graceStartedAt: WED_2200_PT,
      location: headingHomeLocation(WED_2205_PT),
      lastHeartbeatAt: WED_2205_PT,
    }),
  );
  assertEquals(result.nextStatus, "grace_hold");
  assertEquals(result.actions, []);
});

Deno.test("arrival during grace is logged quietly and does not wake parents", () => {
  const result = evaluateNight(
    baseSnapshot({
      now: WED_2205_PT,
      nudgeSentAt: WED_2150_PT,
      graceStartedAt: WED_2200_PT,
      location: homeLocation(WED_2205_PT),
      lastHeartbeatAt: WED_2205_PT,
    }),
  );
  assertEquals(result.nextStatus, "arrived_during_grace");
  assertEquals(result.quietArrival, true);
  assertEquals(result.actions.map((a) => a.type), ["log_grace_arrival"]);
});

Deno.test("missed curfew starts a time-sensitive parent push at T+0", () => {
  const result = evaluateNight(
    baseSnapshot({
      now: WED_2200_PT,
      nudgeSentAt: WED_2150_PT,
      location: awayLocation(WED_2200_PT),
      lastHeartbeatAt: WED_2200_PT,
    }),
  );
  assertEquals(result.nextStatus, "missed");
  assertEquals(result.actions.map((a) => a.type), ["start_escalation_push"]);
});

Deno.test("unacknowledged push escalates to a Parent 1 Twilio call at T+2", () => {
  const result = evaluateNight(
    baseSnapshot({
      now: WED_2203_PT,
      nudgeSentAt: WED_2150_PT,
      location: awayLocation(WED_2203_PT),
      lastHeartbeatAt: WED_2203_PT,
      escalation: {
        ...emptyEscalation(),
        startedAt: WED_2200_PT,
        pushSentAt: WED_2200_PT,
      },
    }),
  );
  assertEquals(result.nextStatus, "escalating");
  assertEquals(result.actions.map((a) => a.type), ["call_parent1"]);
});

Deno.test("Parent 1 no-answer escalates the wake-up call to Parent 2", () => {
  const parent1CallAt = WED_2203_PT;
  const result = evaluateNight(
    baseSnapshot({
      now: WED_2205_PT,
      nudgeSentAt: WED_2150_PT,
      location: awayLocation(WED_2205_PT),
      lastHeartbeatAt: WED_2205_PT,
      escalation: {
        ...emptyEscalation(),
        startedAt: WED_2200_PT,
        pushSentAt: WED_2200_PT,
        parent1CallAt,
        parent1CallOutcome: "no_answer",
      },
    }),
  );
  assertEquals(result.actions.map((a) => a.type), ["call_parent2"]);
});

Deno.test("acknowledgement stops further escalation", () => {
  const result = evaluateNight(
    baseSnapshot({
      now: WED_2210_PT,
      nudgeSentAt: WED_2150_PT,
      location: awayLocation(WED_2210_PT),
      lastHeartbeatAt: WED_2210_PT,
      escalation: {
        ...emptyEscalation(),
        startedAt: WED_2200_PT,
        pushSentAt: WED_2200_PT,
        parent1CallAt: WED_2203_PT,
        acknowledgedAt: WED_2205_PT,
      },
    }),
  );
  assertEquals(result.nextStatus, "acknowledged");
  assertEquals(result.actions, []);
});

Deno.test("low battery while away before curfew alerts the parent", () => {
  const result = evaluateNight(
    baseSnapshot({
      now: WED_2120_PT,
      location: awayLocation(WED_2120_PT),
      lastHeartbeatAt: WED_2120_PT,
      batteryPercent: 8,
    }),
  );
  assertEquals(result.actions.map((a) => a.type), ["send_offline_warning"]);
});

Deno.test("stale heartbeat while away before curfew alerts the parent", () => {
  const stale = new Date(WED_2120_PT.getTime() - 25 * 60_000);
  const result = evaluateNight(
    baseSnapshot({
      now: WED_2120_PT,
      location: awayLocation(WED_2120_PT),
      lastHeartbeatAt: stale,
      batteryPercent: 70,
    }),
  );
  assertEquals(result.actions.map((a) => a.type), ["send_offline_warning"]);
});

Deno.test("location turned off while away before curfew alerts the parent", () => {
  const result = evaluateNight(
    baseSnapshot({
      now: WED_2120_PT,
      location: awayLocation(WED_2120_PT),
      lastHeartbeatAt: WED_2120_PT,
      locationEnabled: false,
    }),
  );
  assertEquals(result.actions.map((a) => a.type), ["send_offline_warning"]);
});

Deno.test("offline warning is not repeated once it has already been sent", () => {
  const result = evaluateNight(
    baseSnapshot({
      now: WED_2120_PT,
      location: awayLocation(WED_2120_PT),
      lastHeartbeatAt: WED_2120_PT,
      batteryPercent: 7,
      offlineWarningSentAt: WED_2120_PT,
    }),
  );
  assertEquals(result.actions, []);
});

Deno.test("grace does not start when the teen is more than 1 mile from home", () => {
  const far = {
    lat: 37.8044,
    lng: -122.2711,
    heading: 240,
    speedMps: 8,
    recordedAt: WED_2200_PT,
    previous: { lat: 37.81, lng: -122.26 },
  };
  assert(haversineMeters(far, HOME) > 1609.344);
  const result = evaluateNight(
    baseSnapshot({
      now: WED_2200_PT,
      nudgeSentAt: WED_2150_PT,
      location: far,
      lastHeartbeatAt: WED_2200_PT,
    }),
  );
  assertEquals(result.actions.map((a) => a.type), ["start_escalation_push"]);
});
