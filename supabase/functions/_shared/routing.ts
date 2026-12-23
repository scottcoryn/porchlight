export interface CaregiverRecord {
  id: string;
  userId: string | null;
  displayName: string;
  role: string;
  phoneE164: string | null;
  alertEnabled: boolean;
}

export interface CaregiverRouteRecord {
  teenId: string;
  homeLocationId: string | null;
  parent1CaregiverId: string | null;
  parent2CaregiverId: string | null;
}

export interface ResolvedCaregiverRoute {
  parent1: CaregiverRecord | null;
  parent2: CaregiverRecord | null;
  source: "home" | "teen_default" | "household";
}

function caregiverById(
  caregivers: CaregiverRecord[],
  id: string | null | undefined,
): CaregiverRecord | null {
  if (!id) return null;
  const match = caregivers.find((caregiver) => caregiver.id === id) ?? null;
  if (!match || !match.alertEnabled) return null;
  return match;
}

export function resolveCaregiverRoute(input: {
  teenId: string;
  homeLocationId: string | null;
  routes: CaregiverRouteRecord[];
  caregivers: CaregiverRecord[];
  householdParent1: CaregiverRecord | null;
  householdParent2: CaregiverRecord | null;
}): ResolvedCaregiverRoute {
  const teenRoutes = input.routes.filter((route) => route.teenId === input.teenId);
  const homeRoute = input.homeLocationId
    ? teenRoutes.find((route) => route.homeLocationId === input.homeLocationId)
    : undefined;
  const defaultRoute = teenRoutes.find((route) => route.homeLocationId == null);
  const chosen = homeRoute ?? defaultRoute ?? null;
  const source: ResolvedCaregiverRoute["source"] = homeRoute
    ? "home"
    : defaultRoute
    ? "teen_default"
    : "household";

  return {
    parent1: caregiverById(input.caregivers, chosen?.parent1CaregiverId) ??
      input.householdParent1,
    parent2: caregiverById(input.caregivers, chosen?.parent2CaregiverId) ??
      input.householdParent2,
    source,
  };
}
