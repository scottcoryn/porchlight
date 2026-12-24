import { twilioFunctionUrl } from "./webhook_url.ts";

const encoder = new TextEncoder();

export function canonicalTwilioUrl(input: {
  webhookBase: string;
  functionName: string;
  requestUrl: string;
}): string {
  return twilioFunctionUrl(
    input.webhookBase,
    input.functionName,
    new URL(input.requestUrl).search,
  );
}

export async function twilioSignature(
  authToken: string,
  url: string,
  params: Record<string, string>,
): Promise<string> {
  let payload = url;
  for (const name of Object.keys(params).sort()) {
    payload += name + params[name];
  }
  const key = await crypto.subtle.importKey(
    "raw",
    encoder.encode(authToken),
    { name: "HMAC", hash: "SHA-1" },
    false,
    ["sign"],
  );
  const signed = await crypto.subtle.sign("HMAC", key, encoder.encode(payload));
  return btoa(String.fromCharCode(...new Uint8Array(signed)));
}

function timingSafeEqual(left: string, right: string): boolean {
  if (left.length !== right.length) return false;
  let mismatch = 0;
  for (let i = 0; i < left.length; i += 1) {
    mismatch |= left.charCodeAt(i) ^ right.charCodeAt(i);
  }
  return mismatch === 0;
}

export async function validateTwilioSignature(input: {
  authToken: string | undefined;
  signature: string | null;
  url: string;
  params: Record<string, string>;
}): Promise<boolean> {
  if (!input.authToken || !input.signature) return false;
  const expected = await twilioSignature(input.authToken, input.url, input.params);
  return timingSafeEqual(expected, input.signature);
}

export function formParams(form: FormData): Record<string, string> {
  const params: Record<string, string> = {};
  for (const [key, value] of form.entries()) {
    if (typeof value === "string") params[key] = value;
  }
  return params;
}

export async function authenticateTwilioRequest(input: {
  req: Request;
  functionName: string;
  form: FormData;
  authToken?: string;
  webhookBase?: string;
}): Promise<boolean> {
  const authToken = input.authToken ?? Deno.env.get("TWILIO_AUTH_TOKEN") ?? "";
  const webhookBase = input.webhookBase ?? Deno.env.get("TWILIO_VOICE_WEBHOOK_BASE") ?? "";
  if (!authToken || !webhookBase) return false;
  const url = canonicalTwilioUrl({
    webhookBase,
    functionName: input.functionName,
    requestUrl: input.req.url,
  });
  return validateTwilioSignature({
    authToken,
    signature: input.req.headers.get("X-Twilio-Signature"),
    url,
    params: formParams(input.form),
  });
}
