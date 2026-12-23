import {
  ONE_MILE_M,
  clampGraceMinutes,
  haversineMeters,
  isHeadingHome,
  isInsideGeofence,
} from "./geo.ts";
import {
  addMinutes,
  isWeekendNight,
  minutesBetween,
  nightDateFor,
  zonedLocalToUtc,
} from "./time.ts";
import type {
  CurfewAction,
  EscalationStep,
  Evaluation,
  NightStatus,
  TeenNightSnapshot,
} from "./types.ts";

export const NUDGE_LEAD_MINUTES = 15;
export const HEARTBEAT_STALE_MINUTES = 20;
export const LOW_BATTERY_PERCENT = 10;
export const PARENT_CALL_DELAY_MINUTES = 2;
export const PARENT2_CALL_DELAY_MINUTES = 2;

export function defaultCurfewForNight(
  snapshot: Pick<
    TeenNightSnapshot,
    "timezone" | "weeknightCurfew" | "weekendCurfew"
  >,
  nightDate: string,
): string {
  return isWeekendNight(nightDate, snapshot.timezone)
    ? snapshot.weekendCurfew
    : snapshot.weeknightCurfew;
}

export function effectiveCurfewClock(
  snapshot: TeenNightSnapshot,
  nightDate: string,
): string {
  if (snapshot.override && snapshot.override.nightDate === nightDate) {
    return snapshot.override.curfew;
  }
  return defaultCurfewForNight(snapshot, nightDate);
}

export function effectiveCurfewAt(
  snapshot: TeenNightSnapshot,
  nightDate: string,
): Date {
  const clock = effectiveCurfewClock(snapshot, nightDate);
  const base = zonedLocalToUtc(nightDate, clock, snapshot.timezone);
  return addMinutes(base, snapshot.extensionMinutes || 0);
}

function currentStep(snapshot: TeenNightSnapshot): EscalationStep {
  const esc = snapshot.escalation;
  if (esc.acknowledgedAt) return "acknowledged";
  if (esc.parent2CallAt) return "exhausted";
  if (esc.parent1CallAt) return "call_parent1";
  if (esc.pushSentAt || esc.startedAt) return "push";
  return "none";
}

function parent1CallFinishedWithoutAck(snapshot: TeenNightSnapshot): boolean {
  const outcome = snapshot.escalation.parent1CallOutcome;
  return (
    outcome === "answered_no_ack" ||
    outcome === "no_answer" ||
    outcome === "busy" ||
    outcome === "failed"
  );
}

