export const PHONE_ERROR =
  "Enter a 10-digit US phone number, or leave wake-up phone blank.";

export type PhoneResult = { phone: string | null } | { error: string };

/** Blank stays blank. US 10-digit and 11-digit `1` numbers become `+1` E.164. */
export function normalizeOptionalPhone(value: unknown): PhoneResult {
  if (value == null) return { phone: null };
  if (typeof value !== "string") return { error: PHONE_ERROR };
  const trimmed = value.trim();
  if (!trimmed) return { phone: null };

  const digits = trimmed.replace(/\D/g, "");
  if (trimmed.startsWith("+")) {
    if (!/^[1-9]\d{7,14}$/.test(digits)) return { error: PHONE_ERROR };
    return { phone: `+${digits}` };
  }
  if (digits.length === 10) return { phone: `+1${digits}` };
  if (digits.length === 11 && digits.startsWith("1")) return { phone: `+${digits}` };
  return { error: PHONE_ERROR };
}
