import { assertEquals, assertStringIncludes } from "jsr:@std/assert";
import { handleTwilioStatus } from "../functions/_shared/twilio_status_handler.ts";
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
import { MemoryVoiceRuntime } from "./voicemail_retry_store.ts";

const AUTH = "test-twilio-auth-token";
const BASE = "https://example.functions.supabase.co";

async function signedRequest(input: {
  functionName: "twilio-voice" | "twilio-status";
  query: string;
  params: Record<string, string>;
}) {
  const requestUrl = `http://edge-runtime.internal/${input.functionName}?${input.query}`;
  const signedUrl = canonicalTwilioUrl({
    webhookBase: BASE,
    functionName: input.functionName,
    requestUrl,
  });
  const signature = await twilioSignature(AUTH, signedUrl, input.params);
  return new Request(requestUrl, {
    method: "POST",
    headers: {
      "Content-Type": "application/x-www-form-urlencoded",
      "X-Twilio-Signature": signature,
    },
    body: new URLSearchParams(input.params),
  });
}

function config(runtime: MemoryVoiceRuntime) {
  return { authToken: AUTH, webhookBase: BASE, runtime };
}

Deno.test("twilio-voice hangs up voicemail without placing a retry call", async () => {
  const runtime = new MemoryVoiceRuntime();
  runtime.recordInitialCall("night-1", "CA1");
  const response = await handleTwilioVoice(
    await signedRequest({
      functionName: "twilio-voice",
      query: "night_id=night-1&parent_slot=1&attempt=1",
      params: { CallSid: "CA1", AnsweredBy: "machine_start", To: "+19995550199" },
    }),
    config(runtime),
  );
  assertEquals(response.status, 200);
  assertEquals(response.headers.get("Content-Type"), "text/xml");
  const xml = await response.text();
  assertStringIncludes(xml, "<Hangup/>");
  assertEquals(xml.includes("<Gather"), false);
  assertEquals(runtime.placed, []);
  assertEquals(runtime.attempts[0]?.answeredBy, "machine_start");
});

Deno.test("retry starts only after an authenticated terminal status callback", async () => {
  const runtime = new MemoryVoiceRuntime();
  runtime.recordInitialCall("night-1", "CA1");
  await handleTwilioVoice(
    await signedRequest({
      functionName: "twilio-voice",
      query: "night_id=night-1&parent_slot=1&attempt=1",
      params: { CallSid: "CA1", AnsweredBy: "machine_end_beep" },
    }),
    config(runtime),
  );
  assertEquals(runtime.placed.length, 0);

  const unsigned = await handleTwilioStatus(
    new Request("http://edge-runtime.internal/twilio-status?night_id=night-1&parent_slot=1&attempt=1", {
      method: "POST",
      body: new URLSearchParams({ CallSid: "CA1", CallStatus: "completed" }),
    }),
    config(runtime),
  );
  assertEquals(unsigned.status, 401);
  assertEquals(runtime.placed.length, 0);

  const status = await handleTwilioStatus(
    await signedRequest({
      functionName: "twilio-status",
      query: "night_id=night-1&parent_slot=1&attempt=1",
      params: { CallSid: "CA1", CallStatus: "completed", To: "+19995550199" },
    }),
    config(runtime),
  );
  assertEquals(status.status, 200);
  assertEquals(runtime.placed, [{ to: "+14155550100", attempt: 2, nightId: "night-1" }]);
});

Deno.test("voicemail retries stop at three calls total", async () => {
  const runtime = new MemoryVoiceRuntime();
  runtime.recordInitialCall("night-1", "CA1");

  for (const [sid, attempt, answer] of [
    ["CA1", "1", "machine_start"],
    ["CA-next-2", "2", "machine_end_silence"],
    ["CA-next-3", "3", "machine_end_other"],
  ] as const) {
    await handleTwilioVoice(
      await signedRequest({
        functionName: "twilio-voice",
        query: `night_id=night-1&parent_slot=1&attempt=${attempt}`,
        params: { CallSid: sid, AnsweredBy: answer },
      }),
      config(runtime),
    );
    await handleTwilioStatus(
      await signedRequest({
        functionName: "twilio-status",
        query: `night_id=night-1&parent_slot=1&attempt=${attempt}`,
        params: { CallSid: sid, CallStatus: "completed" },
      }),
      config(runtime),
    );
  }

  assertEquals(runtime.placed.map((call) => call.attempt), [2, 3]);
  assertEquals(runtime.outcomes.includes("no_answer"), true);
  assertEquals(twimlHangup().includes("<Say"), false);
});

