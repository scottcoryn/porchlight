import { assertEquals, assertStringIncludes } from "https://deno.land/std@0.224.0/assert/mod.ts";

const migration = await Deno.readTextFile(
  new URL("../migrations/20261224161000_least_privilege_grants.sql", import.meta.url),
);
const createFamily = await Deno.readTextFile(
  new URL("../functions/create-family/index.ts", import.meta.url),
);
const shared = await Deno.readTextFile(
  new URL("../functions/_shared/supabase.ts", import.meta.url),
);

const privateTables = [
  "profiles",
  "families",
  "family_members",
  "teens",
  "curfew_overrides",
  "nights",
  "heartbeats",
  "extension_requests",
  "escalations",
  "device_tokens",
  "sleep_report_reads",
  "morning_report_sends",
  "home_locations",
  "caregivers",
  "teen_caregiver_routes",
  "alert_events",
];

Deno.test("least-privilege migration revokes anon and grants only required access", () => {
  for (const table of privateTables) {
    assertStringIncludes(migration, `revoke all on table public.${table} from anon, public, authenticated;`);
    assertEquals(migration.includes(`on table public.${table} to anon`), false);
  }

  for (const table of [
    "profiles",
    "families",
    "family_members",
    "teens",
    "curfew_overrides",
    "nights",
    "heartbeats",
    "extension_requests",
    "home_locations",
    "caregivers",
    "teen_caregiver_routes",
  ]) {
    assertStringIncludes(migration, `grant select on table public.${table} to authenticated;`);
  }

  assertStringIncludes(migration, "grant update on table public.family_members to authenticated;");
  assertStringIncludes(migration, "grant update on table public.teens to authenticated;");
  assertStringIncludes(migration, "grant insert, update, delete on table public.curfew_overrides to authenticated;");
  assertStringIncludes(migration, "grant insert, update on table public.nights to authenticated;");
  assertStringIncludes(migration, "grant insert, update on table public.home_locations to authenticated;");
  assertStringIncludes(migration, "grant insert, update on table public.teen_caregiver_routes to authenticated;");

  assertEquals(migration.includes("grant insert on table public.families to authenticated"), false);
  assertEquals(migration.includes("grant insert, update on table public.families to authenticated"), false);
  assertEquals(migration.includes("grant insert on table public.family_members to authenticated"), false);
  assertEquals(migration.includes("grant select on table public.device_tokens to authenticated"), false);
  assertEquals(migration.includes("grant all on table public.families to authenticated"), false);
  assertEquals(migration.includes("grant select, insert, update, delete on table public.families to authenticated"), false);

  assertStringIncludes(migration, "grant select, insert, update, delete on table public.families to service_role;");
  assertStringIncludes(migration, "grant select, insert, update, delete on table public.family_members to service_role;");
  assertStringIncludes(migration, "grant execute on function public.generate_invite_code() to service_role;");
});

Deno.test("family timezone update grant lets a parent patch only families.timezone", async () => {
  const timezoneGrant = await Deno.readTextFile(
    new URL("../migrations/20261224180000_family_timezone_update_grant.sql", import.meta.url),
  );
  assertStringIncludes(timezoneGrant, "grant update (timezone) on table public.families to authenticated;");
  assertEquals(timezoneGrant.includes("grant update on table public.families to authenticated"), false);
  assertEquals(timezoneGrant.includes("to anon"), false);
});

Deno.test("wake-up phone grants let a parent update profile and caregiver phones", async () => {
  const phoneGrant = await Deno.readTextFile(
    new URL("../migrations/20261224190000_wakeup_phone_write_grants.sql", import.meta.url),
  );
  assertStringIncludes(phoneGrant, "grant update (phone_e164) on table public.profiles to authenticated;");
  assertStringIncludes(phoneGrant, "grant insert on table public.caregivers to authenticated;");
  assertStringIncludes(phoneGrant, "grant update (phone_e164) on table public.caregivers to authenticated;");
  assertEquals(phoneGrant.includes("grant update on table public.profiles to authenticated"), false);
  assertEquals(phoneGrant.includes("grant update on table public.caregivers to authenticated"), false);
  assertEquals(phoneGrant.includes("to anon"), false);
});

Deno.test("create-family authenticates the caller JWT and writes with the service role", () => {
  assertStringIncludes(createFamily, "requireUser(req)");
  assertStringIncludes(createFamily, "serviceClient()");
  assertEquals(createFamily.includes("userClient("), false);
  assertStringIncludes(shared, "SUPABASE_SERVICE_ROLE_KEY");
  assertStringIncludes(shared, "auth.getUser()");
  assertStringIncludes(shared, "Authorization: `Bearer ${key}`");
});
