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

// sent: Resend took the message; id is null if its answer had none. duplicate means Resend refused the idempotency
//   key as already used, so an earlier try of this message was accepted (its id is not known).
// rejected: it will never go as written, so trying again changes nothing; reason is Resend's message, or ours for a bad message.
// unavailable: not sent and worth trying again later (no key, no connection, 429 or 5xx after the retries).
//   retryAfter, in seconds, is set when Resend asked for a longer wait than the retries will do.
export type SendResult =
  | { status: "sent"; id: string | null; duplicate?: true }
  | { status: "rejected"; reason: string; httpStatus?: number; code?: string }
  | { status: "unavailable"; reason: string; httpStatus?: number; retryAfter?: number };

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

function backoff(attempt: number): number {
  return Math.random() * Math.min(MAX_DELAY_MS, BASE_DELAY_MS * 2 ** (attempt - 1));
}

function clamp(n: number | undefined, fallback: number, min: number, max: number): number {
  return typeof n === "number" && Number.isFinite(n) ? Math.min(max, Math.max(min, Math.floor(n))) : fallback;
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
  const maxAttempts = clamp(o.maxAttempts, 3, 1, 10);
  const timeoutMs = clamp(o.timeoutMs, 10_000, 100, 120_000);
  const keyed = m.idempotencyKey !== undefined;
  const headers: Record<string, string> = { authorization: `Bearer ${o.apiKey.trim()}`, "content-type": "application/json" };
  if (keyed) headers["idempotency-key"] = m.idempotencyKey!;

  for (let attempt = 1; ; attempt++) {
    // 429 is always safe to repeat; after a 5xx, a timeout or a dropped connection the first try may have gone through,
    // so those are repeated only when the key lets Resend drop a duplicate
    let retry: SendResult;
    let wait = 0;
    try {
      const res = await doFetch(`${o.baseUrl ?? "https://api.resend.com"}/emails`, {
        method: "POST",
        headers,
        body: payload,
        signal: AbortSignal.timeout(timeoutMs),
      });
      const body: unknown = await res.json().catch(() => null);
      if (res.ok) {
        const id = (body as { id?: unknown } | null)?.id;
        return { status: "sent", id: typeof id === "string" ? id : null };
      }
      const code = (body as { name?: unknown } | null)?.name;
      if (res.status === 409 && keyed && code === "invalid_idempotent_request") return { status: "sent", id: null, duplicate: true };
      if (res.status === 409 && code === "concurrent_idempotent_requests") return { status: "unavailable", reason: "busy", httpStatus: 409 };
      const limited = res.status === 429;
      if (!limited && res.status < 500) return { status: "rejected", httpStatus: res.status, ...reasonOf(body, res.status) };
      retry = { status: "unavailable", reason: limited ? "rate_limited" : "busy", httpStatus: res.status };
      if (!limited && !keyed) return retry;
      const header = res.headers.get("retry-after");
      if (header && /^\d{1,9}$/.test(header)) {
        const secs = Number(header);
        if (secs * 1000 > MAX_DELAY_MS) return { ...retry, retryAfter: secs };
        wait = secs * 1000;
      }
    } catch (e) {
      retry = { status: "unavailable", reason: e instanceof Error && e.name === "TimeoutError" ? "timeout" : "network" };
      if (!keyed) return retry;
    }
    if (attempt >= maxAttempts) return retry;
    await sleep(Math.max(wait, backoff(attempt)));
  }
}