export function evaluateNight(snapshot: TeenNightSnapshot): Evaluation {
  const nightDate = nightDateFor(snapshot.now, snapshot.timezone);
  const curfewAt = effectiveCurfewAt(snapshot, nightDate);
  const graceMinutes = clampGraceMinutes(snapshot.graceMinutes);
  const actions: CurfewAction[] = [];

  const location = snapshot.location;
  const distanceM = location
    ? haversineMeters(location, snapshot.home)
    : null;
  const isHome = location
    ? isInsideGeofence(location, snapshot.home, snapshot.home.radiusM)
    : false;
  const withinGraceRadius = distanceM !== null && distanceM <= ONE_MILE_M;
  const headingHome = location ? isHeadingHome(location, snapshot.home) : false;

  if (snapshot.arrivedAt) {
    const arrivedStatus: NightStatus = snapshot.priorArrivedStatus ??
      (snapshot.arrivedAt.getTime() <= curfewAt.getTime()
        ? (snapshot.graceStartedAt ? "arrived_during_grace" : "arrived_on_time")
        : "arrived_late");
    const alertOnLeave = snapshot.alertOnLeaveAfterArrival !== false;

    if (isHome || !location) {
      return {
        nightDate,
        effectiveCurfewAt: curfewAt,
        isHome: Boolean(isHome || !location),
        distanceM,
        headingHome,
        withinGraceRadius,
        actions: snapshot.escalation.startedAt && !snapshot.escalation.acknowledgedAt
          ? [{
            type: "stop_escalation",
            reason: "Teen returned to the designated home after leaving.",
          }]
          : [],
        nextStatus: arrivedStatus,
        quietArrival: arrivedStatus !== "arrived_late",
        escalationStep: "none",
      };
    }

    if (!alertOnLeave) {
      return {
        nightDate,
        effectiveCurfewAt: curfewAt,
        isHome: false,
        distanceM,
        headingHome,
        withinGraceRadius,
        actions: [],
        nextStatus: arrivedStatus,
        quietArrival: arrivedStatus !== "arrived_late",
        escalationStep: "none",
      };
    }

    if (snapshot.escalation.acknowledgedAt) {
      return {
        nightDate,
        effectiveCurfewAt: curfewAt,
        isHome: false,
        distanceM,
        headingHome,
        withinGraceRadius,
        actions: [],
        nextStatus: "acknowledged",
        quietArrival: false,
        escalationStep: "acknowledged",
      };
    }

    const leaveActions: CurfewAction[] = [];
    if (!snapshot.leftAfterArrivalAt && !snapshot.escalation.pushSentAt) {
      leaveActions.push({
        type: "start_leave_after_arrival",
        reason:
          "Teen left the designated home after arriving. Wake the routed parents immediately.",
      });
    } else {
      const esc = snapshot.escalation;
      if (!esc.pushSentAt) {
        leaveActions.push({
          type: "start_leave_after_arrival",
          reason:
            "Teen left the designated home after arriving. Wake the routed parents immediately.",
        });
      } else if (
        !esc.parent1CallAt &&
        minutesBetween(snapshot.now, esc.pushSentAt) >= PARENT_CALL_DELAY_MINUTES
      ) {
        leaveActions.push({
          type: "call_parent1",
          reason: "Leave-after-arrival push unacknowledged after 2 minutes. Call Parent 1.",
        });
      } else if (
        esc.parent1CallAt &&
        !esc.parent2CallAt &&
        (parent1CallFinishedWithoutAck(snapshot) ||
          minutesBetween(snapshot.now, esc.parent1CallAt) >=
            PARENT2_CALL_DELAY_MINUTES)
      ) {
        leaveActions.push({
          type: "call_parent2",
          reason:
            "Parent 1 did not acknowledge the leave-after-arrival alert. Call Parent 2.",
        });
      }
    }

    return {
      nightDate,
      effectiveCurfewAt: curfewAt,
      isHome: false,
      distanceM,
      headingHome,
      withinGraceRadius,
      actions: leaveActions,
      nextStatus: "left_after_arrival",
      quietArrival: false,
      escalationStep: currentStep(snapshot),
    };
  }

  if (snapshot.escalation.acknowledgedAt) {
    return {
      nightDate,
      effectiveCurfewAt: curfewAt,
      isHome,
      distanceM,
      headingHome,
      withinGraceRadius,
      actions: [],
      nextStatus: "acknowledged",
      quietArrival: false,
      escalationStep: "acknowledged",
    };
  }

  if (isHome && !snapshot.arrivedAt) {
    const duringGrace =
      snapshot.graceStartedAt !== null &&
      snapshot.now.getTime() <=
        addMinutes(snapshot.graceStartedAt, graceMinutes).getTime();
    const onTime = snapshot.now.getTime() <= curfewAt.getTime();
    if (onTime || duringGrace) {
      actions.push({
        type: onTime ? "log_quiet_arrival" : "log_grace_arrival",
        reason: onTime
          ? "Teen entered the home geofence before curfew."
          : "Teen arrived home during the heading-home grace window.",
      });
      if (snapshot.escalation.startedAt) {
        actions.push({
          type: "stop_escalation",
          reason: "Arrival cancelled remaining wake-up steps.",
        });
      }
      return {
        nightDate,
        effectiveCurfewAt: curfewAt,
        isHome: true,
        distanceM,
        headingHome,
        withinGraceRadius,
        actions,
        nextStatus: onTime ? "arrived_on_time" : "arrived_during_grace",
        quietArrival: true,
        escalationStep: "none",
      };
    }

    actions.push({
      type: "log_late_arrival",
      reason: "Teen arrived home after curfew.",
    });
    if (snapshot.escalation.startedAt && !snapshot.escalation.acknowledgedAt) {
      actions.push({
        type: "stop_escalation",
        reason: "Late arrival stops further wake-up calls.",
      });
    }
    return {
      nightDate,
      effectiveCurfewAt: curfewAt,
      isHome: true,
      distanceM,
      headingHome,
      withinGraceRadius,
      actions,
      nextStatus: "arrived_late",
      quietArrival: false,
      escalationStep: currentStep(snapshot),
    };
  }

  const minutesUntilCurfew = minutesBetween(curfewAt, snapshot.now);
  const heartbeatAge = snapshot.lastHeartbeatAt
    ? minutesBetween(snapshot.now, snapshot.lastHeartbeatAt)
    : Number.POSITIVE_INFINITY;
  const staleHeartbeat = heartbeatAge >= HEARTBEAT_STALE_MINUTES;
  const lowBattery =
    snapshot.batteryPercent !== null &&
    snapshot.batteryPercent < LOW_BATTERY_PERCENT;
  const locationOff = snapshot.locationEnabled === false;

  if (
    snapshot.now.getTime() < curfewAt.getTime() &&
    !snapshot.offlineWarningSentAt &&
    (lowBattery || staleHeartbeat || locationOff)
  ) {
    const reasons: string[] = [];
    if (lowBattery) reasons.push("battery below 10%");
    if (locationOff) reasons.push("location sharing is off");
    if (staleHeartbeat) reasons.push("heartbeat or location is stale");
    actions.push({
      type: "send_offline_warning",
      reason: `Teen is away and ${reasons.join(", ")}.`,
    });
  }

  if (
    minutesUntilCurfew <= NUDGE_LEAD_MINUTES &&
    minutesUntilCurfew > 0 &&
    !snapshot.nudgeSentAt
  ) {
    actions.push({
      type: "send_teen_nudge",
      reason: "15 minutes until curfew and the teen is not home.",
    });
  }

  let nextStatus: NightStatus = snapshot.nudgeSentAt || actions.some((a) => a.type === "send_teen_nudge")
    ? "nudge_sent"
    : "pending";

  if (snapshot.now.getTime() >= curfewAt.getTime()) {
    const eligibleForGrace = withinGraceRadius && headingHome;
    const graceStartedAt = snapshot.graceStartedAt;
    const graceDeadline = graceStartedAt
      ? addMinutes(graceStartedAt, graceMinutes)
      : null;
    const inGraceWindow =
      graceDeadline !== null && snapshot.now.getTime() < graceDeadline.getTime();

    if (!graceStartedAt && eligibleForGrace) {
      actions.push({
        type: "start_grace",
        reason:
          "Curfew hit while the teen is within 1 mile of home and moving toward home.",
      });
      nextStatus = "grace_hold";
    } else if (inGraceWindow) {
      nextStatus = "grace_hold";
    } else {
      nextStatus = snapshot.escalation.startedAt ? "escalating" : "missed";
      const esc = snapshot.escalation;

      if (!esc.pushSentAt) {
        actions.push({
          type: "start_escalation_push",
          reason: "Curfew missed. Send a time-sensitive push to both parents.",
        });
      } else if (
        !esc.parent1CallAt &&
        minutesBetween(snapshot.now, esc.pushSentAt) >= PARENT_CALL_DELAY_MINUTES
      ) {
        actions.push({
          type: "call_parent1",
          reason: "Parent push unacknowledged after 2 minutes. Call Parent 1.",
        });
      } else if (
        esc.parent1CallAt &&
        !esc.parent2CallAt &&
        (parent1CallFinishedWithoutAck(snapshot) ||
          minutesBetween(snapshot.now, esc.parent1CallAt) >=
            PARENT2_CALL_DELAY_MINUTES)
      ) {
        actions.push({
          type: "call_parent2",
          reason:
            "Parent 1 did not acknowledge. Place the wake-up call to Parent 2.",
        });
      }
    }
  }

  return {
    nightDate,
    effectiveCurfewAt: curfewAt,
    isHome,
    distanceM,
    headingHome,
    withinGraceRadius,
    actions,
    nextStatus,
    quietArrival: false,
    escalationStep: currentStep(snapshot),
  };
}

export function applyAcknowledgement(
  snapshot: TeenNightSnapshot,
  at: Date,
): TeenNightSnapshot {
  return {
    ...snapshot,
    now: at,
    escalation: {
      ...snapshot.escalation,
      acknowledgedAt: at,
    },
  };
}
