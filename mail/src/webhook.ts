// the three svix fields, or anything with a get like Headers (Request.headers, Hono's c.req.raw.headers)
export type WebhookHeaders = { id?: string | null; timestamp?: string | null; signature?: string | null } | { get(name: string): string | null | undefined };

export type WebhookOptions = {
  // milliseconds since the epoch; for tests
  now?: number;
  toleranceMs?: number;
};

const encoder = new TextEncoder();
const MAX_SIGNATURES = 10;

function unbase64(s: string): Uint8Array<ArrayBuffer> | null {
  if (!/^[A-Za-z0-9+/]+={0,2}$/.test(s)) return null;
  try {
    return Uint8Array.from(atob(s), (ch) => ch.charCodeAt(0));
  } catch {
    return null;
  }
}

// Resend signs with Svix: HMAC-SHA256 over "id.timestamp.body" with the bytes behind the whsec_ secret.
// `body` must be the raw request text, not re-serialised JSON.
export async function verifyWebhook(body: string, headers: WebhookHeaders, secret: string | null | undefined, o: WebhookOptions = {}): Promise<boolean> {
  const h =
    "get" in headers && typeof headers.get === "function"
      ? { id: headers.get("svix-id"), timestamp: headers.get("svix-timestamp"), signature: headers.get("svix-signature") }
      : headers;
  const { id, timestamp, signature } = h;
  if (!id || !timestamp || !signature || typeof secret !== "string" || !secret.startsWith("whsec_")) return false;
  if (!/^\d{1,12}$/.test(timestamp)) return false;
  const now = o.now ?? Date.now();
  if (Math.abs(now - Number(timestamp) * 1000) > (o.toleranceMs ?? 300_000)) return false;
  const raw = unbase64(secret.slice(6));
  if (!raw || raw.length === 0) return false;
  const key = await crypto.subtle.importKey("raw", raw, { name: "HMAC", hash: "SHA-256" }, false, ["verify"]);
  const data = encoder.encode(`${id}.${timestamp}.${body}`);
  let ok = false;
  for (const part of signature.split(" ").slice(0, MAX_SIGNATURES)) {
    if (!part.startsWith("v1,")) continue;
    const sig = unbase64(part.slice(3));
    if (sig && (await crypto.subtle.verify("HMAC", key, sig, data))) ok = true;
  }
  return ok;
}
