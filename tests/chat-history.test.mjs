import test from "node:test";
import assert from "node:assert/strict";
import { chatHistoryPage, compactEvent } from "../packages/harness-overlay/src/host/chat-history.ts";

function conversation(prompts) {
  const events = [];
  let seq = 0;
  const add = (type, data, surfaceOp = { op: "append" }) => events.push({ type, seq: seq++, data, surfaceOp });
  for (let turn = 1; turn <= prompts; turn++) {
    add("turn/start", { turn });
    add("user/message", { source: { kind: "plugin" }, content: [{ type: "text", text: "Recalled context ".repeat(500) }] });
    add("user/message", { source: { kind: "user" }, turn, content: [{ type: "text", text: "Prompt " + turn }, { type: "image", attachment: { attachmentId: "a" + turn }, data: "BASE64".repeat(1000) }] });
    add("request/header", { turn, header: { system: "System prompt ".repeat(5000), tools: ["x".repeat(20000)], config: { provider: "p", model: "m" } } });
    for (let i = 0; i < 40; i++) add("assistant/chunk", { chunk: { type: "text-delta", index: 0, text: "piece " } });
    add("tool/call", { turn, name: "web_fetch", arguments: JSON.stringify({ url: "https://example.com", pad: "y".repeat(5000) }) });
    add("tool/result", { turn, name: "web_fetch", message: { content: [{ type: "tool-result", toolCallId: "c" + turn, isError: false, content: [{ type: "text", text: "Page body ".repeat(20000) }] }] } });
    add("step/start", { turn });
    add("assistant/message", { turn, usage: { inputTokens: 10, outputTokens: 5 }, message: { content: [{ type: "text", text: "Answer " + turn }] } });
    add("turn/end", { turn, reason: { kind: "completed" } });
  }
  return events;
}

test("older history is cut at the user's own prompts and keeps only what the phone shows", () => {
  const events = conversation(30), last = events.at(-1).seq;
  const page = chatHistoryPage(events, last, last + 1, 12);
  const prompts = page.records.filter(r => r.event.type === "user/message").map(r => r.event.data.content[0].text);
  assert.equal(prompts.length, 12);
  assert.equal(prompts[0], "Prompt 19");
  assert.equal(prompts.at(-1), "Prompt 30");
  assert.equal(page.hasMore, true);
  assert.equal(page.records[0].event.type, "user/message", "a page starts at a prompt");
  assert.ok(page.records.every((r, i, all) => i === 0 || all[i - 1].event.seq < r.event.seq));
  const types = new Set(page.records.map(r => r.event.type));
  for (const hidden of ["assistant/chunk", "step/start"]) assert.ok(!types.has(hidden), hidden + " is left out");
  assert.ok(JSON.stringify(page).length < 60_000, "compact: " + JSON.stringify(page).length);
  const image = page.records.find(r => r.event.type === "user/message").event.data.content[1];
  assert.deepEqual(image, { type: "image", attachment: { attachmentId: "a19" } });
  const header = page.records.find(r => r.event.type === "request/header").event.data.header;
  assert.ok(header.system.length <= 601 && !("tools" in header) && header.config.model === "m");
  const result = page.records.find(r => r.event.type === "tool/result").event.data.message.content[0];
  assert.deepEqual(result, { type: "tool-result", toolCallId: "c19", isError: false });

  const before = page.records[0].event.seq;
  const older = chatHistoryPage(events, last, before, 12);
  assert.equal(older.records.filter(r => r.event.type === "user/message").at(-1).event.data.content[0].text, "Prompt 18");
  assert.ok(older.records.every(r => r.event.seq < before));
  const first = chatHistoryPage(events, last, older.records[0].event.seq, 12);
  assert.equal(first.hasMore, false);
  assert.equal(first.records.filter(r => r.event.type === "user/message").length, 6);
});

test("rows that rewrite earlier rows are kept even when their type is hidden", () => {
  assert.deepEqual(compactEvent({ type: "step/start", seq: 9, data: { big: "x" }, surfaceOp: { op: "replace", start: 2, end: 5 } }), { type: "step/start", seq: 9, data: {}, surfaceOp: { op: "replace", start: 2, end: 5 } });
  assert.equal(compactEvent({ type: "step/start", seq: 9, data: {}, surfaceOp: { op: "append" } }), undefined);
});

test("a step keeps its call and which picture it took, never the picture's bytes; older turns still load", () => {
  const attachment = { attachmentId: "sha256:abc", mediaType: "image/png", bytes: 80_000, width: 1366, height: 768, data: "BASE64".repeat(50_000), preview: { data: "x".repeat(9000) } };
  const step = i => [
    { type: "user/message", seq: i * 3, data: { source: { kind: "user" }, content: [{ type: "text", text: "Prompt " + i }] } },
    { type: "tool/call", seq: i * 3 + 1, data: { turn: i, callId: "c" + i, name: "hub_desktop_act", arguments: "{}" } },
    { type: "tool/result", seq: i * 3 + 2, data: { turn: i, name: "hub_desktop_act", meta: { kind: "hub-desktop", name: "Click" }, message: { content: [{ type: "tool-result", toolCallId: "c" + i, isError: false,
      content: [{ type: "text", text: "controls ".repeat(9000) }, ...Array.from({ length: 6 }, () => ({ type: "image", attachment, data: "BASE64".repeat(50_000) })), { type: "image" }] }] } } },
  ];
  const events = Array.from({ length: 12 }, (_, i) => step(i)).flat(), page = chatHistoryPage(events, 35, 36, 12);
  const [, call, result] = page.records.map(r => r.event);
  assert.equal(call.data.callId, "c0");
  const block = result.data.message.content[0];
  assert.equal(block.toolCallId, "c0"); assert.equal(block.content.length, 4);
  assert.deepEqual(block.content[0], { type: "image", attachment: { attachmentId: "sha256:abc", mediaType: "image/png", bytes: 80_000, width: 1366, height: 768 } });
  assert.ok(JSON.stringify(page).length < 20_000, "small: " + JSON.stringify(page).length);
  // Turns from before calls had ids, and results that are plain text or odd.
  assert.deepEqual(compactEvent({ type: "tool/call", seq: 1, data: { turn: 1, name: "web_fetch", arguments: "{}" } }).data, { name: "web_fetch", arguments: "{}", turn: 1 });
  for (const content of [undefined, null, "text", [], [null], [{ type: "image", attachment: "x" }]])
    assert.deepEqual(compactEvent({ type: "tool/result", seq: 2, data: { turn: 1, message: { content: [{ type: "tool-result", toolCallId: "c", content }] } } }).data.message.content, [{ type: "tool-result", toolCallId: "c", isError: false }]);
});
