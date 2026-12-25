import test from "node:test";
import assert from "node:assert/strict";
import {createServer} from "node:http";
import {mkdtemp, rm, writeFile} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {randomUUID} from "node:crypto";
import {Context} from "@deepseek-ai/cordis";
import {applyKnowledge} from "../packages/harness-overlay/src/host/knowledge.ts";
import {KnowledgeCurator} from "../packages/harness-overlay/src/host/knowledge-curator.ts";
import {KnowledgeStore} from "../packages/harness-overlay/src/host/knowledge-store.ts";
import {KnowledgeAssets} from "../packages/harness-overlay/src/host/knowledge-assets.ts";
import {photoModel, readFilesWhenQuiet} from "../packages/harness-overlay/src/host/knowledge-file-reading.ts";
import {pictureDescriber} from "../packages/harness-overlay/src/host/picture-descriptions.ts";
import {defaultKnowledgeSettings} from "../packages/harness-overlay/src/knowledge-contract.ts";

const sleep = ms => new Promise(done => setTimeout(done, ms));
const fast = {quietMs: 40, checkMs: 5, pauseMs: 1};
/** Files on a pretend disk: what was read stays read, also for a new reader. */
const library = (count, done = new Set(), onRead = () => {}) => ({done, async readWaiting(signal) {
  for (let i = 0; i < count; i++) {
    if (signal.aborted) break;
    if (done.has(i)) continue;
    onRead(i); await sleep(10); done.add(i);
  }
  return done.size;
}});

test("saved files wait while someone is talking, stop when a chat starts, and go on afterwards", async () => {
  let busy = true;
  const files = library(40);
  const work = readFilesWhenQuiet(files, () => busy, new AbortController().signal, () => 30, fast);
  await sleep(80);
  assert.equal(files.done.size, 0, "nothing is read during a conversation");
  busy = false;
  while (files.done.size < 2) await sleep(5);
  busy = true;
  await sleep(100);
  const paused = files.done.size;
  assert.ok(paused < 40);
  await sleep(60);
  assert.equal(files.done.size, paused);
  busy = false;
  await work;
  assert.equal(files.done.size, 40);
});

test("a restart goes on with the files that are left", async () => {
  const stop = new AbortController(), files = library(8);
  const first = readFilesWhenQuiet(files, () => false, stop.signal, () => 30, fast);
  while (files.done.size < 3) await sleep(5);
  stop.abort();
  await first;
  const before = files.done.size, again = [];
  assert.ok(before < 8);
  await readFilesWhenQuiet(library(8, files.done, i => again.push(i)), () => false, new AbortController().signal, () => 30, fast);
  assert.equal(again.length, 8 - before);
  assert.equal(files.done.size, 8);
});

/** The real host code with a pretend conversation and model behind it. */
async function host(t, mode, choice = {}) {
  const root = await mkdtemp(join(tmpdir(), "hub-file-wiring-")), store = new KnowledgeStore(join(root, "vault"), join(root, "state"));
  await store.initialize();
  const setup = new KnowledgeCurator(store, async () => "{}");
  await setup.initialize(); await setup.configure({...setup.settings, mode, ...choice}); await setup.dispose();
  const routes = new Map(), effects = [], prompts = [], asked = [], ctx = new Context();
  Object.assign(ctx, {
    get: () => undefined, on: () => () => {}, emit: () => {}, agents: {}, sessionQuery: {listSessions: async () => []},
    connection: {requestRejection: () => undefined}, effect: fn => effects.push(fn()),
    webServer: {register: route => { routes.set(route.kind + route.path, route.handler); return () => {}; }},
    attachments: {saveImages: async items => items.map(() => ({attachmentId: "a".repeat(64), mediaType: "image/png"}))},
    llm: {resolveModelInfo: async (provider, model) => { asked.push({provider, model}); return {inputModalities: ["text"]}; }},
    hubCharacters: {host: {sessionController: {
      resolveAgent: async id => ({agent: id === "chat-one" ? {} : undefined}),
      prompt: async (request, signal) => { assert.ok(signal instanceof AbortSignal); prompts.push(request); return {accepted: true}; },
    }}},
  });
  applyKnowledge(ctx, {vault: store.vault, knowledgeRoot: store.root, captureSince: 0});
  const server = createServer((req, res) => void routes.get(req.url === "/api/hub/uploads" ? "exact/api/hub/uploads" : "prefix/api/hub/uploads/")(req, res));
  await new Promise(done => server.listen(0, "127.0.0.1", done));
  t.after(async () => {
    server.close();
    for (const dispose of effects) if (typeof dispose === "function") await dispose();
    await rm(root, {recursive: true, force: true, maxRetries: 5});
  });
  const call = (path, id, name, body) => fetch(`http://127.0.0.1:${server.address().port}/api/hub/uploads${path}`, {method: "POST", body,
    headers: {"x-hub-upload": "1", "x-hub-upload-id": id, "x-hub-session": "chat-one", "x-hub-file-name": name}});
  return {call, prompts, asked, settings: setup.settings};
}
test("a message with a file reaches the conversation through the running host", async t => {
  const {call, prompts} = await host(t, "manual"), id = randomUUID();
  assert.equal((await call("", id, "Plan.txt", "Paint the fence green.")).status, 200);
  const sent = await call("/send", id, "Plan.txt", JSON.stringify({requestId: randomUUID(), sessionId: "chat-one", text: "What is the plan?", uploads: [id]}));
  assert.equal(sent.status, 200, await sent.text());
  assert.equal(prompts.length, 1);
  assert.equal(prompts[0].sessionId, "chat-one");
  assert.match(prompts[0].content[0].text, /What is the plan\?[\s\S]*Paint the fence green\./);
});

