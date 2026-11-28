import { test } from "node:test";
import assert from "node:assert/strict";
import { verifyWebhook } from "../src/webhook.ts";

const raw = new Uint8Array(24).map((_, i) => i * 7 + 1);
const secret = `whsec_${Buffer.from(raw).toString("base64")}`;
const NOW = 1_800_000_000_000;
const stamp = String(NOW / 1000);
const body = '{"type":"email.bounced","data":{"email_id":"e1"}}';

async function sign(id: string, ts: string, text: string, key = raw) {
  const k = await crypto.subtle.importKey("raw", key, { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const mac = await crypto.subtle.sign("HMAC", k, new TextEncoder().encode(`${id}.${ts}.${text}`));
  return `v1,${Buffer.from(mac).toString("base64")}`;
}

const check = async (over: { body?: string; id?: string; timestamp?: string; signature?: string; secret?: string; now?: number } = {}) => {
  const id = over.id ?? "msg_1";
  const timestamp = over.timestamp ?? stamp;
  const signature = over.signature ?? (await sign("msg_1", stamp, body));
  return verifyWebhook(over.body ?? body, { id, timestamp, signature }, over.secret ?? secret, { now: over.now ?? NOW });
};

test("a good signature passes", async () => {
  assert.equal(await check(), true);
});

test("a Headers object works too", async () => {
  const headers = new Headers({ "svix-id": "msg_1", "svix-timestamp": stamp, "svix-signature": await sign("msg_1", stamp, body) });
  assert.equal(await verifyWebhook(body, headers, secret, { now: NOW }), true);
});

test("a changed body, id, timestamp or secret fails", async () => {
  assert.equal(await check({ body: body + " " }), false);
  assert.equal(await check({ id: "msg_2" }), false);
  const later = String(NOW / 1000 + 1);
  assert.equal(await check({ timestamp: later }), false);
  const other = `whsec_${Buffer.from(raw.map((b) => b ^ 1)).toString("base64")}`;
  assert.equal(await check({ secret: other }), false);
});

test("timestamp tolerance, both directions", async () => {
  const at = (s: number) => String(NOW / 1000 + s);
  for (const [skew, ok] of [[0, true], [300, true], [301, false], [-300, true], [-301, false], [86400, false]] as const) {
    const ts = at(skew);
    assert.equal(await check({ timestamp: ts, signature: await sign("msg_1", ts, body) }), ok, `skew ${skew}`);
  }
  const ts = at(-1000);
  const signature = await sign("msg_1", ts, body);
  assert.equal(await verifyWebhook(body, { id: "msg_1", timestamp: ts, signature }, secret, { now: NOW, toleranceMs: 2_000_000 }), true);
});

test("odd timestamps fail", async () => {
  for (const ts of ["", "abc", "1e9", "-5", "12.5", " 1800000000", "0x10", "99999999999999"]) {
    assert.equal(await check({ timestamp: ts, signature: await sign("msg_1", ts, body) }), false, JSON.stringify(ts));
  }
});

test("a space-separated list passes if any v1 entry matches", async () => {
  const good = await sign("msg_1", stamp, body);
  const wrong = await sign("msg_1", stamp, "other");
  assert.equal(await check({ signature: `v1,${"A".repeat(43)}= ${good}` }), true);
  assert.equal(await check({ signature: `${wrong} ${good}` }), true);
  assert.equal(await check({ signature: `${wrong} v2,${good.slice(3)}` }), false);
});

test("junk signatures and secrets fail without throwing", async () => {
  for (const signature of ["", "v1,", "v1,%%%", "v1,not base64!", "v2,abc", "abc", "v1,AA=="]) {
    assert.equal(await check({ signature }), false, signature);
  }
  for (const s of ["", "whsec_", "whsec_!!!", "whsec_" + "A".repeat(3), "plain", secret.slice(6)]) {
    assert.equal(await check({ secret: s }), false, s);
  }
  assert.equal(await verifyWebhook(body, {}, secret, { now: NOW }), false);
  assert.equal(await verifyWebhook(body, { id: "a", timestamp: stamp }, secret, { now: NOW }), false);
});

test("only the first ten entries are looked at", async () => {
  const good = await sign("msg_1", stamp, body);
  const junk = Array.from({ length: 10 }, () => "v1,AAAA").join(" ");
  assert.equal(await check({ signature: `${junk} ${good}` }), false);
});

test("Svix's published test vector", async () => {
  const headers = {
    id: "msg_p5jXN8AQM9LWM0D4loKWxJek",
    timestamp: "1614265330",
    signature: "v1,g0hM9SsE+OTPJTGt/tmIKtSyZlE3uFJELVlNIOLJ1OE=",
  };
  const vector = "whsec_MfKQ9r8GKYqrTwjUPD8ILPZIo2LaLaSw";
  const text = '{"test": 2432232314}';
  const now = 1614265330_000;
  assert.equal(await verifyWebhook(text, headers, vector, { now }), true);
  assert.equal(await verifyWebhook(text.replace("2432", "2433"), headers, vector, { now }), false);
  assert.equal(await verifyWebhook(text, headers, vector, { now: now + 301_000 }), false);
});

test("a missing secret is false, and any object with get works as headers", async () => {
  assert.equal(await verifyWebhook(body, { id: "a", timestamp: stamp, signature: "v1,AAAA" }, undefined, { now: NOW }), false);
  assert.equal(await verifyWebhook(body, { id: "a", timestamp: stamp, signature: "v1,AAAA" }, null, { now: NOW }), false);
  const signature = await sign("msg_1", stamp, body);
  const map = new Map([["svix-id", "msg_1"], ["svix-timestamp", stamp], ["svix-signature", signature]]);
  assert.equal(await verifyWebhook(body, { get: (n) => map.get(n) }, secret, { now: NOW }), true);
});
