import { handleCors, jsonResponse } from "../_shared/cors.ts";
import { requireUser, serviceClient } from "../_shared/supabase.ts";
import { placeVoiceCall } from "../_shared/twilio.ts";

Deno.serve(async (req) => {
  const cors = handleCors(req);
  if (cors) return cors;
  try {
    const { user } = await requireUser(req);
    const admin = serviceClient();
    const { data: profile } = await admin.from("profiles").select("phone_e164, display_name").eq("id", user.id).single();
    if (!profile?.phone_e164) {
      return jsonResponse({ error: "Add your phone number before sending a test call" }, 400);
    }
    const sid = await placeVoiceCall({
      to: profile.phone_e164,
      nightId: "test",
      parentSlot: 1,
    });
    return jsonResponse({
      ok: Boolean(sid),
      call_sid: sid,
      message: sid
        ? "Test wake-up call placed."
        : "Twilio is not configured yet. Demo Mode can still simulate the call.",
    });
  } catch (error) {
    if (error instanceof Response) return error;
    return jsonResponse({ error: String(error) }, 500);
  }
});
