import { handleCors, jsonResponse } from "./cors.ts";
import { authenticateTwilioRequest } from "./twilio_signature.ts";
import { isTerminalCallStatus, isVoicemailAnswer, parseAttempt, trustedRetryDestination } from "./voicemail.ts";
import { supabaseVoiceRuntime, type VoiceCallRuntime } from "./voice_call_runtime.ts";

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

    try {
      if (await runtime.isAcknowledged(nightId)) {
        await runtime.failDispatch(nightId, parentSlot, nextAttempt, dispatchToken);
        return jsonResponse({ ok: true, retry: false, reason: "acknowledged" });
      }
    } catch {
      return jsonResponse({ error: "Unable to read acknowledgement state" }, 503);
    }

    let databasePhone: string | null;
    try {
      databasePhone = await runtime.resolvePhone(nightId, parentSlot);
    } catch {
      return jsonResponse({ error: "Unable to read retry destination" }, 503);
    }
    const destination = trustedRetryDestination({
      webhookTo: String(form.get("To") ?? ""),
      databasePhone,
    });
    if (!destination) {
      try {
        await runtime.failDispatch(nightId, parentSlot, nextAttempt, dispatchToken);
      } catch {
        return jsonResponse({ error: "Unable to release retry dispatch" }, 503);
      }
      return jsonResponse({ ok: true, retry: false, reason: "missing_destination" });
    }

    let sid: string | null = null;
    try {
      sid = await runtime.placeRetry({
        to: destination,
        nightId,
        parentSlot,
        attempt: nextAttempt,
      });
    } catch {
      sid = null;
    }
    if (!sid) {
      try {
        await runtime.failDispatch(nightId, parentSlot, nextAttempt, dispatchToken);
      } catch {
        return jsonResponse({ error: "Unable to release retry dispatch" }, 503);
      }
      return jsonResponse({ ok: true, retry: false, reason: "dispatch_failed" });
    }
    try {
      await runtime.bindSid({
        nightId,
        parentSlot,
        attempt: nextAttempt,
        callSid: sid,
      });
    } catch {
      return jsonResponse({ error: "Retry placed but CallSid was not recorded" }, 503);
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
