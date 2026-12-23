import { assertEquals } from "jsr:@std/assert";
import { evaluateNight } from "../functions/_shared/curfew.ts";
import {
  morningExpiry,
  resolveActiveDestination,
  type HomeLocationRecord,
} from "../functions/_shared/destination.ts";
import { shouldMonitorLocation } from "../functions/_shared/privacy.ts";
import { resolveCaregiverRoute } from "../functions/_shared/routing.ts";
import {
  THU_0130_PT,
  WED_2150_PT,
  WED_2155_PT,
  WED_2200_PT,
  WED_2225_PT,
  awayLocation,
  baseSnapshot,
  homeLocation,
} from "./helpers.ts";

const PRIMARY: HomeLocationRecord = {
  id: "home-primary",
  label: "Primary Home",
  address: "18 Porchlight Lane",
  lat: 37.7749,
  lng: -122.4194,
  radiusM: 150,
  isPrimary: true,
};

const MOMS: HomeLocationRecord = {
  id: "home-moms",
  label: "Mom's House",
  address: "42 Maple Street",
  lat: 37.7849,
  lng: -122.4094,
  radiusM: 150,
  isPrimary: false,
};

Deno.test("sleepover override wins over teen default home and primary home", () => {
  const resolved = resolveActiveDestination({
    now: WED_2150_PT,
    override: {
      label: "Sleepover: Jake's",
      address: "9 Oak Court",
      lat: 37.79,
      lng: -122.41,
      radiusM: 120,
      expiresAt: new Date("2026-12-24T13:00:00.000Z"),
    },
    defaultHome: MOMS,
    primaryHome: PRIMARY,
  });
  assertEquals(resolved.source, "sleepover");
  assertEquals(resolved.label, "Sleepover: Jake's");
  assertEquals(resolved.lat, 37.79);
});

Deno.test("expired sleepover falls back to the teen default home", () => {
  const resolved = resolveActiveDestination({
    now: new Date("2026-12-24T13:05:00.000Z"),
    override: {
      label: "Sleepover: Jake's",
      address: "9 Oak Court",
      lat: 37.79,
      lng: -122.41,
      radiusM: 120,
      expiresAt: new Date("2026-12-24T13:00:00.000Z"),
    },
    defaultHome: MOMS,
    primaryHome: PRIMARY,
  });
  assertEquals(resolved.source, "teen_default");
  assertEquals(resolved.label, "Mom's House");
});

Deno.test("missing teen default home falls back to the household primary home", () => {
  const resolved = resolveActiveDestination({
    now: WED_2150_PT,
    override: null,
    defaultHome: null,
    primaryHome: PRIMARY,
  });
  assertEquals(resolved.source, "primary");
  assertEquals(resolved.label, "Primary Home");
});

Deno.test("sleepover pins expire at 5am local the next morning", () => {
  const expires = morningExpiry("2026-12-23", "America/Los_Angeles");
  assertEquals(expires.toISOString(), "2026-12-24T13:00:00.000Z");
});

Deno.test("caregiver routing prefers the active home, then teen default, then household", () => {
  const caregivers = [
    { id: "scott", userId: "u-scott", displayName: "Scott", role: "Parent", phoneE164: "+15555550101", alertEnabled: true },
    { id: "stephanie", userId: "u-stephanie", displayName: "Stephanie", role: "Co-Parent", phoneE164: "+15555550102", alertEnabled: true },
    { id: "kara", userId: null, displayName: "Kara", role: "Caregiver", phoneE164: "+15555550103", alertEnabled: true },
  ];
  const routes = [
    { teenId: "jayce", homeLocationId: null, parent1CaregiverId: "scott", parent2CaregiverId: "stephanie" },
    { teenId: "jayce", homeLocationId: "home-moms", parent1CaregiverId: "kara", parent2CaregiverId: "scott" },
  ];

  const atMoms = resolveCaregiverRoute({
    teenId: "jayce",
    homeLocationId: "home-moms",
    routes,
    caregivers,
    householdParent1: caregivers[0],
    householdParent2: caregivers[1],
  });
  assertEquals(atMoms.source, "home");
  assertEquals(atMoms.parent1?.displayName, "Kara");
  assertEquals(atMoms.parent2?.displayName, "Scott");

  const atPrimary = resolveCaregiverRoute({
    teenId: "jayce",
    homeLocationId: "home-primary",
    routes,
    caregivers,
    householdParent1: caregivers[0],
    householdParent2: caregivers[1],
  });
  assertEquals(atPrimary.source, "teen_default");
  assertEquals(atPrimary.parent1?.displayName, "Scott");
  assertEquals(atPrimary.parent2?.displayName, "Stephanie");
});

