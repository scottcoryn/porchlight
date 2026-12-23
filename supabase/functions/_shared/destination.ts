export interface HomeLocationRecord {
  id: string;
  label: string;
  address: string | null;
  lat: number;
  lng: number;
  radiusM: number;
  isPrimary: boolean;
}

export interface DestinationOverride {
  label: string | null;
  address: string | null;
  lat: number | null;
  lng: number | null;
  radiusM: number | null;
  expiresAt: Date | null;
}

export interface ResolvedDestination {
  homeLocationId: string | null;
  label: string;
  address: string | null;
  lat: number;
  lng: number;
  radiusM: number;
  source: "sleepover" | "teen_default" | "primary";
}

export function overrideIsActive(
  override: DestinationOverride | null | undefined,
  now: Date,
): boolean {
  if (!override) return false;
  if (override.lat == null || override.lng == null) return false;
  if (override.expiresAt && now.getTime() >= override.expiresAt.getTime()) {
    return false;
  }
  return true;
}

export function resolveActiveDestination(input: {
  now: Date;
  override?: DestinationOverride | null;
  defaultHome?: HomeLocationRecord | null;
  primaryHome: HomeLocationRecord;
}): ResolvedDestination {
  if (overrideIsActive(input.override, input.now) && input.override) {
    return {
      homeLocationId: null,
      label: input.override.label?.trim() || "Sleepover",
      address: input.override.address,
      lat: input.override.lat!,
      lng: input.override.lng!,
      radiusM: input.override.radiusM ?? input.primaryHome.radiusM,
      source: "sleepover",
    };
  }

  if (input.defaultHome) {
    return {
      homeLocationId: input.defaultHome.id,
      label: input.defaultHome.label,
      address: input.defaultHome.address,
      lat: input.defaultHome.lat,
      lng: input.defaultHome.lng,
      radiusM: input.defaultHome.radiusM,
      source: input.defaultHome.isPrimary ? "primary" : "teen_default",
    };
  }

  return {
    homeLocationId: input.primaryHome.id,
    label: input.primaryHome.label,
    address: input.primaryHome.address,
    lat: input.primaryHome.lat,
    lng: input.primaryHome.lng,
    radiusM: input.primaryHome.radiusM,
    source: "primary",
  };
}

export function morningExpiry(nightDate: string, timezone: string): Date {
  // Sleepover pins expire at 5:00 AM local the morning after the night date.
  const [year, month, day] = nightDate.split("-").map(Number);
  const utcGuess = new Date(Date.UTC(year, month - 1, day + 1, 13, 0, 0));
  const formatter = new Intl.DateTimeFormat("en-US", {
    timeZone: timezone,
    hourCycle: "h23",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
  });
  // Walk nearby UTC hours until local clock reads 05:00 on the next calendar day.
  for (let offset = -14; offset <= 14; offset++) {
    const candidate = new Date(utcGuess.getTime() + offset * 3600_000);
    const parts = Object.fromEntries(
      formatter.formatToParts(candidate).map((part) => [part.type, part.value]),
    );
    const localDate = `${parts.year}-${parts.month}-${parts.day}`;
    const next = new Date(Date.UTC(year, month - 1, day + 1));
    const nextDate = next.toISOString().slice(0, 10);
    if (localDate === nextDate && parts.hour === "05" && parts.minute === "00") {
      return candidate;
    }
  }
  return utcGuess;
}
