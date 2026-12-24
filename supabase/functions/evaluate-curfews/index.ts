import { handleCors, jsonResponse } from "../_shared/cors.ts";
import { serviceClient } from "../_shared/supabase.ts";
import { evaluateAndPersist } from "./evaluate.ts";
import { dispatchMorningReports } from "./morning.ts";

Deno.serve(async (req) => {
  const cors = handleCors(req);
  if (cors) return cors;

  const cronSecret = Deno.env.get("CRON_SECRET");
  const provided = req.headers.get("x-cron-secret") ?? new URL(req.url).searchParams.get("secret");
  const auth = req.headers.get("Authorization") ?? "";
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  const authorized = (cronSecret && provided === cronSecret) ||
    (serviceKey && auth === `Bearer ${serviceKey}`);
  if (!authorized) return jsonResponse({ error: "Unauthorized" }, 401);

  const admin = serviceClient();
  const teensResult = await admin.from("teens").select("user_id");
  if (teensResult.error) {
    return jsonResponse({ error: "Unable to read teens" }, 500);
  }
  const teens = teensResult.data;
  const now = new Date();
  const results = [];
  for (const teen of teens ?? []) {
    try {
      results.push({
        teen_id: teen.user_id,
        evaluation: await evaluateAndPersist(admin, teen.user_id, now),
      });
    } catch (error) {
      results.push({
        teen_id: teen.user_id,
        evaluation: { error: String(error) },
      });
    }
  }
  let morning: { sent: number; skipped: number } | { error: string } = { sent: 0, skipped: 0 };
  try {
    morning = await dispatchMorningReports(admin, now);
  } catch (error) {
    morning = { error: String(error) };
  }
  return jsonResponse({ evaluated: results.length, results, morning });
});
