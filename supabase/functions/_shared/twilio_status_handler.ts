import { handleCors, jsonResponse } from "./cors.ts";
import { authenticateTwilioRequest } from "./twilio_signature.ts";
import { isTerminalCallStatus, isVoicemailAnswer, parseAttempt } from "./voicemail.ts";
import { supabaseVoiceRuntime, type VoiceCallRuntime } from "./voice_call_runtime.ts";
import { dispatchClaimedRetry } from "./voice_retry_dispatch.ts";

function mapOutcome(status: string, answeredAck: boolean) {
  if (answeredAck) return "answered_acked";
  if (status === "completed") return "answered_no_ack";
  if (status === "busy") return "busy";
  if (status === "no-answer" || status === "canceled") return "no_answer";
  return "failed";
}

export async function handleTwilioStatus(
  req: Request,
  config?: { authToken?: string; webhookBase?: string; runtime?: VoiceCallRuntime },
): Promise<Response> {
  const cors = handleCors(req);
  if (cors) return cors;

  let form = new FormData();
  if (req.method === "POST") {
    try {
      form = await req.formData();
    } catch {
      return jsonResponse({ error: "Unauthorized" }, 401);
    }
  }
  const authed = await authenticateTwilioRequest({
    req,
    functionName: "twilio-status",
    form,
    authToken: config?.authToken,
    webhookBase: config?.webhookBase,
  });
  if (!authed) return jsonResponse({ error: "Unauthorized" }, 401);

  const url = new URL(req.url);
  const nightId = url.searchParams.get("night_id") ?? "";
  const parentSlot = url.searchParams.get("parent_slot") === "2" ? 2 : 1;
  const attempt = parseAttempt(url.searchParams.get("attempt"));
  if (!nightId || nightId === "test") return jsonResponse({ ok: true });

  const callStatus = String(form.get("CallStatus") ?? "failed");
  const callSid = String(form.get("CallSid") ?? "");
  const answeredBy = String(form.get("AnsweredBy") ?? "");
  if (!callSid || !isTerminalCallStatus(callStatus)) {
    return jsonResponse({ ok: true, ignored: true });
  }

  const runtime = config?.runtime ?? supabaseVoiceRuntime();
  const terminal = await runtime.recordTerminal({
    nightId,
    parentSlot,
    attempt,
    callSid,
    callStatus,
  });
  if (!terminal.ok) {
    return jsonResponse({ error: "Unable to record terminal call status" }, 503);
  }

  let acknowledged = terminal.acknowledged;
  if (!acknowledged) {
    try {
      acknowledged = await runtime.isAcknowledged(nightId);
    } catch {
      return jsonResponse({ error: "Unable to read acknowledgement state" }, 503);
    }
  }
  if (acknowledged) {
    try {
      await runtime.writeOutcome({ nightId, parentSlot, outcome: "answered_acked" });
    } catch {
      return jsonResponse({ error: "Unable to record acknowledgement outcome" }, 503);
    }
    return jsonResponse({ ok: true, outcome: "answered_acked" });
  }

  const classified = terminal.answeredBy || answeredBy;
  if (callStatus === "completed" && !classified) {
    // Persist the terminal status and let the later voice callback or evaluate sweep recover.
    return jsonResponse({ ok: true, deferred: true, reason: "awaiting_classification" });
  }

  if (isVoicemailAnswer(classified) || terminal.voicemail) {
    const claim = await runtime.claimRetry({
      nightId,
      parentSlot,
      callSid,
      answeredBy: classified || "machine_start",
    });
    if (!claim.retry) {
      if (claim.reason === "claim_failed") {
        return jsonResponse({ error: "Unable to claim voicemail retry" }, 503);
      }
      return jsonResponse({ ok: true, retry: false, reason: claim.reason });
    }

    const nextAttempt = claim.attempt ?? attempt + 1;
    const dispatchToken = claim.dispatchToken ?? null;
    const dispatched = await dispatchClaimedRetry({
      runtime,
      nightId,
      parentSlot,
      nextAttempt,
      dispatchToken,
      originalCalledTo: claim.calledTo ?? null,
    });
    if (dispatched === "skipped") {
      return jsonResponse({ error: "Unable to dispatch voicemail retry" }, 503);
    }
    if (dispatched !== "placed") {
      return jsonResponse({ ok: true, retry: false, reason: dispatched });
    }
    return jsonResponse({ ok: true, retry: true, attempt: nextAttempt });
  }

  const outcome = mapOutcome(callStatus, false);
  try {
    await runtime.writeOutcome({ nightId, parentSlot, outcome });
  } catch {
    return jsonResponse({ error: "Unable to record call outcome" }, 503);
  }
  return jsonResponse({ ok: true, outcome });
}
