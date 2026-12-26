import assert from "node:assert/strict";
import {randomBytes} from "node:crypto";
import {appendFile, mkdir, mkdtemp, readFile, readdir, rm, stat, truncate, writeFile} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import test from "node:test";
import {newCode, plainCode, seal, unseal} from "../packages/harness-overlay/src/host/hub-backup-away.ts";
import {BackupService} from "../packages/harness-overlay/src/host/hub-backup.ts";

const DAY = 86_400_000;
async function fixture(t) {
  const root = await mkdtemp(join(tmpdir(), "hub-away-")), home = join(root, "home"), cloud = join(root, "cloud"), base = join(home, "hub-backups");
  t.after(() => rm(root, {recursive: true, force: true}));
  await mkdir(join(home, "sessions"), {recursive: true});
  await writeFile(join(home, "sessions", "chat.jsonl"), "a private sentence\n");
  await writeFile(join(home, "sessions", "same.jsonl"), "a private sentence\n");
  await writeFile(join(home, "empty.txt"), "");
  await writeFile(join(home, "big.bin"), randomBytes(3_000_000));
  let now = Date.UTC(2026, 11, 26, 3);
  const make = (at = base, to = "restored") => new BackupService(at, [{name: "hub", path: home, skip: ["hub-backups"]}], join(root, to), () => now, 0, cloud);
  const service = make(), folder = join(cloud, "HUB Backup"), packs = async () => (await readdir(folder)).sort();
  /** One day: the copy on the PC, then the locked one. */
  const day = async () => { const entry = await service.run(); await service.away.send(); return entry; };
  return {root, home, cloud, folder, service, make, packs, day, later: ms => { now += ms; }};
}
const all = async source => { const parts = []; for await (const part of source) parts.push(part); return Buffer.concat(parts); };
async function* pieces(buffer, size) { for (let i = 0; i < buffer.length; i += size) yield buffer.subarray(i, i + size); }

test("it is off until it is turned on, and needs the cloud folder", async t => {
  const f = await fixture(t); await f.day();
  assert.deepEqual([(await f.service.view()).away.on, (await f.service.view()).away.found], [false, false]);
  await assert.rejects(f.service.away.turn(true), error => error.status === 409);
  await mkdir(f.cloud); await f.day();
  assert.deepEqual(await readdir(f.cloud), [], "nothing leaves the PC by itself");
});

test("a new PC gets everything back with the code alone, and nothing can be read without it", async t => {
  const f = await fixture(t); await mkdir(f.cloud); await f.service.away.turn(true); await f.day();
  const code = await f.service.away.code(), [name] = await f.packs(), raw = await readFile(join(f.folder, name));
  assert.equal(await f.service.away.code(), code, "the code stays the same");
  assert.equal(plainCode(code.replace(/^(.{19})-/, "$1\n")), plainCode(code), "as the phone shows it, in two lines");
  for (const secret of ["private", "chat.jsonl", "sessions", code]) assert.equal(raw.includes(secret), false, secret);
  const fresh = f.make(join(f.root, "new-pc"), "new-documents");
  await assert.rejects(fresh.restoreAway(newCode()), /does not open/);
  await assert.rejects(fresh.restoreAway("ABCD"), /not a recovery code/);
  const {folder, files} = await fresh.restoreAway(code.toLowerCase().replaceAll("-", " "));
  assert.equal(files, 4);
  for (const file of ["sessions/chat.jsonl", "sessions/same.jsonl", "empty.txt", "big.bin"]) assert.deepEqual(await readFile(join(folder, "hub", file)), await readFile(join(f.home, file)), file);
});

test("a day costs only what is new, and the newest day comes back", async t => {
  const f = await fixture(t); await mkdir(f.cloud); await f.service.away.turn(true); await f.day();
  await f.service.away.send();
  assert.equal((await f.packs()).length, 1, "the same copy is not sent twice");
  f.later(DAY); await appendFile(join(f.home, "sessions", "chat.jsonl"), "and one more\n"); await rm(join(f.home, "empty.txt")); await f.day();
  const names = await f.packs(); assert.equal(names.length, 2);
  assert.ok((await stat(join(f.folder, names[1]))).size < 2_000);
  const {folder, files} = await f.service.restoreAway();
  assert.equal(files, 3); assert.equal(await readFile(join(folder, "hub", "sessions", "chat.jsonl"), "utf8"), "a private sentence\nand one more\n");
});

test("a new series starts when a file is gone or a month is over, and only two series stay", async t => {
  const f = await fixture(t); await mkdir(f.cloud); await f.service.away.turn(true); await f.day();
  await writeFile(join(f.folder, "my own file.txt"), "keep");
  const [first] = await f.packs(); await rm(join(f.folder, first)); f.later(DAY); await f.day();
  const second = (await f.packs()).filter(n => n.endsWith(".hubaway")); assert.equal(second.length, 1); assert.match(second[0], /-0000\.hubaway$/);
  for (let i = 0; i < 3; i++) { f.later(31 * DAY); await f.day(); }
  const names = await f.packs(); assert.equal(names.filter(n => n.endsWith(".hubaway")).length, 2); assert.ok(names.includes("my own file.txt"), "other files are never touched");
  assert.equal((await f.service.restoreAway()).files, 4);
});

test("a damaged or cut file is noticed, never restored in silence", async t => {
  const f = await fixture(t); await mkdir(f.cloud); await f.service.away.turn(true); await f.day();
  const path = join(f.folder, (await f.packs())[0]), good = await readFile(path);
  const bad = Buffer.from(good); bad[good.length - 2_000_000] ^= 1; await writeFile(path, bad); await assert.rejects(f.service.restoreAway(), /damaged/);
  await writeFile(path, good); await truncate(path, good.length - 500_000); await assert.rejects(f.service.restoreAway(), error => error.status === 400);
});

test("when the cloud folder goes away HUB says so and goes on later", async t => {
  const f = await fixture(t); await mkdir(f.cloud); await f.service.away.turn(true); await rm(f.cloud, {recursive: true});
  await f.service.run(); await assert.rejects(f.service.away.send(), error => error.status === 409);
  assert.match((await f.service.view()).away.error, /iCloud is not running/);
  await mkdir(f.cloud); await f.service.away.send();
  assert.deepEqual([(await f.service.view()).away.error, (await f.packs()).length], [null, 1]);
});

test("locking keeps the order of the pieces, at every size", async () => {
  const code = newCode(), M = 1_048_576;
  assert.match(code, /^([0-9A-HJKMNP-TV-Z]{4}-){7}[0-9A-HJKMNP-TV-Z]{4}$/); assert.equal(plainCode("O" + "I".repeat(31)), "0" + "1".repeat(31));
  for (const size of [0, 1, M - 1, M, M + 1, 2 * M]) { const data = Buffer.alloc(size, size % 251); assert.ok((await all(unseal(code, pieces(await all(seal(code, pieces(data, 300_000))), 77_777)))).equals(data), String(size)); }
  const locked = await all(seal(code, pieces(Buffer.alloc(3 * M, 1), M))), head = 56, step = M + 16;
  const swapped = Buffer.concat([locked.subarray(0, head), locked.subarray(head + step, head + 2 * step), locked.subarray(head, head + step), locked.subarray(head + 2 * step)]);
  await assert.rejects(all(unseal(code, pieces(swapped, M))));
  await assert.rejects(all(unseal(code, pieces(locked.subarray(0, head + 2 * step), M))), "a cut between two pieces is noticed too");
});
