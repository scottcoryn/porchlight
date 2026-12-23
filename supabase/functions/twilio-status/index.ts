import { handleCors, jsonResponse } from "../_shared/cors.ts";
import { serviceClient } from "../_shared/supabase.ts";

function mapOutcome(status: string, answeredAck: boolean) {
  if (answeredAck) return "answered_acked";
  if (status === "completed") return "answered_no_ack";
  if (status === "busy") return "busy";
  if (status === "no-answer" || status === "canceled") return "no_answer";
  return "failed";
}

Deno.serve(async (req) => {
  const cors = handleCors(req);
  if (cors) return cors;
  const url = new URL(req.url);
  const nightId = url.searchParams.get("night_id") ?? "";
  const parentSlot = url.searchParams.get("parent_slot") === "2" ? 2 : 1;
  if (!nightId || nightId === "test") return jsonResponse({ ok: true });

  const form = req.method === "POST" ? await req.formData() : new FormData();
  const callStatus = String(form.get("CallStatus") ?? url.searchParams.get("CallStatus") ?? "failed");
  const admin = serviceClient();
  const { data: escalation } = await admin.from("escalations").select("*").eq("night_id", nightId).maybeSingle();
  const acked = Boolean(escalation?.acknowledged_at);
  const outcome = mapOutcome(callStatus, acked);
  const patch = parentSlot === 1
    ? { parent1_call_outcome: outcome }
    : { parent2_call_outcome: outcome };
  await admin.from("escalations").upsert({ night_id: nightId, ...patch });
  return jsonResponse({ ok: true, outcome });
});
