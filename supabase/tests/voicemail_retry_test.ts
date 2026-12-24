import { assertEquals, assertStringIncludes } from "jsr:@std/assert";
import { handleTwilioVoice } from "../functions/_shared/twilio_voice_handler.ts";
import {
  canonicalTwilioUrl,
  twilioSignature,
  validateTwilioSignature,
} from "../functions/_shared/twilio_signature.ts";
import {
  decideVoicemailRetry,
  isVoicemailAnswer,
  publicVoiceActionUrl,
  trustedRetryDestination,
  twimlHangup,
} from "../functions/_shared/voicemail.ts";
import { twimlGather } from "../functions/_shared/escalation.ts";
import { VoicemailRetryStore } from "./voicemail_retry_store.ts";

const AUTH = "test-twilio-auth-token";
const BASE = "https://example.functions.supabase.co";

Deno.test("voicemail answers hang up and retry from attempt 1 through 3", () => {
  const store = new VoicemailRetryStore();
  store.recordInitialCall("night-1", 1, "CA1");

  const first = store.handleVoice({
    nightId: "night-1",
    parentSlot: 1,
    callSid: "CA1",
    answeredBy: "machine_start",
    webhookTo: "+19995550199",
  });
  assertEquals(first, { twiml: "hangup", retried: true });
  assertEquals(store.placed, [{ to: "+14155550100", attempt: 2, nightId: "night-1" }]);

  const second = store.handleVoice({
    nightId: "night-1",
    parentSlot: 1,
    callSid: "CA-retry-2",
    answeredBy: "machine_end_beep",
  });
  assertEquals(second.retried, true);
  assertEquals(store.placed.map((call) => call.attempt), [2, 3]);
  assertEquals(store.placed.every((call) => call.to === "+14155550100"), true);
});

Deno.test("attempt 3 voicemail hangs up and places no fourth call", () => {
  const store = new VoicemailRetryStore();
  store.recordInitialCall("night-1", 1, "CA1");
  store.handleVoice({ nightId: "night-1", parentSlot: 1, callSid: "CA1", answeredBy: "machine_start" });
  store.handleVoice({ nightId: "night-1", parentSlot: 1, callSid: "CA-retry-2", answeredBy: "fax" });
  const third = store.handleVoice({
    nightId: "night-1",
    parentSlot: 1,
    callSid: "CA-retry-3",
    answeredBy: "machine_end_silence",
  });
  assertEquals(third, { twiml: "hangup", retried: false });
  assertEquals(store.placed.map((call) => call.attempt), [2, 3]);
  assertEquals(twimlHangup().includes("<Hangup/>"), true);
  assertEquals(twimlHangup().includes("<Say"), false);
});

Deno.test("human, unknown, and missing AnsweredBy keep the press-1 gather flow", () => {
  for (const answeredBy of ["human", "unknown", "", null]) {
    assertEquals(isVoicemailAnswer(answeredBy), false);
    const decision = decideVoicemailRetry({
      nightId: "night-1",
      acknowledged: false,
      answeredBy,
      attempt: 1,
      alreadyClaimed: false,
    });
    assertEquals(decision.retry, false);
    assertEquals(decision.reason, "not_voicemail");
  }

  const store = new VoicemailRetryStore();
  store.recordInitialCall("night-1", 1, "CA-human");
  const human = store.handleVoice({
    nightId: "night-1",
    parentSlot: 1,
    callSid: "CA-human",
    answeredBy: "human",
  });
  assertEquals(human, { twiml: "gather", retried: false });
  assertEquals(store.placed, []);

  const action = publicVoiceActionUrl({
    webhookBase: BASE,
    nightId: "night-1",
    parentSlot: "1",
  });
  assertEquals(action.startsWith("https://"), true);
  const twiml = twimlGather("Press 1 to acknowledge", action);
  assertStringIncludes(twiml, "<Gather");
  assertStringIncludes(twiml, "Press 1");
  assertStringIncludes(twiml, action);
});

Deno.test("acknowledgement blocks voicemail retries, including a late callback", () => {
  const pressOne = decideVoicemailRetry({
    nightId: "night-1",
    acknowledged: true,
    answeredBy: "machine_start",
    attempt: 1,
    alreadyClaimed: false,
  });
  assertEquals(pressOne.retry, false);
  assertEquals(pressOne.reason, "acknowledged");

  const store = new VoicemailRetryStore();
  store.recordInitialCall("night-1", 1, "CA1");
  store.acknowledged = true;
  const late = store.handleVoice({
    nightId: "night-1",
    parentSlot: 1,
    callSid: "CA1",
    answeredBy: "machine_start",
  });
  assertEquals(late.retried, false);
  assertEquals(store.placed, []);
});

Deno.test("duplicate CallSid callbacks do not place a second retry", () => {
  const store = new VoicemailRetryStore();
  store.recordInitialCall("night-1", 1, "CA1");
  const first = store.handleVoice({
    nightId: "night-1",
    parentSlot: 1,
    callSid: "CA1",
    answeredBy: "machine_start",
  });
  const duplicate = store.handleVoice({
    nightId: "night-1",
    parentSlot: 1,
    callSid: "CA1",
    answeredBy: "machine_start",
  });
  assertEquals(first.retried, true);
  assertEquals(duplicate, { twiml: "hangup", retried: false });
  assertEquals(store.placed.length, 1);
});

