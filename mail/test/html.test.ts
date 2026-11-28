import { test } from "node:test";
import assert from "node:assert/strict";
import { escapeHtml } from "../src/html.ts";

test("escapes markup and quotes", () => {
  assert.equal(escapeHtml(`<a href="x" onclick='y'>&</a>`), "&lt;a href=&quot;x&quot; onclick=&#39;y&#39;&gt;&amp;&lt;/a&gt;");
});

test("does not double escape on a single pass", () => {
  assert.equal(escapeHtml("&amp;"), "&amp;amp;");
});
