import { corsHeaders } from "./cors.ts";
import { twilioVoiceScript, twimlAcknowledged, twimlGather } from "./escalation.ts";
import { authenticateTwilioRequest } from "./twilio_signature.ts";
import { isVoicemailAnswer, parseAttempt, publicVoiceActionUrl, twimlHangup } from "./voicemail.ts";
import { supabaseVoiceRuntime, type VoiceCallRuntime } from "./voice_call_runtime.ts";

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
  const webhookBase = (config?.webhookBase ?? Deno.env.get("TWILIO_VOICE_WEBHOOK_BASE") ?? "").replace(/\/$/, "");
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

  if (callSid) {
    try {
      await runtime.recordAnswer({
        nightId,
        parentSlot: parentSlot === "2" ? 2 : 1,
        attempt,
        callSid,
        answeredBy: answeredBy || "unknown",
      });
    } catch {
      return new Response("Unable to record call answer", { status: 500 });
    }
  }

  if (isVoicemailAnswer(answeredBy)) {
    return xml(twimlHangup());
  }

  const script = await runtime.loadScript(nightId);
  if (script.acknowledged) return xml(twimlAcknowledged());

  const action = publicVoiceActionUrl({ webhookBase, nightId, parentSlot });
  return xml(twimlGather(twilioVoiceScript(script), action));
}
