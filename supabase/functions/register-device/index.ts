import { handleCors, jsonResponse } from "../_shared/cors.ts";
import { requireUser, serviceClient } from "../_shared/supabase.ts";

Deno.serve(async (req) => {
  const cors = handleCors(req);
  if (cors) return cors;
  try {
    const { user } = await requireUser(req);
    const body = await req.json();
    const token = String(body.token ?? "");
    if (!token) return jsonResponse({ error: "Missing device token" }, 400);
    const admin = serviceClient();
    await admin.from("device_tokens").upsert({
      user_id: user.id,
      token,
      platform: "ios",
      updated_at: new Date().toISOString(),
    });
    if (body.phone_e164 || body.display_name) {
      await admin.from("profiles").update({
        phone_e164: body.phone_e164,
        display_name: body.display_name,
      }).eq("id", user.id);
    }
    return jsonResponse({ ok: true });
  } catch (error) {
    if (error instanceof Response) return error;
    return jsonResponse({ error: String(error) }, 500);
  }
});
