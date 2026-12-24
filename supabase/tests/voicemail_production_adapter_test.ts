import { assertEquals, assertRejects, assertStringIncludes } from "jsr:@std/assert";
import { handleTwilioStatus } from "../functions/_shared/twilio_status_handler.ts";
import { handleTwilioVoice } from "../functions/_shared/twilio_voice_handler.ts";
import { supabaseVoiceRuntime } from "../functions/_shared/voice_call_runtime.ts";
import {
  canonicalTwilioUrl,
  twilioSignature,
} from "../functions/_shared/twilio_signature.ts";
import type { SupabaseClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";

const AUTH = "test-twilio-auth-token";
const BASE = "https://example.functions.supabase.co";
const NIGHT = "11111111-1111-1111-1111-111111111111";

type RpcCall = { name: string; params: Record<string, unknown> };

class FakeQuery {
  constructor(
    private readonly table: string,
    private readonly store: FakeAdmin,
  ) {}
  select() {
    return this;
  }
  eq() {
    return this;
  }
  order() {
    return this;
  }
  limit() {
    return this;
  }
  update() {
    return this;
  }
  upsert() {
    return Promise.resolve({ data: null, error: null });
  }
  maybeSingle() {
    if (this.store.readError) {
      return Promise.resolve({ data: null, error: { message: this.store.readError } });
    }
    if (this.table === "nights") {
      return Promise.resolve({ data: { id: NIGHT, status: this.store.nightStatus, teen_id: "teen", family_id: "family" }, error: null });
    }
    if (this.table === "escalations") {
      return Promise.resolve({
        data: {
          acknowledged_at: this.store.acknowledgedAt,
          parent1_call_outcome: this.store.outcome,
          parent1_retry_open: this.store.parent1RetryOpen,
          parent2_call_at: this.store.parent2CallAt,
          parent2_call_attempts: this.store.parent2CallAttempts,
          parent2_retry_open: this.store.parent2RetryOpen,
          parent2_call_outcome: this.store.parent2Outcome,
        },
        error: null,
      });
    }
    return Promise.resolve({ data: null, error: null });
  }
}

class FakeAdmin {
  calls: RpcCall[] = [];
  nightStatus = "escalating";
  acknowledgedAt: string | null = null;
  outcome: string | null = null;
  parent1RetryOpen = true;
  parent2CallAt: string | null = null;
  parent2CallAttempts = 0;
  parent2RetryOpen = false;
  parent2Outcome: string | null = null;
  readError: string | null = null;
  rpcImpl: (name: string, params: Record<string, unknown>) => { data: unknown; error: { message: string } | null } =
    (name) => {
      if (name === "record_voice_answer") {
        return { data: { ok: true, attempt: 1, voicemail: true, terminal: false, answered_by: "machine_end_beep" }, error: null };
      }
      if (name === "record_voice_terminal") {
        return {
          data: {
            ok: true,
            attempt: 1,
            answered_by: "machine_start",
            voicemail: true,
            acknowledged: false,
          },
          error: null,
        };
      }
      if (name === "claim_voicemail_retry") {
        return { data: { retry: true, attempt: 2, reason: "voicemail", dispatch_token: "token-2", called_to: "+14155550100" }, error: null };
      }
      if (name === "bind_voice_call_sid") return { data: { ok: true, call_sid: "CA-retry" }, error: null };
      if (name === "fail_voice_dispatch") return { data: { ok: true }, error: null };
      if (name === "voice_retry_recipient_matches") return { data: { ok: true, match: true }, error: null };
      return { data: { ok: true }, error: null };
    };

  rpc(name: string, params: Record<string, unknown>) {
    this.calls.push({ name, params });
    return Promise.resolve(this.rpcImpl(name, params));
  }

  from(table: string) {
    return new FakeQuery(table, this);
  }
}

function runtimeFor(admin: FakeAdmin, place: () => Promise<string | null>) {
  const runtime = supabaseVoiceRuntime(admin as unknown as SupabaseClient);
  return {
    ...runtime,
    resolvePhone: async () => "+14155550100",
    placeRetry: place,
  };
}

async function signedRequest(functionName: "twilio-voice" | "twilio-status", query: string, params: Record<string, string>) {
  const requestUrl = `http://edge-runtime.internal/${functionName}?${query}`;
  const signedUrl = canonicalTwilioUrl({ webhookBase: BASE, functionName, requestUrl });
  const signature = await twilioSignature(AUTH, signedUrl, params);
  return new Request(requestUrl, {
    method: "POST",
    headers: {
      "Content-Type": "application/x-www-form-urlencoded",
      "X-Twilio-Signature": signature,
    },
    body: new URLSearchParams(params),
  });
}

Deno.test("production voice adapter records the answer through record_voice_answer and never places a retry", async () => {
  const admin = new FakeAdmin();
  let placed = 0;
  const response = await handleTwilioVoice(
    await signedRequest("twilio-voice", `night_id=${NIGHT}&parent_slot=1&attempt=1`, {
      CallSid: "CA1",
      AnsweredBy: "machine_end_beep",
    }),
    { authToken: AUTH, webhookBase: BASE, runtime: runtimeFor(admin, async () => {
      placed += 1;
      return "CA-retry";
    }) },
  );
  assertEquals(response.status, 200);
  assertStringIncludes(await response.text(), "<Hangup/>");
  assertEquals(placed, 0);
  assertEquals(admin.calls.map((call) => call.name), ["record_voice_answer"]);
  assertEquals(admin.calls[0]?.params, {
    p_night_id: NIGHT,
    p_parent_slot: 1,
    p_attempt: 1,
    p_call_sid: "CA1",
    p_answered_by: "machine_end_beep",
  });
});

Deno.test("production status adapter claims and binds through the real RPC names", async () => {
  const admin = new FakeAdmin();
  const placed: number[] = [];
  const response = await handleTwilioStatus(
    await signedRequest("twilio-status", `night_id=${NIGHT}&parent_slot=1&attempt=1`, {
      CallSid: "CA1",
      CallStatus: "completed",
    }),
    { authToken: AUTH, webhookBase: BASE, runtime: runtimeFor(admin, async () => {
      placed.push(2);
      return "CA-retry";
    }) },
  );
  assertEquals(response.status, 200);
  assertEquals(placed, [2]);
  assertEquals(admin.calls.map((call) => call.name), [
    "record_voice_terminal",
    "claim_voicemail_retry",
    "voice_retry_recipient_matches",
    "bind_voice_call_sid",
  ]);
  assertEquals(admin.calls[0]?.params, {
    p_night_id: NIGHT,
    p_parent_slot: 1,
    p_attempt: 1,
    p_call_sid: "CA1",
    p_call_status: "completed",
  });
  assertEquals(admin.calls[1]?.params, {
    p_night_id: NIGHT,
    p_parent_slot: 1,
    p_call_sid: "CA1",
    p_answered_by: "machine_start",
  });
  assertEquals(admin.calls[2]?.params, {
    p_night_id: NIGHT,
    p_parent_slot: 1,
    p_current_phone: "+14155550100",
  });
  assertEquals(admin.calls[3]?.params, {
    p_night_id: NIGHT,
    p_parent_slot: 1,
    p_attempt: 2,
    p_call_sid: "CA-retry",
  });
});

Deno.test("production adapter maps SQL nulls, claim failures, and acknowledgement read errors", async () => {
  const admin = new FakeAdmin();
  const runtime = supabaseVoiceRuntime(admin as unknown as SupabaseClient);

  admin.rpcImpl = () => ({
    data: { ok: true, attempt: 1, answered_by: null, voicemail: false, acknowledged: false },
    error: null,
  });
  const terminal = await runtime.recordTerminal({
    nightId: NIGHT,
    parentSlot: 1,
    attempt: 1,
    callSid: "CA1",
    callStatus: "completed",
  });
  assertEquals(terminal.answeredBy, null);
  assertEquals(terminal.ok, true);

  admin.rpcImpl = () => ({ data: null, error: { message: "rpc down" } });
  assertEquals(await runtime.claimRetry({
    nightId: NIGHT,
    parentSlot: 1,
    callSid: "CA1",
    answeredBy: "machine_start",
  }), { retry: false, reason: "claim_failed" });

  admin.rpcImpl = () => ({ data: { ok: false, reason: "sid_mismatch" }, error: null });
  await assertRejects(() =>
    runtime.recordAnswer({
      nightId: NIGHT,
      parentSlot: 1,
      attempt: 1,
      callSid: "CA1",
      answeredBy: "machine_start",
    })
  );

  admin.readError = "nights unavailable";
  await assertRejects(() => runtime.isAcknowledged(NIGHT));

  admin.readError = null;
  admin.rpcImpl = () => ({ data: { ok: false }, error: null });
  await assertRejects(() => runtime.failDispatch(NIGHT, 1, 2, "token-2"));

  admin.readError = "nights unavailable";
  await assertRejects(() => runtime.loadScript(NIGHT));
});

Deno.test("production status adapter releases the retry lock when placeRetry throws", async () => {
  const admin = new FakeAdmin();
  const response = await handleTwilioStatus(
    await signedRequest("twilio-status", `night_id=${NIGHT}&parent_slot=1&attempt=1`, {
      CallSid: "CA1",
      CallStatus: "completed",
    }),
    { authToken: AUTH, webhookBase: BASE, runtime: runtimeFor(admin, async () => {
      throw new Error("network timeout");
    }) },
  );
  assertEquals(response.status, 200);
  assertEquals(admin.calls.map((call) => call.name).includes("fail_voice_dispatch"), true);
  assertEquals(admin.calls.find((call) => call.name === "fail_voice_dispatch")?.params, {
    p_night_id: NIGHT,
    p_parent_slot: 1,
    p_attempt: 2,
    p_dispatch_token: "token-2",
  });
});

Deno.test("production status adapter does not place a retry when SQL rejects an unconfirmed terminal", async () => {
  const admin = new FakeAdmin();
  admin.rpcImpl = (name) => {
    if (name === "record_voice_terminal") {
      return {
        data: { ok: true, attempt: 1, answered_by: "machine_start", voicemail: true, acknowledged: false },
        error: null,
      };
    }
    if (name === "claim_voicemail_retry") {
      return { data: { retry: false, reason: "unconfirmed_terminal", attempt: 1 }, error: null };
    }
    return { data: { ok: true }, error: null };
  };
  let placed = 0;
  const response = await handleTwilioStatus(
    await signedRequest("twilio-status", `night_id=${NIGHT}&parent_slot=1&attempt=1`, {
      CallSid: "CA1",
      CallStatus: "completed",
    }),
    { authToken: AUTH, webhookBase: BASE, runtime: runtimeFor(admin, async () => {
      placed += 1;
      return "CA-retry";
    }) },
  );
  assertEquals(response.status, 200);
  assertEquals((await response.json()).reason, "unconfirmed_terminal");
  assertEquals(placed, 0);
});

Deno.test("production status adapter persists unclassified terminal callbacks without requiring replay", async () => {
  const admin = new FakeAdmin();
  admin.rpcImpl = (name) => {
    if (name === "record_voice_terminal") {
      return {
        data: { ok: true, attempt: 1, answered_by: null, voicemail: false, acknowledged: false },
        error: null,
      };
    }
    return { data: { ok: true }, error: null };
  };
  let placed = 0;
  const response = await handleTwilioStatus(
    await signedRequest("twilio-status", `night_id=${NIGHT}&parent_slot=1&attempt=1`, {
      CallSid: "CA1",
      CallStatus: "completed",
    }),
    { authToken: AUTH, webhookBase: BASE, runtime: runtimeFor(admin, async () => {
      placed += 1;
      return "CA-retry";
    }) },
  );
  assertEquals(response.status, 200);
  assertEquals((await response.json()).deferred, true);
  assertEquals(placed, 0);
  assertEquals(admin.calls.map((call) => call.name), ["record_voice_terminal"]);
});

Deno.test("production voice adapter recovers a retry when terminal status is already stored", async () => {
  const admin = new FakeAdmin();
  admin.rpcImpl = (name) => {
    if (name === "record_voice_answer") {
      return {
        data: {
          ok: true,
          attempt: 1,
          voicemail: true,
          terminal: true,
          answered_by: "machine_start",
          call_sid: "CA1",
        },
        error: null,
      };
    }
    if (name === "claim_voicemail_retry") {
      return { data: { retry: true, attempt: 2, reason: "voicemail", dispatch_token: "token-2", called_to: "+14155550100" }, error: null };
    }
    if (name === "bind_voice_call_sid") return { data: { ok: true, call_sid: "CA-retry" }, error: null };
    if (name === "voice_retry_recipient_matches") return { data: { ok: true, match: true }, error: null };
    return { data: { ok: true }, error: null };
  };
  let placed = 0;
  const response = await handleTwilioVoice(
    await signedRequest("twilio-voice", `night_id=${NIGHT}&parent_slot=1&attempt=1`, {
      CallSid: "CA1",
      AnsweredBy: "machine_start",
    }),
    { authToken: AUTH, webhookBase: BASE, runtime: runtimeFor(admin, async () => {
      placed += 1;
      return "CA-retry";
    }) },
  );
  assertEquals(response.status, 200);
  assertStringIncludes(await response.text(), "<Hangup/>");
  assertEquals(placed, 1);
  assertEquals(admin.calls.map((call) => call.name), [
    "record_voice_answer",
    "claim_voicemail_retry",
    "voice_retry_recipient_matches",
    "bind_voice_call_sid",
  ]);
});

Deno.test("production voice adapter does not claim a retry when SQL reports an unconfirmed terminal", async () => {
  const admin = new FakeAdmin();
  admin.rpcImpl = (name) => {
    if (name === "record_voice_answer") {
      return {
        data: {
          ok: true,
          attempt: 1,
          voicemail: true,
          terminal: false,
          answered_by: "machine_start",
          terminal_status: "callback_timeout",
          call_sid: "CA1",
        },
        error: null,
      };
    }
    return { data: { ok: true }, error: null };
  };
  let placed = 0;
  const response = await handleTwilioVoice(
    await signedRequest("twilio-voice", `night_id=${NIGHT}&parent_slot=1&attempt=1`, {
      CallSid: "CA1",
      AnsweredBy: "machine_start",
    }),
    { authToken: AUTH, webhookBase: BASE, runtime: runtimeFor(admin, async () => {
      placed += 1;
      return "CA-retry";
    }) },
  );
  assertEquals(response.status, 200);
  assertStringIncludes(await response.text(), "<Hangup/>");
  assertEquals(placed, 0);
  assertEquals(admin.calls.map((call) => call.name), ["record_voice_answer"]);
});

Deno.test("production status adapter places no retry after Parent 2 closes the Parent 1 sequence", async () => {
  const admin = new FakeAdmin();
  admin.parent2CallAt = "2026-12-24T21:12:00Z";
  admin.parent2CallAttempts = 1;
  admin.parent1RetryOpen = false;
  admin.outcome = "failed";
  let placed = 0;
  const response = await handleTwilioStatus(
    await signedRequest("twilio-status", `night_id=${NIGHT}&parent_slot=1&attempt=1`, {
      CallSid: "CA1",
      CallStatus: "completed",
    }),
    { authToken: AUTH, webhookBase: BASE, runtime: runtimeFor(admin, async () => {
      placed += 1;
      return "CA-retry";
    }) },
  );
  assertEquals(response.status, 200);
  assertEquals((await response.json()).reason, "sequence_closed");
  assertEquals(placed, 0);
  assertEquals(admin.calls.map((call) => call.name).includes("fail_voice_dispatch"), true);
});

Deno.test("production status adapter places no retry when acknowledgement arrives during route lookup", async () => {
  const admin = new FakeAdmin();
  let placed = 0;
  const runtime = runtimeFor(admin, async () => {
    placed += 1;
    return "CA-retry";
  });
  runtime.resolvePhone = async () => {
    admin.nightStatus = "acknowledged";
    admin.acknowledgedAt = "2026-12-24T21:10:00Z";
    return "+14155550100";
  };
  const response = await handleTwilioStatus(
    await signedRequest("twilio-status", `night_id=${NIGHT}&parent_slot=1&attempt=1`, {
      CallSid: "CA1",
      CallStatus: "completed",
    }),
    { authToken: AUTH, webhookBase: BASE, runtime },
  );
  assertEquals(response.status, 200);
  assertEquals((await response.json()).reason, "acknowledged");
  assertEquals(placed, 0);
  assertEquals(admin.calls.map((call) => call.name).includes("fail_voice_dispatch"), true);
  assertEquals(admin.calls.map((call) => call.name).includes("bind_voice_call_sid"), false);
});

Deno.test("production entrypoints use the shared handlers and keep test calls off AMD", async () => {
  const voice = await Deno.readTextFile(new URL("../functions/twilio-voice/index.ts", import.meta.url));
  const status = await Deno.readTextFile(new URL("../functions/twilio-status/index.ts", import.meta.url));
  const evaluate = await Deno.readTextFile(new URL("../functions/evaluate-curfews/evaluate.ts", import.meta.url));
  const testCall = await Deno.readTextFile(new URL("../functions/test-wake-call/index.ts", import.meta.url));
  const runtime = await Deno.readTextFile(new URL("../functions/_shared/voice_call_runtime.ts", import.meta.url));
  const migration = await Deno.readTextFile(
    new URL("../migrations/20261224200000_voicemail_retry.sql", import.meta.url),
  );

  assertStringIncludes(voice, "handleTwilioVoice");
  assertStringIncludes(status, "handleTwilioStatus");
  assertStringIncludes(runtime, 'admin.rpc("record_voice_answer"');
  assertStringIncludes(runtime, 'admin.rpc("record_voice_terminal"');
  assertStringIncludes(runtime, 'admin.rpc("claim_voicemail_retry"');
  assertStringIncludes(runtime, 'admin.rpc("bind_voice_call_sid"');
  assertStringIncludes(runtime, 'admin.rpc("fail_voice_dispatch"');
  assertStringIncludes(runtime, "machineDetection: true");
  assertStringIncludes(evaluate, "catch");
  assertStringIncludes(evaluate, "recover_stale_voice_dispatches");
  assertStringIncludes(evaluate, "recover_voice_call_work");
  assertStringIncludes(runtime, "p_dispatch_token");
  assertEquals(testCall.includes("machineDetection"), false);
  assertStringIncludes(migration, "for update");
  assertStringIncludes(migration, "voice_night_acknowledged");
  assertStringIncludes(migration, "from public.nights where id = p_night_id for update");
  assertStringIncludes(migration, "from public.escalations where night_id = p_night_id for update");
  assertStringIncludes(migration, "voice_lock_ack_stores");
  assertStringIncludes(migration, "called_to");
});
