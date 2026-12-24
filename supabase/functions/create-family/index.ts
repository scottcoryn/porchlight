import { handleCors, jsonResponse } from "../_shared/cors.ts";
import { handleCreateFamily } from "../_shared/family_handlers.ts";
import { requireUser, serviceClient } from "../_shared/supabase.ts";

Deno.serve(async (req) => {
  const cors = handleCors(req);
  if (cors) return cors;
  try {
    const { user } = await requireUser(req);
    const body = await req.json();
    const result = await handleCreateFamily(
      serviceClient(),
      user.id,
      body,
      Deno.env.get("TWILIO_FROM_NUMBER") ?? null,
    );
    return jsonResponse(result.body, result.status);
  } catch (error) {
    if (error instanceof Response) return error;
    return jsonResponse({ error: String(error) }, 500);
  }
});
