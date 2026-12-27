// The Files page of the phone: what HUB keeps, where it came from, and a way back.
import test from "node:test";
import assert from "node:assert/strict";
import { createHash, randomUUID } from "node:crypto";
import { createServer } from "node:http";
import { access, mkdir, mkdtemp, readdir, rm, utimes, writeFile } from "node:fs/promises";
import { tmpdir, version } from "node:os";
import { join } from "node:path";
import { KnowledgeStore } from "../packages/harness-overlay/src/host/knowledge-store.ts";
import { graphAssets } from "../packages/harness-overlay/src/host/knowledge.ts";
import { createSavedFilesHandler, fileKind, SavedFiles } from "../packages/harness-overlay/src/host/saved-files.ts";
import { SmallPictures } from "../packages/harness-overlay/src/host/small-pictures.ts";

const png = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aUkcAAAAASUVORK5CYII=", "base64");
const DAY = 24 * 3600_000;

async function files(t, notes = async () => []) {
  const root = await mkdtemp(join(tmpdir(), "hub-eval-files-"));
  t.after(() => rm(root, { recursive: true, force: true, maxRetries: 10, retryDelay: 50 }));
  const store = new KnowledgeStore(join(root, "vault"), join(root, "state")); await store.initialize();
  const made = [], pictures = new SmallPictures(join(root, "small"), async jobs => { made.push(jobs.length); for (const job of jobs) if (job.path.endsWith(".png")) await writeFile(job.target, "small"); });
  const saved = new SavedFiles(store.assets, notes, pictures);
  let signedIn = true;
  const server = createServer(createSavedFilesHandler(saved, () => signedIn ? undefined : 401));
  await new Promise(done => server.listen(0, "127.0.0.1", done)); t.after(() => server.close());
  const ask = (path, init = {}) => fetch(`http://127.0.0.1:${server.address().port}/api/hub/files${path}`, { ...init, headers: { "x-hub-files": "1", ...init.headers } });
  const change = command => ask("/change", { method: "POST", body: JSON.stringify(command) });
  const list = async () => (await ask("")).json();
  const chat = async (n, messages) => { await mkdir(join(store.root, "conversations"), { recursive: true }); await writeFile(join(store.root, "conversations", `conversation-${String(n).padStart(32, "0")}.json`), JSON.stringify({ sessionId: "session-" + n, title: "Chat " + n, messages })); };
  return { store, saved, made, ask, change, list, chat, signOut: () => { signedIn = false; } };
}

test("files say what they are, when they came and from which chat", async t => {
  const { store, list, chat } = await files(t), first = Date.now() - 3 * DAY;
  const photo = await store.assets.save(png, "Garden.png"), report = await store.assets.save(Buffer.from("heat pumps"), "Report.md"), alone = await store.assets.save(Buffer.from("print(1)"), "tool.py");
  await chat(1, [{ role: "user", at: first, assets: [photo] }, { role: "assistant", at: first + 5, assets: [report] }]);
  await chat(2, [{ role: "user", at: first + DAY, assets: [photo] }]);
  const { files: all, removed } = await list(), by = new Map(all.map(file => [file.name, file]));
  assert.deepEqual(removed, []); assert.equal(all[0].id, alone.id, "the newest first");
  assert.deepEqual({ added: by.get("Garden.png").added, by: by.get("Garden.png").by, chat: by.get("Garden.png").chat }, { added: first, by: "user", chat: { id: "session-1", title: "Chat 1" } }, "the first chat it was sent in");
  assert.equal(by.get("Report.md").by, "assistant"); assert.equal(by.get("tool.py").kind, "code"); assert.equal(by.get("tool.py").chat, undefined); assert.ok(by.get("tool.py").added > first);
  await chat(1, [{ role: "user", at: first - DAY, assets: [report] }]);
  assert.equal((await list()).files.find(file => file.id === report.id).added, first - DAY, "a changed chat is read again");
});

test("a kind is what a person would call it", () => {
  const kind = (name, mediaType = "application/octet-stream") => fileKind({ name, mediaType });
  assert.deepEqual(["a.HEIC", "a.pdf", "a.xlsx", "a.csv", "a.json", "a.yml", "a.html", "a.mkv", "a.amr", "a.rdp"].map(name => kind(name)), ["picture", "document", "document", "document", "code", "code", "app", "video", "sound", "other"]);
  assert.equal(kind("talk", "audio/mpeg"), "sound"); assert.equal(kind("page", "text/html"), "app"); assert.equal(kind("a.js", "text/javascript"), "code");
});

