import { assertEquals } from "jsr:@std/assert";
import { handleRequestExtension } from "../functions/_shared/request_extension.ts";
import { RequestExtensionMemoryStore } from "./request_extension_store.ts";

Deno.test("missing nights row uses the family-timezone curfew instant, never now", async () => {
  const store = new RequestExtensionMemoryStore();
  const result = await handleRequestExtension("teen-1", store.deps());

  assertEquals(result.status, 200);
  assertEquals(store.nightInsertCount, 1);
  assertEquals(store.nights[0].night_date, "2026-12-24");
  assertEquals(store.nights[0].effective_curfew_at, "2026-12-25T03:00:00.000Z");
  assertEquals(store.nights[0].effective_curfew_at === store.now.toISOString(), false);
  assertEquals(store.requestInsertCount, 1);
  assertEquals(store.pushes.length, 1);
});

Deno.test("missing nights row follows the family timezone across zones", async () => {
  const store = new RequestExtensionMemoryStore();
  store.family = { timezone: "America/Los_Angeles" };
  const result = await handleRequestExtension("teen-1", store.deps());

  assertEquals(result.status, 200);
  assertEquals(store.nights[0].effective_curfew_at, "2026-12-25T06:00:00.000Z");
});

Deno.test("tonight override is used when creating a missing nights row", async () => {
  const store = new RequestExtensionMemoryStore();
  store.override = { curfew_time: "23:15:00" };
  await handleRequestExtension("teen-1", store.deps());
  assertEquals(store.nights[0].effective_curfew_at, "2026-12-25T04:15:00.000Z");
});

Deno.test("duplicate tap returns the existing pending request and does not push again", async () => {
  const store = new RequestExtensionMemoryStore();
  const first = await handleRequestExtension("teen-1", store.deps());
  const second = await handleRequestExtension("teen-1", store.deps());

  assertEquals(first.status, 200);
  assertEquals(second.status, 200);
  assertEquals(second.body.already_pending, true);
  assertEquals((second.body.request as { id: string }).id, (first.body.request as { id: string }).id);
  assertEquals(store.requestInsertCount, 1);
  assertEquals(store.requests.length, 1);
  assertEquals(store.pushes.length, 1);
});

Deno.test("database errors are returned cleanly instead of throwing", async () => {
  const cases: Array<keyof RequestExtensionMemoryStore["fail"]> = [
    "teen",
    "family",
    "override",
    "nightRead",
    "nightInsert",
    "pending",
    "insertRequest",
  ];

  for (const key of cases) {
    const store = new RequestExtensionMemoryStore();
    store.fail[key] = `${key} failed`;
    const result = await handleRequestExtension("teen-1", store.deps());
    assertEquals(result.status, 400);
    assertEquals(result.body.error, `${key} failed`);
    assertEquals(store.pushes.length, 0);
  }
});

Deno.test("a non-teen cannot request an extension", async () => {
  const store = new RequestExtensionMemoryStore();
  store.teen = null;
  const result = await handleRequestExtension("parent-1", store.deps());
  assertEquals(result.status, 403);
  assertEquals(store.requestInsertCount, 0);
});
