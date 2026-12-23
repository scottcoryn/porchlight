interface PushPayload {
  title: string;
  body: string;
  category?: string;
  threadId?: string;
  interruptionLevel?: "passive" | "active" | "time-sensitive" | "critical";
  data?: Record<string, string>;
}

function pemToArrayBuffer(pem: string): ArrayBuffer {
  const cleaned = pem
    .replace("-----BEGIN PRIVATE KEY-----", "")
    .replace("-----END PRIVATE KEY-----", "")
    .replaceAll("\\n", "")
    .replaceAll("\n", "")
    .replaceAll(" ", "");
  const binary = atob(cleaned);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
  return bytes.buffer;
}

async function apnsJwt(): Promise<string | null> {
  const keyId = Deno.env.get("APNS_KEY_ID");
  const teamId = Deno.env.get("APNS_TEAM_ID");
  const pem = Deno.env.get("APNS_PRIVATE_KEY");
  if (!keyId || !teamId || !pem) return null;

  const header = btoa(JSON.stringify({ alg: "ES256", kid: keyId }))
    .replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
  const payload = btoa(JSON.stringify({ iss: teamId, iat: Math.floor(Date.now() / 1000) }))
    .replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
  const unsigned = `${header}.${payload}`;
  const key = await crypto.subtle.importKey(
    "pkcs8",
    pemToArrayBuffer(pem),
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign(
    { name: "ECDSA", hash: "SHA-256" },
    key,
    new TextEncoder().encode(unsigned),
  );
  const sig = btoa(String.fromCharCode(...new Uint8Array(signature)))
    .replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
  return `${unsigned}.${sig}`;
}

export async function sendApns(deviceToken: string, payload: PushPayload): Promise<boolean> {
  const jwt = await apnsJwt();
  const bundleId = Deno.env.get("APNS_BUNDLE_ID") ?? "com.scottcoryn.porchlight";
  if (!jwt) {
    console.log("APNs credentials missing; skip push", payload.title);
    return false;
  }
  const host = Deno.env.get("APNS_USE_SANDBOX") === "false"
    ? "https://api.push.apple.com"
    : "https://api.sandbox.push.apple.com";
  const body = {
    aps: {
      alert: { title: payload.title, body: payload.body },
      sound: "default",
      category: payload.category,
      "thread-id": payload.threadId,
      "interruption-level": payload.interruptionLevel ?? "active",
    },
    ...(payload.data ?? {}),
  };
  const response = await fetch(`${host}/3/device/${deviceToken}`, {
    method: "POST",
    headers: {
      authorization: `bearer ${jwt}`,
      "apns-topic": bundleId,
      "apns-push-type": "alert",
      "apns-priority": payload.interruptionLevel === "time-sensitive" ? "10" : "5",
    },
    body: JSON.stringify(body),
  });
  if (!response.ok) {
    console.error("APNs error", response.status, await response.text());
    return false;
  }
  return true;
}
