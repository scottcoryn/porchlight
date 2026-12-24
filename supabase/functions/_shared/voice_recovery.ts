import type { SupabaseClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";
import { isTerminalCallStatus } from "./voicemail.ts";
import {
  lookupTwilioCallStatus,
  placeVoiceCall,
  type CallStatusLookup,
} from "./twilio.ts";
import { resolveWakeCallPhone } from "./wake_destination.ts";

export type PendingConfirmation = {
  parent_slot?: number;
  attempt?: number;
  call_sid?: string;
  answered_by?: string;
};

export type RecoveredRetry = {
  parent_slot?: number;
  attempt?: number;
  dispatch_token?: string | null;
  call_sid?: string;
  called_to?: string | null;
};

export async function confirmPendingVoiceRecoveries(input: {
  admin: SupabaseClient;
  nightId: string;
  pending: PendingConfirmation[];
  lookupCallStatus?: CallStatusLookup;
}): Promise<RecoveredRetry[]> {
  const lookup = input.lookupCallStatus ?? lookupTwilioCallStatus;
  const claimed: RecoveredRetry[] = [];

  for (const item of input.pending) {
    const slot = item.parent_slot === 2 ? 2 : 1;
    const attempt = Number(item.attempt ?? 0);
    const callSid = String(item.call_sid ?? "");
    const answeredBy = String(item.answered_by ?? "");
    if (!callSid || attempt < 1 || attempt > 3) continue;

    let status: string | null = null;
    try {
      status = await lookup(callSid);
    } catch (error) {
      console.error("recovered retry status lookup failed", error);
      continue;
    }
    if (!isTerminalCallStatus(status)) {
      continue;
    }

    const terminal = await input.admin.rpc("record_voice_terminal", {
      p_night_id: input.nightId,
      p_parent_slot: slot,
      p_attempt: attempt,
      p_call_sid: callSid,
      p_call_status: status,
    });
    if (terminal.error || terminal.data?.ok === false) {
      console.error("recovered retry terminal persist failed", terminal.error ?? terminal.data);
      continue;
    }

    const claim = await input.admin.rpc("claim_voicemail_retry", {
      p_night_id: input.nightId,
      p_parent_slot: slot,
      p_call_sid: callSid,
      p_answered_by: answeredBy || "machine_start",
    });
    if (claim.error || !claim.data?.retry) continue;
    claimed.push({
      parent_slot: slot,
      attempt: Number(claim.data.attempt ?? attempt + 1),
      dispatch_token: claim.data.dispatch_token ?? null,
      call_sid: callSid,
      called_to: claim.data.called_to ?? null,
    });
  }

  return claimed;
}

export async function placeRecoveredRetries(input: {
  admin: SupabaseClient;
  nightId: string;
  retries: RecoveredRetry[];
  placeCall?: typeof placeVoiceCall;
  isAcknowledged?: (nightId: string) => Promise<boolean>;
}) {
  const place = input.placeCall ?? placeVoiceCall;
  for (const retry of input.retries) {
    const slot = retry.parent_slot === 2 ? 2 : 1;
    const attempt = Number(retry.attempt ?? 0);
    const token = retry.dispatch_token ? String(retry.dispatch_token) : null;
    if (attempt < 2 || attempt > 3) continue;

    let phone: string | null = null;
    try {
      phone = await resolveWakeCallPhone(input.admin, input.nightId, slot);
    } catch (error) {
      console.error("recovered retry destination lookup failed", error);
      continue;
    }
    if (!phone) {
      await input.admin.rpc("fail_voice_dispatch", {
        p_night_id: input.nightId,
        p_parent_slot: slot,
        p_attempt: attempt,
        p_dispatch_token: token,
      });
      continue;
    }

    const recipient = await input.admin.rpc("voice_retry_recipient_matches", {
      p_night_id: input.nightId,
      p_parent_slot: slot,
      p_current_phone: phone,
    });
    if (recipient.error || recipient.data?.match !== true) {
      await input.admin.rpc("fail_voice_dispatch", {
        p_night_id: input.nightId,
        p_parent_slot: slot,
        p_attempt: attempt,
        p_dispatch_token: token,
      });
      continue;
    }

    try {
      if (await parentSequenceClosed(input.admin, input.nightId, slot)) {
        await input.admin.rpc("fail_voice_dispatch", {
          p_night_id: input.nightId,
          p_parent_slot: slot,
          p_attempt: attempt,
          p_dispatch_token: token,
        });
        continue;
      }
    } catch (error) {
      console.error("recovered retry sequence check failed", error);
      continue;
    }

    // Recheck both acknowledgement stores after the async route and recipient lookups.
    try {
      const acknowledged = input.isAcknowledged
        ? await input.isAcknowledged(input.nightId)
        : await defaultAcknowledged(input.admin, input.nightId);
      if (acknowledged) {
        await input.admin.rpc("fail_voice_dispatch", {
          p_night_id: input.nightId,
          p_parent_slot: slot,
          p_attempt: attempt,
          p_dispatch_token: token,
        });
        continue;
      }
    } catch (error) {
      console.error("recovered retry acknowledgement recheck failed", error);
      continue;
    }

    let sid: string | null = null;
    try {
      sid = await place({
        to: phone,
        nightId: input.nightId,
        parentSlot: slot,
        attempt,
        machineDetection: true,
      });
    } catch {
      sid = null;
    }
    if (!sid) {
      await input.admin.rpc("fail_voice_dispatch", {
        p_night_id: input.nightId,
        p_parent_slot: slot,
        p_attempt: attempt,
        p_dispatch_token: token,
      });
      continue;
    }
    const bound = await input.admin.rpc("bind_voice_call_sid", {
      p_night_id: input.nightId,
      p_parent_slot: slot,
      p_attempt: attempt,
      p_call_sid: sid,
    });
    if (bound.error || bound.data?.ok === false) {
      console.error("recovered retry CallSid bind failed", bound.error ?? bound.data);
    }
  }
}

async function parentSequenceClosed(
  admin: SupabaseClient,
  nightId: string,
  parentSlot: 1 | 2,
): Promise<boolean> {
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
}

async function defaultAcknowledged(admin: SupabaseClient, nightId: string): Promise<boolean> {
  const night = await admin.from("nights").select("status").eq("id", nightId).maybeSingle();
  const escalation = await admin.from("escalations").select("acknowledged_at").eq("night_id", nightId).maybeSingle();
  if (night.error || escalation.error) {
    throw new Error(night.error?.message ?? escalation.error?.message ?? "acknowledgement lookup failed");
  }
  return night.data?.status === "acknowledged" || Boolean(escalation.data?.acknowledged_at);
}
