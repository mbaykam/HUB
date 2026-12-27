// The PC page of the phone: folders, files both ways, and the clipboard.
import test from "node:test";
import assert from "node:assert/strict";
import { createHash, randomUUID } from "node:crypto";
import { createServer } from "node:http";
import { mkdir, mkdtemp, readdir, readFile, rm, symlink, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { createPCFilesHandler, PC_PART_BYTES, PCFiles, safeFileName } from "../packages/harness-overlay/src/host/pc-files.ts";

async function pc(t) {
  const root = await mkdtemp(join(tmpdir(), "hub-eval-pc-")), home = join(root, "home"), parts = join(root, "parts");
  t.after(() => rm(root, { recursive: true, force: true, maxRetries: 10, retryDelay: 50 }));
  for (const folder of ["Desktop", "Documents/Trip", "Downloads", ".ssh", "AppData/Local"]) await mkdir(join(home, folder), { recursive: true });
  await writeFile(join(home, "Documents", "list.txt"), "milk"); await writeFile(join(home, "Documents", "part 10.txt"), "ten"); await writeFile(join(home, "Documents", "part 9.txt"), "nine");
  await writeFile(join(home, ".ssh", "key"), "private"); await writeFile(join(root, "outside.txt"), "not yours");
  const board = { text: "çay" }, binned = [], files = new PCFiles(home, parts, async paths => { for (const path of paths) { if (path.endsWith("stuck.txt")) throw Error("in use"); binned.push(path); await rm(path, { recursive: true }); } });
  let signedIn = true;
  const server = createServer(createPCFilesHandler(files, { read: async () => board.text, write: async text => { board.text = text; } }, () => signedIn ? undefined : 401));
  await new Promise(done => server.listen(0, "127.0.0.1", done)); t.after(() => server.close());
  const ask = (path, init = {}) => fetch(`http://127.0.0.1:${server.address().port}/api/hub/pc${path}`, { ...init, headers: { "x-hub-pc": "1", ...init.headers } });
  const send = (data, name, more = {}) => { const all = { id: randomUUID(), folder: join(home, "Desktop"), name, total: data.length, offset: 0, hash: createHash("sha256").update(data).digest("hex"), ...more }; return (from = 0, to = data.length) => ask("/file?" + new URLSearchParams({ ...all, offset: String(from) }), { method: "POST", body: data.subarray(from, to) }); };
  const change = command => ask("/change", { method: "POST", body: JSON.stringify(command) });
  return { root, home, parts, board, files, ask, send, change, binned, signOut: () => { signedIn = false; } };
}

test("folders open in reading order, with the newest files on the first page", async t => {
  const { home, ask } = await pc(t), first = await (await ask("")).json();
  assert.deepEqual(first.places.map(place => place.name), ["Desktop", "Documents", "Downloads"]);
  assert.equal(first.recent.length, 3); assert.ok(first.status.memoryTotal > 0 && first.status.diskFree > 0);
  const documents = await (await ask("?path=" + encodeURIComponent(first.places[1].path))).json();
  assert.deepEqual(documents.entries.map(entry => entry.name), ["Trip", "list.txt", "part 9.txt", "part 10.txt"]);
  assert.equal(documents.entries[1].bytes, 4); assert.ok(documents.parent);
  const top = await (await ask("?path=" + encodeURIComponent(home))).json();
  assert.equal(top.parent, undefined, "nothing above the user's folder"); assert.deepEqual(top.entries.map(entry => entry.name), ["Desktop", "Documents", "Downloads"], "hidden folders stay hidden");
});

test("nothing outside the user's own folders can be reached", async t => {
  const { root, home, ask, send, signOut } = await pc(t);
  const status = async path => (await ask("/file?path=" + encodeURIComponent(path))).status;
  assert.equal(await status(join(home, ".ssh", "key")), 423); assert.equal(await status(join(root, "outside.txt")), 423);
  assert.equal(await status(home + "/Documents/../../outside.txt"), 423); assert.equal(await status(join(home, "gone.txt")), 404); assert.equal(await status("list.txt"), 400);
  await symlink(root, join(home, "Documents", "way out"), "junction");
  assert.equal(await status(join(home, "Documents", "way out", "outside.txt")), 423, "a link that leads out counts as out");
  assert.equal((await send(Buffer.from("x"), "a.txt", { folder: join(home, ".ssh") })()).status, 423);
  for (const name of ["../a.txt", "a:b.txt", "con.txt", ".profile", "a.", ""]) assert.throws(() => safeFileName(name), name);
  assert.equal((await ask("", { headers: { "x-hub-pc": "" } })).status, 403); assert.equal((await ask("", { headers: { "sec-fetch-site": "cross-site" } })).status, 403);
  signOut(); assert.equal((await ask("")).status, 401); assert.equal((await ask("/clipboard")).status, 401);
});

test("a user folder with a second name opens the same, and still nothing outside it", async t => {
  const { root, home, parts } = await pc(t), second = join(root, "second name"); await symlink(home, second, "junction");
  const files = new PCFiles(second, parts), { places } = await files.overview(), documents = places.find(place => place.name === "Documents").path;
  assert.equal((await files.list(documents)).entries.length, 4); assert.equal((await files.list(join(second, "Documents"))).entries.length, 4);
  for (const path of [join(root, "outside.txt"), join(home, ".ssh", "key"), join(second, ".ssh", "key")]) await assert.rejects(files.where(path), error => error.status === 423, path);
});

test("a large file comes to the phone in parts, and a changed one is noticed", async t => {
  const { home, ask } = await pc(t), data = Buffer.alloc(PC_PART_BYTES + 5, 7), path = join(home, "Downloads", "film.bin"); await writeFile(path, data);
  const [entry] = (await (await ask("?path=" + encodeURIComponent(join(home, "Downloads")))).json()).entries;
  const part = async offset => ask("/file?" + new URLSearchParams({ path, offset: String(offset), modified: String(entry.modified) }));
  const one = Buffer.from(await (await part(0)).arrayBuffer()), two = Buffer.from(await (await part(one.length)).arrayBuffer());
  assert.equal(one.length, PC_PART_BYTES); assert.ok(Buffer.concat([one, two]).equals(data));
  await new Promise(done => setTimeout(done, 20)); await writeFile(path, "new");
  assert.equal((await part(0)).status, 409);
});

test("a file from the phone goes on after a lost connection and never replaces another", async t => {
  const { home, parts, send } = await pc(t), data = Buffer.from("a photo of the garden"), first = send(data, "Photo.jpg");
  assert.deepEqual(await (await first(0, 8)).json(), { received: 8, done: false });
  assert.deepEqual(await (await first(0, 8)).json(), { received: 8, done: false }, "the same part twice counts once");
  assert.equal((await (await first(8)).json()).name, "Photo.jpg");
  assert.equal((await (await send(Buffer.from("another"), "Photo.jpg")()).json()).name, "Photo (2).jpg");
  assert.deepEqual((await readdir(join(home, "Desktop"))).sort(), ["Photo (2).jpg", "Photo.jpg"]); assert.ok((await readFile(join(home, "Desktop", "Photo.jpg"))).equals(data));
  assert.equal((await send(data, "Wrong.jpg", { hash: "0".repeat(64) })()).status, 422);
  assert.equal((await (await send(Buffer.alloc(0), "empty.txt")()).json()).done, true);
  assert.deepEqual(await readdir(parts), [], "nothing half is left behind");
});

test("text goes to the PC's clipboard and back", async t => {
  const { board, ask } = await pc(t);
  assert.deepEqual(await (await ask("/clipboard")).json(), { text: "çay", cut: false });
  assert.equal((await ask("/clipboard", { method: "POST", body: JSON.stringify({ text: "şeker 🍬" }) })).status, 200); assert.equal(board.text, "şeker 🍬");
  assert.equal((await ask("/clipboard", { method: "POST", body: "{}" })).status, 400); assert.equal((await ask("/other")).status, 404);
});

test("a name is found in every folder of the user, and never among hidden files", async t => {
  const { home, root, ask } = await pc(t), find = async words => (await (await ask("/search?" + new URLSearchParams({ q: words }))).json());
  await writeFile(join(home, "Documents", "Trip", "Çiçek listesi.txt"), "x"); await writeFile(join(home, "AppData", "Local", "list-cache.txt"), "x"); await writeFile(join(root, "list outside.txt"), "x");
  await symlink(root, join(home, "Documents", "way out"), "junction");
  const { entries, complete } = await find("LIST"); assert.equal(complete, true);
  assert.deepEqual(entries.map(entry => entry.name), ["list.txt", "Çiçek listesi.txt"], "names that begin with it come first");
  assert.deepEqual((await find("cicek liste")).entries.map(entry => entry.name), ["Çiçek listesi.txt"]); assert.equal((await find("trip")).entries[0].folder, true);
  assert.deepEqual((await find("key")).entries, []); assert.equal((await ask("/search?q=%20")).status, 400);
});

test("files get new names and folders, and go to the Recycle Bin", async t => {
  const { root, home, ask, change, binned } = await pc(t), folder = join(home, "Documents"), list = join(folder, "list.txt");
  const renamed = await (await change({ action: "rename", path: list, name: "Shopping" })).json(); assert.equal(renamed.name, "Shopping.txt"); assert.equal(await readFile(join(folder, "Shopping.txt"), "utf8"), "milk");
  assert.equal((await (await change({ action: "rename", path: renamed.path, name: "SHOPPING.txt" })).json()).name, "SHOPPING.txt");
  assert.equal((await change({ action: "rename", path: join(folder, "part 9.txt"), name: "part 10" })).status, 409); assert.equal(await readFile(join(folder, "part 10.txt"), "utf8"), "ten");
  assert.equal((await change({ action: "folder", path: folder, name: "New" })).status, 200); assert.equal((await change({ action: "folder", path: folder, name: "New" })).status, 409);
  assert.equal((await change({ action: "recycle", paths: [join(folder, "part 9.txt"), join(folder, "Trip")] })).status, 200); assert.equal(binned.length, 2);
  await writeFile(join(folder, "stuck.txt"), "x"); assert.equal((await change({ action: "recycle", paths: [join(folder, "stuck.txt")] })).status, 423);
  for (const path of [home, folder, join(home, "Desktop")]) { assert.equal((await change({ action: "recycle", paths: [path] })).status, 423, path); assert.equal((await change({ action: "rename", path, name: "Mine" })).status, 423, path); }
  assert.equal((await change({ action: "recycle", paths: [join(root, "outside.txt")] })).status, 423); assert.equal((await change({ action: "recycle", paths: [join(home, ".ssh", "key")] })).status, 423);
  assert.equal((await change({ action: "folder", path: join(home, ".ssh"), name: "x" })).status, 423); assert.equal((await change({ action: "format" })).status, 400); assert.equal(binned.length, 2);
  assert.equal((await ask("/picture?path=" + encodeURIComponent(join(folder, "part 10.txt")))).status, 404); assert.equal((await ask("/picture?path=" + encodeURIComponent(join(root, "outside.txt")))).status, 423);
});
