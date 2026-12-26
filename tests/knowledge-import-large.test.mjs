import test from "node:test";
import {setFlagsFromString} from "node:v8";
import {runInNewContext} from "node:vm";
import assert from "node:assert/strict";
import {mkdtemp, readdir, rm} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {KnowledgeStore} from "../packages/harness-overlay/src/host/knowledge-store.ts";
import {createServer, request} from "node:http";
import {KnowledgeImportBatches, withoutTimeLimit} from "../packages/harness-overlay/src/host/knowledge-import-batches.ts";

const line = (id, parent, role, text, at) => [id, {id, parent, children: [], message: {id, author: {role}, create_time: at, content: {content_type: "text", parts: [text]}}}];
const chat = (n, words = 1) => JSON.stringify({id: "old-" + n, title: "Old chat " + n, create_time: 1700000000 + n, update_time: 1700000100 + n, current_node: "b",
  mapping: Object.fromEntries([line("a", null, "user", `Question ${n} about the garden`, 1700000000 + n), line("b", "a", "assistant", `Answer ${n}. ` + "Water it in the evening. ".repeat(words), 1700000050 + n)])});

async function fixture(t) {
  const root = await mkdtemp(join(tmpdir(), "hub-large-import-"));
  t.after(() => rm(root, {recursive: true, force: true, maxRetries: 5}));
  const store = new KnowledgeStore(join(root, "vault"), join(root, "private")), queued = [];
  await store.initialize();
  return {store, queued, imports: new KnowledgeImportBatches(store, async source => { queued.push(source); return true; })};
}

test("an export of more than 100 MB is read in steady memory", async t => {
  const {imports} = await fixture(t), COUNT = 420;
  let bytes = 0, most = 0;
  // Only what is still held counts; how late a busy computer tidies up does not.
  setFlagsFromString("--expose-gc"); const collect = runInNewContext("gc");
  const used = () => { collect(); const m = process.memoryUsage(); return m.heapUsed + m.external; };
  async function *file() {
    const give = text => { const part = Buffer.from(text); bytes += part.length; return part; };
    yield give("[");
    for (let n = 0; n < COUNT; n++) yield give((n ? "," : "") + chat(n, 10_000));
    yield give("]");
  }
  const before = used(), watch = setInterval(() => { most = Math.max(most, used()); }, 50);
  const batch = await imports.stage(file(), "conversations.json").finally(() => clearInterval(watch));
  assert.ok(bytes > 100_000_000, String(bytes));
  assert.notEqual(batch.state, "failed");
  const last = await imports.preview(batch.id, COUNT - 1);
  assert.deepEqual([last.records.length, last.records[0].title, last.nextOffset], [1, "Old chat " + (COUNT - 1), null]);
  t.diagnostic(`file ${Math.round(bytes / 1e6)} MB, memory +${Math.round((most - before) / 1e6)} MB`);
  assert.ok(most - before < 60_000_000, `memory grew by ${most - before}`);
});

test("a slow upload does not hold up a backup or a note, and a cancelled one leaves nothing behind", async t => {
  const {store, imports} = await fixture(t), waiting = join(store.root, "cache", "incoming-imports");
  let started, go;
  const arriving = new Promise(done => { started = done; }), rest = new Promise((done, stop) => { go = {done, stop}; });
  const upload = imports.stage((async function *() { yield Buffer.from("[" + chat(1)); started(); await rest; yield Buffer.from("]"); })(), "conversations.json");
  await arriving;
  let snapshot = false;
  await store.mutations.snapshot(async () => { snapshot = true; });
  assert.ok(snapshot);
  assert.equal((await imports.list(0)).batches.length, 0, "not listed before it is complete");
  go.done();
  assert.equal((await upload).conversations, 1);
  assert.deepEqual(await readdir(waiting), []);
  const cancelled = imports.stage((async function *() { yield Buffer.from("["); throw Error("aborted"); })(), "conversations.json");
  await assert.rejects(cancelled, /aborted/);
  assert.deepEqual(await readdir(waiting), []);
  assert.equal((await imports.list(0)).batches.length, 1);
});

test("an upload may take longer than the server's own limit, which holds again afterwards", async t => {
  const {imports} = await fixture(t);
  const server = createServer({requestTimeout: 150, headersTimeout: 100, connectionsCheckingInterval: 20}, (req, res) => {
    const work = () => imports.stage(req, "conversations.json");
    (req.url === "/patient" ? withoutTimeLimit(req, work) : work()).then(batch => res.end(batch.state), () => res.destroy());
  });
  await new Promise(done => server.listen(0, "127.0.0.1", done));
  t.after(() => server.close());
  const slowly = path => new Promise((done, fail) => {
    const upload = request({port: server.address().port, host: "127.0.0.1", path, method: "POST"}, res => {
      let text = ""; res.on("data", part => { text += part; }).on("end", () => done([res.statusCode, text]));
    });
    upload.on("error", fail);
    upload.write("[" + chat(1));
    setTimeout(() => upload.end("]"), 700);
  });
  assert.deepEqual(await slowly("/patient"), [200, "previewed"]);
  assert.equal(server.requestTimeout, 150);
  const ended = await slowly("/plain").catch(() => ["cut off"]);
  assert.notEqual(ended[0], 200, "without it the server ends the upload");
});

test("everything goes in with one step, twice is still once, and nothing is sent to a model unasked", async t => {
  const {store, imports, queued} = await fixture(t);
  const batch = await imports.stage(Buffer.from("[" + Array.from({length: 70}, (_, n) => chat(n)).join(",") + "]"), "conversations.json");
  const {previewHash} = await imports.preview(batch.id, 0);
  const first = await imports.admitAll(batch.id, previewHash);
  assert.equal(first.admitted, 70);
  assert.equal((await store.scan()).length, 70);
  assert.equal(queued.length, 0);
  const again = await imports.admitAll(batch.id, (await imports.preview(batch.id, 0)).previewHash);
  assert.equal(again.admitted, 0);
  assert.equal((await store.scan()).length, 70);
  assert.match((await store.recall("Question 42 about the garden"))[0].note.body, /garden/);
});
