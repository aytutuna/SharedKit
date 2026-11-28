import { test } from "node:test";
import assert from "node:assert/strict";
import * as kit from "../src/index.ts";

test("the entry point exports the public functions", () => {
  assert.deepEqual(Object.keys(kit).sort(), ["escapeHtml", "send", "verifyWebhook"]);
});
