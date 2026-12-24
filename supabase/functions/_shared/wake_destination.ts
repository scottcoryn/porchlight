import type { SupabaseClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";
import {
  resolveActiveDestination,
  type HomeLocationRecord,
} from "./destination.ts";
import { parentIds } from "./notify.ts";
import {
  resolveCaregiverRoute,
  type CaregiverRecord,
  type CaregiverRouteRecord,
} from "./routing.ts";

export async function resolveWakeCallPhone(
  admin: SupabaseClient,
  nightId: string,
  parentSlot: 1 | 2,
): Promise<string | null> {
  const { data: night } = await admin.from("nights").select("*").eq("id", nightId).maybeSingle();
  if (!night) return null;
  const { data: teen } = await admin.from("teens").select("*").eq("user_id", night.teen_id).maybeSingle();
  const { data: family } = await admin.from("families").select("*").eq("id", night.family_id).maybeSingle();
  if (!teen || !family) return null;

  const { data: homeRows } = await admin.from("home_locations").select("*").eq("family_id", family.id);
  const homes: HomeLocationRecord[] = (homeRows ?? []).map((row) => ({
    id: String(row.id),
    label: String(row.label ?? "Home"),
    address: (row.address as string | null) ?? null,
    lat: Number(row.lat),
    lng: Number(row.lng),
    radiusM: Number(row.radius_m ?? 150),
    isPrimary: Boolean(row.is_primary),
  }));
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
  const destination = resolveActiveDestination({
    now: new Date(),
    override: {
      label: night.override_destination_label ?? null,
      address: night.override_destination_address ?? null,
      lat: night.override_lat ?? null,
      lng: night.override_lng ?? null,
      radiusM: night.override_radius_m ?? null,
      expiresAt: night.override_expires_at ? new Date(night.override_expires_at) : null,
    },
    defaultHome,
    primaryHome,
  });

  const { data: caregiverRows } = await admin.from("caregivers").select("*").eq("family_id", night.family_id);
  const caregivers: CaregiverRecord[] = (caregiverRows ?? []).map((row) => ({
    id: row.id,
    userId: row.user_id ?? null,
    displayName: row.display_name,
    role: row.role,
    phoneE164: row.phone_e164 ?? null,
    alertEnabled: row.alert_enabled !== false,
  }));
  const { data: routeRows } = await admin.from("teen_caregiver_routes").select("*").eq("teen_id", night.teen_id);
  const routes: CaregiverRouteRecord[] = (routeRows ?? []).map((row) => ({
    teenId: row.teen_id,
    homeLocationId: row.home_location_id ?? null,
    parent1CaregiverId: row.parent1_caregiver_id ?? null,
    parent2CaregiverId: row.parent2_caregiver_id ?? null,
  }));
  const parents = await parentIds(admin, night.family_id);
  const household = (slot: 1 | 2): CaregiverRecord | null => {
    const parent = parents.find((row) => row.parent_slot === slot);
    if (!parent) return null;
    const caregiver = caregivers.find((row) => row.userId && row.userId === parent.user_id);
    if (caregiver) return caregiver;
    return {
      id: parent.user_id,
      userId: parent.user_id,
      displayName: slot === 1 ? "Parent 1" : "Parent 2",
      role: "Parent",
      phoneE164: parent.phone_e164,
      alertEnabled: true,
    };
  };
  const route = resolveCaregiverRoute({
    teenId: night.teen_id,
    homeLocationId: destination.homeLocationId,
    routes,
    caregivers,
    householdParent1: household(1),
    householdParent2: household(2),
  });
  const caregiver = parentSlot === 1 ? route.parent1 : route.parent2;
  const parent = parents.find((row) => row.parent_slot === parentSlot) ?? parents[parentSlot - 1];
  const phone = (caregiver?.phoneE164 ?? parent?.phone_e164 ?? "").trim();
  return phone || null;
}
