import { corsHeaders } from "./cors.ts";
import { twilioVoiceScript, twimlAcknowledged, twimlGather } from "./escalation.ts";
import { haversineMeters } from "./geo.ts";
import { serviceClient } from "./supabase.ts";
import { placeVoiceCall } from "./twilio.ts";
import { authenticateTwilioRequest } from "./twilio_signature.ts";
import { isVoicemailAnswer, publicVoiceActionUrl, trustedRetryDestination, twimlHangup } from "./voicemail.ts";
import { resolveWakeCallPhone } from "./wake_destination.ts";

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
  config?: { authToken?: string; webhookBase?: string },
): Promise<Response> {
  const form = req.method === "POST" ? await req.formData() : new FormData();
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
  const webhookBase = (config?.webhookBase ?? Deno.env.get("TWILIO_VOICE_WEBHOOK_BASE") ?? "").replace(/\/$/, "");
  const answeredBy = String(form.get("AnsweredBy") ?? "");
  const callSid = String(form.get("CallSid") ?? "");
  const digits = String(form.get("Digits") ?? "");

  if (nightId === "test") {
    if (isVoicemailAnswer(answeredBy)) return xml(twimlHangup());
    const script =
      "This is a Porchlight test wake-up call. If you can hear this, Emergency Bypass is working. Press 1 to acknowledge.";
    if (digits === "1") return xml(twimlAcknowledged());
    const action = publicVoiceActionUrl({ webhookBase, nightId: "test", parentSlot });
    return xml(twimlGather(script, action));
  }

  const admin = serviceClient();
  if (digits === "1") {
    const now = new Date().toISOString();
    await admin.from("escalations").upsert({
      night_id: nightId,
      acknowledged_at: now,
      parent1_retry_open: false,
      parent2_retry_open: false,
    });
    await admin.from("nights").update({ status: "acknowledged" }).eq("id", nightId);
    return xml(twimlAcknowledged());
  }

  if (isVoicemailAnswer(answeredBy)) {
    await retryAfterVoicemail({
      nightId,
      parentSlot: parentSlot === "2" ? 2 : 1,
      callSid,
      answeredBy,
      webhookTo: String(form.get("To") ?? ""),
    });
    return xml(twimlHangup());
  }

  if (callSid) {
    await admin
      .from("voice_call_attempts")
      .update({ answered_by: answeredBy || "unknown" })
      .eq("call_sid", callSid);
    const clear = parentSlot === "2"
      ? { parent2_retry_open: false }
      : { parent1_retry_open: false };
    await admin.from("escalations").upsert({ night_id: nightId, ...clear });
  }

  const { data: night } = await admin.from("nights").select("*").eq("id", nightId).maybeSingle();
  if (night?.status === "acknowledged") return xml(twimlAcknowledged());
  const { data: escalation } = night
    ? await admin.from("escalations").select("acknowledged_at").eq("night_id", nightId).maybeSingle()
    : { data: null };
  if (escalation?.acknowledged_at) return xml(twimlAcknowledged());

  const { data: teen } = night
    ? await admin.from("profiles").select("display_name").eq("id", night.teen_id).maybeSingle()
    : { data: null };
  const { data: family } = night
    ? await admin.from("families").select("home_lat, home_lng").eq("id", night.family_id).maybeSingle()
    : { data: null };
  const { data: heartbeat } = night
    ? await admin.from("heartbeats").select("*").eq("teen_id", night.teen_id).order("recorded_at", { ascending: false }).limit(1).maybeSingle()
    : { data: null };

  let distanceLabel = "an unknown distance";
  if (heartbeat?.lat != null && family?.home_lat != null) {
    const meters = haversineMeters(
      { lat: heartbeat.lat, lng: heartbeat.lng },
      { lat: family.home_lat, lng: family.home_lng },
    );
    distanceLabel = `${(meters / 1609.344).toFixed(1)} miles`;
  }
  const lastSeenLabel = heartbeat?.recorded_at
    ? `as of ${new Date(heartbeat.recorded_at).toLocaleTimeString("en-US")}`
    : "with no recent location";

  const script = twilioVoiceScript({
    teenName: teen?.display_name ?? "Your teen",
    distanceLabel,
    lastSeenLabel,
  });
  const action = publicVoiceActionUrl({ webhookBase, nightId, parentSlot });
  return xml(twimlGather(script, action));
}

async function retryAfterVoicemail(input: {
  nightId: string;
  parentSlot: 1 | 2;
  callSid: string;
  answeredBy: string;
  webhookTo: string;
}): Promise<void> {
  if (!input.nightId || input.nightId === "test" || !input.callSid) return;
  const admin = serviceClient();
  const { data: claim, error } = await admin.rpc("claim_voicemail_retry", {
    p_night_id: input.nightId,
    p_parent_slot: input.parentSlot,
    p_call_sid: input.callSid,
    p_answered_by: input.answeredBy,
  });
  if (error || !claim?.retry) return;

  const databasePhone = await resolveWakeCallPhone(admin, input.nightId, input.parentSlot);
  const destination = trustedRetryDestination({
    webhookTo: input.webhookTo,
    databasePhone,
  });
  if (!destination) {
    await clearRetryOpen(admin, input.nightId, input.parentSlot);
    return;
  }

  const sid = await placeVoiceCall({
    to: destination,
    nightId: input.nightId,
    parentSlot: input.parentSlot,
    attempt: Number(claim.attempt ?? 0),
  });
  if (!sid) {
    await clearRetryOpen(admin, input.nightId, input.parentSlot);
    return;
  }
  await admin
    .from("voice_call_attempts")
    .update({ call_sid: sid })
    .eq("night_id", input.nightId)
    .eq("parent_slot", input.parentSlot)
    .eq("attempt", claim.attempt);
  const patch = input.parentSlot === 1
    ? { parent1_call_sid: sid, parent1_retry_open: true }
    : { parent2_call_sid: sid, parent2_retry_open: true };
  await admin.from("escalations").upsert({ night_id: input.nightId, ...patch });
}

async function clearRetryOpen(
  admin: ReturnType<typeof serviceClient>,
  nightId: string,
  parentSlot: 1 | 2,
): Promise<void> {
  const patch = parentSlot === 1
    ? { parent1_retry_open: false }
    : { parent2_retry_open: false };
  await admin.from("escalations").upsert({ night_id: nightId, ...patch });
}
