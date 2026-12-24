export function normalizeWebhookBase(base: string): string {
  return base.trim().replace(/\/+$/, "");
}

export function twilioFunctionUrl(
  webhookBase: string,
  functionName: string,
  query = "",
): string {
  const base = normalizeWebhookBase(webhookBase);
  const path = functionName.replace(/^\/+/, "");
  const search = !query ? "" : query.startsWith("?") ? query : `?${query}`;
  return `${base}/${path}${search}`;
}
