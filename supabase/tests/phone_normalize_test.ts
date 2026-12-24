import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { normalizeOptionalPhone, PHONE_ERROR } from "../functions/_shared/phone.ts";

Deno.test("blank wake-up phones stay blank", () => {
  assertEquals(normalizeOptionalPhone(null), { phone: null });
  assertEquals(normalizeOptionalPhone(""), { phone: null });
  assertEquals(normalizeOptionalPhone("   "), { phone: null });
});

Deno.test("US 10-digit and 11-digit phones normalize to +1 E.164", () => {
  assertEquals(normalizeOptionalPhone("5745551234"), { phone: "+15745551234" });
  assertEquals(normalizeOptionalPhone("574-555-1234"), { phone: "+15745551234" });
  assertEquals(normalizeOptionalPhone("(574) 555-1234"), { phone: "+15745551234" });
  assertEquals(normalizeOptionalPhone("15745551234"), { phone: "+15745551234" });
  assertEquals(normalizeOptionalPhone("+15745551234"), { phone: "+15745551234" });
});

Deno.test("invalid wake-up phones are rejected", () => {
  assertEquals(normalizeOptionalPhone("123"), { error: PHONE_ERROR });
  assertEquals(normalizeOptionalPhone("555-0100"), { error: PHONE_ERROR });
  assertEquals(normalizeOptionalPhone(4155550100), { error: PHONE_ERROR });
});
