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
  assertStringIncludes(migration, "grant execute on function public.begin_voice_attempt(uuid, smallint, smallint, text) to service_role;");
  assertStringIncludes(migration, "grant execute on function public.voice_retry_recipient_matches(uuid, smallint, text) to service_role;");
  assertStringIncludes(migration, "revoke all on function public.voice_call_terminal_confirmed(text) from public, anon, authenticated;");
  assertStringIncludes(migration, "revoke all on function public.voice_parent_sequence_closed(uuid, smallint) from public, anon, authenticated;");
  assertStringIncludes(migration, "voice_call_terminal_confirmed");
  assertStringIncludes(migration, "unconfirmed_terminal");
  assertStringIncludes(migration, "sequence_closed");
  assertStringIncludes(migration, "parent1_retry_active");
  assertStringIncludes(migration, "voice_parent1_blocks_parent2");
  assertStringIncludes(migration, "revoke all on function public.voice_parent1_blocks_parent2(uuid) from public, anon, authenticated;");
  assertStringIncludes(migration, "Canonical lock order for every voicemail RPC on a night:");
  assertStringIncludes(migration, "escalations row FOR UPDATE, after inserting a placeholder if missing");
  assertStringIncludes(migration, "nights row FOR UPDATE");
  assertStringIncludes(migration, "voice_call_attempts rows FOR UPDATE, in parent_slot then attempt order");
  assertEquals(migration.includes("pg_advisory_xact_lock"), false);
  assertEquals(migration.includes("to anon"), false);
  assertEquals(migration.includes("'fax'"), false);
  assertStringIncludes(placeCall, 'body.set("MachineDetection", "Enable")');
  assertStringIncludes(placeCall, "if (input.machineDetection)");
  assertStringIncludes(placeCall, "twilioFunctionUrl");
  assertEquals(testCall.includes("machineDetection"), false);
  assertStringIncludes(evaluate, "machineDetection: true");
  assertStringIncludes(evaluate, "recover_stale_voice_dispatches");
  assertStringIncludes(evaluate, "recover_voice_call_work");
  assertStringIncludes(evaluate, "pending_confirmations");
  assertStringIncludes(evaluate, "lookupCallStatus");
  assertStringIncludes(evaluate, "begin_voice_attempt");
  assertStringIncludes(placeCall, "Calls/${encodeURIComponent(callSid)}.json");
  assertStringIncludes(evaluate, "claimed");
  assertStringIncludes(evaluate, "bind_voice_call_sid");
  assertStringIncludes(voiceHandler, "recordedTerminal");
  assertStringIncludes(statusHandler, "dispatchClaimedRetry");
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

Deno.test("Order A: Parent 2 claim first blocks a later Parent 1 retry", async () => {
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
  const parent2 = runtime.begin("night-1", 2, 1, "+14155550101");
  assertEquals(parent2.claimed, true);
  const retry = await runtime.claimRetry({
    nightId: "night-1",
    parentSlot: 1,
    callSid: "CA1",
    answeredBy: "machine_start",
  });
  assertEquals(retry.retry, false);
  assertEquals(retry.reason, "sequence_closed");
  assertEquals(runtime.attempts.filter((row) => row.parentSlot === 1).length, 1);
  assertEquals(runtime.placed, []);
});

