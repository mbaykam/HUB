import assert from "node:assert/strict";
import {mkdir, mkdtemp, readFile, readdir, rm, utimes, writeFile} from "node:fs/promises";
import {createServer} from "node:http";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {DatabaseSync} from "node:sqlite";
import test from "node:test";
import {BackupService, installBackup, keptBackups} from "../packages/harness-overlay/src/host/hub-backup.ts";

const DAY = 86_400_000, START = Date.UTC(2026, 11, 26, 3);
async function fixture(t, spare = 0) {
  const root = await mkdtemp(join(tmpdir(), "hub-backup-")), home = join(root, "home"), notes = join(root, "notes"), base = join(home, "hub-backups");
  t.after(() => rm(root, {recursive: true, force: true}));
  for (const folder of ["sessions/a", "tools", "old-copy-2026", "hub-apps/one/node_modules/x"]) await mkdir(join(home, folder), {recursive: true});
  await mkdir(notes);
  await writeFile(join(home, "sessions/a/chat.jsonl"), "one\n");
  await writeFile(join(home, "tools/big.bin"), "again");
  await writeFile(join(home, "old-copy-2026/a.txt"), "old");
  await writeFile(join(home, "hub-apps/one/index.html"), "<p>");
  await writeFile(join(home, "hub-apps/one/node_modules/x/x.js"), "x");
  await writeFile(join(home, "half.tmp"), "half");
  await writeFile(join(notes, "Çay.md"), "one\n");
  let now = START;
  const make = () => new BackupService(base, [{name: "hub", path: home, skip: ["tools", "hub-backups", "old-copy-*"]}, {name: "notes", path: notes}, {name: "absent", path: join(root, "nothing")}], join(root, "restored"), () => now, spare, join(root, "cloud"));
  const objects = async () => (await Promise.all((await readdir(join(base, "objects"))).map(d => readdir(join(base, "objects", d))))).flat();
  return {root, home, notes, base, service: make(), make, objects, later: ms => { now += ms; }};
}

test("a copy has what matters, once, and can be put back", async t => {
  const f = await fixture(t), first = await f.service.run();
  assert.deepEqual([first.files, first.skipped], [3, 0], "no programs, no unfinished files");
  assert.equal((await f.objects()).length, 2, "the same words are kept once");
  const {folder, files} = await f.service.restore(first.id);
  assert.equal(files, 3);
  assert.equal(await readFile(join(folder, "notes", "Çay.md"), "utf8"), "one\n");
  assert.equal(await readFile(join(folder, "hub", "sessions", "a", "chat.jsonl"), "utf8"), "one\n");
  assert.notEqual((await f.service.restore(first.id)).folder, folder, "a second one never writes over the first");
  await assert.rejects(f.service.restore("nope"), error => error.status === 404);
});

test("once a month a copy is put back for a test, looked at and removed again", async t => {
  const f = await fixture(t), database = new DatabaseSync(join(f.home, "memory.db"));
  database.exec("CREATE TABLE facts(text); INSERT INTO facts VALUES ('likes tea')"); database.close();
  await writeFile(join(f.home, "sessions/a/chat.jsonl"), "{\"type\":\"session\"}\n");
  const told = []; f.service.onProblem = text => told.push(text);
  await assert.rejects(f.service.testRestore(), error => error.status === 404);
  const copy = await f.service.run(), result = await f.service.testRestore();
  assert.deepEqual({...result, at: 0}, {at: 0, copy: copy.id, ok: true, files: 4, databases: 1, chats: 1, problem: null});
  assert.deepEqual((await f.make().view()).test, result, "it is still known after a restart");
  assert.ok(!(await readdir(f.base)).includes("test-restore"), "it holds sign-ins, so nothing of it stays");
  await assert.rejects(readdir(join(f.root, "restored")), "Documents are not touched");
  // A copy that is damaged on the disk is found before it is needed.
  const [object] = await f.objects(); await writeFile(join(f.base, "objects", object.slice(0, 2), object), "broken");
  assert.equal((await f.service.testRestore()).ok, false); assert.equal(told.length, 1);
  assert.equal(await readFile(join(f.home, "sessions/a/chat.jsonl"), "utf8"), "{\"type\":\"session\"}\n");
});

test("an open database is copied whole", async t => {
  const f = await fixture(t), database = new DatabaseSync(join(f.home, "memory.db"));
  database.exec("PRAGMA journal_mode=WAL; CREATE TABLE facts(text); INSERT INTO facts VALUES ('likes tea')");
  const first = await f.service.run();
  assert.equal(first.skipped, 0);
  database.exec("INSERT INTO facts VALUES ('has a cat')");
  f.later(DAY);
  const second = await f.service.run();
  database.close();
  for (const [id, count] of [[first.id, 1], [second.id, 2]]) {
    const {folder} = await f.service.restore(id), copy = new DatabaseSync(join(folder, "hub", "memory.db"));
    assert.equal(copy.prepare("SELECT count(*) AS n FROM facts").get().n, count);
    copy.close();
    assert.deepEqual((await readdir(join(folder, "hub"))).filter(n => n.startsWith("memory.db")), ["memory.db"]);
  }
});

test("the next day only copies what changed, and the older copy keeps its words", async t => {
  const f = await fixture(t), first = await f.service.run(), chat = join(f.home, "sessions/a/chat.jsonl");
  f.later(DAY);
  await writeFile(chat, "one\ntwo\n"); await utimes(chat, new Date(START + DAY), new Date(START + DAY));
  const second = await f.make().run();
  assert.equal(second.added, 8);
  const view = await f.service.view();
  assert.deepEqual([view.items.map(i => i.id), view.last.id, view.next, view.running, view.error], [[second.id, first.id], second.id, START + 2 * DAY, false, null]);
  assert.equal(await readFile(join((await f.service.restore(first.id)).folder, "hub/sessions/a/chat.jsonl"), "utf8"), "one\n");
});