test("words are found in names and inside files, also in Turkish", async t => {
  const { store, ask } = await files(t), list = await store.assets.save(Buffer.from("Alınacaklar: süt, portakal ve IŞIK ampulü"), "liste.txt"); const other = await store.assets.save(Buffer.from("nothing here"), "other.txt");
  for (const asset of [list, other]) await store.assets.fullText(asset); // as HUB does in the background
  const found = async words => (await (await ask("/search?" + new URLSearchParams({ q: words }))).json()).found;
  const [hit, ...rest] = await found("portakal"); assert.equal(hit.id, list.id); assert.match(hit.text, /portakal/); assert.deepEqual(rest, []);
  assert.equal((await found("liste"))[0].id, list.id); assert.deepEqual(await found("zebra"), []);
  assert.equal((await ask("/search?q=")).status, 400);
});

test("a new name keeps the file, its day and its ending", async t => {
  const { store, ask, change, list } = await files(t), asset = await store.assets.save(png, "IMG_1.png"), day = new Date(Date.now() - 9 * DAY);
  await utimes(store.assets.record(asset.id), day, day);
  assert.equal((await (await change({ action: "rename", id: asset.id, name: "Garden in June" })).json()).name, "Garden in June.png");
  const [file] = (await list()).files; assert.equal(file.name, "Garden in June.png"); assert.equal(file.added, day.getTime());
  assert.ok(Buffer.from(await (await ask("/file?id=" + asset.id)).arrayBuffer()).equals(png));
  for (const name of ["", "a/b", "con", 5]) assert.equal((await change({ action: "rename", id: asset.id, name })).status, 400);
  assert.equal((await change({ action: "rename", id: "0".repeat(64), name: "x" })).status, 404);
});

test("a deleted file can come back, and sending it again brings it back too", async t => {
  const { store, change, list, chat } = await files(t), asset = await store.assets.save(png, "Garden.png");
  await chat(1, [{ role: "user", at: Date.now(), assets: [asset] }]);
  assert.equal((await change({ action: "remove", ids: [asset.id] })).status, 200);
  let now = await list(); assert.deepEqual(now.files, []); assert.equal(now.removed[0].id, asset.id); assert.ok(now.removed[0].removed); assert.equal(now.keptDays, 30);
  assert.deepEqual(await store.assets.list(), [], "nothing else offers it"); assert.deepEqual((await store.assets.read(asset.path)).bytes, png, "the bytes are still there");
  assert.equal((await store.assets.save(png, "Garden.png")).removed, now.removed[0].removed, "reading an old chat again does not bring it back");
  assert.equal((await change({ action: "restore", ids: [asset.id] })).status, 200);
  now = await list(); assert.equal(now.files.length, 1); assert.deepEqual(now.removed, []);
  await change({ action: "remove", ids: [asset.id] }); await store.assets.save(png, "Sent again.png", true);
  now = await list(); assert.deepEqual(now.files.map(file => file.name), ["Sent again.png"]); assert.deepEqual(now.removed, []);
  for (const ids of [[], "x", undefined]) assert.equal((await change({ action: "remove", ids })).status, 400);
});

test("after its days a deleted file goes for good, but not one a note still shows", async t => {
  const kept = []; const { store, list } = await files(t, async () => kept);
  const gone = await store.assets.save(Buffer.from("old"), "old.txt"), shown = await store.assets.save(Buffer.from("in a note"), "shown.txt"), fresh = await store.assets.save(Buffer.from("fresh"), "fresh.txt");
  kept.push(`![a](../${shown.path})`);
  for (const [asset, days] of [[gone, 31], [shown, 31], [fresh, 29]]) await store.assets.change(asset.id, now => ({ ...now, removed: Date.now() - days * DAY }));
  assert.deepEqual((await list()).removed.map(file => file.name), ["fresh.txt", "shown.txt"]);
  await assert.rejects(access(join(store.vault, gone.path))); await access(join(store.vault, shown.path)); await access(join(store.vault, fresh.path));
  assert.equal((await store.assets.save(Buffer.from("old"), "old.txt")).gone, true, "an old chat does not bring the bytes back");
  await assert.rejects(access(join(store.vault, gone.path)));
  assert.equal((await store.assets.save(Buffer.from("old"), "old.txt", true)).gone, undefined); await access(join(store.vault, gone.path));
});

test("the graph shows a file under its new name, and no deleted one", async () => {
  const one = { id: "a".repeat(64), name: "IMG_1.png", mediaType: "image/png" }, two = { id: "b".repeat(64), name: "Gone.png", mediaType: "image/png" };
  const store = { archive: { read: async () => ({ messages: [{ role: "user", text: "Look", assets: [one, two] }] }) }, assets: { list: async () => [], all: async () => [{ ...one, name: "Garden.png" }, { ...two, removed: 1 }] } };
  const shown = await graphAssets(store, { nodes: [{ id: "conversation-a", kind: "conversation", modifiedAt: 1 }] });
  assert.deepEqual(shown.map(asset => asset.title), ["Garden.png"]);
});

