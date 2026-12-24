import { decideVoicemailRetry, trustedRetryDestination } from "../functions/_shared/voicemail.ts";

type Attempt = {
  nightId: string;
  parentSlot: 1 | 2;
  attempt: number;
  callSid: string | null;
  answeredBy: string | null;
  retryClaimed: boolean;
};

export class VoicemailRetryStore {
  acknowledged = false;
  databasePhone = "+14155550100";
  attempts: Attempt[] = [];
  placed: { to: string; attempt: number; nightId: string }[] = [];

  recordInitialCall(nightId: string, parentSlot: 1 | 2, callSid: string) {
    this.attempts.push({
      nightId,
      parentSlot,
      attempt: 1,
      callSid,
      answeredBy: null,
      retryClaimed: false,
    });
  }

  handleVoice(input: {
    nightId: string;
    parentSlot: 1 | 2;
    callSid: string;
    answeredBy?: string | null;
    webhookTo?: string | null;
  }): { twiml: "hangup" | "gather" | "acknowledged"; retried: boolean } {
    if (this.acknowledged) {
      return { twiml: "acknowledged", retried: false };
    }
    const decision = this.claim(input);
    if (decision.hangup) {
      if (decision.retry && decision.attempt) {
        const destination = trustedRetryDestination({
          webhookTo: input.webhookTo,
          databasePhone: this.databasePhone,
        });
        if (destination) {
          this.placed.push({ to: destination, attempt: decision.attempt, nightId: input.nightId });
          this.attempts.push({
            nightId: input.nightId,
            parentSlot: input.parentSlot,
            attempt: decision.attempt,
            callSid: `CA-retry-${decision.attempt}`,
            answeredBy: null,
            retryClaimed: false,
          });
        }
      }
      return { twiml: "hangup", retried: Boolean(decision.retry && decision.attempt) };
    }
    return { twiml: "gather", retried: false };
  }

  private claim(input: {
    nightId: string;
    parentSlot: 1 | 2;
    callSid: string;
    answeredBy?: string | null;
  }): { hangup: boolean; retry: boolean; attempt?: number } {
    const row = this.attempts.find((attempt) => attempt.callSid === input.callSid);
    if (!row) return { hangup: false, retry: false };
    const decision = decideVoicemailRetry({
      nightId: input.nightId,
      acknowledged: this.acknowledged,
      answeredBy: input.answeredBy,
      attempt: row.attempt,
      alreadyClaimed: row.retryClaimed,
    });
    row.answeredBy = input.answeredBy ?? row.answeredBy;
    if (decision.reason === "not_voicemail") {
      return { hangup: false, retry: false };
    }
    if (decision.reason === "test_call") {
      return { hangup: true, retry: false };
    }
    if (!decision.retry && decision.reason !== "already_processed" && decision.reason !== "attempt_cap" && decision.reason !== "acknowledged") {
      return { hangup: false, retry: false };
    }
    if (decision.reason === "acknowledged") {
      return { hangup: true, retry: false };
    }
    if (decision.retry || decision.reason === "attempt_cap" || decision.reason === "already_processed") {
      if (decision.retry) row.retryClaimed = true;
      return {
        hangup: true,
        retry: decision.retry,
        attempt: decision.attempt,
      };
    }
    return { hangup: true, retry: false };
  }
}
