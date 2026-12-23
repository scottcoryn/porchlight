import type { SupabaseClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";
import { sendApns } from "./apns.ts";

export async function pushToUsers(
  admin: SupabaseClient,
  userIds: string[],
  payload: {
    title: string;
    body: string;
    category?: string;
    interruptionLevel?: "passive" | "active" | "time-sensitive" | "critical";
    data?: Record<string, string>;
  },
) {
  if (userIds.length === 0) return;
  const { data } = await admin
    .from("device_tokens")
    .select("token, user_id")
    .in("user_id", userIds);
  for (const row of data ?? []) {
    await sendApns(row.token, payload);
  }
}

export async function parentIds(
  admin: SupabaseClient,
  familyId: string,
): Promise<{ user_id: string; parent_slot: number | null; phone_e164: string | null }[]> {
  const { data: members } = await admin
    .from("family_members")
    .select("user_id, parent_slot")
    .eq("family_id", familyId)
    .eq("role", "parent");
  const ids = (members ?? []).map((m) => m.user_id);
  const { data: profiles } = await admin
    .from("profiles")
    .select("id, phone_e164")
    .in("id", ids);
  const phones = new Map((profiles ?? []).map((p) => [p.id, p.phone_e164]));
  return (members ?? []).map((m) => ({
    user_id: m.user_id,
    parent_slot: m.parent_slot,
    phone_e164: phones.get(m.user_id) ?? null,
  }));
}
