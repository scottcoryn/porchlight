import { handleCors, jsonResponse } from "../_shared/cors.ts";
import { requireUser, serviceClient } from "../_shared/supabase.ts";
import { nightDateFor } from "../_shared/time.ts";

Deno.serve(async (req) => {
  const cors = handleCors(req);
  if (cors) return cors;
  try {
    const { user } = await requireUser(req);
    const admin = serviceClient();
    const { data: membership } = await admin
      .from("family_members")
      .select("family_id, role")
      .eq("user_id", user.id)
      .maybeSingle();
    if (!membership || membership.role !== "parent") {
      return jsonResponse({ error: "Parent membership required" }, 403);
    }

    const { data: family } = await admin
      .from("families")
      .select("timezone")
      .eq("id", membership.family_id)
      .single();
    const url = new URL(req.url);
    const nightDate = url.searchParams.get("night_date") ??
      nightDateFor(new Date(Date.now() - 6 * 60 * 60 * 1000), family?.timezone ?? "America/Los_Angeles");

    const { data: teens } = await admin
      .from("teens")
      .select("user_id, on_time_streak, weeknight_curfew, weekend_curfew")
      .eq("family_id", membership.family_id);

    const teenIds = (teens ?? []).map((t) => t.user_id);
    const { data: profiles } = await admin.from("profiles").select("id, display_name").in("id", teenIds);
    const { data: nights } = await admin
      .from("nights")
      .select("*")
      .eq("family_id", membership.family_id)
      .eq("night_date", nightDate);

    const names = new Map((profiles ?? []).map((p) => [p.id, p.display_name]));
    const nightByTeen = new Map((nights ?? []).map((n) => [n.teen_id, n]));

    return jsonResponse({
      night_date: nightDate,
      teens: (teens ?? []).map((teen) => ({
        teen_id: teen.user_id,
        display_name: names.get(teen.user_id) ?? "Teen",
        on_time_streak: teen.on_time_streak,
        night: nightByTeen.get(teen.user_id) ?? null,
      })),
    });
  } catch (error) {
    if (error instanceof Response) return error;
    return jsonResponse({ error: String(error) }, 500);
  }
});
