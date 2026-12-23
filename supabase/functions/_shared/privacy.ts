export type TrackingMode = "always_on" | "curfew_window";

export function shouldMonitorLocation(input: {
  mode: TrackingMode;
  now: Date;
  curfewAt: Date;
  privacyWindowMinutes: number;
  arrivedAt: Date | null;
  alertOnLeaveAfterArrival: boolean;
}): boolean {
  if (input.mode === "always_on") return true;

  if (input.arrivedAt) {
    return input.alertOnLeaveAfterArrival;
  }

  const windowStart = input.curfewAt.getTime() -
    Math.max(0, input.privacyWindowMinutes) * 60_000;
  return input.now.getTime() >= windowStart;
}