Deno.test("early callbacks can arrive before the REST SID write without being clobbered", async () => {
  const runtime = new MemoryVoiceRuntime();
  runtime.begin("night-1", 1, 1);

  await handleTwilioVoice(
    await signedRequest({
      functionName: "twilio-voice",
      query: "night_id=night-1&parent_slot=1&attempt=1",
      params: { CallSid: "CA-early", AnsweredBy: "machine_start" },
    }),
    config(runtime),
  );
  await handleTwilioStatus(
    await signedRequest({
      functionName: "twilio-status",
      query: "night_id=night-1&parent_slot=1&attempt=1",
      params: { CallSid: "CA-early", CallStatus: "completed" },
    }),
    config(runtime),
  );
  assertEquals(runtime.placed.map((call) => call.attempt), [2]);
  assertEquals(runtime.escalationAttempts, 2);

  runtime.bind("night-1", 1, 1, "CA-late-rest");
  assertEquals(runtime.attempts.find((row) => row.attempt === 1)?.callSid, "CA-early");
  assertEquals(runtime.escalationAttempts, 2);
  assertEquals(runtime.escalationSid, "CA-next-2");
  assertEquals(runtime.retryOpen, true);

  const beforeRetry = new MemoryVoiceRuntime();
  beforeRetry.begin("night-1", 1, 1);
  await handleTwilioVoice(
    await signedRequest({
      functionName: "twilio-voice",
      query: "night_id=night-1&parent_slot=1&attempt=1",
      params: { CallSid: "CA-early", AnsweredBy: "machine_start" },
    }),
    config(beforeRetry),
  );
  beforeRetry.bind("night-1", 1, 1, "CA-late-rest");
  assertEquals(beforeRetry.attempts.find((row) => row.attempt === 1)?.callSid, "CA-early");
  assertEquals(beforeRetry.escalationSid, "CA-early");
  assertEquals(beforeRetry.placed, []);
});

Deno.test("duplicate and out-of-order callbacks do not place extra retries", async () => {
  const runtime = new MemoryVoiceRuntime();
  runtime.recordInitialCall("night-1", "CA1");

  const statusFirst = await handleTwilioStatus(
    await signedRequest({
      functionName: "twilio-status",
      query: "night_id=night-1&parent_slot=1&attempt=1",
      params: { CallSid: "CA1", CallStatus: "completed" },
    }),
    config(runtime),
  );
  assertEquals(statusFirst.status, 200);
  assertEquals((await statusFirst.json()).deferred, true);
  assertEquals(runtime.placed.length, 0);
  assertEquals(runtime.attempts[0]?.terminalStatus, "completed");

  const voice = await handleTwilioVoice(
    await signedRequest({
      functionName: "twilio-voice",
      query: "night_id=night-1&parent_slot=1&attempt=1",
      params: { CallSid: "CA1", AnsweredBy: "machine_start" },
    }),
    config(runtime),
  );
  assertEquals(voice.status, 200);
  assertStringIncludes(await voice.text(), "<Hangup/>");
  assertEquals(runtime.placed.map((call) => call.attempt), [2]);

  await handleTwilioVoice(
    await signedRequest({
      functionName: "twilio-voice",
      query: "night_id=night-1&parent_slot=1&attempt=1",
      params: { CallSid: "CA1", AnsweredBy: "machine_start" },
    }),
    config(runtime),
  );

  for (let i = 0; i < 2; i += 1) {
    await handleTwilioStatus(
      await signedRequest({
        functionName: "twilio-status",
        query: "night_id=night-1&parent_slot=1&attempt=1",
        params: { CallSid: "CA1", CallStatus: "completed" },
      }),
      config(runtime),
    );
  }
  assertEquals(runtime.placed.length, 1);
});

