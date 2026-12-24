import { assertEquals, assertThrows } from "jsr:@std/assert";
import { WakeUpPhoneRpcStore } from "./wakeup_phone_rpc_store.ts";

Deno.test("set_own_wakeup_phone updates only the caller's profile and caregiver", () => {
  const store = new WakeUpPhoneRpcStore();
  const result = store.setOwnWakeUpPhone("+14155550100");

  assertEquals(result.phone_e164, "+14155550100");
  assertEquals(store.profiles.find((row) => row.id === "parent-1")?.phone_e164, "+14155550100");
  assertEquals(store.caregivers.find((row) => row.id === "cg-1")?.phone_e164, "+14155550100");
  assertEquals(store.profiles.find((row) => row.id === "parent-2")?.phone_e164, "+15555550102");
  assertEquals(store.caregivers.find((row) => row.id === "cg-2")?.phone_e164, "+15555550102");
  assertEquals(store.caregivers.find((row) => row.id === "cg-3")?.phone_e164, "+15555550103");
});

Deno.test("a caregiver write failure rolls back profiles.phone_e164", () => {
  const store = new WakeUpPhoneRpcStore();
  store.failCaregiverWrite = true;

  assertThrows(() => store.setOwnWakeUpPhone("+14155550100"), Error, "caregiver write failed");
  assertEquals(store.profiles.find((row) => row.id === "parent-1")?.phone_e164, "+15555550101");
  assertEquals(store.caregivers.find((row) => row.id === "cg-1")?.phone_e164, "+15555550101");
  assertEquals(store.caregivers.find((row) => row.id === "cg-2")?.phone_e164, "+15555550102");
});

Deno.test("a missing caregiver row is inserted only for the caller", () => {
  const store = new WakeUpPhoneRpcStore();
  store.caregivers = store.caregivers.filter((row) => row.user_id !== "parent-1");
  store.setOwnWakeUpPhone("+14155550100");

  const inserted = store.caregivers.filter((row) => row.user_id === "parent-1");
  assertEquals(inserted.length, 1);
  assertEquals(inserted[0].phone_e164, "+14155550100");
  assertEquals(inserted[0].alert_enabled, true);
  assertEquals(store.caregivers.find((row) => row.id === "cg-2")?.phone_e164, "+15555550102");
  assertEquals(store.caregivers.find((row) => row.id === "cg-3")?.phone_e164, "+15555550103");
});

Deno.test("teens, signed-out callers, and invalid phones cannot change a wake-up phone", () => {
  const teen = new WakeUpPhoneRpcStore();
  teen.uid = "teen-1";
  assertThrows(() => teen.setOwnWakeUpPhone("+14155550100"), Error, "Only a parent can save a wake-up phone");
  assertEquals(teen.caregivers.find((row) => row.id === "cg-1")?.phone_e164, "+15555550101");

  const signedOut = new WakeUpPhoneRpcStore();
  signedOut.uid = null;
  assertThrows(() => signedOut.setOwnWakeUpPhone("+14155550100"), Error, "Not authenticated");

  const invalid = new WakeUpPhoneRpcStore();
  assertThrows(() => invalid.setOwnWakeUpPhone("4155550100"), Error, "E.164");
  assertEquals(invalid.profiles.find((row) => row.id === "parent-1")?.phone_e164, "+15555550101");
});
