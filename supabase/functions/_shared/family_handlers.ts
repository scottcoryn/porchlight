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

function trimmedPhone(value: unknown): string | null {
  return typeof value === "string" && value.trim() ? value.trim() : null;
}

function trimmedName(value: unknown): string | null {
  return typeof value === "string" && value.trim() ? value.trim() : null;
}

function asRecord(value: unknown): Record<string, unknown> | null {
  return value && typeof value === "object" && !Array.isArray(value)
    ? value as Record<string, unknown>
    : null;
}

export async function handleCreateFamily(
  admin: FamilyRpcClient,
  userId: string,
  body: Record<string, unknown>,
  twilioAlertNumber: string | null = null,
): Promise<HandlerResult> {
  const { data, error } = await admin.rpc("create_family_atomic", {
    p_user_id: userId,
    p_name: typeof body.name === "string" ? body.name : "Our family",
    p_home_address: body.home_address ?? null,
    p_home_lat: body.home_lat ?? null,
    p_home_lng: body.home_lng ?? null,
    p_geofence_radius_m: body.geofence_radius_m ?? 150,
    p_grace_minutes: body.grace_minutes ?? 8,
    p_timezone: typeof body.timezone === "string" ? body.timezone : "America/Los_Angeles",
    p_twilio_alert_number: twilioAlertNumber,
    p_display_name: trimmedName(body.display_name) ?? "Parent",
    p_phone_e164: trimmedPhone(body.phone_e164),
  });
  if (error) return { status: 400, body: { error: error.message } };

  const result = asRecord(data);
  const status = result?.status;
  if (status === "already_in_family") {
    return { status: 409, body: { error: "Already in a family" } };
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

  const { data, error } = await admin.rpc("join_family_atomic", {
    p_user_id: userId,
    p_invite_code: code,
    p_role: body.role === "teen" ? "teen" : "parent",
    p_display_name: trimmedName(body.display_name),
    p_phone_e164: trimmedPhone(body.phone_e164),
    p_weeknight_curfew: body.weeknight_curfew ?? "22:00",
    p_weekend_curfew: body.weekend_curfew ?? "23:30",
  });
  if (error) return { status: 400, body: { error: error.message } };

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
