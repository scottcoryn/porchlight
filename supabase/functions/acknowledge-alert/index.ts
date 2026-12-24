import { handleCors, jsonResponse } from "../_shared/cors.ts";
import { requireUser, serviceClient } from "../_shared/supabase.ts";

Deno.serve(async (req) => {
  const cors = handleCors(req);
  if (cors) return cors;
  try {
    const { user } = await requireUser(req);
    const body = await req.json();
    const admin = serviceClient();
    const nightId = body.night_id as string;
    if (!nightId) return jsonResponse({ error: "Missing night_id" }, 400);

    const { data: night } = await admin.from("nights").select("family_id").eq("id", nightId).maybeSingle();
    if (!night) return jsonResponse({ error: "Night not found" }, 404);

    const { data: membership } = await admin
      .from("family_members")
      .select("role")
      .eq("family_id", night.family_id)
      .eq("user_id", user.id)
      .maybeSingle();
    if (membership?.role !== "parent") return jsonResponse({ error: "Only a parent can acknowledge" }, 403);

    const now = new Date().toISOString();
    await admin.from("escalations").upsert({
      night_id: nightId,
      acknowledged_at: now,
      acknowledged_by: user.id,
      parent1_retry_open: false,
      parent2_retry_open: false,
    });
    await admin.from("nights").update({ status: "acknowledged" }).eq("id", nightId);
    return jsonResponse({ ok: true });
  } catch (error) {
    if (error instanceof Response) return error;
    return jsonResponse({ error: String(error) }, 500);
  }
});