Deno.test("curfew-window privacy mode stays quiet until 30 minutes before curfew", () => {
  const curfewAt = WED_2200_PT;
  assertEquals(
    shouldMonitorLocation({
      mode: "curfew_window",
      now: WED_2150_PT,
      curfewAt,
      privacyWindowMinutes: 30,
      arrivedAt: null,
      alertOnLeaveAfterArrival: true,
    }),
    true,
  );
  assertEquals(
    shouldMonitorLocation({
      mode: "curfew_window",
      now: new Date("2026-12-24T05:20:00.000Z"),
      curfewAt,
      privacyWindowMinutes: 30,
      arrivedAt: null,
      alertOnLeaveAfterArrival: true,
    }),
    false,
  );
  assertEquals(
    shouldMonitorLocation({
      mode: "always_on",
      now: new Date("2026-12-24T05:20:00.000Z"),
      curfewAt,
      privacyWindowMinutes: 30,
      arrivedAt: null,
      alertOnLeaveAfterArrival: true,
    }),
    true,
  );
});

Deno.test("privacy mode keeps monitoring after arrival when leave-after-arrival alerts are on", () => {
  assertEquals(
    shouldMonitorLocation({
      mode: "curfew_window",
      now: WED_2225_PT,
      curfewAt: WED_2200_PT,
      privacyWindowMinutes: 30,
      arrivedAt: WED_2155_PT,
      alertOnLeaveAfterArrival: true,
    }),
    true,
  );
  assertEquals(
    shouldMonitorLocation({
      mode: "curfew_window",
      now: WED_2225_PT,
      curfewAt: WED_2200_PT,
      privacyWindowMinutes: 30,
      arrivedAt: WED_2155_PT,
      alertOnLeaveAfterArrival: false,
    }),
    false,
  );
});

Deno.test("leaving home at 10:25pm after a 9:55pm arrival starts the wake-up sequence", () => {
  const result = evaluateNight(
    baseSnapshot({
      now: WED_2225_PT,
      location: awayLocation(WED_2225_PT),
      lastHeartbeatAt: WED_2225_PT,
      arrivedAt: WED_2155_PT,
      priorArrivedStatus: "arrived_on_time",
      alertOnLeaveAfterArrival: true,
    }),
  );
  assertEquals(result.isHome, false);
  assertEquals(result.nextStatus, "left_after_arrival");
  assertEquals(result.actions.map((action) => action.type), ["start_leave_after_arrival"]);
});

Deno.test("leaving home at 1:30am after arriving still wakes the parent", () => {
  const result = evaluateNight(
    baseSnapshot({
      now: THU_0130_PT,
      location: awayLocation(THU_0130_PT),
      lastHeartbeatAt: THU_0130_PT,
      arrivedAt: WED_2155_PT,
      priorArrivedStatus: "arrived_on_time",
      alertOnLeaveAfterArrival: true,
    }),
  );
  assertEquals(result.nextStatus, "left_after_arrival");
  assertEquals(result.actions.map((action) => action.type), ["start_leave_after_arrival"]);
});

Deno.test("leave-after-arrival stays quiet when the teen toggle is off", () => {
  const result = evaluateNight(
    baseSnapshot({
      now: WED_2225_PT,
      location: awayLocation(WED_2225_PT),
      lastHeartbeatAt: WED_2225_PT,
      arrivedAt: WED_2155_PT,
      priorArrivedStatus: "arrived_on_time",
      alertOnLeaveAfterArrival: false,
    }),
  );
  assertEquals(result.nextStatus, "arrived_on_time");
  assertEquals(result.actions, []);
});

Deno.test("returning home after a leave-after-arrival restores the quiet arrival", () => {
  const result = evaluateNight(
    baseSnapshot({
      now: WED_2225_PT,
      location: homeLocation(WED_2225_PT),
      lastHeartbeatAt: WED_2225_PT,
      arrivedAt: WED_2155_PT,
      priorArrivedStatus: "arrived_on_time",
      leftAfterArrivalAt: WED_2225_PT,
      escalation: {
        startedAt: WED_2225_PT,
        pushSentAt: WED_2225_PT,
        parent1CallAt: null,
        parent2CallAt: null,
        acknowledgedAt: null,
        parent1CallOutcome: null,
        parent2CallOutcome: null,
      },
    }),
  );
  assertEquals(result.nextStatus, "arrived_on_time");
  assertEquals(result.actions.map((action) => action.type), ["stop_escalation"]);
});
