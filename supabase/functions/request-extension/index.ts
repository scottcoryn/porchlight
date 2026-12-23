import { handleCors, jsonResponse } from "../_shared/cors.ts";
import { requireUser, serviceClient } from "../_shared/supabase.ts";
import { parentIds, pushToUsers } from "../_shared/notify.ts";
import { nightDateFor } from "../_shared/time.ts";

Deno.serve(async (req) => {
  const cors = handleCors(req);
  if (cors) return cors;
  try {
    const { user } = await requireUser(req);
    const admin = serviceClient();
    const { data: teen } = await admin
      .from("teens")
      .select("user_id, family_id")
      .eq("user_id", user.id)
      .maybeSingle();
    if (!teen) return jsonResponse({ error: "Only a teen can request an extension" }, 403);

    const { data: family } = await admin.from("families").select("timezone").eq("id", teen.family_id).single();
    const nightDate = nightDateFor(new Date(), family?.timezone ?? "America/Los_Angeles");

    let { data: night } = await admin
      .from("nights")
      .select("*")
      .eq("teen_id", user.id)
      .eq("night_date", nightDate)
      .maybeSingle();

    if (!night) {
      const inserted = await admin.from("nights").insert({
        teen_id: user.id,
        family_id: teen.family_id,
        night_date: nightDate,
        effective_curfew_at: new Date().toISOString(),
      }).select().single();
      night = inserted.data;
    }

    const { data: request, error } = await admin.from("extension_requests").insert({
      teen_id: user.id,
      night_id: night!.id,
      requested_minutes: 15,
    }).select().single();
    if (error) return jsonResponse({ error: error.message }, 400);

    const parents = await parentIds(admin, teen.family_id);
    const { data: profile } = await admin.from("profiles").select("display_name").eq("id", user.id).single();
    await pushToUsers(admin, parents.map((p) => p.user_id), {
      title: "Extension request",
      body: `${profile?.display_name ?? "Your teen"} asked for 15 more minutes.`,
      category: "EXTENSION_REQUEST",
      interruptionLevel: "time-sensitive",
      data: { request_id: request.id, teen_id: user.id },
    });

    return jsonResponse({ request });
  } catch (error) {
    if (error instanceof Response) return error;
    return jsonResponse({ error: String(error) }, 500);
  }
});
