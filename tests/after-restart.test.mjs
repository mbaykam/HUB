import assert from "node:assert/strict";
import {mkdtemp, readFile, rm} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import test from "node:test";
import {UnfinishedWork, brokenOff, installAfterRestart, recoverWork, RESTART_NOTE} from "../packages/harness-overlay/src/host/after-restart.ts";

const open = {type: "turn/start", data: {turn: 1}}, end = reason => ({type: "turn/end", data: {reason}});
async function fixture(t) {
  const root = await mkdtemp(join(tmpdir(), "hub-after-restart-")); t.after(() => rm(root, {recursive: true, force: true}));
  return join(root, "state", "open.json");
}
function ports(chats, due = []) {
  const sent = [], told = [];
  return {sent, told, chat: async id => chats[id] && {title: id, events: chats[id], goOn: text => sent.push([id, text])}, due: async () => due, tell: note => told.push(note), clock: at => new Date(at).toISOString().slice(11, 16)};
}

test("only an answer that HUB itself broke off counts as unfinished", () => {
  assert.equal(brokenOff([open]), true);
  assert.equal(brokenOff([open, end({kind: "aborted", reason: {kind: "disposed"}})]), true);
  assert.equal(brokenOff([open, end({kind: "aborted", reason: {kind: "user"}})]), false, "the user stopped it");
  assert.equal(brokenOff([open, end({kind: "completed"})]), false);
  assert.equal(brokenOff([]), false);
});

test("after a power cut the open chats go on, and the user hears how long HUB was away", async t => {
  const file = await fixture(t), start = Date.UTC(2027, 0, 1, 14); let now = start;
  const before = new UnfinishedWork(file, () => now); await before.started("trip"); await before.started("done"); await before.ended("done");
  await before.started("answered meanwhile"); await before.save();
  now += 3 * 3_600_000;
  const work = new UnfinishedWork(file, () => now), left = await work.left(), continuing = new Set();
  assert.deepEqual(left.open.map(o => o.id).sort(), ["answered meanwhile", "trip"]);
  const p = ports({trip: [open], "answered meanwhile": [open, end({kind: "completed"})]}, [{title: "News", skipped: false}, {title: "Lunch", skipped: true}]);
  const result = await recoverWork(left, work, p, continuing, now);
  assert.deepEqual(result.on, ["trip"]); assert.deepEqual(p.sent, [["trip", RESTART_NOTE]]);
  assert.equal(p.told[0].title, "HUB is back");
  assert.equal(p.told[0].body, "It was off from 14:00 to 17:00. It goes on with “trip”. Running late now: “News”. Left out: “Lunch”.");
  // It falls over the same answer again: not a third time.
  const third = new UnfinishedWork(file, () => now), again = await third.left();
  assert.equal(again.open[0].again, true);
  const q = ports({trip: [open]}); assert.deepEqual((await recoverWork(again, third, q, new Set(), now + 60_000)).stopped, ["trip"]);
  assert.equal(q.sent.length, 0); assert.match(q.told[0].body, /Not finished: “trip”/);
});

test("an update is not news, and work from days ago is only mentioned", async t => {
  const file = await fixture(t), now = Date.UTC(2027, 0, 1, 14), work = new UnfinishedWork(file, () => now);
  const quick = ports({trip: [open]}); await recoverWork({aliveAt: now - 90_000, open: [{id: "trip", at: now - 200_000}]}, work, quick, new Set(), now);
  assert.equal(quick.sent.length, 1); assert.equal(quick.told.length, 0);
  const old = ports({trip: [open]}); await recoverWork({aliveAt: now - 3 * 86_400_000, open: [{id: "trip", at: now - 3 * 86_400_000}]}, work, old, new Set(), now);
  assert.equal(old.sent.length, 0); assert.match(old.told[0].body, /Not finished: “trip”/);
  const many = Object.fromEntries(Array.from({length: 8}, (_, i) => ["chat " + i, [open]])), p = ports(many);
  await recoverWork({aliveAt: now - 90_000, open: Object.keys(many).map((id, i) => ({id, at: now - i}))}, work, p, new Set(), now);
  assert.equal(p.sent.length, 5, "not everything at once");
});

test("installed, it notes chats but not helpers, memory or tasks, and keeps what was open when HUB closes", async t => {
  const file = await fixture(t); let listener;
  const ctx = {on: (_name, f) => { listener = f; return () => {}; }}, off = installAfterRestart(ctx, {ready: Promise.resolve()}, {file, wait: 60_000});
  await new Promise(done => setTimeout(done, 60));
  const say = (id, event, more = {}) => listener({header: {id, ...more}}, event);
  say("chat-a", open); say("chat-b", open); say("helper", open, {origin: "subagent"}); say("hub-memory-1", open); say("hub-automation-1", open);
  say("chat-b", end({kind: "completed"})); say("chat-a", end({kind: "aborted", reason: {kind: "disposed"}})); off();
  // Waits for the writing itself: a busy computer needs longer than a fixed moment.
  const kept = async () => { try { return JSON.parse(await readFile(file, "utf8")).open.map(o => o.id); } catch { return; } };
  for (let i = 0; i < 200 && JSON.stringify(await kept()) !== `["chat-a"]`; i++) await new Promise(done => setTimeout(done, 25));
  assert.deepEqual(await kept(), ["chat-a"]);
});
