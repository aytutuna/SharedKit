import { formatAddress, hasBreak, InvalidMessage, oneLine, type Address } from "./address.ts";

export type Message = {
  from: Address;
  to: Address | Address[];
  replyTo?: Address;
  subject: string;
  text: string;
  html?: string;
  headers?: Record<string, string>;
  idempotencyKey?: string;
};

export type Options = {
  apiKey: string | undefined;
  baseUrl?: string;
  fetch?: typeof fetch;
  timeoutMs?: number;
  // total tries, the first included
  maxAttempts?: number;
  sleep?: (ms: number) => Promise<void>;
};

// sent: Resend took the message; id is null if its answer had none.
// rejected: it will never go as written, so trying again changes nothing; reason is Resend's message, or ours for a bad message.
// unavailable: not sent and worth trying again later (no key, no connection, 429 or 5xx after the retries).
export type SendResult =
  | { status: "sent"; id: string | null }
  | { status: "rejected"; reason: string; httpStatus?: number; code?: string }
  | { status: "unavailable"; reason: string; httpStatus?: number };

const BASE_DELAY_MS = 400;
const MAX_DELAY_MS = 5000;
const MAX_RECIPIENTS = 50;
// set by the API from the fields above, never by the caller
const OWN_HEADERS = new Set(["from", "to", "cc", "bcc", "subject", "reply-to", "content-type", "content-transfer-encoding", "mime-version", "message-id", "date"]);

function build(m: Message): Record<string, unknown> {
  const to = (Array.isArray(m.to) ? m.to : [m.to]).map(formatAddress);
  if (to.length === 0 || to.length > MAX_RECIPIENTS) throw new InvalidMessage("recipient count");
  const subject = oneLine(m.subject);
  if (!subject) throw new InvalidMessage("empty subject");
  if (typeof m.text !== "string" || !m.text) throw new InvalidMessage("empty text");
  const headers: Record<string, string> = {};
  for (const [name, value] of Object.entries(m.headers ?? {})) {
    if (!/^[A-Za-z0-9-]{1,64}$/.test(name) || OWN_HEADERS.has(name.toLowerCase())) throw new InvalidMessage("header name");
    if (hasBreak(String(value))) throw new InvalidMessage("header value");
    headers[name] = String(value).trim();
  }
  return {
    from: formatAddress(m.from),
    to,
    reply_to: m.replyTo === undefined ? undefined : formatAddress(m.replyTo),
    subject,
    text: m.text,
    html: m.html,
    headers: Object.keys(headers).length ? headers : undefined,
  };
}

function reasonOf(body: unknown, status: number): { reason: string; code?: string } {
  const b = (body ?? {}) as { message?: unknown; name?: unknown };
  const reason = typeof b.message === "string" && b.message ? b.message.slice(0, 300) : `HTTP ${status}`;
  return typeof b.name === "string" ? { reason, code: b.name } : { reason };
}

function retryDelay(attempt: number, retryAfter: string | null): number {
  const secs = retryAfter && /^\d{1,9}$/.test(retryAfter) ? Number(retryAfter) * 1000 : 0;
  const backoff = Math.min(MAX_DELAY_MS, BASE_DELAY_MS * 2 ** (attempt - 1));
  return Math.min(MAX_DELAY_MS, Math.max(secs, Math.random() * backoff));
}

export async function send(m: Message, o: Options): Promise<SendResult> {
  if (!o.apiKey?.trim()) return { status: "unavailable", reason: "not_configured" };
  let payload: string;
  try {
    const key = m.idempotencyKey;
    if (key !== undefined && !/^[\x21-\x7e]{1,256}$/.test(key)) throw new InvalidMessage("idempotency key");
    payload = JSON.stringify(build(m));
  } catch (e) {
    if (e instanceof InvalidMessage) return { status: "rejected", reason: `invalid message: ${e.message}` };
    throw e;
  }
  const doFetch = o.fetch ?? fetch;
  const sleep = o.sleep ?? ((ms: number) => new Promise<void>((r) => setTimeout(r, ms)));
  const maxAttempts = Math.max(1, Math.floor(o.maxAttempts ?? 3));
  const headers: Record<string, string> = { authorization: `Bearer ${o.apiKey.trim()}`, "content-type": "application/json" };
  if (m.idempotencyKey !== undefined) headers["idempotency-key"] = m.idempotencyKey;

  for (let attempt = 1; ; attempt++) {
    let res: Response;
    try {
      res = await doFetch(`${o.baseUrl ?? "https://api.resend.com"}/emails`, {
        method: "POST",
        headers,
        body: payload,
        signal: AbortSignal.timeout(o.timeoutMs ?? 10_000),
      });
    } catch (e) {
      // the request may have reached Resend, so it is not repeated
      return { status: "unavailable", reason: e instanceof Error && e.name === "TimeoutError" ? "timeout" : "network" };
    }
    const body: unknown = await res.json().catch(() => null);
    if (res.ok) {
      const id = (body as { id?: unknown } | null)?.id;
      return { status: "sent", id: typeof id === "string" ? id : null };
    }
    const code = (body as { name?: unknown } | null)?.name;
    const busy = res.status === 429 || res.status >= 500 || (res.status === 409 && code === "concurrent_idempotent_requests");
    if (!busy) return { status: "rejected", httpStatus: res.status, ...reasonOf(body, res.status) };
    // a 409 means another try with this key is still running; the caller decides when to come back
    if (res.status === 409 || attempt >= maxAttempts) return { status: "unavailable", reason: "busy", httpStatus: res.status };
    await sleep(retryDelay(attempt, res.headers.get("retry-after")));
  }
}