Deno.test("retry destination ignores an untrusted webhook To number", () => {
  assertEquals(
    trustedRetryDestination({
      webhookTo: "+19995550199",
      databasePhone: "+14155550100",
    }),
    "+14155550100",
  );
  const store = new VoicemailRetryStore();
  store.recordInitialCall("night-1", 1, "CA1");
  store.handleVoice({
    nightId: "night-1",
    parentSlot: 1,
    callSid: "CA1",
    answeredBy: "machine_start",
    webhookTo: "+19995550199",
  });
  assertEquals(store.placed[0]?.to, "+14155550100");
  assertEquals(store.placed[0]?.to === "+19995550199", false);
});

Deno.test("Twilio signatures accept the public HTTPS URL and reject missing or invalid signatures", async () => {
  const requestUrl = "http://edge-runtime.internal/twilio-voice?night_id=night-1&parent_slot=1&attempt=1";
  const signedUrl = canonicalTwilioUrl({
    webhookBase: BASE,
    functionName: "twilio-voice",
    requestUrl,
  });
  assertEquals(signedUrl, `${BASE}/twilio-voice?night_id=night-1&parent_slot=1&attempt=1`);

  const params = { CallSid: "CA1", AnsweredBy: "human", To: "+14155550100" };
  const signature = await twilioSignature(AUTH, signedUrl, params);
  assertEquals(
    await validateTwilioSignature({ authToken: AUTH, signature, url: signedUrl, params }),
    true,
  );
  assertEquals(
    await validateTwilioSignature({ authToken: AUTH, signature: "nope", url: signedUrl, params }),
    false,
  );
  assertEquals(
    await validateTwilioSignature({ authToken: AUTH, signature: null, url: signedUrl, params }),
    false,
  );
  assertEquals(
    await validateTwilioSignature({
      authToken: AUTH,
      signature,
      url: requestUrl,
      params,
    }),
    false,
  );
});

Deno.test("twilio-voice rejects unsigned callbacks and hangs up a signed test voicemail without retrying", async () => {
  const config = { authToken: AUTH, webhookBase: BASE };
  const unsigned = await handleTwilioVoice(
    new Request("http://edge-runtime.internal/twilio-voice?night_id=test&parent_slot=1", {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: "CallSid=CA-test&AnsweredBy=machine_start",
    }),
    config,
  );
  assertEquals(unsigned.status, 401);

  const requestUrl = "http://edge-runtime.internal/twilio-voice?night_id=test&parent_slot=1";
  const signedUrl = canonicalTwilioUrl({
    webhookBase: BASE,
    functionName: "twilio-voice",
    requestUrl,
  });
  const params = { CallSid: "CA-test", AnsweredBy: "machine_start", To: "+19995550199" };
  const signature = await twilioSignature(AUTH, signedUrl, params);
  const body = new URLSearchParams(params);
  const signed = await handleTwilioVoice(
    new Request(requestUrl, {
      method: "POST",
      headers: {
        "Content-Type": "application/x-www-form-urlencoded",
        "X-Twilio-Signature": signature,
      },
      body,
    }),
    config,
  );
  assertEquals(signed.status, 200);
  assertEquals(signed.headers.get("Content-Type"), "text/xml");
  const xml = await signed.text();
  assertStringIncludes(xml, "<Hangup/>");
  assertEquals(xml.includes("<Gather"), false);

  const humanParams = { CallSid: "CA-test-human", AnsweredBy: "unknown" };
  const humanSignature = await twilioSignature(AUTH, signedUrl, humanParams);
  const human = await handleTwilioVoice(
    new Request(requestUrl, {
      method: "POST",
      headers: {
        "Content-Type": "application/x-www-form-urlencoded",
        "X-Twilio-Signature": humanSignature,
      },
      body: new URLSearchParams(humanParams),
    }),
    config,
  );
  const humanXml = await human.text();
  assertStringIncludes(humanXml, "<Gather");
  assertStringIncludes(humanXml, `${BASE}/twilio-voice?night_id=test&parent_slot=1`);
  assertEquals(humanXml.includes("http://"), false);
});

Deno.test("voicemail retry migration stays service-role only and caps attempts at 3", async () => {
  const migration = await Deno.readTextFile(
    new URL("../migrations/20261224200000_voicemail_retry.sql", import.meta.url),
  );
  const placeCall = await Deno.readTextFile(
    new URL("../functions/_shared/twilio.ts", import.meta.url),
  );
  assertStringIncludes(migration, "attempt between 1 and 3");
  assertStringIncludes(migration, "security definer");
  assertStringIncludes(migration, "revoke all on table public.voice_call_attempts from anon, public, authenticated;");
  assertStringIncludes(migration, "grant execute on function public.claim_voicemail_retry(uuid, smallint, text, text) to service_role;");
  assertEquals(migration.includes("to anon"), false);
  assertStringIncludes(placeCall, 'MachineDetection: "Enable"');
  assertEquals(placeCall.includes("AsyncAmd"), false);

  const statusHandler = await Deno.readTextFile(
    new URL("../functions/_shared/twilio_status_handler.ts", import.meta.url),
  );
  const voiceHandler = await Deno.readTextFile(
    new URL("../functions/_shared/twilio_voice_handler.ts", import.meta.url),
  );
  assertStringIncludes(statusHandler, "authenticateTwilioRequest");
  assertStringIncludes(voiceHandler, "authenticateTwilioRequest");
  assertStringIncludes(voiceHandler, "resolveWakeCallPhone");
  assertEquals(voiceHandler.includes("form.get(\"To\")") && voiceHandler.includes("to: destination"), true);
});
