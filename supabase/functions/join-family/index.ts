import { handleCors, jsonResponse } from "../_shared/cors.ts";
import { buildProfilePatch } from "../_shared/profile.ts";
import { requireUser, serviceClient } from "../_shared/supabase.ts";

Deno.serve(async (req) => {
  const cors = handleCors(req);
  if (cors) return cors;
  try {
    const { user } = await requireUser(req);
    const body = await req.json();
    const phone = typeof body.phone_e164 === "string" && body.phone_e164.trim()
      ? body.phone_e164.trim()
      : null;
    const displayName = typeof body.display_name === "string" && body.display_name.trim()
      ? body.display_name.trim()
      : null;
    const code = String(body.invite_code ?? "").trim().toUpperCase();
    const role = body.role === "teen" ? "teen" : "parent";
    if (code.length !== 6) return jsonResponse({ error: "Invite code must be 6 characters" }, 400);

    const admin = serviceClient();
    const { data: family, error: familyError } = await admin
      .from("families")
      .select("*")
      .eq("invite_code", code)
      .maybeSingle();
    if (familyError) return jsonResponse({ error: familyError.message }, 400);
    if (!family) return jsonResponse({ error: "Invite code not found" }, 404);

    const { data: members, error: membersError } = await admin
      .from("family_members")
      .select("user_id, role, parent_slot")
      .eq("family_id", family.id);
    if (membersError) return jsonResponse({ error: membersError.message }, 400);

    if ((members ?? []).some((m) => m.user_id === user.id)) {
      return jsonResponse({ family, already_member: true });
    }

    let parentSlot: number | null = null;
    if (role === "parent") {
      const taken = new Set((members ?? []).filter((m) => m.role === "parent").map((m) => m.parent_slot));
      if (!taken.has(1)) parentSlot = 1;
      else if (!taken.has(2)) parentSlot = 2;
      else return jsonResponse({ error: "This family already has two parents" }, 409);
    }

    const { error: memberError } = await admin.from("family_members").insert({
      family_id: family.id,
      user_id: user.id,
      role,
      parent_slot: parentSlot,
    });
    if (memberError) return jsonResponse({ error: memberError.message }, 400);

    if (role === "teen") {
      const { error: teenError } = await admin.from("teens").upsert({
        user_id: user.id,
        family_id: family.id,
        weeknight_curfew: body.weeknight_curfew ?? "22:00",
        weekend_curfew: body.weekend_curfew ?? "23:30",
      });
      if (teenError) return jsonResponse({ error: teenError.message }, 400);
    }

    const profilePatch = buildProfilePatch(displayName, phone);
    if (Object.keys(profilePatch).length > 0) {
      const { error: profileError } = await admin
        .from("profiles")
        .update(profilePatch)
        .eq("id", user.id);
      if (profileError) return jsonResponse({ error: profileError.message }, 400);
    }

    return jsonResponse({ family, role, parent_slot: parentSlot });
  } catch (error) {
    if (error instanceof Response) return error;
    return jsonResponse({ error: String(error) }, 500);
  }
});
