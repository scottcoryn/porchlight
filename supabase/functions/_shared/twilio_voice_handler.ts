import { corsHeaders } from "./cors.ts";
import { twilioVoiceScript, twimlAcknowledged, twimlGather } from "./escalation.ts";
import { authenticateTwilioRequest } from "./twilio_signature.ts";
import { isVoicemailAnswer, parseAttempt, publicVoiceActionUrl, twimlHangup } from "./voicemail.ts";
import { supabaseVoiceRuntime, type VoiceCallRuntime } from "./voice_call_runtime.ts";
import { normalizeWebhookBase } from "./webhook_url.ts";
import { dispatchClaimedRetry } from "./voice_retry_dispatch.ts";

export const TWIML_CONTENT_TYPE = "text/xml";

function xml(body: string, status = 200): Response {
  return new Response(body, {
    status,
    headers: { ...corsHeaders, "Content-Type": TWIML_CONTENT_TYPE },
  });
}

function unauthorized(): Response {
  return new Response("Unauthorized", { status: 401 });
}

async function recoverTerminalVoicemailRetry(input: {
  runtime: VoiceCallRuntime;
  nightId: string;
  parentSlot: 1 | 2;
  callSid: string;
  answeredBy: string;
}): Promise<void> {
  let acknowledged = false;
  try {
    acknowledged = await input.runtime.isAcknowledged(input.nightId);
  } catch {
    return;
  }
  if (acknowledged) return;

  const claim = await input.runtime.claimRetry({
    nightId: input.nightId,
    parentSlot: input.parentSlot,
    callSid: input.callSid,
    answeredBy: input.answeredBy || "machine_start",
  });
  if (!claim.retry) return;

  try {
    if (await input.runtime.isAcknowledged(input.nightId)) {
      await input.runtime.failDispatch(
        input.nightId,
        input.parentSlot,
        claim.attempt ?? 2,
        claim.dispatchToken ?? null,
      );
      return;
    }
  } catch {
    return;
  }

  await dispatchClaimedRetry({
    runtime: input.runtime,
    nightId: input.nightId,
    parentSlot: input.parentSlot,
    nextAttempt: claim.attempt ?? 2,
    dispatchToken: claim.dispatchToken ?? null,
    originalCalledTo: claim.calledTo ?? null,
  });
}

export async function handleTwilioVoice(
  req: Request,
  config?: { authToken?: string; webhookBase?: string; runtime?: VoiceCallRuntime },
): Promise<Response> {
  let form = new FormData();
  if (req.method === "POST") {
    try {
      form = await req.formData();
    } catch {
      return unauthorized();
    }
  }
  const authed = await authenticateTwilioRequest({
    req,
    functionName: "twilio-voice",
    form,
    authToken: config?.authToken,
    webhookBase: config?.webhookBase,
  });
  if (!authed) return unauthorized();

  const url = new URL(req.url);
  const nightId = url.searchParams.get("night_id") ?? "";
  const parentSlot = url.searchParams.get("parent_slot") === "2" ? "2" : "1";
  const attempt = parseAttempt(url.searchParams.get("attempt"));
  const webhookBase = normalizeWebhookBase(config?.webhookBase ?? Deno.env.get("TWILIO_VOICE_WEBHOOK_BASE") ?? "");
  const answeredBy = String(form.get("AnsweredBy") ?? "");
  const callSid = String(form.get("CallSid") ?? "");
  const digits = String(form.get("Digits") ?? "");

  if (nightId === "test") {
    const script =
      "This is a Porchlight test wake-up call. If you can hear this, Emergency Bypass is working. Press 1 to acknowledge.";
    if (digits === "1") return xml(twimlAcknowledged());
    const action = publicVoiceActionUrl({ webhookBase, nightId: "test", parentSlot });
    return xml(twimlGather(script, action));
  }

  const runtime = config?.runtime ?? supabaseVoiceRuntime();
  if (digits === "1") {
    await runtime.acknowledge(nightId);
    return xml(twimlAcknowledged());
  }

  let recordedTerminal = false;
  if (callSid) {
    try {
      const recorded = await runtime.recordAnswer({
        nightId,
        parentSlot: parentSlot === "2" ? 2 : 1,
        attempt,
        callSid,
        answeredBy: answeredBy || "unknown",
      });
      recordedTerminal = recorded.terminal;
    } catch {
      return new Response("Unable to record call answer", { status: 500 });
    }
  }

  if (isVoicemailAnswer(answeredBy)) {
    // Place a retry only after terminal status is already stored. A live call still gets Hangup first.
    if (recordedTerminal && callSid) {
      await recoverTerminalVoicemailRetry({
        runtime,
        nightId,
        parentSlot: parentSlot === "2" ? 2 : 1,
        callSid,
        answeredBy,
      });
    }
    return xml(twimlHangup());
  }

  let script;
  try {
    script = await runtime.loadScript(nightId);
  } catch {
    return new Response("Unable to load call script", { status: 500 });
  }
  if (script.acknowledged) return xml(twimlAcknowledged());

  const action = publicVoiceActionUrl({ webhookBase, nightId, parentSlot });
  return xml(twimlGather(twilioVoiceScript(script), action));
}
