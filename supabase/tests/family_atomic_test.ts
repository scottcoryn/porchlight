import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { handleCreateFamily, handleJoinFamily } from "../functions/_shared/family_handlers.ts";
import { FamilyMemoryStore } from "./family_memory_store.ts";

const migration = await Deno.readTextFile(
  new URL("../migrations/20261224170000_atomic_family_rpcs.sql", import.meta.url),
);

function createBody(phone: string | null = null) {
  return {
    name: "Our family",
    home_address: "123 Main St, San Francisco, CA 94102",
    home_lat: 37.78,
    home_lng: -122.42,
    display_name: "Scott",
    phone_e164: phone,
  };
}

Deno.test("atomic family migration is security invoker and service_role only", () => {
  assertEquals(migration.includes("security invoker"), true);
  assertEquals((migration.match(/security invoker/g) ?? []).length, 2);
  assertEquals((migration.match(/set search_path = public, pg_temp/g) ?? []).length, 2);
  assertEquals(migration.includes("security definer"), false);
  assertEquals(
    migration.includes("revoke all on function public.create_family_atomic("),
    true,
  );
  assertEquals(migration.includes("from public, anon, authenticated;"), true);
  assertEquals(
    migration.includes("grant execute on function public.create_family_atomic("),
    true,
  );
  assertEquals(
    migration.includes("revoke all on function public.join_family_atomic("),
    true,
  );
  assertEquals(
    migration.includes("grant execute on function public.join_family_atomic("),
    true,
  );
  assertEquals(migration.includes("to service_role;"), true);
  assertEquals(migration.includes("to anon"), false);
  assertEquals(migration.includes("to authenticated"), false);
  assertEquals(migration.includes("pg_advisory_xact_lock"), true);
  assertEquals(migration.includes("phone_e164 = case"), true);
});

Deno.test("create-family rolls back a caregiver failure and a retry succeeds", async () => {
  const store = new FamilyMemoryStore();
  store.seedProfile("user-1", "+15551234567", "Existing");
  store.failAt = "caregivers";

  const failed = await handleCreateFamily(store, "user-1", createBody(null));
  assertEquals(failed.status, 400);
  assertEquals(store.families.length, 0);
  assertEquals(store.members.length, 0);
  assertEquals(store.homes.length, 0);
  assertEquals(store.caregivers.length, 0);
  assertEquals(store.profiles[0].phone_e164, "+15551234567");

  store.failAt = null;
  const retry = await handleCreateFamily(store, "user-1", createBody(null));
  assertEquals(retry.status, 200);
  assertEquals(store.families.length, 1);
  assertEquals(store.members.length, 1);
  assertEquals(store.homes.length, 1);
  assertEquals(store.caregivers[0].phone_e164, "+15551234567");
  assertEquals(store.profiles[0].phone_e164, "+15551234567");
  assertEquals(store.profiles[0].display_name, "Scott");
});

Deno.test("create-family rolls back a profile failure and preserves a blank phone", async () => {
  const store = new FamilyMemoryStore();
  store.seedProfile("user-1", "+15550001111");
  store.failAt = "profiles";

  const failed = await handleCreateFamily(store, "user-1", createBody("   "));
  assertEquals(failed.status, 400);
  assertEquals(store.families.length, 0);
  assertEquals(store.members.length, 0);
  assertEquals(store.profiles[0].phone_e164, "+15550001111");

  store.failAt = null;
  const retry = await handleCreateFamily(store, "user-1", createBody(null));
  assertEquals(retry.status, 200);
  assertEquals(store.profiles[0].phone_e164, "+15550001111");
  assertEquals(store.caregivers[0].phone_e164, "+15550001111");
});

Deno.test("create-family duplicate retry succeeds after a committed family", async () => {
  const store = new FamilyMemoryStore();
  store.seedProfile("user-1");
  const first = await handleCreateFamily(store, "user-1", createBody("+15557654321"));
  const second = await handleCreateFamily(store, "user-1", createBody("+15557654321"));
  assertEquals(first.status, 200);
  assertEquals(second.status, 200);
  assertEquals(second.body.already_created, true);
  assertEquals(store.families.length, 1);
  assertEquals(store.profiles[0].phone_e164, "+15557654321");
});

Deno.test("concurrent create-family calls leave one family", async () => {
  const store = new FamilyMemoryStore();
  store.seedProfile("user-1");
  const [a, b] = await Promise.all([
    handleCreateFamily(store, "user-1", createBody(null)),
    handleCreateFamily(store, "user-1", createBody(null)),
  ]);
  const statuses = [a.status, b.status].sort();
  assertEquals(statuses, [200, 200]);
  assertEquals([a.body.already_created, b.body.already_created].filter(Boolean).length, 1);
  assertEquals(store.families.length, 1);
  assertEquals(store.members.length, 1);
});

Deno.test("create-family normalizes a formatted US wake-up phone", async () => {
  const store = new FamilyMemoryStore();
  store.seedProfile("user-1");
  const created = await handleCreateFamily(store, "user-1", createBody("574-555-1234"));
  assertEquals(created.status, 200);
  assertEquals(store.profiles[0].phone_e164, "+15745551234");
  assertEquals(store.caregivers[0].phone_e164, "+15745551234");
});

