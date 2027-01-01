import test from "node:test";
import assert from "node:assert/strict";
import {appendFile, mkdir, mkdtemp, rm, writeFile} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {zstdCompressSync} from "node:zlib";
import {ChatSearch} from "../packages/harness-overlay/src/host/chat-search.ts";

const pack = (...events) => zstdCompressSync(Buffer.from(events.map(e => JSON.stringify(e) + "\n").join("")));
const head = (id, more = {}) => ({type: "session", version: 0, id, createdAt: 1, ...more});
const user = (time, text, kind = "user") => ({type: "user/message", time, data: {source: {kind}, content: [{type: "text", text}]}});
const said = (time, text) => ({type: "assistant/message", time, data: {turn: 0, message: {content: [{type: "text", text}]}}});

async function fixture(t) {
  const root = await mkdtemp(join(tmpdir(), "hub-chat-search-")), chats = join(root, "sessions"), file = join(root, "index", "index.db");
  const open = []; const start = () => { const s = new ChatSearch(chats, file); open.push(s); return s; };
  const write = async (folder, bytes) => { const dir = join(chats, "p", folder); await mkdir(dir, {recursive: true}); const path = join(dir, "session.jsonl.zstd"); await writeFile(path, bytes); return path; };
  t.after(async () => { await Promise.all(open.map(s => s.dispose())); await rm(root, {recursive: true, force: true, maxRetries: 10, retryDelay: 100}); });
  return {start, write, chats, ids: async (s, q) => (await s.search(q)).items.map(i => i.sessionId)};
}

test("finds parts of words, Turkish letters either way, in chats of the user only", async t => {
  const f = await fixture(t), search = f.start();
  await f.write("session-a", pack(head("session-a"), user(1, "Buğday ekmeği için IŞIKLI bir fırın arıyorum"), said(2, "Here are three ovens")));
  await f.write("session-b", pack(head("session-b"), user(3, "Which oven is quiet?"), user(4, "secret notice", "plugin")));
  await f.write("1234-helper", pack(head("1234-helper", {origin: "subagent"}), user(5, "oven research")));
  await f.write("hub-memory-x", pack(head("hub-memory-x"), user(6, "oven memory")));
  assert.deepEqual(await f.ids(search, "OVEN"), ["session-b", "session-a"], "newest first");
  assert.deepEqual(await f.ids(search, "isikli bugday"), ["session-a"]);
  assert.deepEqual(await f.ids(search, "ışıklı"), ["session-a"]);
  assert.deepEqual(await f.ids(search, "is"), ["session-b"], "two letters are a whole word");
  assert.deepEqual(await f.ids(search, "secret"), []);
  assert.deepEqual(await f.ids(search, 'a"b*c OR'), []);
  const [hit] = (await search.search("fırın")).items;
  assert.match(hit.snippet, /IŞIKLI bir fırın arıyorum/);
});

test("reads only what is new, skips a broken file, and forgets a deleted chat", async t => {
  const f = await fixture(t), search = f.start();
  const path = await f.write("session-a", pack(head("session-a"), user(1, "first message")));
  await f.write("session-bad", Buffer.from("not a chat at all"));
  assert.deepEqual(await f.ids(search, "first"), ["session-a"]);
  // Half a part, as while it is being written; then the rest.
  const next = pack(user(2, "second message about tulips"));
  await appendFile(path, next.subarray(0, 12)); assert.deepEqual(await f.ids(search, "tulips"), []);
  await appendFile(path, next.subarray(12)); assert.deepEqual(await f.ids(search, "tulips"), ["session-a"]);
  await search.dispose();
  const again = f.start();
  assert.deepEqual(await f.ids(again, "first"), ["session-a"]);
  await rm(join(f.chats, "p", "session-a"), {recursive: true});
  assert.deepEqual(await f.ids(again, "tulips"), []);
  await assert.rejects(search.search("x"), /closed/);
});
