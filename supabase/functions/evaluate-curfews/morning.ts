import type { SupabaseClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";
import {
  morningReportCopy,
  morningReportNightDate,
  normalizeMorningReportTime,
  shouldDispatchMorningReport,
  type MorningTeenRow,
} from "../_shared/morning_report.ts";
import { pushToUsers } from "../_shared/notify.ts";

export async function dispatchMorningReports(
  admin: SupabaseClient,
  now: Date,
): Promise<{ sent: number; skipped: number }> {
  const { data: families } = await admin.from("families").select("id, timezone");
  let sent = 0;
  let skipped = 0;

  for (const family of families ?? []) {
    const timeZone = family.timezone ?? "America/Los_Angeles";
    const nightDate = morningReportNightDate(now, timeZone);
    const { data: parents } = await admin
      .from("family_members")
      .select("user_id, morning_report_push_enabled, morning_report_time")
      .eq("family_id", family.id)
      .eq("role", "parent");

    const dueParents = (parents ?? []).filter((parent) =>
      shouldDispatchMorningReport(
        now,
        timeZone,
        normalizeMorningReportTime(parent.morning_report_time),
        parent.morning_report_push_enabled !== false,
      )
    );
    if (dueParents.length === 0) {
      skipped += (parents ?? []).length;
      continue;
    }

    const rows = await loadMorningRows(admin, family.id, nightDate);
    const copy = morningReportCopy(rows, timeZone);

    for (const parent of dueParents) {
      const { error } = await admin.from("morning_report_sends").insert({
        parent_id: parent.user_id,
        night_date: nightDate,
      });
      if (error) {
        skipped += 1;
        continue;
      }

      await pushToUsers(admin, [parent.user_id], {
        title: copy.title,
        body: copy.body,
        category: "morning_report",
        interruptionLevel: "active",
        data: {
          type: "morning_report",
          night_date: nightDate,
        },
      });
      sent += 1;
    }
  }

  return { sent, skipped };
}

async function loadMorningRows(
  admin: SupabaseClient,
  familyId: string,
  nightDate: string,
): Promise<MorningTeenRow[]> {
  const { data: teens } = await admin
    .from("teens")
    .select("user_id")
    .eq("family_id", familyId);
  const teenIds = (teens ?? []).map((teen) => teen.user_id);
  if (teenIds.length === 0) return [];

  const { data: profiles } = await admin
    .from("profiles")
    .select("id, display_name")
    .in("id", teenIds);
  const { data: nights } = await admin
    .from("nights")
    .select("teen_id, status, arrived_at")
    .eq("family_id", familyId)
    .eq("night_date", nightDate);

  const names = new Map((profiles ?? []).map((profile) => [profile.id, profile.display_name]));
  const nightByTeen = new Map((nights ?? []).map((night) => [night.teen_id, night]));

  return teenIds.map((teenId) => {
    const night = nightByTeen.get(teenId);
    return {
      displayName: names.get(teenId) || "Teen",
      status: night?.status ?? "pending",
      arrivedAt: night?.arrived_at ?? null,
    };
  });
}