Deno.test("acknowledgement races block retries before, during, and after callbacks", async () => {
  const before = new MemoryVoiceRuntime();
  before.recordInitialCall("night-1", "CA1");
  before.acknowledged = true;
  await handleTwilioVoice(
    await signedRequest({
      functionName: "twilio-voice",
      query: "night_id=night-1&parent_slot=1&attempt=1",
      params: { CallSid: "CA1", AnsweredBy: "machine_start" },
    }),
    config(before),
  );
  await handleTwilioStatus(
    await signedRequest({
      functionName: "twilio-status",
      query: "night_id=night-1&parent_slot=1&attempt=1",
      params: { CallSid: "CA1", CallStatus: "completed" },
    }),
    config(before),
  );
  assertEquals(before.placed, []);

  const during = new MemoryVoiceRuntime();
  during.recordInitialCall("night-1", "CA1");
  await handleTwilioVoice(
    await signedRequest({
      functionName: "twilio-voice",
      query: "night_id=night-1&parent_slot=1&attempt=1",
      params: { CallSid: "CA1", AnsweredBy: "machine_start" },
    }),
    config(during),
  );
  during.acknowledged = true;
  await handleTwilioStatus(
    await signedRequest({
      functionName: "twilio-status",
      query: "night_id=night-1&parent_slot=1&attempt=1",
      params: { CallSid: "CA1", CallStatus: "completed" },
    }),
    config(during),
  );
  assertEquals(during.placed, []);

  const pressOne = decideVoicemailRetry({
    nightId: "night-1",
    acknowledged: true,
    answeredBy: "machine_start",
    attempt: 1,
    alreadyClaimed: false,
    terminal: true,
  });
  assertEquals(pressOne.retry, false);
  assertEquals(pressOne.reason, "acknowledged");
});

Deno.test("failed or interrupted retry dispatch does not leave escalation stuck", async () => {
  const failed = new MemoryVoiceRuntime();
  failed.recordInitialCall("night-1", "CA1");
  failed.placeResult = null;
  await handleTwilioVoice(
    await signedRequest({
      functionName: "twilio-voice",
      query: "night_id=night-1&parent_slot=1&attempt=1",
      params: { CallSid: "CA1", AnsweredBy: "machine_start" },
    }),
    config(failed),
  );
  await handleTwilioStatus(
    await signedRequest({
      functionName: "twilio-status",
      query: "night_id=night-1&parent_slot=1&attempt=1",
      params: { CallSid: "CA1", CallStatus: "completed" },
    }),
    config(failed),
  );
  assertEquals(failed.retryOpen, false);
  assertEquals(failed.outcomes.includes("failed"), true);

  const thrown = new MemoryVoiceRuntime();
  thrown.recordInitialCall("night-1", "CA1");
  thrown.placeResult = "throw";
  await handleTwilioVoice(
    await signedRequest({
      functionName: "twilio-voice",
      query: "night_id=night-1&parent_slot=1&attempt=1",
      params: { CallSid: "CA1", AnsweredBy: "machine_start" },
    }),
    config(thrown),
  );
  await handleTwilioStatus(
    await signedRequest({
      functionName: "twilio-status",
      query: "night_id=night-1&parent_slot=1&attempt=1",
      params: { CallSid: "CA1", CallStatus: "completed" },
    }),
    config(thrown),
  );
  assertEquals(thrown.retryOpen, false);
  assertEquals(thrown.outcomes.includes("failed"), true);
  assertEquals(thrown.placed.length, 1);

  const interrupted = new MemoryVoiceRuntime();
  interrupted.recordInitialCall("night-1", "CA1");
  await interrupted.recordAnswer({
    nightId: "night-1",
    parentSlot: 1,
    attempt: 1,
    callSid: "CA1",
    answeredBy: "machine_start",
  });
  await interrupted.recordTerminal({
    nightId: "night-1",
    parentSlot: 1,
    attempt: 1,
    callSid: "CA1",
    callStatus: "completed",
  });
  const claimed = await interrupted.claimRetry({
    nightId: "night-1",
    parentSlot: 1,
    callSid: "CA1",
    answeredBy: "machine_start",
  });
  assertEquals(claimed.retry, true);
  interrupted.now += 46_000;
  const recovered = await interrupted.claimRetry({
    nightId: "night-1",
    parentSlot: 1,
    callSid: "CA1",
    answeredBy: "machine_start",
  });
  assertEquals(recovered.reason, "dispatch_interrupted");
  assertEquals(interrupted.retryOpen, false);
  assertEquals(interrupted.placed, []);
});

