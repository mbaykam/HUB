import assert from "node:assert/strict";
import { mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import { ProviderGate } from "../packages/harness-overlay/src/host/provider-gate.ts";
import { isQuotaFailure } from "../packages/harness-overlay/src/host/operation-failure.ts";

test("a provider is paused for an hour, not for good", async (t) => {
  const root = await mkdtemp(join(tmpdir(), "hub-gate-"));
  t.after(() => rm(root, { recursive: true, force: true }));
  const gate = new ProviderGate(root);
  await gate.block("codex", "usage limit reached");
  assert.equal(await gate.reason("codex"), "usage limit reached");
  assert.equal(await gate.reason("other"), undefined);
  const file = join(root, "providers.json"), saved = JSON.parse(await readFile(file, "utf8"));
  saved.codex.at = Date.now() - 59 * 60_000;
  await writeFile(file, JSON.stringify(saved));
  assert.equal(await gate.reason("codex"), "usage limit reached");
  saved.codex.at = Date.now() - 61 * 60_000;
  await writeFile(file, JSON.stringify(saved));
  assert.equal(await gate.reason("codex"), undefined);
  await gate.block("codex", "again");
  assert.equal(await gate.reason("codex"), "again");
  await gate.clear("codex");
  assert.equal(await gate.reason("codex"), undefined);
});

test("a full plan is recognised as a usage limit, other errors are not", () => {
  assert.equal(isQuotaFailure({ code: "subscription-limit", message: "" }), true);
  assert.equal(isQuotaFailure({ message: "You've hit your 5-hour limit" }), true);
  assert.equal(isQuotaFailure({ message: "You've hit your limit" }), true);
  assert.equal(isQuotaFailure({ message: "The usage limit has been reached" }), true);
  assert.equal(isQuotaFailure({ code: "TIMEOUT", message: "The request hit a timeout" }), false);
  assert.equal(isQuotaFailure({ message: "File is over the 80 MB limit" }), false);
});

test("an empty pay-as-you-go account counts as used up, a normal mention of tokens does not", () => {
  assert.equal(isQuotaFailure({ code: "INVALID_REQUEST", message: '402: {"message":"This request requires more credits, or fewer max_tokens."}' }), true);
  assert.equal(isQuotaFailure({ code: "INVALID_REQUEST", message: "400: max_tokens is too large" }), false);
});
