import type { SupabaseClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";
import { evaluateNight } from "../_shared/curfew.ts";
import {
  resolveActiveDestination,
  type DestinationOverride,
  type HomeLocationRecord,
} from "../_shared/destination.ts";
import { haversineMeters } from "../_shared/geo.ts";
import { parentIds, pushToUsers } from "../_shared/notify.ts";
import {
  resolveCaregiverRoute,
  type CaregiverRecord,
  type CaregiverRouteRecord,
} from "../_shared/routing.ts";
import { nightDateFor } from "../_shared/time.ts";
import { placeVoiceCall, type CallStatusLookup } from "../_shared/twilio.ts";
import {
  confirmPendingVoiceRecoveries,
  placeRecoveredRetries,
} from "../_shared/voice_recovery.ts";
import type { NightStatus, ParentCallOutcome, TeenNightSnapshot } from "../_shared/types.ts";

function requireRead<T>(
  result: { data: T; error: { message?: string } | null },
  label: string,
): T {
  if (result.error) {
    throw new Error(result.error.message ?? `${label} failed`);
  }
  return result.data;
}

function clock(value: string): string {
  return value.slice(0, 5);
}

function mapHome(row: Record<string, unknown>): HomeLocationRecord {
  return {
    id: String(row.id),
    label: String(row.label ?? "Home"),
    address: (row.address as string | null) ?? null,
    lat: Number(row.lat),
    lng: Number(row.lng),
    radiusM: Number(row.radius_m ?? 150),
    isPrimary: Boolean(row.is_primary),
  };
}

export async function loadSnapshot(
  admin: SupabaseClient,
  teenId: string,
  now: Date,
): Promise<{
  snapshot: TeenNightSnapshot;
  familyId: string;
  nightId: string | null;
  teenName: string;
  destinationLabel: string;
  route: ReturnType<typeof resolveCaregiverRoute>;
} | null> {
  const teen = requireRead(
    await admin.from("teens").select("*").eq("user_id", teenId).maybeSingle(),
    "teen lookup",
  );
  if (!teen) return null;
  const family = requireRead(
    await admin.from("families").select("*").eq("id", teen.family_id).single(),
    "family lookup",
  );
  if (!family?.home_lat || !family?.home_lng) return null;
  const profile = requireRead(
    await admin.from("profiles").select("display_name").eq("id", teenId).maybeSingle(),
    "profile lookup",
  );

  const nightDate = nightDateFor(now, family.timezone);
  const override = requireRead(
    await admin
      .from("curfew_overrides")
      .select("night_date, curfew_time")
      .eq("teen_id", teenId)
      .eq("night_date", nightDate)
      .maybeSingle(),
    "curfew override lookup",
  );

  let night = requireRead(
    await admin
      .from("nights")
      .select("*")
      .eq("teen_id", teenId)
      .eq("night_date", nightDate)
      .maybeSingle(),
    "night lookup",
  );

  const heartbeat = requireRead(
    await admin
      .from("heartbeats")
      .select("*")
      .eq("teen_id", teenId)
      .order("recorded_at", { ascending: false })
      .limit(1)
      .maybeSingle(),
    "heartbeat lookup",
  );

  const escalation = night
    ? requireRead(
      await admin.from("escalations").select("*").eq("night_id", night.id).maybeSingle(),
      "escalation lookup",
    )
    : null;

  const homeRows = requireRead(
    await admin
      .from("home_locations")
      .select("*")
      .eq("family_id", family.id),
    "home lookup",
  );
  const homes = (homeRows ?? []).map((row) => mapHome(row as Record<string, unknown>));
  const primaryHome = homes.find((home) => home.isPrimary) ?? {
    id: family.id,
    label: "Primary Home",
    address: family.home_address ?? null,
    lat: family.home_lat,
    lng: family.home_lng,
    radiusM: family.geofence_radius_m,
    isPrimary: true,
  };
  const defaultHome = teen.default_home_location_id
    ? homes.find((home) => home.id === teen.default_home_location_id) ?? null
    : null;
  const destinationOverride: DestinationOverride | null = night
    ? {
      label: night.override_destination_label ?? null,
      address: night.override_destination_address ?? null,
      lat: night.override_lat ?? null,
      lng: night.override_lng ?? null,
      radiusM: night.override_radius_m ?? null,
      expiresAt: night.override_expires_at ? new Date(night.override_expires_at) : null,
    }
    : null;
  const destination = resolveActiveDestination({
    now,
    override: destinationOverride,
    defaultHome,
    primaryHome,
  });

  const caregiverRows = requireRead(
    await admin
      .from("caregivers")
      .select("*")
      .eq("family_id", family.id),
    "caregiver lookup",
  );
  const caregivers: CaregiverRecord[] = (caregiverRows ?? []).map((row) => ({
    id: row.id,
    userId: row.user_id ?? null,
    displayName: row.display_name,
    role: row.role,
    phoneE164: row.phone_e164 ?? null,
    alertEnabled: row.alert_enabled !== false,
  }));
  const routeRows = requireRead(
    await admin
      .from("teen_caregiver_routes")
      .select("*")
      .eq("teen_id", teenId),
    "route lookup",
  );
  const routes: CaregiverRouteRecord[] = (routeRows ?? []).map((row) => ({
    teenId: row.teen_id,
    homeLocationId: row.home_location_id ?? null,
    parent1CaregiverId: row.parent1_caregiver_id ?? null,
    parent2CaregiverId: row.parent2_caregiver_id ?? null,
  }));
  const parents = await parentIds(admin, family.id);
  const householdParent1 = caregivers.find((c) => c.userId && c.userId === parents.find((p) => p.parent_slot === 1)?.user_id) ??
    (parents.find((p) => p.parent_slot === 1)
      ? {
        id: parents.find((p) => p.parent_slot === 1)!.user_id,
        userId: parents.find((p) => p.parent_slot === 1)!.user_id,
        displayName: "Parent 1",
        role: "Parent",
        phoneE164: parents.find((p) => p.parent_slot === 1)!.phone_e164,
        alertEnabled: true,
      }
      : null);
  const householdParent2 = caregivers.find((c) => c.userId && c.userId === parents.find((p) => p.parent_slot === 2)?.user_id) ??
    (parents.find((p) => p.parent_slot === 2)
      ? {
        id: parents.find((p) => p.parent_slot === 2)!.user_id,
        userId: parents.find((p) => p.parent_slot === 2)!.user_id,
        displayName: "Parent 2",
        role: "Parent",
        phoneE164: parents.find((p) => p.parent_slot === 2)!.phone_e164,
        alertEnabled: true,
      }
      : null);
  const route = resolveCaregiverRoute({
    teenId,
    homeLocationId: destination.homeLocationId,
    routes,
    caregivers,
    householdParent1,
    householdParent2,
  });

  const priorStatus = (night?.status ?? null) as NightStatus | null;
  const snapshot: TeenNightSnapshot = {
    now,
    timezone: family.timezone,
    weeknightCurfew: clock(teen.weeknight_curfew),
    weekendCurfew: clock(teen.weekend_curfew),
    override: override
      ? { nightDate: override.night_date, curfew: clock(override.curfew_time) }
      : null,
    extensionMinutes: night?.extension_minutes ?? 0,
    home: {
      lat: destination.lat,
      lng: destination.lng,
      radiusM: destination.radiusM,
    },
    graceMinutes: family.grace_minutes,
    location: heartbeat?.lat != null && heartbeat?.lng != null
      ? {
        lat: heartbeat.lat,
        lng: heartbeat.lng,
        heading: heartbeat.heading,
        speedMps: heartbeat.speed_mps,
        recordedAt: new Date(heartbeat.recorded_at),
        previous: heartbeat.previous_lat != null && heartbeat.previous_lng != null
          ? { lat: heartbeat.previous_lat, lng: heartbeat.previous_lng }
          : null,
      }
      : null,
    batteryPercent: heartbeat?.battery_percent ?? null,
    locationEnabled: heartbeat?.location_enabled ?? true,
    lastHeartbeatAt: heartbeat ? new Date(heartbeat.recorded_at) : null,
    arrivedAt: night?.arrived_at ? new Date(night.arrived_at) : null,
    nudgeSentAt: night?.nudge_sent_at ? new Date(night.nudge_sent_at) : null,
    offlineWarningSentAt: night?.offline_warning_sent_at
      ? new Date(night.offline_warning_sent_at)
      : null,
    graceStartedAt: night?.grace_started_at ? new Date(night.grace_started_at) : null,
    escalation: {
      startedAt: escalation?.started_at ? new Date(escalation.started_at) : null,
      pushSentAt: escalation?.push_sent_at ? new Date(escalation.push_sent_at) : null,
      parent1CallAt: escalation?.parent1_call_at ? new Date(escalation.parent1_call_at) : null,
      parent2CallAt: escalation?.parent2_call_at ? new Date(escalation.parent2_call_at) : null,
      acknowledgedAt: escalation?.acknowledged_at ? new Date(escalation.acknowledged_at) : null,
      parent1CallOutcome: (escalation?.parent1_call_outcome ?? null) as ParentCallOutcome,
      parent2CallOutcome: (escalation?.parent2_call_outcome ?? null) as ParentCallOutcome,
    },
    alertOnLeaveAfterArrival: teen.alert_on_leave_after_arrival !== false,
    leftAfterArrivalAt: night?.left_after_arrival_at ? new Date(night.left_after_arrival_at) : null,
    priorArrivedStatus: priorStatus === "arrived_on_time" ||
        priorStatus === "arrived_during_grace" ||
        priorStatus === "arrived_late"
      ? priorStatus
      : null,
  };

  return {
    snapshot,
    familyId: family.id,
    nightId: night?.id ?? null,
    teenName: profile?.display_name || "Your teen",
    destinationLabel: destination.label,
    route,
  };
}

async function ensureNight(
  admin: SupabaseClient,
  teenId: string,
  familyId: string,
  nightDate: string,
  curfewAt: Date,
  nightId: string | null,
): Promise<string> {
  if (nightId) return nightId;
  const inserted = await admin.from("nights").insert({
    teen_id: teenId,
    family_id: familyId,
    night_date: nightDate,
    effective_curfew_at: curfewAt.toISOString(),
  }).select("id").single();
  if (inserted.error || !inserted.data?.id) {
    throw new Error(inserted.error?.message ?? "night insert failed");
  }
  return inserted.data.id;
}

export async function evaluateAndPersist(
  admin: SupabaseClient,
  teenId: string,
  now: Date,
  deps?: { lookupCallStatus?: CallStatusLookup; placeCall?: typeof placeVoiceCall },
) {
  let loaded = await loadSnapshot(admin, teenId, now);
  if (!loaded) return null;
  let evaluation = evaluateNight(loaded.snapshot);
  const nightId = await ensureNight(
    admin,
    teenId,
    loaded.familyId,
    evaluation.nightDate,
    evaluation.effectiveCurfewAt,
    loaded.nightId,
  );
  const stale = await admin.rpc("recover_stale_voice_dispatches", { p_night_id: nightId });
  if (stale.error) {
    throw new Error(stale.error.message ?? "stale voice dispatch recovery failed");
  }
  const work = await admin.rpc("recover_voice_call_work", { p_night_id: nightId });
  if (work.error) {
    throw new Error(work.error.message ?? "voice call recovery failed");
  }
  const pending = Array.isArray(work.data?.pending_confirmations) ? work.data.pending_confirmations : [];
  const confirmedRetries = await confirmPendingVoiceRecoveries({
    admin,
    nightId,
    pending,
    lookupCallStatus: deps?.lookupCallStatus,
  });
  const recoveredRetries = [
    ...(Array.isArray(work.data?.retries) ? work.data.retries : []),
    ...confirmedRetries,
  ];
  await placeRecoveredRetries({
    admin,
    nightId,
    retries: recoveredRetries,
    placeCall: deps?.placeCall,
  });
  const recovered = await loadSnapshot(admin, teenId, now);
  if (recovered) {
    loaded = recovered;
    evaluation = evaluateNight(loaded.snapshot);
  }

  const routedPushIds = [loaded.route.parent1?.userId, loaded.route.parent2?.userId]
    .filter((id): id is string => Boolean(id));
  const parents = await parentIds(admin, loaded.familyId);
  const parentUserIds = routedPushIds.length > 0
    ? routedPushIds
    : parents.map((p) => p.user_id);

  for (const action of evaluation.actions) {
    if (action.type === "send_teen_nudge") {
      await admin.from("nights").update({
        nudge_sent_at: now.toISOString(),
        status: "nudge_sent",
        effective_curfew_at: evaluation.effectiveCurfewAt.toISOString(),
      }).eq("id", nightId);
      await pushToUsers(admin, [teenId], {
        title: "15 min until curfew",
        body: "Head home or request a 15-min extension.",
        category: "CURFEW_NUDGE",
        interruptionLevel: "time-sensitive",
      });
    }

    if (action.type === "send_offline_warning") {
      await admin.from("nights").update({
        offline_warning_sent_at: now.toISOString(),
      }).eq("id", nightId);
      await pushToUsers(admin, parentUserIds, {
        title: "Check in before bedtime",
        body: `${loaded.teenName}: ${action.reason}`,
        category: "OFFLINE_WARNING",
        interruptionLevel: "time-sensitive",
      });
    }

    if (action.type === "log_quiet_arrival" || action.type === "log_grace_arrival") {
      await admin.from("nights").update({
        arrived_at: now.toISOString(),
        status: evaluation.nextStatus,
        quiet_arrival: true,
      }).eq("id", nightId);
      const teen = requireRead(
        await admin.from("teens").select("on_time_streak").eq("user_id", teenId).single(),
        "streak lookup",
      );
      await admin.from("teens").update({
        on_time_streak: (teen?.on_time_streak ?? 0) + 1,
      }).eq("user_id", teenId);
    }

    if (action.type === "log_late_arrival") {
      await admin.from("nights").update({
        arrived_at: now.toISOString(),
        status: "arrived_late",
        quiet_arrival: false,
      }).eq("id", nightId);
      await admin.from("teens").update({ on_time_streak: 0 }).eq("user_id", teenId);
    }

    if (action.type === "start_grace") {
      await admin.from("nights").update({
        grace_started_at: now.toISOString(),
        status: "grace_hold",
      }).eq("id", nightId);
    }

    if (action.type === "start_escalation_push" || action.type === "start_leave_after_arrival") {
      const leave = action.type === "start_leave_after_arrival";
      await admin.from("nights").update(
        leave
          ? {
            status: "left_after_arrival",
            left_after_arrival_at: now.toISOString(),
          }
          : { status: "escalating" },
      ).eq("id", nightId);
      await admin.from("escalations").upsert({
        night_id: nightId,
        started_at: now.toISOString(),
        push_sent_at: now.toISOString(),
      });
      if (leave) {
        await admin.from("alert_events").insert({
          night_id: nightId,
          teen_id: teenId,
          event_type: "left_after_arrival",
          detail: action.reason,
        });
      }
      const distance = evaluation.distanceM != null
        ? `${(evaluation.distanceM / 1609.344).toFixed(1)} miles from ${loaded.destinationLabel}`
        : "location unknown";
      await pushToUsers(admin, parentUserIds, {
        title: leave
          ? `${loaded.teenName} left home after arriving`
          : `${loaded.teenName} missed curfew`,
        body: `Last known: ${distance}. Tap I'm Awake to acknowledge.`,
        category: leave ? "LEFT_AFTER_ARRIVAL" : "CURFEW_MISSED",
        interruptionLevel: "time-sensitive",
        data: { night_id: nightId },
      });
    }

    if (action.type === "call_parent1" || action.type === "call_parent2") {
      const slot = action.type === "call_parent1" ? 1 : 2;
      if (slot === 2) {
        const escalation = requireRead(
          await admin
            .from("escalations")
            .select("parent1_retry_open, acknowledged_at")
            .eq("night_id", nightId)
            .maybeSingle(),
          "parent 2 escalation lookup",
        );
        if (escalation?.parent1_retry_open || escalation?.acknowledged_at) continue;
      }
      const caregiver = slot === 1 ? loaded.route.parent1 : loaded.route.parent2;
      const parent = parents.find((p) => p.parent_slot === slot) ?? parents[slot - 1];
      const phone = caregiver?.phoneE164 ?? parent?.phone_e164 ?? null;
      let sid: string | null = null;
      let claimed = false;
      let beginReason = "";
      if (phone) {
        const begun = await admin.rpc("begin_voice_attempt", {
          p_night_id: nightId,
          p_parent_slot: slot,
          p_attempt: 1,
          p_called_to: phone,
        });
        if (begun.error) {
          throw new Error(begun.error.message ?? "begin_voice_attempt failed");
        }
        claimed = Boolean(begun.data?.claimed);
        beginReason = String(begun.data?.reason ?? "");
        const dispatchToken = begun.data?.dispatch_token ? String(begun.data.dispatch_token) : null;
        if (claimed) {
          const nightAck = requireRead(
            await admin.from("nights").select("status").eq("id", nightId).maybeSingle(),
            "pre-dispatch night acknowledgement lookup",
          );
          const escalationAck = requireRead(
            await admin
              .from("escalations")
              .select("acknowledged_at, parent1_retry_open")
              .eq("night_id", nightId)
              .maybeSingle(),
            "pre-dispatch escalation acknowledgement lookup",
          );
          const parent1StillActive = slot === 2 && Boolean(escalationAck?.parent1_retry_open);
          if (parent1StillActive) {
            claimed = false;
            beginReason = "parent1_retry_active";
            await admin.rpc("fail_voice_dispatch", {
              p_night_id: nightId,
              p_parent_slot: slot,
              p_attempt: 1,
              p_dispatch_token: dispatchToken,
            });
          } else if (nightAck?.status === "acknowledged" || escalationAck?.acknowledged_at) {
            await admin.rpc("fail_voice_dispatch", {
              p_night_id: nightId,
              p_parent_slot: slot,
              p_attempt: 1,
              p_dispatch_token: dispatchToken,
            });
          } else {
            try {
              sid = await (deps?.placeCall ?? placeVoiceCall)({
                to: phone,
                nightId,
                parentSlot: slot,
                attempt: 1,
                machineDetection: true,
              });
            } catch {
              sid = null;
            }
            if (sid) {
              const bound = await admin.rpc("bind_voice_call_sid", {
                p_night_id: nightId,
                p_parent_slot: slot,
                p_attempt: 1,
                p_call_sid: sid,
              });
              if (bound.error || bound.data?.ok === false) {
                console.error("initial CallSid bind failed", bound.error ?? bound.data);
              }
            } else {
              await admin.rpc("fail_voice_dispatch", {
                p_night_id: nightId,
                p_parent_slot: slot,
                p_attempt: 1,
                p_dispatch_token: dispatchToken,
              });
            }
          }
        }
      }
      // A refused Parent 2 claim must not stamp parent2_call_at, or Parent 1
      // retries would be closed while Parent 2 never actually started.
      const parent2Blocked = slot === 2 && !claimed && (
        beginReason === "parent1_retry_active" ||
        beginReason === "acknowledged" ||
        beginReason === "sequence_closed"
      );
      if (!parent2Blocked) {
        const patch = slot === 1
          ? { parent1_call_at: now.toISOString() }
          : { parent2_call_at: now.toISOString() };
        await admin.from("escalations").upsert({ night_id: nightId, ...patch });
      }
    }

    if (action.type === "stop_escalation") {
      await admin.from("escalations").upsert({
        night_id: nightId,
        acknowledged_at: now.toISOString(),
        parent1_retry_open: false,
        parent2_retry_open: false,
      });
    }
  }

  if (evaluation.actions.length === 0) {
    await admin.from("nights").update({
      status: evaluation.nextStatus,
      effective_curfew_at: evaluation.effectiveCurfewAt.toISOString(),
    }).eq("id", nightId);
  }

  return {
    ...evaluation,
    nightId,
    destinationLabel: loaded.destinationLabel,
    parent1: loaded.route.parent1?.displayName ?? null,
    parent2: loaded.route.parent2?.displayName ?? null,
    distanceMiles: evaluation.distanceM != null
      ? Number((evaluation.distanceM / 1609.344).toFixed(2))
      : null,
    homeDistanceM: loaded.snapshot.location
      ? haversineMeters(loaded.snapshot.location, loaded.snapshot.home)
      : null,
  };
}