Deno.test("Order B: Parent 1 retry claim first blocks Parent 2", async () => {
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
  const retry = await runtime.claimRetry({
    nightId: "night-1",
    parentSlot: 1,
    callSid: "CA1",
    answeredBy: "machine_start",
  });
  assertEquals(retry.retry, true);
  assertEquals(runtime.retryOpen, true);
  const parent2 = runtime.begin("night-1", 2, 1, "+14155550101");
  assertEquals(parent2.claimed, false);
  assertEquals(parent2.reason, "parent1_retry_active");
  assertEquals(runtime.attempts.filter((row) => row.parentSlot === 2).length, 0);
  assertEquals(runtime.parent2Started, false);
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

Deno.test("bound completed retry with no AnsweredBy unblocks Parent 2 after the grace window", async () => {
  const runtime = new MemoryVoiceRuntime();
  runtime.recordInitialCall("night-1", "CA1");
  await runtime.recordAnswer({
    nightId: "night-1",
    parentSlot: 1,
    attempt: 1,
    callSid: "CA1",
    answeredBy: "machine_start",
  });
  await handleTwilioStatus(
    await signedRequest({
      functionName: "twilio-status",
      query: "night_id=night-1&parent_slot=1&attempt=1",
      params: { CallSid: "CA1", CallStatus: "completed" },
    }),
    config(runtime),
  );
  assertEquals(runtime.placed.map((call) => call.attempt), [2]);
  runtime.bind("night-1", 1, 2, "CA-retry-2");

  const status = await handleTwilioStatus(
    await signedRequest({
      functionName: "twilio-status",
      query: "night_id=night-1&parent_slot=1&attempt=2",
      params: { CallSid: "CA-retry-2", CallStatus: "completed" },
    }),
    config(runtime),
  );
  assertEquals(status.status, 200);
  assertEquals((await status.json()).deferred, true);
  assertEquals(runtime.retryOpen, true);
  assertEquals(runtime.placed.length, 1);

  runtime.recoverUnclassifiedTerminal();
  assertEquals(runtime.retryOpen, true);

  runtime.now += 91_000;
  runtime.recoverUnclassifiedTerminal();
  assertEquals(runtime.retryOpen, false);
  assertEquals(runtime.placed.length, 1);
  assertEquals(runtime.outcomes.includes("answered_no_ack"), true);
});

Deno.test("recovered voicemail retry requires a confirmed terminal Twilio status", async () => {
  const { confirmPendingVoiceRecoveries } = await import("../functions/_shared/voice_recovery.ts");
  const pending = [{ parent_slot: 1, attempt: 1, call_sid: "CA-missing", answered_by: "machine_start" }];

  const confirmedAdmin = fakeRecoveryAdmin();
  const confirmed = await confirmPendingVoiceRecoveries({
    admin: confirmedAdmin as never,
    nightId: "night-1",
    pending,
    lookupCallStatus: async () => "completed",
  });
  assertEquals(confirmed.length, 1);
  assertEquals(confirmedAdmin.calls.includes("record_voice_terminal"), true);
  assertEquals(confirmedAdmin.calls.includes("claim_voicemail_retry"), true);

  const liveAdmin = fakeRecoveryAdmin();
  const live = await confirmPendingVoiceRecoveries({
    admin: liveAdmin as never,
    nightId: "night-1",
    pending,
    lookupCallStatus: async () => "in-progress",
  });
  assertEquals(live, []);
  assertEquals(liveAdmin.calls, []);

  const failedAdmin = fakeRecoveryAdmin();
  const failed = await confirmPendingVoiceRecoveries({
    admin: failedAdmin as never,
    nightId: "night-1",
    pending,
    lookupCallStatus: async () => null,
  });
  assertEquals(failed, []);
  assertEquals(failedAdmin.calls, []);

  const unknownAdmin = fakeRecoveryAdmin();
  const unknown = await confirmPendingVoiceRecoveries({
    admin: unknownAdmin as never,
    nightId: "night-1",
    pending,
    lookupCallStatus: async () => "queued",
  });
  assertEquals(unknown, []);
  assertEquals(unknownAdmin.calls, []);

  const errorAdmin = fakeRecoveryAdmin();
  const errored = await confirmPendingVoiceRecoveries({
    admin: errorAdmin as never,
    nightId: "night-1",
    pending,
    lookupCallStatus: async () => {
      throw new Error("twilio lookup failed");
    },
  });
  assertEquals(errored, []);
  assertEquals(errorAdmin.calls, []);

  const ringingAdmin = fakeRecoveryAdmin();
  const ringing = await confirmPendingVoiceRecoveries({
    admin: ringingAdmin as never,
    nightId: "night-1",
    pending,
    lookupCallStatus: async () => "ringing",
  });
  assertEquals(ringing, []);
  assertEquals(ringingAdmin.calls, []);
});

Deno.test("acknowledgement blocks the initial claim and aborts dispatch after claim", async () => {
  const initial = new MemoryVoiceRuntime();
  initial.acknowledged = true;
  assertEquals(initial.begin("night-1", 1, 1).claimed, false);

  const normal = new MemoryVoiceRuntime();
  normal.recordInitialCall("night-1", "CA1");
  await normal.recordAnswer({
    nightId: "night-1",
    parentSlot: 1,
    attempt: 1,
    callSid: "CA1",
    answeredBy: "machine_start",
  });
  await normal.recordTerminal({
    nightId: "night-1",
    parentSlot: 1,
    attempt: 1,
    callSid: "CA1",
    callStatus: "completed",
  });
  const claimed = await normal.claimRetry({
    nightId: "night-1",
    parentSlot: 1,
    callSid: "CA1",
    answeredBy: "machine_start",
  });
  assertEquals(claimed.retry, true);
  normal.acknowledged = true;
  const { dispatchClaimedRetry } = await import("../functions/_shared/voice_retry_dispatch.ts");
  assertEquals(
    await dispatchClaimedRetry({
      runtime: normal,
      nightId: "night-1",
      parentSlot: 1,
      nextAttempt: 2,
      dispatchToken: claimed.dispatchToken ?? null,
      originalCalledTo: claimed.calledTo ?? null,
    }),
    "acknowledged",
  );
  assertEquals(normal.placed, []);
  assertEquals(normal.retryOpen, false);

  const recovered = new MemoryVoiceRuntime();
  recovered.recordInitialCall("night-1", "CA1");
  await recovered.recordAnswer({
    nightId: "night-1",
    parentSlot: 1,
    attempt: 1,
    callSid: "CA1",
    answeredBy: "machine_start",
  });
  await recovered.recordTerminal({
    nightId: "night-1",
    parentSlot: 1,
    attempt: 1,
    callSid: "CA1",
    callStatus: "completed",
  });
  const recoveredClaim = await recovered.claimRetry({
    nightId: "night-1",
    parentSlot: 1,
    callSid: "CA1",
    answeredBy: "machine_start",
  });
  recovered.acknowledged = true;
  assertEquals(
    await dispatchClaimedRetry({
      runtime: recovered,
      nightId: "night-1",
      parentSlot: 1,
      nextAttempt: recoveredClaim.attempt ?? 2,
      dispatchToken: recoveredClaim.dispatchToken ?? null,
    }),
    "acknowledged",
  );
  assertEquals(recovered.placed, []);
});

Deno.test("retry fails safely when the routed recipient no longer matches the original called number", async () => {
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
  runtime.databasePhone = "+14155550999";
  const status = await handleTwilioStatus(
    await signedRequest({
      functionName: "twilio-status",
      query: "night_id=night-1&parent_slot=1&attempt=1",
      params: { CallSid: "CA1", CallStatus: "completed", To: "+19995550199" },
    }),
    config(runtime),
  );
  assertEquals(status.status, 200);
  assertEquals((await status.json()).reason, "recipient_changed");
  assertEquals(runtime.placed, []);
  assertEquals(runtime.retryOpen, false);
});

Deno.test("synthetic callback_timeout does not authorize a voicemail retry", async () => {
  const runtime = new MemoryVoiceRuntime();
  runtime.recordInitialCall("night-1", "CA1");
  const attempt = runtime.attempts[0]!;
  attempt.terminalStatus = "callback_timeout";
  attempt.terminalAt = runtime.now;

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
  assertEquals(runtime.placed, []);

  const claim = await runtime.claimRetry({
    nightId: "night-1",
    parentSlot: 1,
    callSid: "CA1",
    answeredBy: "machine_start",
  });
  assertEquals(claim.retry, false);
  assertEquals(claim.reason, "unconfirmed_terminal");
  assertEquals(runtime.placed, []);

  const status = await handleTwilioStatus(
    await signedRequest({
      functionName: "twilio-status",
      query: "night_id=night-1&parent_slot=1&attempt=1",
      params: { CallSid: "CA1", CallStatus: "completed" },
    }),
    config(runtime),
  );
  assertEquals(status.status, 200);
  assertEquals(runtime.attempts[0]?.terminalStatus, "completed");
  assertEquals(runtime.placed.map((call) => call.attempt), [2]);
});

Deno.test("late confirmed voicemail cannot retry after timeout recovery closed Parent 1", async () => {
  const runtime = new MemoryVoiceRuntime();
  runtime.recordInitialCall("night-1", "CA1");
  await runtime.recordAnswer({
    nightId: "night-1",
    parentSlot: 1,
    attempt: 1,
    callSid: "CA1",
    answeredBy: "machine_start",
  });
  runtime.attempts[0]!.terminalStatus = "callback_timeout";
  runtime.attempts[0]!.terminalAt = runtime.now;
  runtime.sequenceClosedFlag = true;
  runtime.retryOpen = false;

  const status = await handleTwilioStatus(
    await signedRequest({
      functionName: "twilio-status",
      query: "night_id=night-1&parent_slot=1&attempt=1",
      params: { CallSid: "CA1", CallStatus: "completed" },
    }),
    config(runtime),
  );
  assertEquals(status.status, 200);
  assertEquals((await status.json()).reason, "sequence_closed");
  assertEquals(runtime.placed, []);
  assertEquals(runtime.retryOpen, false);

  await handleTwilioVoice(
    await signedRequest({
      functionName: "twilio-voice",
      query: "night_id=night-1&parent_slot=1&attempt=1",
      params: { CallSid: "CA1", AnsweredBy: "machine_start" },
    }),
    config(runtime),
  );
  await runtime.bindSid({ nightId: "night-1", parentSlot: 1, attempt: 2, callSid: "CA-late" });
  assertEquals(runtime.begin("night-1", 1, 2).reason, "sequence_closed");
  assertEquals(runtime.placed, []);
  assertEquals(runtime.retryOpen, false);
});

Deno.test("late Parent 1 callbacks cannot reopen retries after Parent 2 starts", async () => {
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
  runtime.sequenceClosedFlag = true;
  runtime.parent2Started = true;
  runtime.retryOpen = false;

  const status = await handleTwilioStatus(
    await signedRequest({
      functionName: "twilio-status",
      query: "night_id=night-1&parent_slot=1&attempt=1",
      params: { CallSid: "CA1", CallStatus: "completed" },
    }),
    config(runtime),
  );
  assertEquals(status.status, 200);
  assertEquals((await status.json()).reason, "sequence_closed");
  assertEquals(runtime.placed, []);
  assertEquals(runtime.retryOpen, false);

  const voice = await handleTwilioVoice(
    await signedRequest({
      functionName: "twilio-voice",
      query: "night_id=night-1&parent_slot=1&attempt=1",
      params: { CallSid: "CA1", AnsweredBy: "machine_start" },
    }),
    config(runtime),
  );
  assertEquals(voice.status, 200);
  assertEquals(runtime.placed, []);
  assertEquals(runtime.retryOpen, false);

  await handleTwilioStatus(
    await signedRequest({
      functionName: "twilio-status",
      query: "night_id=night-1&parent_slot=1&attempt=1",
      params: { CallSid: "CA1", CallStatus: "completed" },
    }),
    config(runtime),
  );
  assertEquals(runtime.placed, []);
  assertEquals(runtime.retryOpen, false);
});

Deno.test("acknowledgement during route lookup aborts a normal voicemail retry", async () => {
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
  runtime.ackDuringResolve = true;
  const status = await handleTwilioStatus(
    await signedRequest({
      functionName: "twilio-status",
      query: "night_id=night-1&parent_slot=1&attempt=1",
      params: { CallSid: "CA1", CallStatus: "completed" },
    }),
    config(runtime),
  );
  assertEquals(status.status, 200);
  assertEquals((await status.json()).reason, "acknowledged");
  assertEquals(runtime.placed, []);
  assertEquals(runtime.retryOpen, false);
});

function fakeRecoveryAdmin() {
  const calls: string[] = [];
  return {
    calls,
    rpc(name: string) {
      calls.push(name);
      if (name === "record_voice_terminal") {
        return Promise.resolve({ data: { ok: true }, error: null });
      }
      if (name === "claim_voicemail_retry") {
        return Promise.resolve({
          data: { retry: true, attempt: 2, dispatch_token: "token-2", called_to: "+14155550100" },
          error: null,
        });
      }
      return Promise.resolve({ data: { ok: true }, error: null });
    },
  };
}
