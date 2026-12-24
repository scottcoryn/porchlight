/** Build a profiles update that never writes a blank phone over a saved number. */
export function buildProfilePatch(
  displayName: string | null | undefined,
  phone: string | null | undefined,
): Record<string, unknown> {
  const patch: Record<string, unknown> = {};
  const name = typeof displayName === "string" ? displayName.trim() : "";
  if (name) patch.display_name = name;
  const trimmedPhone = typeof phone === "string" ? phone.trim() : "";
  if (trimmedPhone) patch.phone_e164 = trimmedPhone;
  return patch;
}

export function caregiverPhone(
  submittedPhone: string | null,
  existingProfilePhone: string | null | undefined,
): string | null {
  if (submittedPhone) return submittedPhone;
  const existing = typeof existingProfilePhone === "string" ? existingProfilePhone.trim() : "";
  return existing || null;
}
