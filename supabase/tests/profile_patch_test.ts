import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { buildProfilePatch, caregiverPhone } from "../functions/_shared/profile.ts";

Deno.test("blank or whitespace phone never emits phone_e164 null", () => {
  for (const phone of [null, undefined, "", "   ", "\n"]) {
    const patch = buildProfilePatch("Parent", phone);
    assertEquals(patch, { display_name: "Parent" });
    assertEquals("phone_e164" in patch, false);
  }
});

Deno.test("non-empty phone trims and sets phone_e164", () => {
  assertEquals(buildProfilePatch("Parent", "  +15551234567  "), {
    display_name: "Parent",
    phone_e164: "+15551234567",
  });
  assertEquals(buildProfilePatch(null, "+15557654321"), {
    phone_e164: "+15557654321",
  });
});

Deno.test("blank display name is omitted and does not clear a saved phone", () => {
  assertEquals(buildProfilePatch("  ", null), {});
  assertEquals(buildProfilePatch(null, null), {});
});

Deno.test("caregiver phone keeps the saved profile number when the form phone is blank", () => {
  assertEquals(caregiverPhone(null, "+15551234567"), "+15551234567");
  assertEquals(caregiverPhone("+15557654321", "+15551234567"), "+15557654321");
  assertEquals(caregiverPhone(null, null), null);
  assertEquals(caregiverPhone(null, "  "), null);
});

Deno.test("create-family and join-family call atomic RPCs and never write a blank phone", async () => {
  const createFamily = await Deno.readTextFile(new URL("../functions/create-family/index.ts", import.meta.url));
  const joinFamily = await Deno.readTextFile(new URL("../functions/join-family/index.ts", import.meta.url));
  const handlers = await Deno.readTextFile(new URL("../functions/_shared/family_handlers.ts", import.meta.url));
  const migration = await Deno.readTextFile(
    new URL("../migrations/20261224170000_atomic_family_rpcs.sql", import.meta.url),
  );
  assertEquals(createFamily.includes("handleCreateFamily"), true);
  assertEquals(joinFamily.includes("handleJoinFamily"), true);
  assertEquals(handlers.includes('rpc("create_family_atomic"'), true);
  assertEquals(handlers.includes('rpc("join_family_atomic"'), true);
  assertEquals(handlers.includes("phone_e164: phone"), false);
  assertEquals(migration.includes("when nullif(btrim(coalesce(p_phone_e164, '')), '') is null then phone_e164"), true);
  assertEquals(migration.includes("phone_e164 = coalesce(v_phone, phone_e164)"), true);
});
