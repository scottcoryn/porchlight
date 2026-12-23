import { handleCors, jsonResponse } from "../_shared/cors.ts";
import { requireUser, serviceClient } from "../_shared/supabase.ts";
import { pushToUsers } from "../_shared/notify.ts";

Deno.serve(async (req) => {
  const cors = handleCors(req);
  if (cors) return cors;
  try {
    const { user } = await requireUser(req);
    const body = await req.json();
    const approve = Boolean(body.approve);
    const admin = serviceClient();

    const { data: request } = await admin
      .from("extension_requests")
      .select("*")
      .eq("id", body.request_id)
      .maybeSingle();
    if (!request) return jsonResponse({ error: "Request not found" }, 404);

    const { data: teen } = await admin.from("teens").select("family_id").eq("user_id", request.teen_id).single();
    const { data: membership } = await admin
      .from("family_members")
      .select("role")
      .eq("family_id", teen!.family_id)
      .eq("user_id", user.id)
      .maybeSingle();
    if (membership?.role !== "parent") return jsonResponse({ error: "Only a parent can respond" }, 403);

    await admin.from("extension_requests").update({
      status: approve ? "approved" : "declined",
      responded_by: user.id,
      responded_at: new Date().toISOString(),
    }).eq("id", request.id);

    if (approve) {
      const { data: night } = await admin.from("nights").select("extension_minutes").eq("id", request.night_id).single();
      await admin.from("nights").update({
        extension_minutes: (night?.extension_minutes ?? 0) + (request.requested_minutes ?? 15),
      }).eq("id", request.night_id);
    }

    await pushToUsers(admin, [request.teen_id], {
      title: approve ? "Extension approved" : "Extension declined",
      body: approve
        ? "You have 15 more minutes. Head home when you can."
        : "Curfew stays the same. Please head home.",
      category: "EXTENSION_RESULT",
    });

    return jsonResponse({ ok: true, approved: approve });
  } catch (error) {
    if (error instanceof Response) return error;
    return jsonResponse({ error: String(error) }, 500);
  }
});
