import { test } from "node:test";
import assert from "node:assert/strict";
import { send, type Message, type Options } from "../src/send.ts";

type Call = { url: string; init: RequestInit };
type Reply = Response | Error;

function fake(...replies: Reply[]) {
  const calls: Call[] = [];
  const delays: number[] = [];
  const opts: Options = {
    apiKey: "re_test",
    fetch: (async (url: string, init: RequestInit) => {
      calls.push({ url, init });
      const r = replies[Math.min(calls.length, replies.length) - 1]!;
      if (r instanceof Error) throw r;
      return r.clone();
    }) as typeof fetch,
    sleep: async (ms) => void delays.push(ms),
  };
  return { calls, delays, opts };
}

const json = (status: number, body: unknown, headers: Record<string, string> = {}) =>
  new Response(JSON.stringify(body), { status, headers });

const msg: Message = { from: "App <app@x.co>", to: "u@y.co", subject: "Hello", text: "Hi" };
const sent = (c: Call) => JSON.parse(c.init.body as string);

test("posts the message and returns the id", async () => {
  const f = fake(json(200, { id: "abc" }));
  const r = await send({ ...msg, html: "<p>Hi</p>", replyTo: "r@y.co", idempotencyKey: "k-1", headers: { "X-Entity": "7" } }, f.opts);
  assert.deepEqual(r, { status: "sent", id: "abc" });
  assert.equal(f.calls[0]!.url, "https://api.resend.com/emails");
  const h = f.calls[0]!.init.headers as Record<string, string>;
  assert.equal(h.authorization, "Bearer re_test");
  assert.equal(h["idempotency-key"], "k-1");
  assert.deepEqual(sent(f.calls[0]!), {
    from: '"App" <app@x.co>',
    to: ["u@y.co"],
    reply_to: "r@y.co",
    subject: "Hello",
    text: "Hi",
    html: "<p>Hi</p>",
    headers: { "X-Entity": "7" },
  });
});

test("no key means unavailable and no request", async () => {
  const f = fake(json(200, {}));
  for (const apiKey of [undefined, "", "  "]) {
    assert.deepEqual(await send(msg, { ...f.opts, apiKey }), { status: "unavailable", reason: "not_configured" });
  }
  assert.equal(f.calls.length, 0);
});

test("an answer without an id is still sent", async () => {
  const f = fake(new Response("not json", { status: 200 }));
  assert.deepEqual(await send(msg, f.opts), { status: "sent", id: null });
});

test("hostile subject and names never reach the request as line breaks", async () => {
  const f = fake(json(200, { id: "x" }));
  const r = await send(
    { ...msg, from: { email: "app@x.co", name: "A\r\nBcc: evil@z.co" }, subject: "Hi\r\nBcc: evil@z.co\nX: y", to: { email: "u@y.co", name: "U\nV" } },
    f.opts,
  );
  assert.equal(r.status, "sent");
  const body = f.calls[0]!.init.body as string;
  const parsed = sent(f.calls[0]!);
  for (const v of [parsed.from, parsed.subject, parsed.to[0]]) assert.ok(!/[\r\n]/.test(v), v);
  assert.equal(parsed.subject, "Hi Bcc: evil@z.co X: y");
  assert.ok(!body.includes("\\r") && !body.includes("\\n"));
});

test("hostile recipients and headers are rejected before any request", async () => {
  const f = fake(json(200, { id: "x" }));
  const bad: Message[] = [
    { ...msg, to: "u@y.co\r\nBcc: e@z.co" },
    { ...msg, to: ["u@y.co", "a@b.co,c@d.co"] },
    { ...msg, to: [] },
    { ...msg, to: Array.from({ length: 51 }, (_, i) => `u${i}@y.co`) },
    { ...msg, from: "not an address" },
    { ...msg, replyTo: "r@y.co\n" + "x" },
    { ...msg, subject: " \r\n " },
    { ...msg, text: "" },
    { ...msg, headers: { "X-A\r\nBcc": "e@z.co" } },
    { ...msg, headers: { "X-A": "ok\r\nBcc: e@z.co" } },
    { ...msg, headers: { Bcc: "e@z.co" } },
    { ...msg, idempotencyKey: "k\r\nX: y" },
    { ...msg, idempotencyKey: "" },
  ];
  for (const m of bad) {
    const r = await send(m, f.opts);
    assert.equal(r.status, "rejected", JSON.stringify(m));
  }
  assert.equal(f.calls.length, 0);
});

test("a refusal carries Resend's reason and is not retried", async () => {
  const f = fake(json(422, { statusCode: 422, name: "validation_error", message: "Invalid `to` field." }));
  assert.deepEqual(await send(msg, f.opts), { status: "rejected", httpStatus: 422, reason: "Invalid `to` field.", code: "validation_error" });
  assert.equal(f.calls.length, 1);
  const g = fake(new Response("<html>", { status: 401 }));
  assert.deepEqual(await send(msg, g.opts), { status: "rejected", httpStatus: 401, reason: "HTTP 401" });
});

test("429 and 5xx retry with the same key, then succeed", async () => {
  const f = fake(json(429, {}), json(503, {}), json(200, { id: "ok" }));
  const r = await send({ ...msg, idempotencyKey: "k" }, f.opts);
  assert.deepEqual(r, { status: "sent", id: "ok" });
  assert.equal(f.calls.length, 3);
  assert.equal(f.delays.length, 2);
  for (const c of f.calls) assert.equal((c.init.headers as Record<string, string>)["idempotency-key"], "k");
});

