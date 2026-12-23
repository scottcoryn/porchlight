import { assertEquals, assertStringIncludes } from "jsr:@std/assert";
import { planEscalation, twilioVoiceScript, twimlGather } from "../functions/_shared/escalation.ts";
import {
  WED_2200_PT,
  WED_2203_PT,
  WED_2205_PT,
  awayLocation,
  baseSnapshot,
  emptyEscalation,
} from "./helpers.ts";

Deno.test("escalation plan is empty before curfew", () => {
  const plan = planEscalation(
    baseSnapshot({
      now: new Date("2026-12-24T05:20:00.000Z"),
      location: awayLocation(new Date("2026-12-24T05:20:00.000Z")),
      lastHeartbeatAt: new Date("2026-12-24T05:20:00.000Z"),
    }),
  );
  assertEquals(plan.actions, []);
});

Deno.test("escalation sequence is push, then Parent 1, then Parent 2", () => {
  const missed = baseSnapshot({
    now: WED_2200_PT,
    nudgeSentAt: new Date("2026-12-24T05:50:00.000Z"),
    location: awayLocation(WED_2200_PT),
    lastHeartbeatAt: WED_2200_PT,
  });
  assertEquals(planEscalation(missed).actions.map((a) => a.type), [
    "start_escalation_push",
  ]);

  const afterPush = baseSnapshot({
    now: WED_2203_PT,
    nudgeSentAt: new Date("2026-12-24T05:50:00.000Z"),
    location: awayLocation(WED_2203_PT),
    lastHeartbeatAt: WED_2203_PT,
    escalation: {
      ...emptyEscalation(),
      startedAt: WED_2200_PT,
      pushSentAt: WED_2200_PT,
    },
  });
  assertEquals(planEscalation(afterPush).actions.map((a) => a.type), [
    "call_parent1",
  ]);

  const afterParent1 = baseSnapshot({
    now: WED_2205_PT,
    nudgeSentAt: new Date("2026-12-24T05:50:00.000Z"),
    location: awayLocation(WED_2205_PT),
    lastHeartbeatAt: WED_2205_PT,
    escalation: {
      ...emptyEscalation(),
      startedAt: WED_2200_PT,
      pushSentAt: WED_2200_PT,
      parent1CallAt: WED_2203_PT,
      parent1CallOutcome: "answered_no_ack",
    },
  });
  assertEquals(planEscalation(afterParent1).actions.map((a) => a.type), [
    "call_parent2",
  ]);
});

Deno.test("Twilio voice script names the teen and asks for keypress 1", () => {
  const script = twilioVoiceScript({
    teenName: "Maya",
    distanceLabel: "0.8 miles",
    lastSeenLabel: "3 minutes ago",
  });
  assertStringIncludes(script, "Maya missed curfew");
  assertStringIncludes(script, "Press 1 to acknowledge");
  const twiml = twimlGather(script, "https://example.functions.supabase.co/twilio-voice");
  assertStringIncludes(twiml, "<Gather");
  assertStringIncludes(twiml, "Press 1");
});
