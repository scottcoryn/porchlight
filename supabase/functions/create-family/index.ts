import { handleCors, jsonResponse } from "../_shared/cors.ts";
import { buildProfilePatch, caregiverPhone } from "../_shared/profile.ts";
import { requireUser, serviceClient } from "../_shared/supabase.ts";

Deno.serve(async (req) => {
  const cors = handleCors(req);
  if (cors) return cors;
  try {
    const { user } = await requireUser(req);
    const body = await req.json();
    const admin = serviceClient();
    const phone = typeof body.phone_e164 === "string" && body.phone_e164.trim()
      ? body.phone_e164.trim()
      : null;
    const displayName = typeof body.display_name === "string" && body.display_name.trim()
      ? body.display_name.trim()
      : "Parent";

    const { data: existing, error: existingError } = await admin
      .from("family_members")
      .select("family_id")
      .eq("user_id", user.id)
      .maybeSingle();
    if (existingError) return jsonResponse({ error: existingError.message }, 400);
    if (existing) {
      return jsonResponse({ error: "Already in a family" }, 409);
    }

    let invite = "";
    for (let attempt = 0; attempt < 8; attempt++) {
      const { data, error: inviteError } = await admin.rpc("generate_invite_code");
      if (inviteError) return jsonResponse({ error: inviteError.message }, 400);
      invite = String(data ?? "");
      const { data: clash, error: clashError } = await admin
        .from("families")
        .select("id")
        .eq("invite_code", invite)
        .maybeSingle();
      if (clashError) return jsonResponse({ error: clashError.message }, 400);
      if (!clash && invite.length === 6) break;
    }

    const { data: family, error } = await admin
      .from("families")
      .insert({
        name: body.name ?? "Our family",
        home_address: body.home_address ?? null,
        home_lat: body.home_lat ?? null,
        home_lng: body.home_lng ?? null,
        geofence_radius_m: body.geofence_radius_m ?? 150,
        grace_minutes: body.grace_minutes ?? 8,
        timezone: body.timezone ?? "America/Los_Angeles",
        invite_code: invite,
        twilio_alert_number: Deno.env.get("TWILIO_FROM_NUMBER") ?? null,
        created_by: user.id,
      })
      .select()
      .single();
    if (error || !family) return jsonResponse({ error: error?.message ?? "Create failed" }, 400);

    const { error: memberError } = await admin.from("family_members").insert({
      family_id: family.id,
      user_id: user.id,
      role: "parent",
      parent_slot: 1,
    });
    if (memberError) return jsonResponse({ error: memberError.message }, 400);

    if (family.home_lat != null && family.home_lng != null) {
      await admin.from("home_locations").insert({
        family_id: family.id,
        label: "Primary Home",
        address: family.home_address,
        lat: family.home_lat,
        lng: family.home_lng,
        radius_m: family.geofence_radius_m,
        is_primary: true,
      });
    }

    let savedPhone = phone;
    if (savedPhone === null) {
      const { data: existingProfile, error: profileReadError } = await admin
        .from("profiles")
        .select("phone_e164")
        .eq("id", user.id)
        .maybeSingle();
      if (profileReadError) return jsonResponse({ error: profileReadError.message }, 400);
      savedPhone = caregiverPhone(phone, existingProfile?.phone_e164);
    }

    const { error: caregiverError } = await admin.from("caregivers").insert({
      family_id: family.id,
      user_id: user.id,
      display_name: displayName,
      role: "Parent",
      phone_e164: savedPhone,
      alert_enabled: true,
    });
    if (caregiverError) return jsonResponse({ error: caregiverError.message }, 400);

    const { error: profileError } = await admin
      .from("profiles")
      .update(buildProfilePatch(displayName, phone))
      .eq("id", user.id);
    if (profileError) return jsonResponse({ error: profileError.message }, 400);

    return jsonResponse({ family });
  } catch (error) {
    if (error instanceof Response) return error;
    return jsonResponse({ error: String(error) }, 500);
  }
});