const PHOTO = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aUkcAAAAASUVORK5CYII=", "base64");
test("a new photo goes to the Knowledge model only when the owner turned that on", async t => {
  const untouched = await host(t, "automatic"), manual = await host(t, "manual", {describePhotos: true}), on = await host(t, "automatic", {describePhotos: true});
  assert.equal(untouched.settings.describePhotos, false, "off unless chosen");
  for (const one of [untouched, manual, on]) assert.equal((await one.call("", randomUUID(), "Fence.png", PHOTO)).status, 200);
  for (let i = 0; i < 200 && !on.asked.length; i++) await sleep(25);
  assert.deepEqual(on.asked, [{provider: on.settings.provider, model: on.settings.model}]);
  await sleep(300);
  assert.deepEqual(untouched.asked, []);
  assert.deepEqual(manual.asked, []);
});

test("settings saved before the photo switch existed keep photos on this computer", async t => {
  const root = await mkdtemp(join(tmpdir(), "hub-photo-switch-")), store = new KnowledgeStore(join(root, "vault"), join(root, "state"));
  t.after(() => rm(root, {recursive: true, force: true, maxRetries: 5}));
  await store.initialize();
  const {describePhotos: _new, ...older} = defaultKnowledgeSettings;
  await writeFile(join(store.root, "settings.json"), JSON.stringify(older));
  const curator = new KnowledgeCurator(store, async () => "{}");
  await curator.initialize();
  assert.equal(curator.settings.describePhotos, false);
  assert.equal(photoModel(curator.settings), undefined);
  await assert.rejects(curator.configure({...curator.settings, describePhotos: "yes"}));
  await curator.dispose();
});

test("an old photo is not sent while the switch is off, nor when it goes off just before sending", async t => {
  const root = await mkdtemp(join(tmpdir(), "hub-photo-old-"));
  t.after(() => rm(root, {recursive: true, force: true, maxRetries: 5}));
  const assets = new KnowledgeAssets(join(root, "vault"), join(root, "state")), sent = [];
  assets.imageText = async () => "";
  let settings = {...defaultKnowledgeSettings}, beforeSending = () => {};
  assets.describe = pictureDescriber(assets, {
    route: () => photoModel(settings),
    attachments: {saveImages: async items => { beforeSending(); return items.map(() => ({attachmentId: "a".repeat(64), mediaType: "image/png", width: 1, height: 1, bytes: 1})); }},
    llm: {resolveModelInfo: async () => ({inputModalities: ["text", "image"]}), async *stream(request) {
      sent.push(request);
      yield {type: "block-start", index: 0, blockType: "text"};
      yield {type: "text-delta", index: 0, text: "A green fence."};
      yield {type: "block-end", index: 0, block: {type: "text", text: "A green fence."}};
      yield {type: "finish", reason: {kind: "stop"}};
    }},
  });
  await assets.save(PHOTO, "Old.png");
  const readAll = () => assets.readWaiting(AbortSignal.timeout(5000), 1);
  await readAll();
  assert.equal(sent.length, 0);
  settings = {...settings, describePhotos: true};
  let prepared = 0;
  beforeSending = () => { prepared++; settings = {...settings, describePhotos: false}; };
  await readAll();
  assert.deepEqual([prepared, sent.length], [1, 0], "turned off while the photo was being prepared");
  settings = {...settings, describePhotos: true};
  beforeSending = () => { prepared++; settings = {...settings, provider: "another"}; };
  await readAll();
  assert.deepEqual([prepared, sent.length], [2, 0], "another company was chosen meanwhile");
  beforeSending = () => {};
  await readAll();
  assert.equal(sent.length, 1, "sent once it is on");
});
