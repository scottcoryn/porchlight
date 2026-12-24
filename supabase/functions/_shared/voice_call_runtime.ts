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

export type TerminalRecord = {
  ok: boolean;
  attempt: number;
  answeredBy: string | null;
  voicemail: boolean;
  acknowledged: boolean;
};

export interface VoiceCallRuntime {
  recordAnswer(input: {
    nightId: string;
    parentSlot: 1 | 2;
    attempt: number;
    callSid: string;
    answeredBy: string;
  }): Promise<void>;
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
  }): Promise<{ retry: boolean; attempt?: number; reason: string }>;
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
  failDispatch(nightId: string, parentSlot: 1 | 2, attempt: number): Promise<void>;
  writeOutcome(input: {
    nightId: string;
    parentSlot: 1 | 2;
    outcome: string;
  }): Promise<void>;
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
    },
    async acknowledge(nightId) {
      const now = new Date().toISOString();
      await admin.from("escalations").upsert({
        night_id: nightId,
        acknowledged_at: now,
        parent1_retry_open: false,
        parent2_retry_open: false,
      });
      await admin.from("nights").update({ status: "acknowledged" }).eq("id", nightId);
    },
    async loadScript(nightId) {
      const { data: night } = await admin.from("nights").select("*").eq("id", nightId).maybeSingle();
      const { data: escalation } = night
        ? await admin.from("escalations").select("acknowledged_at").eq("night_id", nightId).maybeSingle()
        : { data: null };
      const acknowledged = night?.status === "acknowledged" || Boolean(escalation?.acknowledged_at);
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
        const { haversineMeters } = await import("./geo.ts");
        const meters = haversineMeters(
          { lat: heartbeat.lat, lng: heartbeat.lng },
          { lat: family.home_lat, lng: family.home_lng },
        );
        distanceLabel = `${(meters / 1609.344).toFixed(1)} miles`;
      }
      const lastSeenLabel = heartbeat?.recorded_at
        ? `as of ${new Date(heartbeat.recorded_at).toLocaleTimeString("en-US")}`
        : "with no recent location";
      return {
        teenName: teen?.display_name ?? "Your teen",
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
    async failDispatch(nightId, parentSlot, attempt) {
      const { data, error } = await admin.rpc("fail_voice_dispatch", {
        p_night_id: nightId,
        p_parent_slot: parentSlot,
        p_attempt: attempt,
      });
      if (error || data?.ok === false) {
        throw new Error(error?.message ?? "fail_voice_dispatch failed");
      }
    },
    async writeOutcome(input) {
      const patch = input.parentSlot === 1
        ? { parent1_call_outcome: input.outcome, parent1_retry_open: false }
        : { parent2_call_outcome: input.outcome, parent2_retry_open: false };
      const { data: escalation } = await admin.from("escalations").select("*").eq("night_id", input.nightId).maybeSingle();
      const current = input.parentSlot === 1 ? escalation?.parent1_call_outcome : escalation?.parent2_call_outcome;
      if (current) return;
      if (escalation?.acknowledged_at && input.outcome !== "answered_acked") return;
      await admin.from("escalations").upsert({ night_id: input.nightId, ...patch });
    },
  };
}
