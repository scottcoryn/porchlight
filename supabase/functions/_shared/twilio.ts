import { twilioFunctionUrl } from "./webhook_url.ts";

export async function placeVoiceCall(input: {
  to: string;
  nightId: string;
  parentSlot: 1 | 2;
  attempt?: number;
  machineDetection?: boolean;
}): Promise<string | null> {
  const sid = Deno.env.get("TWILIO_ACCOUNT_SID");
  const token = Deno.env.get("TWILIO_AUTH_TOKEN");
  const from = Deno.env.get("TWILIO_FROM_NUMBER");
  const base = Deno.env.get("TWILIO_VOICE_WEBHOOK_BASE");
  if (!sid || !token || !from || !base) {
    console.log("Twilio credentials missing; skip call", input.to);
    return null;
  }

  const attempt = input.attempt ?? 1;
  const query =
    `night_id=${encodeURIComponent(input.nightId)}&parent_slot=${input.parentSlot}&attempt=${attempt}`;
  const voiceUrl = twilioFunctionUrl(base, "twilio-voice", query);
  const statusUrl = twilioFunctionUrl(base, "twilio-status", query);

  const body = new URLSearchParams({
    To: input.to,
    From: from,
    Url: voiceUrl,
    StatusCallback: statusUrl,
    StatusCallbackEvent: "completed",
    Timeout: "25",
  });
  if (input.machineDetection) {
    body.set("MachineDetection", "Enable");
  }

  const response = await fetch(
    `https://api.twilio.com/2010-04-01/Accounts/${sid}/Calls.json`,
    {
      method: "POST",
      headers: {
        Authorization: `Basic ${btoa(`${sid}:${token}`)}`,
        "Content-Type": "application/x-www-form-urlencoded",
      },
      body,
    },
  );
  const json = await response.json();
  if (!response.ok) {
    console.error("Twilio call failed", json);
    return null;
  }
  return json.sid as string;
}

export type CallStatusLookup = (callSid: string) => Promise<string | null>;

export async function lookupTwilioCallStatus(callSid: string): Promise<string | null> {
  const sid = Deno.env.get("TWILIO_ACCOUNT_SID");
  const token = Deno.env.get("TWILIO_AUTH_TOKEN");
  if (!sid || !token || !callSid) return null;
  try {
    const response = await fetch(
      `https://api.twilio.com/2010-04-01/Accounts/${sid}/Calls/${encodeURIComponent(callSid)}.json`,
      {
        method: "GET",
        headers: { Authorization: `Basic ${btoa(`${sid}:${token}`)}` },
      },
    );
    if (!response.ok) return null;
    const json = await response.json();
    const status = typeof json?.status === "string" ? json.status.trim().toLowerCase() : "";
    return status || null;
  } catch (error) {
    console.error("Twilio call status lookup failed", error);
    return null;
  }
}
