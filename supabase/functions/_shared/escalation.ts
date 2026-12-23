import { evaluateNight } from "./curfew.ts";
import type { CurfewAction, TeenNightSnapshot } from "./types.ts";

export interface EscalationPlan {
  actions: CurfewAction[];
  acknowledged: boolean;
}

/** Thin wrapper so tests can exercise the missed-curfew path in isolation. */
export function planEscalation(snapshot: TeenNightSnapshot): EscalationPlan {
  const evaluation = evaluateNight(snapshot);
  return {
    actions: evaluation.actions.filter((action) =>
      [
        "start_escalation_push",
        "call_parent1",
        "call_parent2",
        "stop_escalation",
      ].includes(action.type)
    ),
    acknowledged: Boolean(snapshot.escalation.acknowledgedAt),
  };
}

export function twilioVoiceScript(input: {
  teenName: string;
  distanceLabel: string;
  lastSeenLabel: string;
}): string {
  return [
    `This is Porchlight.`,
    `${input.teenName} missed curfew.`,
    `Last known location was ${input.distanceLabel} from home, ${input.lastSeenLabel}.`,
    `Press 1 to acknowledge that you are awake.`,
  ].join(" ");
}

export function twimlGather(script: string, actionUrl: string): string {
  const escaped = script
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;");
  return `<?xml version="1.0" encoding="UTF-8"?>
<Response>
  <Gather numDigits="1" timeout="8" action="${actionUrl}" method="POST">
    <Say voice="Polly.Joanna">${escaped}</Say>
  </Gather>
  <Say voice="Polly.Joanna">No acknowledgement received. Goodbye.</Say>
</Response>`;
}

export function twimlAcknowledged(): string {
  return `<?xml version="1.0" encoding="UTF-8"?>
<Response>
  <Say voice="Polly.Joanna">Thank you. Porchlight has marked this alert as acknowledged. Good night.</Say>
</Response>`;
}
