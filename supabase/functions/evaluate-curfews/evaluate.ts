import type { SupabaseClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";
import { evaluateNight } from "../_shared/curfew.ts";
import { haversineMeters } from "../_shared/geo.ts";
import { parentIds, pushToUsers } from "../_shared/notify.ts";
import { nightDateFor } from "../_shared/time.ts";
import { placeVoiceCall } from "../_shared/twilio.ts";
import type { ParentCallOutcome, TeenNightSnapshot } from "../_shared/types.ts";

function clock(value: string): string {
  return value.slice(0, 5);
}

export async function loadSnapshot(
  admin: SupabaseClient,
  teenId: string,
  now: Date,
): Promise<{ snapshot: TeenNightSnapshot; familyId: string; nightId: string | null; teenName: string } | null> {
  const { data: teen } = await admin.from("teens").select("*").eq("user_id", teenId).maybeSingle();
  if (!teen) return null;
  const { data: family } = await admin.from("families").select("*").eq("id", teen.family_id).single();
  if (!family?.home_lat || !family?.home_lng) return null;
  const { data: profile } = await admin.from("profiles").select("display_name").eq("id", teenId).maybeSingle();

  const nightDate = nightDateFor(now, family.timezone);
  const { data: override } = await admin
    .from("curfew_overrides")
    .select("night_date, curfew_time")
    .eq("teen_id", teenId)
    .eq("night_date", nightDate)
    .maybeSingle();

  let { data: night } = await admin
    .from("nights")
    .select("*")
    .eq("teen_id", teenId)
    .eq("night_date", nightDate)
    .maybeSingle();

  const { data: heartbeat } = await admin
    .from("heartbeats")
    .select("*")
    .eq("teen_id", teenId)
    .order("recorded_at", { ascending: false })
    .limit(1)
    .maybeSingle();

  const { data: escalation } = night
    ? await admin.from("escalations").select("*").eq("night_id", night.id).maybeSingle()
    : { data: null };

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
      lat: family.home_lat,
      lng: family.home_lng,
      radiusM: family.geofence_radius_m,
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
  };

  return {
    snapshot,
    familyId: family.id,
    nightId: night?.id ?? null,
    teenName: profile?.display_name || "Your teen",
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
  const { data } = await admin.from("nights").insert({
    teen_id: teenId,
    family_id: familyId,
    night_date: nightDate,
    effective_curfew_at: curfewAt.toISOString(),
  }).select("id").single();
  return data!.id;
}

export async function evaluateAndPersist(
  admin: SupabaseClient,
  teenId: string,
  now: Date,
) {
  const loaded = await loadSnapshot(admin, teenId, now);
  if (!loaded) return null;
  const evaluation = evaluateNight(loaded.snapshot);
  const nightId = await ensureNight(
    admin,
    teenId,
    loaded.familyId,
    evaluation.nightDate,
    evaluation.effectiveCurfewAt,
    loaded.nightId,
  );

  const parents = await parentIds(admin, loaded.familyId);
  const parentUserIds = parents.map((p) => p.user_id);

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
      const { data: teen } = await admin.from("teens").select("on_time_streak").eq("user_id", teenId).single();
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

    if (action.type === "start_escalation_push") {
      await admin.from("nights").update({ status: "escalating" }).eq("id", nightId);
      await admin.from("escalations").upsert({
        night_id: nightId,
        started_at: now.toISOString(),
        push_sent_at: now.toISOString(),
      });
      const distance = evaluation.distanceM != null
        ? `${(evaluation.distanceM / 1609.344).toFixed(1)} miles from home`
        : "location unknown";
      await pushToUsers(admin, parentUserIds, {
        title: `${loaded.teenName} missed curfew`,
        body: `Last known: ${distance}. Tap I'm Awake to acknowledge.`,
        category: "CURFEW_MISSED",
        interruptionLevel: "time-sensitive",
        data: { night_id: nightId },
      });
    }

    if (action.type === "call_parent1" || action.type === "call_parent2") {
      const slot = action.type === "call_parent1" ? 1 : 2;
      const parent = parents.find((p) => p.parent_slot === slot) ?? parents[slot - 1];
      let sid: string | null = null;
      if (parent?.phone_e164) {
        sid = await placeVoiceCall({
          to: parent.phone_e164,
          nightId,
          parentSlot: slot,
        });
      }
      const patch = slot === 1
        ? { parent1_call_at: now.toISOString(), parent1_call_sid: sid }
        : { parent2_call_at: now.toISOString(), parent2_call_sid: sid };
      await admin.from("escalations").upsert({ night_id: nightId, ...patch });
    }

    if (action.type === "stop_escalation") {
      await admin.from("escalations").upsert({
        night_id: nightId,
        acknowledged_at: now.toISOString(),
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
    distanceMiles: evaluation.distanceM != null
      ? Number((evaluation.distanceM / 1609.344).toFixed(2))
      : null,
    homeDistanceM: loaded.snapshot.location
      ? haversineMeters(loaded.snapshot.location, loaded.snapshot.home)
      : null,
  };
}