Deno.test("create-family rejects an invalid phone, missing address, and out-of-range coordinates", async () => {
  const store = new FamilyMemoryStore();
  store.seedProfile("user-1");

  const badPhone = await handleCreateFamily(store, "user-1", createBody("123"));
  assertEquals(badPhone.status, 400);
  assertEquals(badPhone.body.error, "Enter a 10-digit US phone number, or leave wake-up phone blank.");

  const missingAddress = await handleCreateFamily(store, "user-1", {
    ...createBody(null),
    home_address: "  ",
  });
  assertEquals(missingAddress.status, 400);
  assertEquals(missingAddress.body.error, "Enter a street address, city, state, and ZIP.");

  const badCoords = await handleCreateFamily(store, "user-1", {
    ...createBody(null),
    home_lat: 120,
    home_lng: -122.42,
  });
  assertEquals(badCoords.status, 400);
  assertEquals(
    badCoords.body.error,
    "Porchlight could not locate that home address. Check the street, ZIP, city, and state, then try again.",
  );
  assertEquals(store.families.length, 0);
});

Deno.test("create-family maps a missing profile to a sign-in recovery message", async () => {
  const store = new FamilyMemoryStore();
  const created = await handleCreateFamily(store, "user-1", createBody(null));
  assertEquals(created.status, 400);
  assertEquals(
    created.body.error,
    "Your account profile is missing. Sign out, sign back in, and try again.",
  );
  assertEquals(store.families.length, 0);
});

Deno.test("join-family rolls back a teen write and retry creates the teen row", async () => {
  const store = new FamilyMemoryStore();
  store.seedProfile("parent-1");
  store.seedProfile("teen-1", "+15551112222", "Teen");
  store.seedFamily("ABC123", ["parent-1"]);
  store.failAt = "teens";

  const failed = await handleJoinFamily(store, "teen-1", {
    invite_code: "abc123",
    role: "teen",
    display_name: "Riley",
    phone_e164: null,
  });
  assertEquals(failed.status, 400);
  assertEquals(store.members.some((row) => row.user_id === "teen-1"), false);
  assertEquals(store.teens.length, 0);
  assertEquals(store.profiles.find((row) => row.id === "teen-1")?.phone_e164, "+15551112222");

  store.failAt = null;
  const retry = await handleJoinFamily(store, "teen-1", {
    invite_code: "ABC123",
    role: "teen",
    display_name: "Riley",
    phone_e164: "  ",
  });
  assertEquals(retry.status, 200);
  assertEquals(retry.body.already_member, undefined);
  assertEquals(store.teens.length, 1);
  assertEquals(store.profiles.find((row) => row.id === "teen-1")?.display_name, "Riley");
  assertEquals(store.profiles.find((row) => row.id === "teen-1")?.phone_e164, "+15551112222");
});

Deno.test("join-family idempotent retry repairs a missing teen row and keeps a blank phone", async () => {
  const store = new FamilyMemoryStore();
  store.seedProfile("parent-1");
  store.seedProfile("teen-1", "+15553334444", "Riley");
  const familyId = store.seedFamily("JOIN42", ["parent-1"]);
  store.members.push({ family_id: familyId, user_id: "teen-1", role: "teen", parent_slot: null });

  const retry = await handleJoinFamily(store, "teen-1", {
    invite_code: "JOIN42",
    role: "teen",
    display_name: "Riley",
    phone_e164: null,
  });
  assertEquals(retry.status, 200);
  assertEquals(retry.body.already_member, true);
  assertEquals(store.teens.length, 1);
  assertEquals(store.members.filter((row) => row.user_id === "teen-1").length, 1);
  assertEquals(store.profiles.find((row) => row.id === "teen-1")?.phone_e164, "+15553334444");
});

Deno.test("join-family maps invite, parent-slot, and other-family outcomes", async () => {
  const store = new FamilyMemoryStore();
  store.seedProfile("parent-1");
  store.seedProfile("parent-2");
  store.seedProfile("parent-3");
  store.seedProfile("outsider");
  store.seedFamily("FULL22", ["parent-1", "parent-2"]);
  store.seedFamily("OTHER1", ["outsider"]);

  const missing = await handleJoinFamily(store, "parent-3", { invite_code: "NOPE12", role: "parent" });
  assertEquals(missing.status, 404);

  const full = await handleJoinFamily(store, "parent-3", { invite_code: "FULL22", role: "parent" });
  assertEquals(full.status, 409);
  assertEquals(full.body.error, "This family already has two parents");

  const other = await handleJoinFamily(store, "outsider", { invite_code: "FULL22", role: "parent" });
  assertEquals(other.status, 409);
  assertEquals(other.body.error, "Already in a family");
  assertEquals(store.members.filter((row) => row.user_id === "parent-3").length, 0);
});

Deno.test("family handlers surface RPC errors without writing", async () => {
  const store = new FamilyMemoryStore();
  store.seedProfile("user-1");
  store.rpcError = "permission denied for function create_family_atomic";
  const created = await handleCreateFamily(store, "user-1", createBody(null));
  assertEquals(created.status, 400);
  assertEquals(created.body.error, "permission denied for function create_family_atomic");
  assertEquals(store.families.length, 0);
});
