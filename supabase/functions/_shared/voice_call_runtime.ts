import type { SupabaseClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";
import { serviceClient } from "./supabase.ts";
import { placeVoiceCall } from "./twilio.ts";
import { resolveWakeCallPhone } from "./wake_destination.ts";

export type VoiceScript = {
  teenName: string;
  distanceLabel: string;
  lastSeenLabel: string;
  acknowledged: boolean;
};

export type AnswerRecord = {
  ok: boolean;
  attempt: number;
  answeredBy: string | null;
  voicemail: boolean;
  terminal: boolean;
  callSid: string | null;
};

export type TerminalRecord = {
  ok: boolean;
  attempt: number;
  answeredBy: string | null;
  voicemail: boolean;
  acknowledged: boolean;
};

export type RetryClaimResult = {
  retry: boolean;
  attempt?: number;
  reason: string;
  dispatchToken?: string | null;
  calledTo?: string | null;
};

export interface VoiceCallRuntime {
  recordAnswer(input: {
    nightId: string;
    parentSlot: 1 | 2;
    attempt: number;
    callSid: string;
    answeredBy: string;
  }): Promise<AnswerRecord>;
  acknowledge(nightId: string): Promise<void>;
  loadScript(nightId: string): Promise<VoiceScript>;
  recordTerminal(input: {
    nightId: string;
    parentSlot: 1 | 2;
    attempt: number;
    callSid: string;
    callStatus: string;
  }): Promise<TerminalRecord>;
  claimRetry(input: {
    nightId: string;
    parentSlot: 1 | 2;
    callSid: string;
    answeredBy: string;
  }): Promise<RetryClaimResult>;
  isAcknowledged(nightId: string): Promise<boolean>;
  resolvePhone(nightId: string, parentSlot: 1 | 2): Promise<string | null>;
  placeRetry(input: {
    to: string;
    nightId: string;
    parentSlot: 1 | 2;
    attempt: number;
  }): Promise<string | null>;
  bindSid(input: {
    nightId: string;
    parentSlot: 1 | 2;
    attempt: number;
    callSid: string;
  }): Promise<void>;
  failDispatch(
    nightId: string,
    parentSlot: 1 | 2,
    attempt: number,
    dispatchToken: string | null,
  ): Promise<void>;
  writeOutcome(input: {
    nightId: string;
    parentSlot: 1 | 2;
    outcome: string;
  }): Promise<void>;
  recipientMatches(nightId: string, parentSlot: 1 | 2, currentPhone: string): Promise<boolean>;
  sequenceClosed(nightId: string, parentSlot: 1 | 2): Promise<boolean>;
}

function readError(error: { message?: string } | null, label: string): never {
  throw new Error(error?.message ?? `${label} failed`);
}

export function supabaseVoiceRuntime(admin: SupabaseClient = serviceClient()): VoiceCallRuntime {
  return {
    async recordAnswer(input) {
      const { data, error } = await admin.rpc("record_voice_answer", {
        p_night_id: input.nightId,
        p_parent_slot: input.parentSlot,
        p_attempt: input.attempt,
        p_call_sid: input.callSid,
        p_answered_by: input.answeredBy,
      });
      if (error || data?.ok === false) {
        throw new Error(error?.message ?? String(data?.reason ?? "record_voice_answer failed"));
      }
      return {
        ok: true,
        attempt: Number(data?.attempt ?? input.attempt),
        answeredBy: data?.answered_by ?? null,
        voicemail: Boolean(data?.voicemail),
        terminal: Boolean(data?.terminal),
        callSid: data?.call_sid ?? input.callSid,
      };
    },
    async acknowledge(nightId) {
      const now = new Date().toISOString();
      const escalation = await admin.from("escalations").upsert({
        night_id: nightId,
        acknowledged_at: now,
        parent1_retry_open: false,
        parent2_retry_open: false,
      });
      if (escalation.error) readError(escalation.error, "acknowledgement write");
      const night = await admin.from("nights").update({ status: "acknowledged" }).eq("id", nightId);
      if (night.error) readError(night.error, "acknowledgement write");
    },
    async loadScript(nightId) {
      const night = await admin.from("nights").select("*").eq("id", nightId).maybeSingle();
      if (night.error) readError(night.error, "night lookup");
      const escalation = night.data
        ? await admin.from("escalations").select("acknowledged_at").eq("night_id", nightId).maybeSingle()
        : { data: null, error: null };
      if (escalation.error) readError(escalation.error, "acknowledgement lookup");
      const acknowledged = night.data?.status === "acknowledged" || Boolean(escalation.data?.acknowledged_at);
      const teen = night.data
        ? await admin.from("profiles").select("display_name").eq("id", night.data.teen_id).maybeSingle()
        : { data: null, error: null };
      if (teen.error) readError(teen.error, "teen lookup");
      const family = night.data
        ? await admin.from("families").select("home_lat, home_lng").eq("id", night.data.family_id).maybeSingle()
        : { data: null, error: null };
      if (family.error) readError(family.error, "family lookup");
      const heartbeat = night.data
        ? await admin.from("heartbeats").select("*").eq("teen_id", night.data.teen_id).order("recorded_at", { ascending: false }).limit(1).maybeSingle()
        : { data: null, error: null };
      if (heartbeat.error) readError(heartbeat.error, "heartbeat lookup");

      let distanceLabel = "an unknown distance";
      if (heartbeat.data?.lat != null && family.data?.home_lat != null) {
        const { haversineMeters } = await import("./geo.ts");
        const meters = haversineMeters(
          { lat: heartbeat.data.lat, lng: heartbeat.data.lng },
          { lat: family.data.home_lat, lng: family.data.home_lng },
        );
        distanceLabel = `${(meters / 1609.344).toFixed(1)} miles`;
      }
      const lastSeenLabel = heartbeat.data?.recorded_at
        ? `as of ${new Date(heartbeat.data.recorded_at).toLocaleTimeString("en-US")}`
        : "with no recent location";
      return {
        teenName: teen.data?.display_name ?? "Your teen",
        distanceLabel,
        lastSeenLabel,
        acknowledged,
      };
    },
    async recordTerminal(input) {
      const { data, error } = await admin.rpc("record_voice_terminal", {
        p_night_id: input.nightId,
        p_parent_slot: input.parentSlot,
        p_attempt: input.attempt,
        p_call_sid: input.callSid,
        p_call_status: input.callStatus,
      });
      if (error) {
        return {
          ok: false,
          attempt: input.attempt,
          answeredBy: null,
          voicemail: false,
          acknowledged: false,
        };
      }
      return {
        ok: Boolean(data?.ok),
        attempt: Number(data?.attempt ?? input.attempt),
        answeredBy: data?.answered_by ?? null,
        voicemail: Boolean(data?.voicemail),
        acknowledged: Boolean(data?.acknowledged),
      };
    },
    async claimRetry(input) {
      const { data, error } = await admin.rpc("claim_voicemail_retry", {
        p_night_id: input.nightId,
        p_parent_slot: input.parentSlot,
        p_call_sid: input.callSid,
        p_answered_by: input.answeredBy,
      });
      if (error) return { retry: false, reason: "claim_failed" };
      return {
        retry: Boolean(data?.retry),
        attempt: data?.attempt ? Number(data.attempt) : undefined,
        reason: String(data?.reason ?? "unknown"),
        dispatchToken: data?.dispatch_token ? String(data.dispatch_token) : null,
        calledTo: data?.called_to ? String(data.called_to) : null,
      };
    },
    async isAcknowledged(nightId) {
      const night = await admin.from("nights").select("status").eq("id", nightId).maybeSingle();
      const escalation = await admin.from("escalations").select("acknowledged_at").eq("night_id", nightId).maybeSingle();
      if (night.error || escalation.error) {
        throw new Error(night.error?.message ?? escalation.error?.message ?? "acknowledgement lookup failed");
      }
      return night.data?.status === "acknowledged" || Boolean(escalation.data?.acknowledged_at);
    },
    resolvePhone(nightId, parentSlot) {
      return resolveWakeCallPhone(admin, nightId, parentSlot);
    },
    placeRetry(input) {
      return placeVoiceCall({ ...input, machineDetection: true });
    },
    async bindSid(input) {
      const { data, error } = await admin.rpc("bind_voice_call_sid", {
        p_night_id: input.nightId,
        p_parent_slot: input.parentSlot,
        p_attempt: input.attempt,
        p_call_sid: input.callSid,
      });
      if (error || data?.ok === false) {
        throw new Error(error?.message ?? String(data?.reason ?? "bind_voice_call_sid failed"));
      }
    },
    async failDispatch(nightId, parentSlot, attempt, dispatchToken) {
      const { data, error } = await admin.rpc("fail_voice_dispatch", {
        p_night_id: nightId,
        p_parent_slot: parentSlot,
        p_attempt: attempt,
        p_dispatch_token: dispatchToken,
      });
      if (error || data?.ok === false) {
        throw new Error(error?.message ?? "fail_voice_dispatch failed");
      }
    },
    async writeOutcome(input) {
      const patch = input.parentSlot === 1
        ? { parent1_call_outcome: input.outcome, parent1_retry_open: false }
        : { parent2_call_outcome: input.outcome, parent2_retry_open: false };
      const escalation = await admin.from("escalations").select("*").eq("night_id", input.nightId).maybeSingle();
      if (escalation.error) readError(escalation.error, "outcome lookup");
      const current = input.parentSlot === 1
        ? escalation.data?.parent1_call_outcome
        : escalation.data?.parent2_call_outcome;
      if (current) return;
      if (escalation.data?.acknowledged_at && input.outcome !== "answered_acked") return;
      const written = await admin.from("escalations").upsert({ night_id: input.nightId, ...patch });
      if (written.error) readError(written.error, "outcome write");
    },
    async recipientMatches(nightId, parentSlot, currentPhone) {
      const { data, error } = await admin.rpc("voice_retry_recipient_matches", {
        p_night_id: nightId,
        p_parent_slot: parentSlot,
        p_current_phone: currentPhone,
      });
      if (error) {
        throw new Error(error.message ?? "recipient match lookup failed");
      }
      return Boolean(data?.match);
    },
    async sequenceClosed(nightId, parentSlot) {
      const escalation = await admin
        .from("escalations")
        .select("parent1_retry_open, parent1_call_outcome, parent2_call_at, parent2_call_attempts, parent2_retry_open, parent2_call_outcome")
        .eq("night_id", nightId)
        .maybeSingle();
      if (escalation.error) {
        throw new Error(escalation.error.message ?? "sequence lookup failed");
      }
      const row = escalation.data;
      if (!row) return false;
      if (parentSlot === 1) {
        return Boolean(row.parent2_call_at) ||
          Number(row.parent2_call_attempts ?? 0) > 0 ||
          (row.parent1_call_outcome != null && row.parent1_retry_open === false);
      }
      return row.parent2_call_outcome != null && row.parent2_retry_open === false;
    },
  };
}
