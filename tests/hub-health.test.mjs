import test from "node:test";
import assert from "node:assert/strict";
import {mkdtemp, mkdir, writeFile, utimes, readdir, rm} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {Health, runningWork, STUCK_AFTER} from "../packages/harness-overlay/src/host/health.ts";
import {sweepMemoryNotes, isMemoryNote} from "../packages/harness-overlay/src/host/memory-notes-sweep.ts";

const ports = (load = async () => {}) => { const notes = [], flags = []; return {notes, flags, load, running: () => ["chat: web_search"], note: n => notes.push(n), stuck: v => flags.push(v), now: () => 1}; };

test("a pause is noted with what was running; a sleeping PC is not one", () => {
  const p = ports(), health = new Health(p);
  health.tick(1005, 1000); health.tick(5000, 1000); health.tick(8 * 3_600_000, 1000);
  assert.deepEqual(p.notes, [{at: 1, kind: "pause", ms: 4000, running: ["chat: web_search"]}]);
});

test("only failures in a row ask for a fresh start, and a good check takes it back", async () => {
  let ok = false;
  const p = ports(async () => { if (!ok) throw Object.assign(new Error("private words"), {code: "E_LIST"}); }), health = new Health(p);
  for (let n = 1; n < STUCK_AFTER; n++) await health.check();
  assert.deepEqual(p.flags, []);
  await health.check();
  assert.deepEqual(p.flags, [true]);
  assert.equal(p.notes.at(-1).kind, "stuck");
  ok = true; await health.check();
  assert.deepEqual(p.flags, [true, false]);
  assert.equal(p.notes.at(-1).kind, "well");
  assert.ok(!JSON.stringify(p.notes).includes("private words"));
});

test("a load that never answers ends at the limit", async () => {
  const p = ports(() => new Promise(() => {})), keep = setTimeout(() => {}, 5000), health = new Health(p);
  await health.check(40); clearTimeout(keep);
  assert.equal(p.notes[0].kind, "failed");
});

test("running work names the open tool and the kind of chat, nothing said in it", () => {
  const call = (id, name) => ({type: "tool/call", data: {callId: id, name, arguments: {secret: "x"}}}), result = id => ({type: "tool/result", data: {message: {source: {callId: id}}}});
  const agent = (id, events, status = "running") => ({status, session: {header: {id}, snapshotEvents: () => events}});
  assert.deepEqual(runningWork([
    agent("session-1", [{type: "turn/start"}, call("a", "read"), result("a"), call("b", "web_search")]),
    agent("hub-memory-reflection-0012aeec-3c86-4ae5-b4d3-f53897bd94d7", [{type: "turn/start"}, call("a", "read"), result("a")]),
    agent("session-2", [], "idle"),
  ]), ["chat: web_search", "hub-memory-reflection"]);
});

test("only old, closed memory notes are removed", async t => {
  const root = await mkdtemp(join(tmpdir(), "hub-sweep-")); t.after(() => rm(root, {recursive: true, force: true}));
  const id = n => `hub-memory-reflection-0000000${n}-0000-4000-8000-000000000000`, now = Date.now(), old = new Date(now - 40 * 86_400_000);
  const make = async (name, {age = old, origin = "subagent", extra} = {}) => {
    const folder = join(root, name), path = join(folder, "session.jsonl.zstd"); await mkdir(folder); await writeFile(path, "x"); await utimes(path, age, age);
    if (extra) await writeFile(join(folder, extra), "y");
    return {id: name, origin, path};
  };
  const chat = "session-00000001-0000-4000-8000-000000000000";
  const stored = [await make(id(1)), await make(id(2), {age: new Date(now)}), await make(id(3), {origin: null}), await make(id(4)), await make(id(5), {extra: "other.txt"}),
    await make(chat), await make("hub-automation-00000001-0000-4000-8000-000000000000"), {id: id(6), origin: "subagent", path: join(root, chat, "session.jsonl.zstd")}];
  const forgotten = [];
  assert.equal(await sweepMemoryNotes({stored: async () => stored, isOpen: x => x === id(4), forget: async x => forgotten.push(x)}, now), 1);
  assert.deepEqual(forgotten, [id(1)]);
  assert.equal((await readdir(root)).length, 6);
  assert.equal(isMemoryNote("hub-memory-reflection-1"), false);
});
