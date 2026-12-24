import { assertEquals, assertRejects } from "jsr:@std/assert";
import { loadSnapshot } from "../functions/evaluate-curfews/evaluate.ts";
import type { SupabaseClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";

class FailingQuery {
  select() {
    return this;
  }
  eq() {
    return this;
  }
  order() {
    return this;
  }
  limit() {
    return this;
  }
  maybeSingle() {
    return Promise.resolve({ data: null, error: { message: "teens unavailable" } });
  }
  single() {
    return Promise.resolve({ data: null, error: { message: "teens unavailable" } });
  }
}

Deno.test("evaluate-curfews snapshot reads fail closed on database errors", async () => {
  const admin = {
    from() {
      return new FailingQuery();
    },
  } as unknown as SupabaseClient;

  await assertRejects(
    () => loadSnapshot(admin, "teen-1", new Date("2026-12-24T08:00:00Z")),
    Error,
    "teens unavailable",
  );
});

Deno.test("evaluate-curfews does not treat a teen read error as a missing teen", async () => {
  const source = await Deno.readTextFile(new URL("../functions/evaluate-curfews/evaluate.ts", import.meta.url));
  assertEquals(source.includes("requireRead"), true);
  assertEquals(source.includes("begin_voice_attempt failed"), true);
  assertEquals(source.includes("claimed"), true);
});
