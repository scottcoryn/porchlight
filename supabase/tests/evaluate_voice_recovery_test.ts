import { assertEquals } from "jsr:@std/assert";
import { evaluateAndPersist } from "../functions/evaluate-curfews/evaluate.ts";
import type { SupabaseClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";

const TEEN = "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb";
const FAMILY = "cccccccc-cccc-cccc-cccc-cccccccccccc";
const PARENT = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa";
const NIGHT = "dddddddd-dddd-dddd-dddd-dddddddddddd";
const NOW = new Date("2026-12-24T21:10:00Z");

type Row = Record<string, unknown>;

class Query {
  private filters: Array<[string, unknown]> = [];
  private inFilter: { column: string; values: unknown[] } | null = null;
  private mode: "select" | "update" | "upsert" | "insert" = "select";
  private payload: Row | null = null;

  constructor(
    private readonly table: string,
    private readonly store: EvaluateAdmin,
  ) {}

  select() {
    this.mode = "select";
    return this;
  }
  eq(column: string, value: unknown) {
    this.filters.push([column, value]);
    return this;
  }
  in(column: string, values: unknown[]) {
    this.inFilter = { column, values };
    return this;
  }
  order() {
    return this;
  }
  limit() {
    return this;
  }
  update(payload: Row) {
    this.mode = "update";
    this.payload = payload;
    return this;
  }
  upsert(payload: Row) {
    this.mode = "upsert";
    this.payload = payload;
    return Promise.resolve(this.store.write(this.table, payload, "upsert"));
  }
  insert(payload: Row) {
    this.mode = "insert";
    this.payload = payload;
    return this;
  }
  maybeSingle() {
    return Promise.resolve(this.store.readOne(this.table, this.filters));
  }
  single() {
    return Promise.resolve(this.store.readOne(this.table, this.filters));
  }
  then<T>(resolve: (value: { data: unknown; error: null }) => T) {
    if (this.mode === "update" && this.payload) {
      return Promise.resolve(this.store.write(this.table, this.payload, "update")).then(resolve);
    }
    if (this.mode === "insert" && this.payload) {
      return Promise.resolve(this.store.write(this.table, this.payload, "insert")).then(resolve);
    }
    return Promise.resolve(this.store.readMany(this.table, this.filters, this.inFilter)).then(resolve);
  }
}

class EvaluateAdmin {
  nightStatus = "escalating";
  acknowledgedAt: string | null = null;
  parent1CallAt: string | null = null;
  parent2CallAt: string | null = null;
  parent2CallAttempts = 0;
  parent1Outcome: string | null = null;
  parent1RetryOpen = false;
  parent1Phone = "+14155550100";
  parent2Phone = "+14155550101";
  includeParent2 = false;
  staleParent1RetryOpen = false;
  parent2CallAtWrites = 0;
  beginSlots: number[] = [];
  beginClaimed = true;
  beginReason = "claimed";
  ackAfterBegin = false;
  retryOpensAfterParent2Claim = false;
  recover: Row = { retries: [], pending_confirmations: [] };
  recipientMatch = true;
  ackDuringRouteLookup = false;
  calls: string[] = [];
  placed: Array<{ to: string; attempt: number }> = [];

  from(table: string) {
    return new Query(table, this);
  }

  rpc(name: string, params: Record<string, unknown>) {
    this.calls.push(name);
    if (name === "recover_stale_voice_dispatches") {
      return Promise.resolve({ data: { ok: true, recovered: false }, error: null });
    }
    if (name === "recover_voice_call_work") {
      return Promise.resolve({ data: { ok: true, ...this.recover }, error: null });
    }
    if (name === "begin_voice_attempt") {
      const slot = Number(params.p_parent_slot ?? 1);
      this.beginSlots.push(slot);
      if (this.ackAfterBegin) {
        this.nightStatus = "acknowledged";
        this.acknowledgedAt = NOW.toISOString();
      }
      if (slot === 2 && this.retryOpensAfterParent2Claim) {
        this.parent1RetryOpen = true;
        return Promise.resolve({
          data: {
            ok: true,
            claimed: true,
            reason: "claimed",
            dispatch_token: "token-1",
            attempt: 1,
          },
          error: null,
        });
      }
      if (slot === 2 && (this.parent1RetryOpen || this.staleParent1RetryOpen)) {
        return Promise.resolve({
          data: { ok: true, claimed: false, reason: "parent1_retry_active", attempt: 1 },
          error: null,
        });
      }
      return Promise.resolve({
        data: {
          ok: true,
          claimed: this.beginClaimed,
          reason: this.beginReason,
          dispatch_token: "token-1",
          attempt: 1,
        },
        error: null,
      });
    }
    if (name === "record_voice_terminal") {
      return Promise.resolve({ data: { ok: true }, error: null });
    }
    if (name === "claim_voicemail_retry") {
      return Promise.resolve({
        data: { retry: true, attempt: 2, dispatch_token: "token-2", called_to: "+14155550100" },
        error: null,
      });
    }
    if (name === "voice_retry_recipient_matches") {
      return Promise.resolve({
        data: { ok: true, match: this.recipientMatch, reason: this.recipientMatch ? "match" : "recipient_changed" },
        error: null,
      });
    }
    if (name === "fail_voice_dispatch" || name === "bind_voice_call_sid") {
      return Promise.resolve({ data: { ok: true, applied: true }, error: null });
    }
    return Promise.resolve({ data: { ok: true, params }, error: null });
  }

  readOne(table: string, filters: Array<[string, unknown]>) {
    if (this.ackDuringRouteLookup && this.calls.includes("recover_voice_call_work") && table === "nights") {
      this.nightStatus = "acknowledged";
      this.acknowledgedAt = NOW.toISOString();
    }
    const rows = this.rows(table).filter((row) => filters.every(([column, value]) => row[column] === value));
    return { data: rows[0] ?? null, error: null };
  }

  readMany(table: string, filters: Array<[string, unknown]>, inFilter: { column: string; values: unknown[] } | null) {
    let rows = this.rows(table).filter((row) => filters.every(([column, value]) => row[column] === value));
    if (inFilter) rows = rows.filter((row) => inFilter.values.includes(row[inFilter.column]));
    return { data: rows, error: null };
  }

  write(table: string, payload: Row, mode: "update" | "upsert" | "insert") {
    if (table === "nights" && payload.status) this.nightStatus = String(payload.status);
    if (table === "escalations") {
      if (payload.acknowledged_at) this.acknowledgedAt = String(payload.acknowledged_at);
      if (payload.parent1_call_at) this.parent1CallAt = String(payload.parent1_call_at);
      if (payload.parent2_call_at) {
        this.parent2CallAt = String(payload.parent2_call_at);
        this.parent2CallAtWrites += 1;
      }
    }
    return { data: mode === "insert" ? { id: NIGHT } : null, error: null };
  }

  private rows(table: string): Row[] {
    if (table === "teens") {
      return [{
        user_id: TEEN,
        family_id: FAMILY,
        weeknight_curfew: "21:00:00",
        weekend_curfew: "22:00:00",
        default_home_location_id: null,
        alert_on_leave_after_arrival: true,
      }];
    }
    if (table === "families") {
      return [{
        id: FAMILY,
        timezone: "UTC",
        home_lat: 37.7,
        home_lng: -122.4,
        home_address: "1 Home St",
        geofence_radius_m: 150,
        grace_minutes: 15,
      }];
    }
    if (table === "profiles") {
      return [
        { id: TEEN, display_name: "Maya", phone_e164: null },
        { id: PARENT, display_name: "Parent", phone_e164: this.parent1Phone },
        { id: "eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee", display_name: "Parent 2", phone_e164: this.parent2Phone },
      ];
    }
    if (table === "curfew_overrides") return [];
    if (table === "nights") {
      return [{
        id: NIGHT,
        teen_id: TEEN,
        family_id: FAMILY,
        night_date: "2026-12-24",
        status: this.nightStatus,
        effective_curfew_at: "2026-12-24T21:00:00Z",
        extension_minutes: 0,
      }];
    }
    if (table === "heartbeats") {
      return [{
        teen_id: TEEN,
        lat: 37.8,
        lng: -122.5,
        recorded_at: "2026-12-24T21:09:00Z",
        battery_percent: 80,
        location_enabled: true,
      }];
    }
    if (table === "escalations") {
      return [{
        night_id: NIGHT,
        started_at: "2026-12-24T21:00:00Z",
        push_sent_at: "2026-12-24T21:00:00Z",
        parent1_call_at: this.parent1CallAt,
        parent2_call_at: this.parent2CallAt,
        parent2_call_attempts: this.parent2CallAttempts,
        acknowledged_at: this.acknowledgedAt,
        parent1_call_outcome: this.parent1Outcome,
        parent2_call_outcome: null,
        parent1_retry_open: this.parent1RetryOpen,
        parent2_retry_open: false,
      }];
    }
    if (table === "home_locations" || table === "caregivers" || table === "teen_caregiver_routes" || table === "device_tokens") {
      return [];
    }
    if (table === "family_members") {
      const members = [{ family_id: FAMILY, user_id: PARENT, parent_slot: 1, role: "parent" }];
      if (this.includeParent2) {
        members.push({
          family_id: FAMILY,
          user_id: "eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee",
          parent_slot: 2,
          role: "parent",
        });
      }
      return members;
    }
    return [];
  }
}

function asClient(admin: EvaluateAdmin) {
  return admin as unknown as SupabaseClient;
}

Deno.test("evaluate places the initial curfew call when the night is unacknowledged", async () => {
  const admin = new EvaluateAdmin();
  await evaluateAndPersist(asClient(admin), TEEN, NOW, {
    placeCall: async (input) => {
      admin.placed.push({ to: input.to, attempt: input.attempt ?? 1 });
      return "CA-init";
    },
  });
  assertEquals(admin.placed, [{ to: "+14155550100", attempt: 1 }]);
  assertEquals(admin.calls.includes("begin_voice_attempt"), true);
  assertEquals(admin.calls.includes("bind_voice_call_sid"), true);
});

Deno.test("evaluate initial claim does not place a call after acknowledgement", async () => {
  const admin = new EvaluateAdmin();
  admin.beginClaimed = false;
  admin.beginReason = "acknowledged";
  await evaluateAndPersist(asClient(admin), TEEN, NOW, {
    placeCall: async (input) => {
      admin.placed.push({ to: input.to, attempt: input.attempt ?? 1 });
      return "CA-init";
    },
  });
  assertEquals(admin.placed, []);
  assertEquals(admin.calls.includes("begin_voice_attempt"), true);
  assertEquals(admin.calls.includes("bind_voice_call_sid"), false);
});

Deno.test("evaluate aborts the initial call when acknowledgement arrives between claim and dispatch", async () => {
  const admin = new EvaluateAdmin();
  admin.ackAfterBegin = true;
  await evaluateAndPersist(asClient(admin), TEEN, NOW, {
    placeCall: async (input) => {
      admin.placed.push({ to: input.to, attempt: input.attempt ?? 1 });
      return "CA-init";
    },
  });
  assertEquals(admin.placed, []);
  assertEquals(admin.calls.includes("fail_voice_dispatch"), true);
});

Deno.test("evaluate places a recovered voicemail retry only after Twilio confirms a terminal status", async () => {
  const confirmed = new EvaluateAdmin();
  confirmed.parent1CallAt = "2026-12-24T21:09:00Z";
  confirmed.recover = {
    retries: [],
    pending_confirmations: [{ parent_slot: 1, attempt: 1, call_sid: "CA-missing", answered_by: "machine_start" }],
  };
  await evaluateAndPersist(asClient(confirmed), TEEN, NOW, {
    lookupCallStatus: async () => "completed",
    placeCall: async (input) => {
      confirmed.placed.push({ to: input.to, attempt: input.attempt ?? 1 });
      return "CA-retry";
    },
  });
  assertEquals(confirmed.calls.includes("record_voice_terminal"), true);
  assertEquals(confirmed.calls.includes("claim_voicemail_retry"), true);
  assertEquals(confirmed.placed, [{ to: "+14155550100", attempt: 2 }]);

  const live = new EvaluateAdmin();
  live.parent1CallAt = "2026-12-24T21:09:00Z";
  live.recover = {
    retries: [],
    pending_confirmations: [{ parent_slot: 1, attempt: 1, call_sid: "CA-missing", answered_by: "machine_start" }],
  };
  await evaluateAndPersist(asClient(live), TEEN, NOW, {
    lookupCallStatus: async () => "in-progress",
    placeCall: async (input) => {
      live.placed.push({ to: input.to, attempt: input.attempt ?? 1 });
      return "CA-retry";
    },
  });
  assertEquals(live.calls.includes("record_voice_terminal"), false);
  assertEquals(live.placed, []);

  const failed = new EvaluateAdmin();
  failed.parent1CallAt = "2026-12-24T21:09:00Z";
  failed.recover = {
    retries: [],
    pending_confirmations: [{ parent_slot: 1, attempt: 1, call_sid: "CA-missing", answered_by: "machine_start" }],
  };
  await evaluateAndPersist(asClient(failed), TEEN, NOW, {
    lookupCallStatus: async () => {
      throw new Error("lookup failed");
    },
    placeCall: async (input) => {
      failed.placed.push({ to: input.to, attempt: input.attempt ?? 1 });
      return "CA-retry";
    },
  });
  assertEquals(failed.placed, []);

  const unknown = new EvaluateAdmin();
  unknown.parent1CallAt = "2026-12-24T21:09:00Z";
  unknown.recover = {
    retries: [],
    pending_confirmations: [{ parent_slot: 1, attempt: 1, call_sid: "CA-missing", answered_by: "machine_start" }],
  };
  await evaluateAndPersist(asClient(unknown), TEEN, NOW, {
    lookupCallStatus: async () => null,
    placeCall: async (input) => {
      unknown.placed.push({ to: input.to, attempt: input.attempt ?? 1 });
      return "CA-retry";
    },
  });
  assertEquals(unknown.placed, []);
});

Deno.test("evaluate aborts a recovered retry when acknowledgement or routing changed after claim", async () => {
  const acked = new EvaluateAdmin();
  acked.parent1CallAt = "2026-12-24T21:09:00Z";
  acked.acknowledgedAt = NOW.toISOString();
  acked.nightStatus = "acknowledged";
  acked.recover = {
    retries: [{ parent_slot: 1, attempt: 2, dispatch_token: "token-2", called_to: "+14155550100" }],
    pending_confirmations: [],
  };
  await evaluateAndPersist(asClient(acked), TEEN, NOW, {
    placeCall: async (input) => {
      acked.placed.push({ to: input.to, attempt: input.attempt ?? 1 });
      return "CA-retry";
    },
  });
  assertEquals(acked.placed, []);
  assertEquals(acked.calls.includes("fail_voice_dispatch"), true);

  const rerouted = new EvaluateAdmin();
  rerouted.parent1CallAt = "2026-12-24T21:09:00Z";
  rerouted.parent1Phone = "+14155550999";
  rerouted.recipientMatch = false;
  rerouted.recover = {
    retries: [{ parent_slot: 1, attempt: 2, dispatch_token: "token-2", called_to: "+14155550100" }],
    pending_confirmations: [],
  };
  await evaluateAndPersist(asClient(rerouted), TEEN, NOW, {
    placeCall: async (input) => {
      rerouted.placed.push({ to: input.to, attempt: input.attempt ?? 1 });
      return "CA-retry";
    },
  });
  assertEquals(rerouted.placed, []);
  assertEquals(rerouted.calls.includes("voice_retry_recipient_matches"), true);
  assertEquals(rerouted.calls.includes("fail_voice_dispatch"), true);
});

Deno.test("evaluate does not retry a synthetic timeout until Twilio confirms a terminal status", async () => {
  const pending = {
    retries: [],
    pending_confirmations: [{ parent_slot: 1, attempt: 1, call_sid: "CA-timeout", answered_by: "machine_start" }],
  };

  const live = new EvaluateAdmin();
  live.parent1CallAt = "2026-12-24T21:09:00Z";
  live.recover = pending;
  await evaluateAndPersist(asClient(live), TEEN, NOW, {
    lookupCallStatus: async () => "in-progress",
    placeCall: async (input) => {
      live.placed.push({ to: input.to, attempt: input.attempt ?? 1 });
      return "CA-retry";
    },
  });
  assertEquals(live.placed, []);
  assertEquals(live.calls.includes("claim_voicemail_retry"), false);

  const unknown = new EvaluateAdmin();
  unknown.parent1CallAt = "2026-12-24T21:09:00Z";
  unknown.recover = pending;
  await evaluateAndPersist(asClient(unknown), TEEN, NOW, {
    lookupCallStatus: async () => null,
    placeCall: async (input) => {
      unknown.placed.push({ to: input.to, attempt: input.attempt ?? 1 });
      return "CA-retry";
    },
  });
  assertEquals(unknown.placed, []);

  const failed = new EvaluateAdmin();
  failed.parent1CallAt = "2026-12-24T21:09:00Z";
  failed.recover = pending;
  await evaluateAndPersist(asClient(failed), TEEN, NOW, {
    lookupCallStatus: async () => {
      throw new Error("lookup failed");
    },
    placeCall: async (input) => {
      failed.placed.push({ to: input.to, attempt: input.attempt ?? 1 });
      return "CA-retry";
    },
  });
  assertEquals(failed.placed, []);
});

Deno.test("evaluate recovered Parent 1 retry places no call after Parent 2 starts", async () => {
  const admin = new EvaluateAdmin();
  admin.parent1CallAt = "2026-12-24T21:09:00Z";
  admin.parent2CallAt = "2026-12-24T21:12:00Z";
  admin.parent2CallAttempts = 1;
  admin.parent1Outcome = "failed";
  admin.recover = {
    retries: [{ parent_slot: 1, attempt: 2, dispatch_token: "token-2", called_to: "+14155550100" }],
    pending_confirmations: [],
  };
  await evaluateAndPersist(asClient(admin), TEEN, NOW, {
    placeCall: async (input) => {
      admin.placed.push({ to: input.to, attempt: input.attempt ?? 1 });
      return "CA-retry";
    },
  });
  assertEquals(admin.placed, []);
  assertEquals(admin.calls.includes("fail_voice_dispatch"), true);
});

Deno.test("evaluate recovered retry places no call when acknowledgement arrives during route lookup", async () => {
  const admin = new EvaluateAdmin();
  admin.parent1CallAt = "2026-12-24T21:09:00Z";
  admin.ackDuringRouteLookup = true;
  admin.recover = {
    retries: [{ parent_slot: 1, attempt: 2, dispatch_token: "token-2", called_to: "+14155550100" }],
    pending_confirmations: [],
  };
  await evaluateAndPersist(asClient(admin), TEEN, NOW, {
    placeCall: async (input) => {
      admin.placed.push({ to: input.to, attempt: input.attempt ?? 1 });
      return "CA-retry";
    },
  });
  assertEquals(admin.placed, []);
  assertEquals(admin.calls.includes("fail_voice_dispatch"), true);
});

Deno.test("evaluate Parent 2 does not call when a Parent 1 retry is already open", async () => {
  const admin = new EvaluateAdmin();
  admin.includeParent2 = true;
  admin.parent1CallAt = "2026-12-24T21:07:00Z";
  admin.parent1Outcome = "no_answer";
  admin.parent1RetryOpen = true;
  await evaluateAndPersist(asClient(admin), TEEN, NOW, {
    placeCall: async (input) => {
      admin.placed.push({ to: input.to, attempt: input.attempt ?? 1 });
      return "CA-parent2";
    },
  });
  assertEquals(admin.placed, []);
  assertEquals(admin.beginSlots.includes(2), false);
  assertEquals(admin.parent2CallAtWrites, 0);
});

Deno.test("evaluate Parent 2 claim stays blocked when a stale snapshot missed a Parent 1 retry", async () => {
  const admin = new EvaluateAdmin();
  admin.includeParent2 = true;
  admin.parent1CallAt = "2026-12-24T21:07:00Z";
  admin.parent1Outcome = "no_answer";
  admin.parent1RetryOpen = false;
  admin.staleParent1RetryOpen = true;
  await evaluateAndPersist(asClient(admin), TEEN, NOW, {
    placeCall: async (input) => {
      admin.placed.push({ to: input.to, attempt: input.attempt ?? 1 });
      return "CA-parent2";
    },
  });
  assertEquals(admin.placed, []);
  assertEquals(admin.beginSlots.includes(2), true);
  assertEquals(admin.parent2CallAtWrites, 0);
});

Deno.test("evaluate places Parent 2 only after Parent 1 is finished and no retry is open", async () => {
  const admin = new EvaluateAdmin();
  admin.includeParent2 = true;
  admin.parent1CallAt = "2026-12-24T21:07:00Z";
  admin.parent1Outcome = "no_answer";
  admin.parent1RetryOpen = false;
  await evaluateAndPersist(asClient(admin), TEEN, NOW, {
    placeCall: async (input) => {
      admin.placed.push({ to: input.to, attempt: input.attempt ?? 1 });
      return "CA-parent2";
    },
  });
  assertEquals(admin.placed, [{ to: "+14155550101", attempt: 1 }]);
  assertEquals(admin.beginSlots.includes(2), true);
  assertEquals(admin.parent2CallAtWrites, 1);
});

Deno.test("evaluate Parent 2 place failure releases the claim without calling Parent 1", async () => {
  const admin = new EvaluateAdmin();
  admin.includeParent2 = true;
  admin.parent1CallAt = "2026-12-24T21:07:00Z";
  admin.parent1Outcome = "failed";
  admin.parent1RetryOpen = false;
  await evaluateAndPersist(asClient(admin), TEEN, NOW, {
    placeCall: async () => {
      throw new Error("twilio unavailable");
    },
  });
  assertEquals(admin.placed, []);
  assertEquals(admin.calls.includes("fail_voice_dispatch"), true);
  assertEquals(admin.beginSlots.includes(1), false);
});

Deno.test("evaluate Parent 2 aborts when acknowledgement arrives before placeVoiceCall", async () => {
  const admin = new EvaluateAdmin();
  admin.includeParent2 = true;
  admin.parent1CallAt = "2026-12-24T21:07:00Z";
  admin.parent1Outcome = "no_answer";
  admin.parent1RetryOpen = false;
  admin.ackAfterBegin = true;
  await evaluateAndPersist(asClient(admin), TEEN, NOW, {
    placeCall: async (input) => {
      admin.placed.push({ to: input.to, attempt: input.attempt ?? 1 });
      return "CA-parent2";
    },
  });
  assertEquals(admin.placed, []);
  assertEquals(admin.calls.includes("fail_voice_dispatch"), true);
});

Deno.test("evaluate Parent 2 aborts when a Parent 1 retry opens after the claim", async () => {
  const admin = new EvaluateAdmin();
  admin.includeParent2 = true;
  admin.parent1CallAt = "2026-12-24T21:07:00Z";
  admin.parent1Outcome = "no_answer";
  admin.parent1RetryOpen = false;
  admin.retryOpensAfterParent2Claim = true;
  await evaluateAndPersist(asClient(admin), TEEN, NOW, {
    placeCall: async (input) => {
      admin.placed.push({ to: input.to, attempt: input.attempt ?? 1 });
      return "CA-parent2";
    },
  });
  assertEquals(admin.placed, []);
  assertEquals(admin.calls.includes("fail_voice_dispatch"), true);
  assertEquals(admin.parent2CallAtWrites, 0);
});

Deno.test("evaluate recovery sweep invokes SQL close for an unclassified completed retry", async () => {
  const admin = new EvaluateAdmin();
  admin.parent1CallAt = "2026-12-24T21:09:00Z";
  admin.recover = { retries: [], pending_confirmations: [], recovered: true };
  await evaluateAndPersist(asClient(admin), TEEN, NOW, {
    placeCall: async (input) => {
      admin.placed.push({ to: input.to, attempt: input.attempt ?? 1 });
      return "CA-retry";
    },
  });
  assertEquals(admin.calls.includes("recover_voice_call_work"), true);
  assertEquals(admin.placed, []);
});
