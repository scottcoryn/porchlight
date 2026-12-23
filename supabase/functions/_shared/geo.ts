import type { GeoPoint, LocationSample } from "./types.ts";

const EARTH_RADIUS_M = 6_371_000;
export const ONE_MILE_M = 1609.344;

export function toRadians(degrees: number): number {
  return (degrees * Math.PI) / 180;
}

export function haversineMeters(a: GeoPoint, b: GeoPoint): number {
  const dLat = toRadians(b.lat - a.lat);
  const dLng = toRadians(b.lng - a.lng);
  const lat1 = toRadians(a.lat);
  const lat2 = toRadians(b.lat);
  const h =
    Math.sin(dLat / 2) ** 2 +
    Math.cos(lat1) * Math.cos(lat2) * Math.sin(dLng / 2) ** 2;
  return 2 * EARTH_RADIUS_M * Math.asin(Math.min(1, Math.sqrt(h)));
}

export function bearingDegrees(from: GeoPoint, to: GeoPoint): number {
  const lat1 = toRadians(from.lat);
  const lat2 = toRadians(to.lat);
  const dLng = toRadians(to.lng - from.lng);
  const y = Math.sin(dLng) * Math.cos(lat2);
  const x =
    Math.cos(lat1) * Math.sin(lat2) -
    Math.sin(lat1) * Math.cos(lat2) * Math.cos(dLng);
  return ((Math.atan2(y, x) * 180) / Math.PI + 360) % 360;
}

export function headingDeltaDegrees(a: number, b: number): number {
  const raw = Math.abs(a - b) % 360;
  return raw > 180 ? 360 - raw : raw;
}

export function isInsideGeofence(
  point: GeoPoint,
  home: GeoPoint,
  radiusM: number,
): boolean {
  return haversineMeters(point, home) <= radiusM;
}

export function isHeadingHome(
  sample: LocationSample,
  home: GeoPoint,
): boolean {
  if (sample.previous) {
    const previousDistance = haversineMeters(sample.previous, home);
    const currentDistance = haversineMeters(sample, home);
    if (currentDistance + 15 < previousDistance) {
      return true;
    }
  }

  if (typeof sample.heading === "number" && sample.heading >= 0) {
    const towardHome = bearingDegrees(sample, home);
    if (headingDeltaDegrees(sample.heading, towardHome) <= 50) {
      return true;
    }
  }

  return false;
}

export function clampGraceMinutes(value: number): number {
  if (!Number.isFinite(value)) return 8;
  return Math.min(10, Math.max(5, Math.round(value)));
}
