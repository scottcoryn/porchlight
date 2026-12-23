export async function placeVoiceCall(input: {
  to: string;
  nightId: string;
  parentSlot: 1 | 2;
}): Promise<string | null> {
  const sid = Deno.env.get("TWILIO_ACCOUNT_SID");
  const token = Deno.env.get("TWILIO_AUTH_TOKEN");
  const from = Deno.env.get("TWILIO_FROM_NUMBER");
  const base = Deno.env.get("TWILIO_VOICE_WEBHOOK_BASE");
  if (!sid || !token || !from || !base) {
    console.log("Twilio credentials missing; skip call", input.to);
    return null;
  }

  const voiceUrl =
    `${base}/twilio-voice?night_id=${encodeURIComponent(input.nightId)}&parent_slot=${input.parentSlot}`;
  const statusUrl =
    `${base}/twilio-status?night_id=${encodeURIComponent(input.nightId)}&parent_slot=${input.parentSlot}`;

  const body = new URLSearchParams({
    To: input.to,
    From: from,
    Url: voiceUrl,
    StatusCallback: statusUrl,
    StatusCallbackEvent: "completed",
    Timeout: "25",
  });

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
