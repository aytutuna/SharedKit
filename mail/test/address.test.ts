import { test } from "node:test";
import assert from "node:assert/strict";
import { formatAddress, oneLine, InvalidMessage } from "../src/address.ts";

test("bare and named forms", () => {
  assert.equal(formatAddress("a@b.co"), "a@b.co");
  assert.equal(formatAddress({ email: "a@b.co", name: "Ann" }), '"Ann" <a@b.co>');
  assert.equal(formatAddress('"Ann" <a@b.co>'), '"Ann" <a@b.co>');
  assert.equal(formatAddress("Ann Lee <a@b.co>"), '"Ann Lee" <a@b.co>');
});

test("names lose line breaks and quotes cannot end the quoted string", () => {
  const out = formatAddress({ email: "a@b.co", name: 'Evil"\r\nBcc: x@y.co\n<z@y.co>' });
  assert.ok(!/[\r\n]/.test(out));
  assert.equal(out, '"Evil\\" Bcc: x@y.co <z@y.co>" <a@b.co>');
});

test("a name made only of control characters is dropped", () => {
  assert.equal(formatAddress({ email: "a@b.co", name: "\r\n\t" }), "a@b.co");
});

test("hostile addresses are refused", () => {
  for (const bad of [
    "a@b.co\r\nBcc: x@y.co",
    "a@b.co\nx",
    "a@b.co, c@d.co",
    "a b@c.co",
    "a@b",
    "<a@b.co><c@d.co>",
    "a@b.co;c@d.co",
    "",
    "@b.co",
    `${"a".repeat(250)}@b.co`,
  ]) {
    assert.throws(() => formatAddress(bad), InvalidMessage, JSON.stringify(bad));
  }
  assert.throws(() => formatAddress({ email: "a@b.co\r\nx" }), InvalidMessage);
});

test("oneLine folds every kind of line break", () => {
  const hostile = ["Hi", String.fromCharCode(13, 10), "Bcc: x", String.fromCharCode(0x2028), "y", String.fromCharCode(0), "z "].join("");
  assert.equal(oneLine(hostile), "Hi Bcc: x y z");
});

test("invisible and control characters in the address part are refused", () => {
  for (const c of [0x7f, 0x85, 0x9f, 0xad, 0x200b, 0x200d, 0x200e, 0x202e, 0x2066, 0x2060, 0xfeff, 0x2028, 0, 9]) {
    const ch = String.fromCharCode(c);
    assert.throws(() => formatAddress(`a${ch}@b.co`), InvalidMessage, String(c));
    assert.throws(() => formatAddress({ email: `a@b${ch}.co` }), InvalidMessage, String(c));
  }
});

test("a name that arrives quoted is not quoted twice", () => {
  assert.equal(formatAddress({ email: "a@b.co", name: '"Ann Lee"' }), '"Ann Lee" <a@b.co>');
  assert.equal(formatAddress('"Ann Lee" <a@b.co>'), '"Ann Lee" <a@b.co>');
  assert.equal(formatAddress({ email: "a@b.co", name: '"Ann \\"A\\" Lee"' }), '"Ann \\"A\\" Lee" <a@b.co>');
  assert.equal(formatAddress({ email: "a@b.co", name: 'say "hi"' }), '"say \\"hi\\"" <a@b.co>');
  assert.equal(formatAddress({ email: "a@b.co", name: '"' }), '"\\"" <a@b.co>');
});
