import type { EscalationState, TeenNightSnapshot } from "../functions/_shared/types.ts";

export const HOME = { lat: 37.7749, lng: -122.4194, radiusM: 150 };

/** Wednesday 23 Dec 2026, 21:50 America/Los_Angeles. */
export const WED_2150_PT = new Date("2026-12-24T05:50:00.000Z");
/** Wednesday 23 Dec 2026, 21:40 America/Los_Angeles. */
export const WED_2140_PT = new Date("2026-12-24T05:40:00.000Z");
/** Wednesday 23 Dec 2026, 22:00 America/Los_Angeles. */
export const WED_2200_PT = new Date("2026-12-24T06:00:00.000Z");
/** Wednesday 23 Dec 2026, 22:03 America/Los_Angeles. */
export const WED_2203_PT = new Date("2026-12-24T06:03:00.000Z");
/** Wednesday 23 Dec 2026, 22:05 America/Los_Angeles. */
export const WED_2205_PT = new Date("2026-12-24T06:05:00.000Z");
/** Wednesday 23 Dec 2026, 22:10 America/Los_Angeles. */
export const WED_2210_PT = new Date("2026-12-24T06:10:00.000Z");
/** Wednesday 23 Dec 2026, 21:20 America/Los_Angeles. */
export const WED_2120_PT = new Date("2026-12-24T05:20:00.000Z");
/** Wednesday 23 Dec 2026, 21:55 America/Los_Angeles. */
export const WED_2155_PT = new Date("2026-12-24T05:55:00.000Z");
/** Wednesday 23 Dec 2026, 22:25 America/Los_Angeles. */
export const WED_2225_PT = new Date("2026-12-24T06:25:00.000Z");
/** Thursday 24 Dec 2026, 01:30 America/Los_Angeles. */
export const THU_0130_PT = new Date("2026-12-24T09:30:00.000Z");

export function emptyEscalation(): EscalationState {
  return {
    startedAt: null,
    pushSentAt: null,
    parent1CallAt: null,
    parent2CallAt: null,
    acknowledgedAt: null,
    parent1CallOutcome: null,
    parent2CallOutcome: null,
  };
}

/** About 3 miles north of home, moving farther away. */
export function awayLocation(now: Date) {
  return {
    lat: 37.8199,
    lng: -122.4194,
    heading: 0,
    speedMps: 1.4,
    recordedAt: now,
    previous: { lat: 37.8149, lng: -122.4194 },
  };
}

export function homeLocation(now: Date) {
  return {
    lat: 37.77495,
    lng: -122.41945,
    heading: 180,
    speedMps: 0.2,
    recordedAt: now,
    previous: { lat: 37.776, lng: -122.4194 },
  };
}

/** About 0.7 miles north of home, moving south toward home. */
export function headingHomeLocation(now: Date) {
  return {
    lat: 37.7850,
    lng: -122.4194,
    heading: 180,
    speedMps: 1.6,
    recordedAt: now,
    previous: { lat: 37.7900, lng: -122.4194 },
  };
}

export function baseSnapshot(
  overrides: Partial<TeenNightSnapshot> = {},
): TeenNightSnapshot {
  const now = overrides.now ?? WED_2150_PT;
  return {
    now,
    timezone: "America/Los_Angeles",
    weeknightCurfew: "22:00",
    weekendCurfew: "23:30",
    override: null,
    extensionMinutes: 0,
    home: HOME,
    graceMinutes: 8,
    location: awayLocation(now),
    batteryPercent: 64,
    locationEnabled: true,
    lastHeartbeatAt: now,
    arrivedAt: null,
    nudgeSentAt: null,
    offlineWarningSentAt: null,
    graceStartedAt: null,
    escalation: emptyEscalation(),
    ...overrides,
  };
}
