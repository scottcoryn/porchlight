import { isoDate, nightDateFor, pad2, zonedParts } from "./time.ts";

export type MorningTeenRow = {
  displayName: string;
  status: string | null;
  arrivedAt: string | null;
};

const ON_TIME = new Set(["arrived_on_time", "arrived_during_grace"]);
const ALERTED = new Set(["arrived_late", "missed", "escalating", "acknowledged"]);

export function normalizeMorningReportTime(value: string | null | undefined): string {
  const clock = String(value ?? "07:00").slice(0, 5);
  return /^\d{2}:\d{2}$/.test(clock) ? clock : "07:00";
}

/** Night covered by the morning report. After 5am local, this is last night. */
export function morningReportNightDate(now: Date, timeZone: string): string {
  const parts = zonedParts(now, timeZone);
  if (parts.hour >= 5) {
    const utcGuess = Date.UTC(parts.year, parts.month - 1, parts.day) - 24 * 60 * 60 * 1000;
    const previous = new Date(utcGuess);
    return isoDate(
      previous.getUTCFullYear(),
      previous.getUTCMonth() + 1,
      previous.getUTCDate(),
    );
  }
  return nightDateFor(now, timeZone);
}

export function shouldDispatchMorningReport(
  now: Date,
  timeZone: string,
  reportTime: string,
  enabled: boolean,
): boolean {
  if (!enabled) return false;
  const parts = zonedParts(now, timeZone);
  if (parts.hour < 5 || parts.hour >= 12) return false;
  const nowClock = `${pad2(parts.hour)}:${pad2(parts.minute)}`;
  return nowClock >= normalizeMorningReportTime(reportTime);
}

function formatArrival(iso: string | null, timeZone: string): string | null {
  if (!iso) return null;
  return new Intl.DateTimeFormat("en-US", {
    timeZone,
    hour: "numeric",
    minute: "2-digit",
  }).format(new Date(iso));
}

export function morningReportCopy(
  rows: MorningTeenRow[],
  timeZone: string,
): { title: string; body: string; allSafe: boolean } {
  const title = "Porchlight Morning Report";
  if (rows.length === 0) {
    return { title, body: "Tonight's check-ins in progress", allSafe: false };
  }

  const onTime = rows.filter((row) => ON_TIME.has(row.status ?? ""));
  const alerted = rows.filter((row) => ALERTED.has(row.status ?? ""));
  const arrivals = rows
    .map((row) => {
      const clock = formatArrival(row.arrivedAt, timeZone);
      return clock ? `${row.displayName} ${clock}` : null;
    })
    .filter((value): value is string => Boolean(value));
  const arrivalSuffix = arrivals.length > 0 ? ` — ${arrivals.join(", ")}` : "";

  if (onTime.length === rows.length) {
    return {
      title,
      body: `Everyone home safe and on time${arrivalSuffix}`,
      allSafe: true,
    };
  }

  if (alerted.length > 0) {
    const summary = onTime.length === 0
      ? "Curfew alert triggered last night"
      : `${onTime.length} of ${rows.length} home on time`;
    return { title, body: `${summary}${arrivalSuffix}`, allSafe: false };
  }

  return { title, body: "Tonight's check-ins in progress", allSafe: false };
}
