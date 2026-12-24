export function zonedParts(
  date: Date,
  timeZone: string,
): {
  year: number;
  month: number;
  day: number;
  hour: number;
  minute: number;
  second: number;
  weekday: string;
} {
  const formatter = new Intl.DateTimeFormat("en-US", {
    timeZone,
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
    second: "2-digit",
    weekday: "short",
    hourCycle: "h23",
  });
  const parts = Object.fromEntries(
    formatter.formatToParts(date).map((part) => [part.type, part.value]),
  );
  return {
    year: Number(parts.year),
    month: Number(parts.month),
    day: Number(parts.day),
    hour: Number(parts.hour),
    minute: Number(parts.minute),
    second: Number(parts.second),
    weekday: parts.weekday ?? "Mon",
  };
}

export function pad2(value: number): string {
  return String(value).padStart(2, "0");
}

export function isoDate(year: number, month: number, day: number): string {
  return `${year}-${pad2(month)}-${pad2(day)}`;
}

/** Night date rolls at 5:00 local time so a 12:30am arrival still belongs to last night. */
export function nightDateFor(now: Date, timeZone: string): string {
  const parts = zonedParts(now, timeZone);
  if (parts.hour < 5) {
    const utcGuess = Date.UTC(parts.year, parts.month - 1, parts.day) - 24 * 60 * 60 * 1000;
    const previous = new Date(utcGuess);
    return isoDate(
      previous.getUTCFullYear(),
      previous.getUTCMonth() + 1,
      previous.getUTCDate(),
    );
  }
  return isoDate(parts.year, parts.month, parts.day);
}

export function weekdayForNightDate(nightDate: string, timeZone: string): string {
  const noon = zonedLocalToUtc(nightDate, "12:00", timeZone);
  return zonedParts(noon, timeZone).weekday;
}

export function isWeekendNight(nightDate: string, timeZone: string): boolean {
  const weekday = weekdayForNightDate(nightDate, timeZone);
  return weekday === "Fri" || weekday === "Sat";
}

export function parseHm(value: string): { hour: number; minute: number } {
  const match = /^(\d{1,2}):(\d{2})$/.exec(value.trim());
  if (!match) {
    throw new Error(`Invalid curfew time: ${value}`);
  }
  const hour = Number(match[1]);
  const minute = Number(match[2]);
  if (hour > 23 || minute > 59) {
    throw new Error(`Invalid curfew time: ${value}`);
  }
  return { hour, minute };
}

function addCalendarDays(nightDate: string, days: number): string {
  const [year, month, day] = nightDate.split("-").map(Number);
  const shifted = new Date(Date.UTC(year, month - 1, day + days));
  return isoDate(shifted.getUTCFullYear(), shifted.getUTCMonth() + 1, shifted.getUTCDate());
}

/**
 * Convert a family-local curfew clock on `nightDate` to UTC.
 * Clocks before 5:00 AM belong to the next calendar morning, matching the night-date rollover.
 * Offset is resolved with the IANA zone for that wall time, including DST boundaries.
 */
export function zonedLocalToUtc(
  nightDate: string,
  hm: string,
  timeZone: string,
): Date {
  const { hour, minute } = parseHm(hm);
  const civilDate = hour < 5 ? addCalendarDays(nightDate, 1) : nightDate;
  const [year, month, day] = civilDate.split("-").map(Number);
  const wanted = Date.UTC(year, month - 1, day, hour, minute, 0);
  let utc = wanted;
  for (let attempt = 0; attempt < 4; attempt++) {
    const parts = zonedParts(new Date(utc), timeZone);
    const seen = Date.UTC(parts.year, parts.month - 1, parts.day, parts.hour, parts.minute, parts.second);
    const delta = wanted - seen;
    if (delta === 0) return new Date(utc);
    utc += delta;
  }
  return new Date(utc);
}

export function addMinutes(date: Date, minutes: number): Date {
  return new Date(date.getTime() + minutes * 60_000);
}

export function minutesBetween(later: Date, earlier: Date): number {
  return (later.getTime() - earlier.getTime()) / 60_000;
}
