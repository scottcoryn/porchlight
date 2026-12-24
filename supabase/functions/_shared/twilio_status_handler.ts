import { handleCors, jsonResponse } from "./cors.ts";
import { serviceClient } from "./supabase.ts";
import { authenticateTwilioRequest } from "./twilio_signature.ts";
import { isVoicemailAnswer } from "./voicemail.ts";

function mapOutcome(status: string, answeredAck: boolean) {
  if (answeredAck) return "answered_acked";
  if (status === "completed") return "answered_no_ack";
  if (status === "busy") return "busy";
  if (status === "no-answer" || status === "canceled") return "no_answer";
  return "failed";
}

export async function handleTwilioStatus(req: Request): Promise<Response> {
  const cors = handleCors(req);
  if (cors) return cors;

  const form = req.method === "POST" ? await req.formData() : new FormData();
  const authed = await authenticateTwilioRequest({
    req,
    functionName: "twilio-status",
    form,
  });
  if (!authed) return jsonResponse({ error: "Unauthorized" }, 401);

  const url = new URL(req.url);
  const nightId = url.searchParams.get("night_id") ?? "";
  const parentSlot = url.searchParams.get("parent_slot") === "2" ? 2 : 1;
  if (!nightId || nightId === "test") return jsonResponse({ ok: true });

  const callStatus = String(form.get("CallStatus") ?? "failed");
  const callSid = String(form.get("CallSid") ?? "");
  const answeredBy = String(form.get("AnsweredBy") ?? "");
  const admin = serviceClient();
  const { data: escalation } = await admin.from("escalations").select("*").eq("night_id", nightId).maybeSingle();
  const { data: night } = await admin.from("nights").select("status").eq("id", nightId).maybeSingle();
  const acked = Boolean(escalation?.acknowledged_at) || night?.status === "acknowledged";

  const { data: attempt } = callSid
    ? await admin.from("voice_call_attempts").select("*").eq("call_sid", callSid).maybeSingle()
    : { data: null };
  const classified = attempt?.answered_by || answeredBy;
  const retryOpen = parentSlot === 1 ? Boolean(escalation?.parent1_retry_open) : Boolean(escalation?.parent2_retry_open);
  const voicemail = isVoicemailAnswer(classified);
  const attemptNumber = Number(attempt?.attempt ?? 0);

  if (
    !acked &&
    callStatus === "completed" &&
    (retryOpen || (attempt && !attempt.answered_by) || (voicemail && attemptNumber > 0 && attemptNumber < 3))
  ) {
    return jsonResponse({ ok: true, deferred: true });
  }

  const outcome = voicemail && !acked ? "no_answer" : mapOutcome(callStatus, acked);
  const current = parentSlot === 1 ? escalation?.parent1_call_outcome : escalation?.parent2_call_outcome;
  if (current && current === outcome) return jsonResponse({ ok: true, outcome, duplicate: true });

  const patch = parentSlot === 1
    ? { parent1_call_outcome: outcome, parent1_retry_open: false }
    : { parent2_call_outcome: outcome, parent2_retry_open: false };
  await admin.from("escalations").upsert({ night_id: nightId, ...patch });
  return jsonResponse({ ok: true, outcome });
}
