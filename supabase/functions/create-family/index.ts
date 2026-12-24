import { handleCors, jsonResponse } from "../_shared/cors.ts";
import { handleCreateFamily } from "../_shared/family_handlers.ts";
import { requireUser, serviceClient } from "../_shared/supabase.ts";

Deno.serve(async (req) => {
  const cors = handleCors(req);
  if (cors) return cors;
  try {
    const { user } = await requireUser(req);
    const body = await req.json();
    if (!body || typeof body !== "object" || Array.isArray(body)) {
      return jsonResponse({ error: "Create family request was empty. Try again." }, 400);
    }
    const result = await handleCreateFamily(
      serviceClient(),
      user.id,
      body as Record<string, unknown>,
      Deno.env.get("TWILIO_FROM_NUMBER") ?? null,
    );
    return jsonResponse(result.body, result.status);
  } catch (error) {
    if (error instanceof Response) return error;
    return jsonResponse({ error: String(error) }, 500);
  }
});