Deno.test("human, unknown, missing AnsweredBy, and fax keep the existing answered-call flow", async () => {
  for (const answeredBy of ["human", "unknown", "", null, "fax"]) {
    assertEquals(isVoicemailAnswer(answeredBy), false);
    const decision = decideVoicemailRetry({
      nightId: "night-1",
      acknowledged: false,
      answeredBy,
      attempt: 1,
      alreadyClaimed: false,
      terminal: true,
    });
    assertEquals(decision.retry, false);
    assertEquals(decision.reason, "not_voicemail");
  }

  const runtime = new MemoryVoiceRuntime();
  runtime.recordInitialCall("night-1", "CA-fax");
  const voice = await handleTwilioVoice(
    await signedRequest({
      functionName: "twilio-voice",
      query: "night_id=night-1&parent_slot=1&attempt=1",
      params: { CallSid: "CA-fax", AnsweredBy: "fax" },
    }),
    config(runtime),
  );
  const xml = await voice.text();
  assertStringIncludes(xml, "<Gather");
  assertEquals(xml.includes("<Hangup/>"), false);

  await handleTwilioStatus(
    await signedRequest({
      functionName: "twilio-status",
      query: "night_id=night-1&parent_slot=1&attempt=1",
      params: { CallSid: "CA-fax", CallStatus: "completed" },
    }),
    config(runtime),
  );
  assertEquals(runtime.placed, []);
  assertEquals(runtime.outcomes, ["answered_no_ack"]);

  const action = publicVoiceActionUrl({ webhookBase: BASE, nightId: "night-1", parentSlot: "1" });
  const twiml = twimlGather("Press 1 to acknowledge", action);
  assertStringIncludes(twiml, action);
  assertEquals(action.startsWith("https://"), true);
});

Deno.test("synthetic test calls keep the press-1 flow and never retry", async () => {
  const runtime = new MemoryVoiceRuntime();
  const requestUrl = "http://edge-runtime.internal/twilio-voice?night_id=test&parent_slot=1";
  const params = { CallSid: "CA-test", AnsweredBy: "machine_start" };
  const response = await handleTwilioVoice(
    await signedRequest({
      functionName: "twilio-voice",
      query: "night_id=test&parent_slot=1",
      params,
    }),
    config(runtime),
  );
  const xml = await response.text();
  assertStringIncludes(xml, "<Gather");
  assertStringIncludes(xml, `${BASE}/twilio-voice?night_id=test&parent_slot=1`);
  assertEquals(xml.includes("http://"), false);
  assertEquals(runtime.placed, []);

  const status = await handleTwilioStatus(
    await signedRequest({
      functionName: "twilio-status",
      query: "night_id=test&parent_slot=1",
      params: { CallSid: "CA-test", CallStatus: "completed" },
    }),
    config(runtime),
  );
  assertEquals(status.status, 200);
  assertEquals(runtime.placed, []);
  assertEquals(requestUrl.includes("test"), true);
});

Deno.test("retry destination ignores an untrusted webhook To number", () => {
  assertEquals(
    trustedRetryDestination({ webhookTo: "+19995550199", databasePhone: "+14155550100" }),
    "+14155550100",
  );
});

Deno.test("Twilio signatures accept the public HTTPS URL and reject missing or invalid signatures", async () => {
  const requestUrl = "http://edge-runtime.internal/twilio-voice?night_id=night-1&parent_slot=1&attempt=1";
  const signedUrl = canonicalTwilioUrl({
    webhookBase: BASE,
    functionName: "twilio-voice",
    requestUrl,
  });
  const params = { CallSid: "CA1", AnsweredBy: "human" };
  const signature = await twilioSignature(AUTH, signedUrl, params);
  assertEquals(await validateTwilioSignature({ authToken: AUTH, signature, url: signedUrl, params }), true);
  assertEquals(await validateTwilioSignature({ authToken: AUTH, signature: "nope", url: signedUrl, params }), false);
  assertEquals(await validateTwilioSignature({ authToken: AUTH, signature: null, url: signedUrl, params }), false);
  assertEquals(await validateTwilioSignature({ authToken: AUTH, signature, url: requestUrl, params }), false);

  const unsigned = await handleTwilioVoice(
    new Request(requestUrl, {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: "CallSid=CA1",
    }),
    { authToken: AUTH, webhookBase: BASE, runtime: new MemoryVoiceRuntime() },
  );
  assertEquals(unsigned.status, 401);
});