test("a damaged file is noticed and copied again", async t => {
  const f = await fixture(t);
  await f.service.run();
  for (const sha of await f.objects()) await writeFile(join(f.base, "objects", sha.slice(0, 2), sha), "bad");
  f.later(DAY);
  // One has another size and is copied at once; one has the same size and is found by reading it.
  let last;
  for (let i = 0; i < 40 && !last; i++) { last = await f.service.run().catch(() => undefined); f.later(DAY); }
  for (let i = 0; i < 16; i++) { await f.service.run().catch(() => {}); f.later(DAY); }
  const {folder} = await f.service.restore((await f.service.run()).id);
  assert.equal(await readFile(join(folder, "hub/hub-apps/one/index.html"), "utf8"), "<p>");
});

test("old copies thin out, and files only they had go", async t => {
  const f = await fixture(t), chat = join(f.home, "sessions/a/chat.jsonl");
  for (let i = 0; i < 60; i++) {
    await writeFile(chat, `day ${i}`); await utimes(chat, new Date(START + i * DAY), new Date(START + i * DAY));
    await f.service.run(); f.later(DAY);
  }
  const {items} = await f.service.view();
  assert.ok(items.length >= 11 && items.length <= 14, String(items.length));
  assert.equal((await f.objects()).length, items.length + 2);
  await f.service.restore(items.at(-1).id);
  // A list that cannot be read: nothing its files may need is removed.
  await writeFile(join(f.base, "copies", items[3].id + ".json"), "{");
  const before = (await f.objects()).length;
  await f.service.run();
  assert.ok((await f.objects()).length >= before);
});

test("seven days, then weeks, then months", () => {
  const items = Array.from({length: 500}, (_, i) => ({id: String(i), at: START - i * DAY})), kept = [...keptBackups(items)].map(Number);
  assert.deepEqual(kept.slice(0, 7), [0, 1, 2, 3, 4, 5, 6]);
  assert.ok(kept.length >= 21 && kept.length <= 25, String(kept.length));
  assert.ok(Math.max(...kept) < 366);
  assert.deepEqual([...keptBackups([])], []);
});

test("a full disk stops it, says so and leaves the older copy", async t => {
  const f = await fixture(t), first = await f.service.run();
  const full = new BackupService(f.base, f.service.roots, f.root, () => START + DAY, Number.MAX_SAFE_INTEGER);
  await assert.rejects(full.run());
  const view = await full.view();
  assert.match(view.error, /free space/);
  assert.equal(view.last.id, first.id);
  await assert.rejects(full.restore(first.id), error => error.status === 507);
});

test("it runs by itself once a day", async t => {
  const f = await fixture(t);
  await writeFile(join(f.home, "sessions/a/chat.jsonl"), "{\"type\":\"session\"}\n");
  const stop = f.service.start(1, 5);
  const until = async count => { for (let i = 0; i < 400; i++) { if ((await f.make().view()).items.length === count) return; await new Promise(done => setTimeout(done, 5)); } assert.fail("timed out"); };
  await until(1);
  await new Promise(done => setTimeout(done, 40));
  assert.equal((await f.service.view()).items.length, 1);
  f.later(DAY);
  await until(2);
  stop();
  // The first copy is also put back as a test; it ends before its folder goes.
  for (let i = 0; i < 400 && !(await f.service.view()).test; i++) await new Promise(done => setTimeout(done, 5));
  assert.equal((await f.service.view()).test.ok, true);
  await f.service.testRestore().catch(() => {});
});

test("the phone's route", async t => {
  const f = await fixture(t);
  let route, reject;
  const off = installBackup({webServer: {register: r => { route = r; return () => {}; }}, connection: {requestRejection: () => reject}}, f.service);
  const server = createServer((req, res) => void route.handler(req, res));
  await new Promise(done => server.listen(0, "127.0.0.1", done));
  t.after(() => { off(); server.closeAllConnections(); server.close(); });
  const call = async (method, input, headers = {"x-hub-backup": "1"}) => {
    const res = await fetch(`http://127.0.0.1:${server.address().port}/api/hub/backup`, {method, headers, body: input === undefined ? undefined : JSON.stringify(input)});
    return {code: res.status, body: await res.json()};
  };
  assert.equal((await call("GET", undefined, {})).code, 403);
  assert.deepEqual((await call("GET")).body, {running: false, last: null, next: null, error: null, items: [], restored: null, away: {found: false, on: false, running: false, last: null, bytes: 0, error: null}, test: null});
  assert.equal((await call("POST", {action: "run"})).code, 200);
  await f.service.run().catch(() => {});
  const {body} = await call("GET");
  assert.ok(body.last.files === 3);
  assert.equal((await call("POST", {action: "restore", id: body.last.id})).body.restored, "HUB backup 2026-12-26");
  assert.equal((await call("POST", {action: "restore", id: "x"})).code, 404);
  assert.equal((await call("POST", {action: "away", on: true})).code, 409, "no cloud folder yet");
  assert.match((await call("POST", {action: "away-code"})).body.code, /^(\w{4}-){3}\w{4}\n(\w{4}-){3}\w{4}$/);
  assert.equal((await call("POST", {action: "away-restore"})).code, 404);
  assert.equal((await call("POST", {action: "erase"})).code, 400);
  reject = 401;
  assert.equal((await call("POST", {action: "run"})).code, 401);
});
