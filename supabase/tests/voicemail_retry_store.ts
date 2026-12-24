import type {
  AnswerRecord,
  RetryClaimResult,
  VoiceCallRuntime,
  VoiceScript,
} from "../functions/_shared/voice_call_runtime.ts";
import { isVoicemailAnswer } from "../functions/_shared/voicemail.ts";

type Attempt = {
  nightId: string;
  parentSlot: 1 | 2;
  attempt: number;
  callSid: string | null;
  answeredBy: string | null;
  terminalStatus: string | null;
  retryClaimed: boolean;
  dispatchStatus: "dispatching" | "placed" | "failed" | null;
  dispatchStartedAt: number | null;
  dispatchToken: string | null;
};

export class MemoryVoiceRuntime implements VoiceCallRuntime {
  acknowledged = false;
  databasePhone = "+14155550100";
  placeResult: string | null | "throw" = "CA-next";
  attempts: Attempt[] = [];
  placed: { to: string; attempt: number; nightId: string }[] = [];
  outcomes: string[] = [];
  escalationSid: string | null = null;
  escalationAttempts = 0;
  retryOpen = false;
  now = Date.now();
  readError: string | null = null;
  private tokens = 0;

  begin(nightId: string, parentSlot: 1 | 2, attempt: number) {
    const existing = this.row(nightId, parentSlot, attempt);
    if (existing) {
      return { claimed: false, dispatchToken: existing.dispatchToken };
    }
    const dispatchToken = `token-${++this.tokens}`;
    this.attempts.push({
      nightId,
      parentSlot,
      attempt,
      callSid: null,
      answeredBy: null,
      terminalStatus: null,
      retryClaimed: false,
      dispatchStatus: "dispatching",
      dispatchStartedAt: this.now,
      dispatchToken,
    });
    this.escalationAttempts = Math.max(this.escalationAttempts, attempt);
    if (attempt > 1) this.retryOpen = true;
    return { claimed: true, dispatchToken };
  }

  bind(nightId: string, parentSlot: 1 | 2, attempt: number, callSid: string) {
    const row = this.row(nightId, parentSlot, attempt) ?? this.create(nightId, parentSlot, attempt);
    if (row.callSid && row.callSid !== callSid) {
      if (this.escalationAttempts <= attempt) this.escalationSid = row.callSid;
      return;
    }
    row.callSid = callSid;
    if (row.dispatchStatus !== "failed") row.dispatchStatus = "placed";
    if (attempt > 1) {
      const previous = this.row(nightId, parentSlot, attempt - 1);
      if (previous?.retryClaimed && previous.dispatchStatus === "dispatching") {
        previous.dispatchStatus = "placed";
      }
    }
    this.escalationAttempts = Math.max(this.escalationAttempts, attempt);
    if (this.escalationAttempts <= attempt) this.escalationSid = row.callSid;
  }

  recordInitialCall(nightId: string, callSid: string) {
    this.begin(nightId, 1, 1);
    this.bind(nightId, 1, 1, callSid);
  }

  async recordAnswer(input: {
    nightId: string;
    parentSlot: 1 | 2;
    attempt: number;
    callSid: string;
    answeredBy: string;
  }): Promise<AnswerRecord> {
    if (this.readError) throw new Error(this.readError);
    const row = this.findOrAttach(input);
    if (!row.answeredBy) row.answeredBy = input.answeredBy || "unknown";
    if (this.acknowledged) this.retryOpen = false;
    return {
      ok: true,
      attempt: row.attempt,
      answeredBy: row.answeredBy,
      voicemail: isVoicemailAnswer(row.answeredBy),
      terminal: Boolean(row.terminalStatus),
      callSid: row.callSid,
    };
  }

  async acknowledge() {
    this.acknowledged = true;
    this.retryOpen = false;
  }

  async loadScript(): Promise<VoiceScript> {
    if (this.readError) throw new Error(this.readError);
    return {
      teenName: "Maya",
      distanceLabel: "0.8 miles",
      lastSeenLabel: "just now",
      acknowledged: this.acknowledged,
    };
  }

  async recordTerminal(input: {
    nightId: string;
    parentSlot: 1 | 2;
    attempt: number;
    callSid: string;
    callStatus: string;
  }) {
    const row = this.findOrAttach(input);
    if (!row.terminalStatus) row.terminalStatus = input.callStatus;
    return {
      ok: true,
      attempt: row.attempt,
      answeredBy: row.answeredBy,
      voicemail: isVoicemailAnswer(row.answeredBy),
      acknowledged: this.acknowledged,
    };
  }

