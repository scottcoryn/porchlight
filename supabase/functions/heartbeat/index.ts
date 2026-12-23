import { handleCors, jsonResponse } from "../_shared/cors.ts";
import { requireUser, serviceClient } from "../_shared/supabase.ts";
import { evaluateAndPersist } from "../evaluate-curfews/evaluate.ts";

Deno.serve(async (req) => {
  const cors = handleCors(req);
  if (cors) return cors;
  try {
    const { user } = await requireUser(req);
    const body = await req.json();
    const admin = serviceClient();

    const { data: teen } = await admin
      .from("teens")
      .select("user_id, family_id")
      .eq("user_id", user.id)
      .maybeSingle();
    if (!teen) return jsonResponse({ error: "Teen profile not found" }, 403);

    const { data: previous } = await admin
      .from("heartbeats")
      .select("lat, lng")
      .eq("teen_id", user.id)
      .order("recorded_at", { ascending: false })
      .limit(1)
      .maybeSingle();

    await admin.from("heartbeats").insert({
      teen_id: user.id,
      lat: body.lat ?? null,
      lng: body.lng ?? null,
      previous_lat: previous?.lat ?? null,
      previous_lng: previous?.lng ?? null,
      heading: body.heading ?? null,
      speed_mps: body.speed_mps ?? null,
      accuracy_m: body.accuracy_m ?? null,
      battery_percent: body.battery_percent ?? null,
      location_enabled: body.location_enabled ?? true,
      source: body.source ?? "app",
    });

    const evaluation = await evaluateAndPersist(admin, user.id, new Date());
    return jsonResponse({ ok: true, evaluation });
  } catch (error) {
    if (error instanceof Response) return error;
    return jsonResponse({ error: String(error) }, 500);
  }
});
