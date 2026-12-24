import type {
  AnswerRecord,
  RetryClaimResult,
  VoiceCallRuntime,
  VoiceScript,
} from "../functions/_shared/voice_call_runtime.ts";
import { isTerminalCallStatus, isVoicemailAnswer } from "../functions/_shared/voicemail.ts";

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
  calledTo: string | null;
  terminalAt: number | null;
};

export class MemoryVoiceRuntime implements VoiceCallRuntime {
  acknowledged = false;
  ackDuringResolve = false;
  parent2Started = false;
  sequenceClosedFlag = false;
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

  begin(nightId: string, parentSlot: 1 | 2, attempt: number, calledTo: string | null = this.databasePhone) {
    if (this.acknowledged) {
      return { claimed: false, dispatchToken: null, reason: "acknowledged" };
    }
    if (this.sequenceClosedFlag || (parentSlot === 1 && this.parent2Started)) {
      return { claimed: false, dispatchToken: null, reason: "sequence_closed" };
    }
    if (parentSlot === 2) {
      if (this.parent2Started) {
        return { claimed: false, dispatchToken: null, reason: "parent2_started" };
      }
      const parent1Active = this.retryOpen || this.attempts.some((row) =>
        row.nightId === nightId &&
        row.parentSlot === 1 &&
        (
          (row.dispatchStatus === "dispatching" && row.callSid == null) ||
          (row.callSid != null && row.terminalAt == null)
        )
      );
      if (parent1Active) {
        return { claimed: false, dispatchToken: null, reason: "parent1_retry_active" };
      }
    }
    const existing = this.row(nightId, parentSlot, attempt);
    if (existing) {
      if (!existing.calledTo && calledTo) existing.calledTo = calledTo;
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
      calledTo: attempt === 1 ? calledTo : this.row(nightId, parentSlot, 1)?.calledTo ?? calledTo,
      terminalAt: null,
    });
    this.escalationAttempts = Math.max(this.escalationAttempts, attempt);
    if (attempt > 1) this.retryOpen = true;
    if (parentSlot === 2) this.parent2Started = true;
    return { claimed: true, dispatchToken };
  }

  bind(nightId: string, parentSlot: 1 | 2, attempt: number, callSid: string) {
    const closed = this.sequenceClosedFlag || (parentSlot === 1 && this.parent2Started);
    const existing = this.row(nightId, parentSlot, attempt);
    if (!existing && closed) {
      this.retryOpen = false;
      return;
    }
    const row = existing ?? this.create(nightId, parentSlot, attempt);
    if (row.callSid && row.callSid !== callSid) {
      if (!closed && this.escalationAttempts <= attempt) this.escalationSid = row.callSid;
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
    if (closed) {
      this.retryOpen = false;
      return;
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
      terminal: isTerminalCallStatus(row.terminalStatus),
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
    if (!isTerminalCallStatus(input.callStatus)) {
      return {
        ok: false,
        attempt: row.attempt,
        answeredBy: row.answeredBy,
        voicemail: isVoicemailAnswer(row.answeredBy),
        acknowledged: this.acknowledged,
      };
    }
    if (!isTerminalCallStatus(row.terminalStatus)) {
      row.terminalStatus = input.callStatus;
      row.terminalAt = row.terminalAt ?? this.now;
    }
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
    if (!isTerminalCallStatus(row.terminalStatus)) {
      return { retry: false, reason: "unconfirmed_terminal", attempt: row.attempt };
    }
    if (!row.answeredBy && input.answeredBy) row.answeredBy = input.answeredBy;
    if (this.sequenceClosedFlag || (input.parentSlot === 1 && this.parent2Started)) {
      this.retryOpen = false;
      return { retry: false, reason: "sequence_closed", attempt: row.attempt };
    }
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
    this.retryOpen = true;
    const next = this.begin(row.nightId, row.parentSlot, row.attempt + 1);
    return {
      retry: true,
      reason: "voicemail",
      attempt: row.attempt + 1,
      dispatchToken: next.dispatchToken,
      calledTo: this.row(row.nightId, row.parentSlot, 1)?.calledTo ?? this.databasePhone,
    };
  }

  async recipientMatches(_nightId: string, parentSlot: 1 | 2, currentPhone: string) {
    if (this.readError) throw new Error(this.readError);
    const original = this.row(_nightId, parentSlot, 1)?.calledTo ?? null;
    if (!original || original !== currentPhone.trim()) {
      this.retryOpen = false;
      if (!this.acknowledged) this.outcomes.push("failed");
      return false;
    }
    return true;
  }

  recoverUnclassifiedTerminal() {
    for (const row of this.attempts) {
      if (
        row.callSid &&
        row.terminalAt != null &&
        !row.answeredBy &&
        !row.retryClaimed &&
        this.now - row.terminalAt > 90_000
      ) {
        row.retryClaimed = true;
        this.retryOpen = false;
        if (!this.acknowledged && this.outcomes.length === 0) this.outcomes.push("answered_no_ack");
      }
    }
  }

  async isAcknowledged() {
    if (this.readError) throw new Error(this.readError);
    return this.acknowledged;
  }

  async resolvePhone() {
    if (this.readError) throw new Error(this.readError);
    if (this.ackDuringResolve) this.acknowledged = true;
    return this.databasePhone;
  }

  async sequenceClosed(_nightId: string, parentSlot: 1 | 2) {
    if (this.readError) throw new Error(this.readError);
    return this.sequenceClosedFlag || (parentSlot === 1 && this.parent2Started);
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