  async claimRetry(input: {
    nightId: string;
    parentSlot: 1 | 2;
    callSid: string;
    answeredBy: string;
  }): Promise<RetryClaimResult> {
    const row = this.attempts.find((attempt) => attempt.callSid === input.callSid);
    if (!row) return { retry: false, reason: "unknown_call" };
    if (!row.terminalStatus) return { retry: false, reason: "call_still_active", attempt: row.attempt };
    if (!row.answeredBy && input.answeredBy) row.answeredBy = input.answeredBy;
    if (this.acknowledged) {
      this.retryOpen = false;
      return { retry: false, reason: "acknowledged", attempt: row.attempt };
    }
    if (!isVoicemailAnswer(row.answeredBy ?? input.answeredBy)) {
      return { retry: false, reason: "not_voicemail", attempt: row.attempt };
    }
    if (row.retryClaimed) {
      const next = this.row(row.nightId, row.parentSlot, row.attempt + 1);
      const stale = row.dispatchStatus === "dispatching" &&
        row.dispatchStartedAt != null &&
        this.now - row.dispatchStartedAt > 45_000 &&
        !next?.callSid;
      if (stale) {
        row.dispatchStatus = "failed";
        this.retryOpen = false;
        this.outcomes.push("failed");
        return { retry: false, reason: "dispatch_interrupted", attempt: row.attempt };
      }
      return { retry: false, reason: "already_processed", attempt: row.attempt };
    }
    if (row.attempt >= 3) {
      row.retryClaimed = true;
      this.retryOpen = false;
      this.outcomes.push("no_answer");
      return { retry: false, reason: "attempt_cap", attempt: row.attempt };
    }
    row.retryClaimed = true;
    row.dispatchStatus = "dispatching";
    row.dispatchStartedAt = this.now;
    const next = this.begin(row.nightId, row.parentSlot, row.attempt + 1);
    return {
      retry: true,
      reason: "voicemail",
      attempt: row.attempt + 1,
      dispatchToken: next.dispatchToken,
    };
  }

  async isAcknowledged() {
    if (this.readError) throw new Error(this.readError);
    return this.acknowledged;
  }

  async resolvePhone() {
    if (this.readError) throw new Error(this.readError);
    return this.databasePhone;
  }

  async placeRetry(input: { to: string; attempt: number; nightId: string }) {
    this.placed.push({ to: input.to, attempt: input.attempt, nightId: input.nightId });
    if (this.placeResult === "throw") throw new Error("twilio unavailable");
    if (!this.placeResult) return null;
    return `${this.placeResult}-${input.attempt}`;
  }

  async bindSid(input: { nightId: string; parentSlot: 1 | 2; attempt: number; callSid: string }) {
    this.bind(input.nightId, input.parentSlot, input.attempt, input.callSid);
  }

  async failDispatch(
    _nightId: string,
    parentSlot: 1 | 2,
    attempt: number,
    dispatchToken: string | null,
  ) {
    const row = this.attempts.find((item) => item.parentSlot === parentSlot && item.attempt === attempt);
    if (!row || !dispatchToken || row.dispatchToken !== dispatchToken) return;
    if (row.callSid) return;
    if (this.attempts.some((item) => item.parentSlot === parentSlot && item.attempt > attempt)) return;
    if (this.escalationAttempts > attempt) return;
    row.dispatchStatus = "failed";
    if (this.escalationAttempts <= attempt) {
      this.retryOpen = false;
      if (!this.acknowledged) this.outcomes.push("failed");
    }
  }

  async writeOutcome(input: { outcome: string }) {
    if (this.readError) throw new Error(this.readError);
    if (this.outcomes.length === 0) this.outcomes.push(input.outcome);
    this.retryOpen = false;
  }

  private row(nightId: string, parentSlot: 1 | 2, attempt: number) {
    return this.attempts.find((item) =>
      item.nightId === nightId && item.parentSlot === parentSlot && item.attempt === attempt
    );
  }

  private create(nightId: string, parentSlot: 1 | 2, attempt: number) {
    this.begin(nightId, parentSlot, attempt);
    return this.row(nightId, parentSlot, attempt)!;
  }

  private findOrAttach(input: {
    nightId: string;
    parentSlot: 1 | 2;
    attempt: number;
    callSid: string;
  }) {
    const bySid = this.attempts.find((item) => item.callSid === input.callSid);
    if (bySid) return bySid;
    const row = this.row(input.nightId, input.parentSlot, input.attempt) ??
      this.create(input.nightId, input.parentSlot, input.attempt);
    if (!row.callSid) row.callSid = input.callSid;
    return row;
  }
}
