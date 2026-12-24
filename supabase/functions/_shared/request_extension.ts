import { effectiveCurfewAt } from "./curfew.ts";
import { nightDateFor } from "./time.ts";
import type { TeenNightSnapshot } from "./types.ts";

export type QueryError = { message: string };

export type TeenExtensionRow = {
  user_id: string;
  family_id: string;
  weeknight_curfew: string | null;
  weekend_curfew: string | null;
};

export type NightRow = { id: string };

export type ExtensionRequestRow = {
  id: string;
  teen_id: string;
  night_id: string;
  requested_minutes: number;
  status: string;
};

export type RequestExtensionDeps = {
  now: () => Date;
  getTeen: (userId: string) => Promise<{ data: TeenExtensionRow | null; error: QueryError | null }>;
  getFamily: (familyId: string) => Promise<{ data: { timezone: string | null } | null; error: QueryError | null }>;
  getOverride: (
    teenId: string,
    nightDate: string,
  ) => Promise<{ data: { curfew_time: string | null } | null; error: QueryError | null }>;
  getNight: (
    teenId: string,
    nightDate: string,
  ) => Promise<{ data: NightRow | null; error: QueryError | null }>;
  insertNight: (row: {
    teen_id: string;
    family_id: string;
    night_date: string;
    effective_curfew_at: string;
  }) => Promise<{ data: NightRow | null; error: QueryError | null }>;
  getPendingExtension: (
    teenId: string,
    nightId: string,
  ) => Promise<{ data: ExtensionRequestRow | null; error: QueryError | null }>;
  insertExtension: (row: {
    teen_id: string;
    night_id: string;
    requested_minutes: number;
  }) => Promise<{ data: ExtensionRequestRow | null; error: QueryError | null }>;
  getDisplayName: (userId: string) => Promise<{ data: string | null; error: QueryError | null }>;
  parentUserIds: (familyId: string) => Promise<{ data: string[]; error: QueryError | null }>;
  pushParents: (userIds: string[], teenName: string, requestId: string, teenId: string) => Promise<void>;
};

export type HandlerResult = {
  status: number;
  body: Record<string, unknown>;
};

function clock(value: string | null | undefined, fallback: string): string {
  const raw = String(value ?? fallback).slice(0, 5);
  return /^\d{2}:\d{2}$/.test(raw) ? raw : fallback;
}

function dbError(error: QueryError | null, fallback: string): HandlerResult | null {
  if (!error) return null;
  return { status: 400, body: { error: error.message || fallback } };
}

export function curfewInstantForNight(input: {
  now: Date;
  timezone: string;
  weeknightCurfew: string;
  weekendCurfew: string;
  overrideClock: string | null;
}): { nightDate: string; effectiveCurfewAt: Date } {
  const nightDate = nightDateFor(input.now, input.timezone);
  const snapshot = {
    timezone: input.timezone,
    weeknightCurfew: input.weeknightCurfew,
    weekendCurfew: input.weekendCurfew,
    override: input.overrideClock
      ? { nightDate, curfew: input.overrideClock }
      : null,
    extensionMinutes: 0,
  } as Pick<
    TeenNightSnapshot,
    "timezone" | "weeknightCurfew" | "weekendCurfew" | "override" | "extensionMinutes"
  >;
  return {
    nightDate,
    effectiveCurfewAt: effectiveCurfewAt(snapshot as TeenNightSnapshot, nightDate),
  };
}

export async function handleRequestExtension(
  userId: string,
  deps: RequestExtensionDeps,
): Promise<HandlerResult> {
  const teenResult = await deps.getTeen(userId);
  const teenFailure = dbError(teenResult.error, "Could not load the teen record.");
  if (teenFailure) return teenFailure;
  const teen = teenResult.data;
  if (!teen) return { status: 403, body: { error: "Only a teen can request an extension" } };

  const familyResult = await deps.getFamily(teen.family_id);
  const familyFailure = dbError(familyResult.error, "Could not load the family record.");
  if (familyFailure) return familyFailure;
  if (!familyResult.data) {
    return { status: 400, body: { error: "Could not load the family record." } };
  }

  const timezone = familyResult.data.timezone?.trim() || "America/Los_Angeles";
  const now = deps.now();
  const nightDate = nightDateFor(now, timezone);

  const overrideResult = await deps.getOverride(userId, nightDate);
  const overrideFailure = dbError(overrideResult.error, "Could not load tonight's curfew override.");
  if (overrideFailure) return overrideFailure;

  const weeknight = clock(teen.weeknight_curfew, "22:00");
  const weekend = clock(teen.weekend_curfew, "23:30");
  const overrideClock = overrideResult.data?.curfew_time
    ? clock(overrideResult.data.curfew_time, "")
    : "";
  const computed = curfewInstantForNight({
    now,
    timezone,
    weeknightCurfew: weeknight,
    weekendCurfew: weekend,
    overrideClock: overrideClock || null,
  });

  const nightResult = await deps.getNight(userId, nightDate);
  const nightFailure = dbError(nightResult.error, "Could not load tonight's curfew.");
  if (nightFailure) return nightFailure;

  let night = nightResult.data;
  if (!night) {
    const inserted = await deps.insertNight({
      teen_id: userId,
      family_id: teen.family_id,
      night_date: nightDate,
      effective_curfew_at: computed.effectiveCurfewAt.toISOString(),
    });
    if (inserted.error || !inserted.data?.id) {
      const raced = await deps.getNight(userId, nightDate);
      const racedFailure = dbError(raced.error, "Could not create tonight's curfew.");
      if (racedFailure) return racedFailure;
      if (!raced.data?.id) {
        return {
          status: 400,
          body: { error: inserted.error?.message || "Could not create tonight's curfew." },
        };
      }
      night = raced.data;
    } else {
      night = inserted.data;
    }
  }

  if (!night?.id) {
    return { status: 400, body: { error: "Could not create tonight's curfew." } };
  }

  const pendingResult = await deps.getPendingExtension(userId, night.id);
  const pendingFailure = dbError(pendingResult.error, "Could not check for an existing extension request.");
  if (pendingFailure) return pendingFailure;
  if (pendingResult.data) {
    return {
      status: 200,
      body: { request: pendingResult.data, already_pending: true },
    };
  }

  const insertedRequest = await deps.insertExtension({
    teen_id: userId,
    night_id: night.id,
    requested_minutes: 15,
  });
  if (insertedRequest.error || !insertedRequest.data) {
    const racedPending = await deps.getPendingExtension(userId, night.id);
    if (!racedPending.error && racedPending.data) {
      return {
        status: 200,
        body: { request: racedPending.data, already_pending: true },
      };
    }
    return {
      status: 400,
      body: { error: insertedRequest.error?.message || "Could not save the extension request." },
    };
  }

  const parentsResult = await deps.parentUserIds(teen.family_id);
  const parentsFailure = dbError(parentsResult.error, "Could not load parents for the extension request.");
  if (parentsFailure) return parentsFailure;

  const profileResult = await deps.getDisplayName(userId);
  const profileFailure = dbError(profileResult.error, "Could not load the teen name.");
  if (profileFailure) return profileFailure;

  await deps.pushParents(
    parentsResult.data,
    profileResult.data?.trim() || "Your teen",
    insertedRequest.data.id,
    userId,
  );

  return { status: 200, body: { request: insertedRequest.data, already_pending: false } };
}