Deno.test("voicemail retry migration stays service-role only and scopes AMD to curfew calls", async () => {
  const migration = await Deno.readTextFile(
    new URL("../migrations/20261224200000_voicemail_retry.sql", import.meta.url),
  );
  const placeCall = await Deno.readTextFile(new URL("../functions/_shared/twilio.ts", import.meta.url));
  const voiceHandler = await Deno.readTextFile(
    new URL("../functions/_shared/twilio_voice_handler.ts", import.meta.url),
  );
  const statusHandler = await Deno.readTextFile(
    new URL("../functions/_shared/twilio_status_handler.ts", import.meta.url),
  );
  const testCall = await Deno.readTextFile(new URL("../functions/test-wake-call/index.ts", import.meta.url));
  const evaluate = await Deno.readTextFile(
    new URL("../functions/evaluate-curfews/evaluate.ts", import.meta.url),
  );

  assertStringIncludes(migration, "attempt between 1 and 3");
  assertStringIncludes(migration, "revoke all on table public.voice_call_attempts from anon, public, authenticated;");
  assertStringIncludes(migration, "grant execute on function public.claim_voicemail_retry(uuid, smallint, text, text) to service_role;");
  assertStringIncludes(migration, "grant execute on function public.bind_voice_call_sid(uuid, smallint, smallint, text) to service_role;");
  assertStringIncludes(migration, "grant execute on function public.recover_stale_voice_dispatches(uuid) to service_role;");
  assertStringIncludes(migration, "grant execute on function public.recover_voice_call_work(uuid) to service_role;");
  assertStringIncludes(migration, "grant execute on function public.fail_voice_dispatch(uuid, smallint, smallint, uuid) to service_role;");
  assertEquals(migration.includes("to anon"), false);
  assertEquals(migration.includes("'fax'"), false);
  assertStringIncludes(placeCall, 'body.set("MachineDetection", "Enable")');
  assertStringIncludes(placeCall, "if (input.machineDetection)");
  assertStringIncludes(placeCall, "twilioFunctionUrl");
  assertEquals(testCall.includes("machineDetection"), false);
  assertStringIncludes(evaluate, "machineDetection: true");
  assertStringIncludes(evaluate, "recover_stale_voice_dispatches");
  assertStringIncludes(evaluate, "recover_voice_call_work");
  assertStringIncludes(evaluate, "begin_voice_attempt");
  assertStringIncludes(evaluate, "claimed");
  assertStringIncludes(evaluate, "bind_voice_call_sid");
  assertStringIncludes(voiceHandler, "recordedTerminal");
  assertStringIncludes(statusHandler, "placeRetry");
  assertStringIncludes(statusHandler, "awaiting_classification");
  assertEquals(statusHandler.includes("Waiting for answering-machine classification"), false);
  assertStringIncludes(voiceHandler, "authenticateTwilioRequest");
  assertStringIncludes(statusHandler, "authenticateTwilioRequest");
  assertStringIncludes(voiceHandler, "TWILIO_VOICE_WEBHOOK_BASE");
});

Deno.test("late REST failure cannot clear an active retry after the CallSid is bound", async () => {
  const runtime = new MemoryVoiceRuntime();
  runtime.recordInitialCall("night-1", "CA1");
  await runtime.recordAnswer({
    nightId: "night-1",
    parentSlot: 1,
    attempt: 1,
    callSid: "CA1",
    answeredBy: "machine_start",
  });
  await runtime.recordTerminal({
    nightId: "night-1",
    parentSlot: 1,
    attempt: 1,
    callSid: "CA1",
    callStatus: "completed",
  });
  const claimed = await runtime.claimRetry({
    nightId: "night-1",
    parentSlot: 1,
    callSid: "CA1",
    answeredBy: "machine_start",
  });
  assertEquals(claimed.retry, true);
  await runtime.bindSid({
    nightId: "night-1",
    parentSlot: 1,
    attempt: 2,
    callSid: "CA-retry-2",
  });
  await runtime.failDispatch("night-1", 1, 2, claimed.dispatchToken ?? null);
  assertEquals(runtime.retryOpen, true);
  assertEquals(runtime.attempts.find((row) => row.attempt === 2)?.callSid, "CA-retry-2");
  assertEquals(runtime.outcomes.includes("failed"), false);

  await runtime.failDispatch("night-1", 1, 2, "wrong-token");
  assertEquals(runtime.retryOpen, true);
});

