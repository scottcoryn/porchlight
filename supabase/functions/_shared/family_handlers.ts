import { normalizeOptionalPhone } from "./phone.ts";

export type RpcError = { message: string };

export type FamilyRpcClient = {
  rpc(
    fn: string,
    args: Record<string, unknown>,
  ): Promise<{ data: unknown; error: RpcError | null }>;
};

export type HandlerResult = {
  status: number;
  body: Record<string, unknown>;
};

function trimmedName(value: unknown): string | null {
  return typeof value === "string" && value.trim() ? value.trim() : null;
}

function asRecord(value: unknown): Record<string, unknown> | null {
  return value && typeof value === "object" && !Array.isArray(value)
    ? value as Record<string, unknown>
    : null;
}

function finiteNumber(value: unknown): number | null {
  if (typeof value === "number" && Number.isFinite(value)) return value;
  if (typeof value === "string" && value.trim() !== "" && Number.isFinite(Number(value))) {
    return Number(value);
  }
  return null;
}

function friendlyRpcError(message: string): string {
  if (message.includes("Profile not found")) {
    return "Your account profile is missing. Sign out, sign back in, and try again.";
  }
  return message;
}

function createFamilyValidationError(body: Record<string, unknown>): HandlerResult | null {
  const phoneResult = normalizeOptionalPhone(body.phone_e164);
  if ("error" in phoneResult) return { status: 400, body: { error: phoneResult.error } };

  const address = typeof body.home_address === "string" ? body.home_address.trim() : "";
  if (!address) {
    return { status: 400, body: { error: "Enter a street address, city, state, and ZIP." } };
  }

  const lat = finiteNumber(body.home_lat);
  const lng = finiteNumber(body.home_lng);
  if (lat == null || lng == null || lat < -90 || lat > 90 || lng < -180 || lng > 180) {
    return {
      status: 400,
      body: {
        error: "Porchlight could not locate that home address. Check the street, ZIP, city, and state, then try again.",
      },
    };
  }

  if (body.geofence_radius_m != null) {
    const radius = finiteNumber(body.geofence_radius_m);
    if (radius == null || !Number.isInteger(radius) || radius < 50 || radius > 500) {
      return { status: 400, body: { error: "Geofence radius must be between 50 and 500 meters." } };
    }
  }

  return null;
}

export async function handleCreateFamily(
  admin: FamilyRpcClient,
  userId: string,
  body: Record<string, unknown>,
  twilioAlertNumber: string | null = null,
): Promise<HandlerResult> {
  const invalid = createFamilyValidationError(body);
  if (invalid) return invalid;

  const phoneResult = normalizeOptionalPhone(body.phone_e164);
  const normalizedPhone = "phone" in phoneResult ? phoneResult.phone : null;
  const radius = body.geofence_radius_m == null ? 150 : finiteNumber(body.geofence_radius_m) ?? 150;

  const { data, error } = await admin.rpc("create_family_atomic", {
    p_user_id: userId,
    p_name: typeof body.name === "string" && body.name.trim() ? body.name.trim() : "Our family",
    p_home_address: typeof body.home_address === "string" ? body.home_address.trim() : null,
    p_home_lat: finiteNumber(body.home_lat),
    p_home_lng: finiteNumber(body.home_lng),
    p_geofence_radius_m: radius,
    p_grace_minutes: body.grace_minutes ?? 8,
    p_timezone: typeof body.timezone === "string" ? body.timezone : "America/Los_Angeles",
    p_twilio_alert_number: twilioAlertNumber,
    p_display_name: trimmedName(body.display_name) ?? "Parent",
    p_phone_e164: normalizedPhone,
  });
  if (error) return { status: 400, body: { error: friendlyRpcError(error.message) } };

  const result = asRecord(data);
  const status = result?.status;
  if (status === "already_in_family") {
    return { status: 200, body: { already_created: true } };
  }
  if (status === "created" && result?.family) {
    return { status: 200, body: { family: result.family } };
  }
  return { status: 400, body: { error: "Create failed" } };
}

export async function handleJoinFamily(
  admin: FamilyRpcClient,
  userId: string,
  body: Record<string, unknown>,
): Promise<HandlerResult> {
  const code = String(body.invite_code ?? "").trim().toUpperCase();
  if (code.length !== 6) {
    return { status: 400, body: { error: "Invite code must be 6 characters" } };
  }

  const phoneResult = normalizeOptionalPhone(body.phone_e164);
  if ("error" in phoneResult) return { status: 400, body: { error: phoneResult.error } };
  const normalizedPhone = phoneResult.phone;

  const { data, error } = await admin.rpc("join_family_atomic", {
    p_user_id: userId,
    p_invite_code: code,
    p_role: body.role === "teen" ? "teen" : "parent",
    p_display_name: trimmedName(body.display_name),
    p_phone_e164: normalizedPhone,
    p_weeknight_curfew: body.weeknight_curfew ?? "22:00",
    p_weekend_curfew: body.weekend_curfew ?? "23:30",
  });
  if (error) return { status: 400, body: { error: friendlyRpcError(error.message) } };

  const result = asRecord(data);
  switch (result?.status) {
    case "not_found":
      return { status: 404, body: { error: "Invite code not found" } };
    case "already_in_other_family":
      return { status: 409, body: { error: "Already in a family" } };
    case "parents_full":
      return { status: 409, body: { error: "This family already has two parents" } };
    case "already_member":
      return {
        status: 200,
        body: {
          family: result.family,
          already_member: true,
          role: result.role,
          parent_slot: result.parent_slot ?? null,
        },
      };
    case "joined":
      return {
        status: 200,
        body: {
          family: result.family,
          role: result.role,
          parent_slot: result.parent_slot ?? null,
        },
      };
    default:
      return { status: 400, body: { error: "Join failed" } };
  }
}
