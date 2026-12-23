export type NightStatus =
  | "pending"
  | "nudge_sent"
  | "grace_hold"
  | "arrived_on_time"
  | "arrived_during_grace"
  | "missed"
  | "escalating"
  | "acknowledged"
  | "arrived_late"
  | "left_after_arrival";

export type EscalationStep =
  | "none"
  | "push"
  | "call_parent1"
  | "call_parent2"
  | "acknowledged"
  | "exhausted";

export type ParentCallOutcome =
  | "answered_acked"
  | "answered_no_ack"
  | "no_answer"
  | "busy"
  | "failed"
  | null;

export type CurfewActionType =
  | "send_teen_nudge"
  | "send_offline_warning"
  | "log_quiet_arrival"
  | "log_grace_arrival"
  | "start_grace"
  | "start_escalation_push"
  | "call_parent1"
  | "call_parent2"
  | "log_late_arrival"
  | "stop_escalation"
  | "start_leave_after_arrival";

export interface GeoPoint {
  lat: number;
  lng: number;
}

export interface LocationSample extends GeoPoint {
  heading?: number | null;
  speedMps?: number | null;
  recordedAt: Date;
  previous?: GeoPoint | null;
}

export interface EscalationState {
  startedAt: Date | null;
  pushSentAt: Date | null;
  parent1CallAt: Date | null;
  parent2CallAt: Date | null;
  acknowledgedAt: Date | null;
  parent1CallOutcome: ParentCallOutcome;
  parent2CallOutcome: ParentCallOutcome;
}

export interface TeenNightSnapshot {
  now: Date;
  timezone: string;
  weeknightCurfew: string;
  weekendCurfew: string;
  override?: { nightDate: string; curfew: string } | null;
  extensionMinutes: number;
  home: { lat: number; lng: number; radiusM: number };
  graceMinutes: number;
  location: LocationSample | null;
  batteryPercent: number | null;
  locationEnabled: boolean;
  lastHeartbeatAt: Date | null;
  arrivedAt: Date | null;
  nudgeSentAt: Date | null;
  offlineWarningSentAt: Date | null;
  graceStartedAt: Date | null;
  escalation: EscalationState;
  alertOnLeaveAfterArrival?: boolean;
  leftAfterArrivalAt?: Date | null;
  priorArrivedStatus?: NightStatus | null;
}

export interface CurfewAction {
  type: CurfewActionType;
  reason: string;
}

export interface Evaluation {
  nightDate: string;
  effectiveCurfewAt: Date;
  isHome: boolean;
  distanceM: number | null;
  headingHome: boolean;
  withinGraceRadius: boolean;
  actions: CurfewAction[];
  nextStatus: NightStatus;
  quietArrival: boolean;
  escalationStep: EscalationStep;
}