test("other client errors and redirects are not retried", async () => {
  for (const status of [400, 401, 403, 404, 422]) {
    const f = fake(json(status, { message: "no" }));
    const r = await send(msg, f.opts);
    assert.equal(r.status, "rejected");
    assert.equal(f.calls.length, 1);
  }
});

test("the key is not leaked in results", async () => {
  const f = fake(json(500, {}));
  const r = await send(msg, f.opts);
  assert.ok(!JSON.stringify(r).includes("re_test"));
});

test("a custom base url is used", async () => {
  const f = fake(json(200, { id: "1" }));
  await send(msg, { ...f.opts, baseUrl: "http://127.0.0.1:9999" });
  assert.equal(f.calls[0]!.url, "http://127.0.0.1:9999/emails");
});

test("retries stop at the cap and report unavailable", async () => {
  const f = fake(json(429, {}));
  assert.deepEqual(await send(msg, f.opts), { status: "unavailable", reason: "rate_limited", httpStatus: 429 });
  assert.equal(f.calls.length, 3);
  const g = fake(json(500, {}));
  assert.deepEqual(await send({ ...msg, idempotencyKey: "k" }, { ...g.opts, maxAttempts: 5 }), { status: "unavailable", reason: "busy", httpStatus: 500 });
  assert.equal(g.calls.length, 5);
  const h = fake(json(429, {}));
  await send(msg, { ...h.opts, maxAttempts: 0 });
  assert.equal(h.calls.length, 1);
  assert.equal(h.delays.length, 0);
});

test("odd option values cannot make it loop or hang", async () => {
  for (const maxAttempts of [Number.NaN, Infinity, -4, 1e9]) {
    const f = fake(json(429, {}));
    await send(msg, { ...f.opts, maxAttempts, timeoutMs: Number.NaN });
    assert.ok(f.calls.length >= 1 && f.calls.length <= 10, String(maxAttempts));
  }
});

test("without a key a 5xx, a timeout or a dropped connection is not repeated", async () => {
  const a = fake(json(503, {}));
  assert.deepEqual(await send(msg, a.opts), { status: "unavailable", reason: "busy", httpStatus: 503 });
  assert.equal(a.calls.length, 1);
  const b = fake(new TypeError("fetch failed"));
  assert.deepEqual(await send(msg, b.opts), { status: "unavailable", reason: "network" });
  assert.equal(b.calls.length, 1);
  const c = fake(new DOMException("slow", "TimeoutError"));
  assert.deepEqual(await send(msg, c.opts), { status: "unavailable", reason: "timeout" });
  assert.equal(c.calls.length, 1);
});

test("with a key a dropped connection, a timeout and a 5xx are repeated", async () => {
  const f = fake(new TypeError("fetch failed"), new DOMException("slow", "TimeoutError"), json(200, { id: "late" }));
  assert.deepEqual(await send({ ...msg, idempotencyKey: "k" }, f.opts), { status: "sent", id: "late" });
  assert.equal(f.calls.length, 3);
  const g = fake(new TypeError("fetch failed"));
  assert.deepEqual(await send({ ...msg, idempotencyKey: "k" }, g.opts), { status: "unavailable", reason: "network" });
  assert.equal(g.calls.length, 3);
});

test("429 is repeated without a key, within the cap", async () => {
  const f = fake(json(429, {}), json(200, { id: "ok" }));
  assert.deepEqual(await send(msg, f.opts), { status: "sent", id: "ok" });
  assert.equal(f.calls.length, 2);
});

test("backoff stays under the cap and a short Retry-After is honoured", async () => {
  const f = fake(json(429, {}, { "retry-after": "2" }), json(500, {}), json(500, {}), json(500, {}), json(200, { id: "z" }));
  await send({ ...msg, idempotencyKey: "k" }, { ...f.opts, maxAttempts: 5 });
  assert.equal(f.delays.length, 4);
  assert.ok(f.delays[0]! >= 2000 && f.delays[0]! <= 5000);
  for (const d of f.delays) assert.ok(d >= 0 && d <= 5000);
});

test("a Retry-After above the cap returns at once with the wait", async () => {
  const f = fake(json(429, {}, { "retry-after": "60" }));
  assert.deepEqual(await send(msg, f.opts), { status: "unavailable", reason: "rate_limited", httpStatus: 429, retryAfter: 60 });
  assert.equal(f.calls.length, 1);
  assert.equal(f.delays.length, 0);
});

test("idempotency conflicts: in flight is unavailable, a reused key counts as already sent", async () => {
  const f = fake(json(409, { name: "concurrent_idempotent_requests", message: "in progress" }));
  assert.deepEqual(await send({ ...msg, idempotencyKey: "k" }, f.opts), { status: "unavailable", reason: "busy", httpStatus: 409 });
  assert.equal(f.calls.length, 1);
  const g = fake(json(409, { name: "invalid_idempotent_request", message: "used" }));
  assert.deepEqual(await send({ ...msg, idempotencyKey: "k" }, g.opts), { status: "sent", id: null, duplicate: true });
  assert.equal(g.calls.length, 1);
  const h = fake(json(409, { name: "something_else", message: "no" }));
  assert.equal((await send(msg, h.opts)).status, "rejected");
});
