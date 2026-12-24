import { twilioFunctionUrl } from "./webhook_url.ts";

export const MAX_VOICE_ATTEMPTS = 3;

const VOICEMAIL_ANSWERS = new Set([
  "machine_start",
  "machine_end_beep",
  "machine_end_silence",
  "machine_end_other",
]);

const TERMINAL_STATUSES = new Set([
  "completed",
  "busy",
  "failed",
  "no-answer",
  "canceled",
]);

export function isVoicemailAnswer(answeredBy: string | null | undefined): boolean {
  const value = (answeredBy ?? "").trim().toLowerCase();
  return VOICEMAIL_ANSWERS.has(value);
}

export function isTerminalCallStatus(status: string | null | undefined): boolean {
  return TERMINAL_STATUSES.has((status ?? "").trim().toLowerCase());
}

export function twimlHangup(): string {
  return `<?xml version="1.0" encoding="UTF-8"?>
<Response>
  <Hangup/>
</Response>`;
}

export function publicVoiceActionUrl(input: {
  webhookBase: string;
  nightId: string;
  parentSlot: string;
}): string {
  return twilioFunctionUrl(
    input.webhookBase,
    "twilio-voice",
    `night_id=${encodeURIComponent(input.nightId)}&parent_slot=${encodeURIComponent(input.parentSlot)}`,
  );
}

export type RetryClaim = {
  retry: boolean;
  attempt?: number;
  reason: string;
};

export function decideVoicemailRetry(input: {
  nightId: string;
  acknowledged: boolean;
  answeredBy: string | null | undefined;
  attempt: number;
  alreadyClaimed: boolean;
  terminal: boolean;
}): RetryClaim {
  if (input.nightId === "test") {
    return { retry: false, reason: "test_call", attempt: input.attempt };
  }
  if (!input.terminal) {
    return { retry: false, reason: "call_still_active", attempt: input.attempt };
  }
  if (input.acknowledged) {
    return { retry: false, reason: "acknowledged", attempt: input.attempt };
  }
  if (!isVoicemailAnswer(input.answeredBy)) {
    return { retry: false, reason: "not_voicemail", attempt: input.attempt };
  }
  if (input.alreadyClaimed) {
    return { retry: false, reason: "already_processed", attempt: input.attempt };
  }
  if (input.attempt >= MAX_VOICE_ATTEMPTS) {
    return { retry: false, reason: "attempt_cap", attempt: input.attempt };
  }
  return { retry: true, reason: "voicemail", attempt: input.attempt + 1 };
}

export function trustedRetryDestination(input: {
  webhookTo: string | null | undefined;
  databasePhone: string | null | undefined;
}): string | null {
  const phone = (input.databasePhone ?? "").trim();
  if (!phone) return null;
  return phone;
}

export function parseAttempt(raw: string | null): number {
  const value = Number(raw ?? "1");
  if (!Number.isInteger(value) || value < 1) return 1;
  return Math.min(value, MAX_VOICE_ATTEMPTS);
}