test("small pictures are made together, once, and not again for files without one", async t => {
  const { store, made, ask } = await files(t), some = [];
  for (let n = 0; n < 5; n++) some.push(await store.assets.save(Buffer.concat([png, Buffer.from([n])]), `p${n}.png`));
  const answers = await Promise.all(some.map(asset => ask("/picture?id=" + asset.id)));
  assert.deepEqual(answers.map(answer => answer.status), [200, 200, 200, 200, 200]); assert.equal(answers[0].headers.get("content-type"), "image/jpeg"); assert.equal(made.reduce((a, b) => a + b), 5); assert.ok(made.length < 5, "several in one go");
  const before = made.length; await ask("/picture?id=" + some[0].id); assert.equal(made.length, before, "kept");
  const film = await store.assets.save(Buffer.from("not a film"), "film.mp4"), text = await store.assets.save(Buffer.from("text"), "a.txt");
  assert.equal((await ask("/picture?id=" + film.id)).status, 404); assert.equal((await ask("/picture?id=" + film.id)).status, 404); assert.equal(made.length, before + 1, "asked Windows once");
  assert.equal((await ask("/picture?id=" + text.id)).status, 404); assert.equal(made.length, before + 1);
});

test("a file added on the phone arrives in parts and is kept once", async t => {
  const { store, ask, list } = await files(t), data = Buffer.from("a film of the garden"), id = randomUUID();
  const part = (from, to = data.length, more = {}) => ask("/file?" + new URLSearchParams({ id, name: "Garden.mov", total: String(data.length), offset: String(from), hash: createHash("sha256").update(data).digest("hex"), ...more }), { method: "POST", body: data.subarray(from, to) });
  assert.deepEqual(await (await part(0, 7)).json(), { received: 7, done: false });
  const done = await (await part(7)).json(); assert.equal(done.done, true); assert.equal(done.name, "Garden.mov");
  const kept = (await list()).files; assert.deepEqual(kept.map(file => [file.id, file.name, file.kind]), [[done.file, "Garden.mov", "video"]]);
  assert.deepEqual((await store.assets.read((await store.assets.get(done.file)).path)).bytes, data);
  for (const folder of ["arriving", "arriving-parts"]) assert.deepEqual(await readdir(join(store.root, folder)), [], "nothing is left behind");
  assert.equal((await part(0, 7, { total: "300000000" })).status, 413); assert.equal((await part(0, 0, { total: "0" })).status, 400); assert.equal((await part(0, 7, { id: "x" })).status, 400);
});

test("only the signed-in phone gets in", async t => {
  const { ask, signOut } = await files(t);
  assert.equal((await ask("", { headers: { "x-hub-files": "" } })).status, 403); assert.equal((await ask("", { headers: { "sec-fetch-site": "cross-site" } })).status, 403);
  assert.equal((await ask("/other")).status, 404); assert.equal((await ask("/change")).status, 405); assert.equal((await ask("/change", { method: "POST", body: "{" })).status, 400);
  assert.equal((await ask("/file?id=../../secret")).status, 404);
  signOut(); assert.equal((await ask("")).status, 401); assert.equal((await ask("/picture?id=x")).status, 401);
});

test("Windows makes the small picture of a photo and of a PDF page", { skip: process.platform !== "win32" }, async t => {
  const root = await mkdtemp(join(tmpdir(), "hub-eval-small-")); t.after(() => rm(root, { recursive: true, force: true, maxRetries: 10, retryDelay: 50 }));
  const objects = ["<< /Type /Catalog /Pages 2 0 R >>", "<< /Type /Pages /Kids [3 0 R] /Count 1 >>", "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] /Resources << >> /Contents 4 0 R >>", "<< /Length 21 >>\nstream\n1 0 0 rg 0 0 99 99 re f\nendstream"];
  let pdf = "%PDF-1.4\n"; const at = objects.map((object, n) => { const here = pdf.length; pdf += `${n + 1} 0 obj\n${object}\nendobj\n`; return here; }), xref = pdf.length;
  pdf += `xref\n0 5\n0000000000 65535 f \n${at.map(n => String(n).padStart(10, "0") + " 00000 n \n").join("")}trailer\n<< /Size 5 /Root 1 0 R >>\nstartxref\n${xref}\n%%EOF`;
  const photo = join(root, "Çiçek ölçüsü.png"), page = join(root, "page.pdf"), broken = join(root, "broken.jpg");
  await writeFile(photo, png); await writeFile(page, pdf); await writeFile(broken, "no picture");
  const small = new SmallPictures(join(root, "small")), [one, two, none] = await Promise.all([photo, page, broken].map(path => small.get(path)));
  // Windows Server shows icons instead of photos, so there HUB has no small picture to give.
  const server = version().includes("Server"); if (server) assert.equal(one, undefined);
  for (const picture of server ? [two] : [one, two]) assert.deepEqual([...picture.subarray(0, 2)], [0xff, 0xd8]);
  assert.equal(none, undefined); assert.equal((await readdir(join(root, "small"))).filter(name => name.endsWith(".tmp")).length, 0);
});