Deno.test("overlapping initial claims place only one first call", () => {
  const runtime = new MemoryVoiceRuntime();
  const first = runtime.begin("night-1", 1, 1);
  const second = runtime.begin("night-1", 1, 1);
  assertEquals(first.claimed, true);
  assertEquals(second.claimed, false);
  assertEquals(runtime.attempts.filter((row) => row.attempt === 1).length, 1);
});

Deno.test("acknowledgement and destination read errors fail closed before placing a retry", async () => {
  const runtime = new MemoryVoiceRuntime();
  runtime.recordInitialCall("night-1", "CA1");
  await handleTwilioVoice(
    await signedRequest({
      functionName: "twilio-voice",
      query: "night_id=night-1&parent_slot=1&attempt=1",
      params: { CallSid: "CA1", AnsweredBy: "machine_start" },
    }),
    config(runtime),
  );
  runtime.readError = "escalations unavailable";
  const status = await handleTwilioStatus(
    await signedRequest({
      functionName: "twilio-status",
      query: "night_id=night-1&parent_slot=1&attempt=1",
      params: { CallSid: "CA1", CallStatus: "completed" },
    }),
    config(runtime),
  );
  assertEquals(status.status, 503);
  assertEquals(runtime.placed, []);
});

Deno.test("webhook URL normalization strips trailing slashes and preserves the query string", async () => {
  const { twilioFunctionUrl, normalizeWebhookBase } = await import("../functions/_shared/webhook_url.ts");
  assertEquals(normalizeWebhookBase("https://example.functions.supabase.co///"), "https://example.functions.supabase.co");
  assertEquals(
    twilioFunctionUrl("https://example.functions.supabase.co/", "twilio-voice", "night_id=night-1&parent_slot=1"),
    "https://example.functions.supabase.co/twilio-voice?night_id=night-1&parent_slot=1",
  );
  assertEquals(
    canonicalTwilioUrl({
      webhookBase: "https://example.functions.supabase.co///",
      functionName: "twilio-voice",
      requestUrl: "http://edge-runtime.internal/twilio-voice?night_id=night-1&parent_slot=1&attempt=1",
    }),
    "https://example.functions.supabase.co/twilio-voice?night_id=night-1&parent_slot=1&attempt=1",
  );
  assertEquals(
    publicVoiceActionUrl({
      webhookBase: "https://example.functions.supabase.co/",
      nightId: "night-1",
      parentSlot: "1",
    }).includes("//twilio-voice"),
    false,
  );

  const trailing = "https://example.functions.supabase.co/";
  const requestUrl = "http://edge-runtime.internal/twilio-voice?night_id=test&parent_slot=1";
  const signedUrl = canonicalTwilioUrl({
    webhookBase: trailing,
    functionName: "twilio-voice",
    requestUrl,
  });
  const params = { CallSid: "CA-test" };
  const signature = await twilioSignature(AUTH, signedUrl, params);
  const response = await handleTwilioVoice(
    new Request(requestUrl, {
      method: "POST",
      headers: {
        "Content-Type": "application/x-www-form-urlencoded",
        "X-Twilio-Signature": signature,
      },
      body: new URLSearchParams(params),
    }),
    { authToken: AUTH, webhookBase: trailing, runtime: new MemoryVoiceRuntime() },
  );
  assertEquals(response.status, 200);
  const xml = await response.text();
  assertStringIncludes(xml, "https://example.functions.supabase.co/twilio-voice?night_id=test&parent_slot=1");
  assertEquals(xml.includes("//twilio-voice"), false);
});
