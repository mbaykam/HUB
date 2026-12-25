// The thread list on the pinned harness itself: its session store, files,
// projections, cache, search, archive and controller. Only the model is scripted.
import test from "node:test";
import assert from "node:assert/strict";
import {native} from "../scripts/tests/native-harness-resolver.mjs";
import {mkdtemp, mkdir, rm, stat} from "node:fs/promises";
import {tmpdir} from "node:os";
import {dirname, join} from "node:path";
import {ProjectsStore} from "../packages/harness-overlay/src/host/projects.ts";
import {installThreads} from "../packages/harness-overlay/src/host/threads.ts";

const {Context} = await native("@deepseek-ai/cordis");
const {mountAgentLoopTestDependencies} = await import("../vendor/deepseek-harness/packages/test-support/agent-loop-testkit/src/index.ts");
const {MockAdapter, textResponse} = await import("../vendor/deepseek-harness/packages/core/agent-loop/tests/mock-adapter.ts");
const plugin = async name => (await native(`@deepseek-ai/dsh-${name}`)).default;
const [AgentLoop, Persistence, Projections, Titles, Storage, Search, Workspaces, Typert, Controller] = await Promise.all(
  ["agent-loop", "session-persistence-jsonl", "session-projection", "session-title", "storage", "session-query-sqlite", "workspace", "typert-registry", "api-session-controller"].map(plugin));
const Cache = await native("@deepseek-ai/dsh-session-projection-cache");
const {DomainFacility} = await native("@deepseek-ai/dsh-storage-domain");
const {JsonStorageBackend} = await native("@deepseek-ai/dsh-storage-json");

async function start(root, script) {
  const ctx = new Context();
  await mountAgentLoopTestDependencies(ctx);
  await ctx.plugin(Projections);
  await ctx.plugin(Titles, {fallbackMaxWords: 5, fallbackMaxBytes: 40, maxTitleBytes: 240});
  await ctx.plugin(Persistence, {root: join(root, "sessions")});
  await ctx.plugin(Storage);
  const backend = new JsonStorageBackend(join(root, "domains"));
  ctx.storage.backend.register("json", backend);
  const facility = new DomainFacility(ctx, {backend: "json"});
  ctx.storage.mount("domain", facility);
  if (!ctx.get("storageDomain")) ctx.provide("storageDomain", facility);
  await ctx.plugin(Cache.default ?? Cache.SessionProjectionCache, {writeEveryEvents: 200, writeIntervalMs: 5000});
  await ctx.plugin(Search, {path: join(root, "search.db"), openAt: "first-search"});
  await ctx.plugin(Workspaces);
  await ctx.plugin(Typert);
  await ctx.plugin(AgentLoop, {agents: []});
  ctx.llm.registerAdapter(["fixture"], new MockAdapter(script));
  ctx.provide("agentDefaultModel", {currentSelection: () => ({provider: "fixture", model: "mock"}), async saveSelection() {}});
  ctx.provide("attachments", {imageLimits: {maxImageBytes: 1, maxImagesPerMessage: 1, maxMessageImageBytes: 1, maxImagePixels: 1, maxImageDimension: 1, mediaTypes: []}});
  await ctx.plugin(Controller, {nativeOpen: false});
  assert.ok(ctx.get("sessionController"), "the real controller is running");
  // HUB's own services, which the list reads through the same context.
  for (const [name, value] of Object.entries({webServer: {register: () => () => {}}, connection: {requestRejection: () => undefined}})) Object.defineProperty(ctx, name, {value, configurable: true});
  const store = new ProjectsStore(join(root, "hub", "projects.json"), join(root, "projects"));
  const threads = installThreads(ctx, {host: {sessionController: ctx.sessionController}, bookmarkStorePath: join(root, "bookmarks.json")}, store, store.load());
  await threads.list();
  const api = ctx.sessionController;
  return {ctx, store, threads, api,
    create: id => api.create({sessionId: id, cwd: root}),
    async ask(id, text) { await api.prompt({requestId: `r-${id}-${text.length}`, sessionId: id, mode: "queue", content: [{type: "text", text}]}, AbortSignal.timeout(10_000)); },
    row: async id => (await threads.list()).threads.find(t => t.sessionId === id),
    async stop() { threads.dispose(); await threads.marks.settled(); await ctx.fiber.dispose(); }};
}
const until = async (what, check) => { for (let n = 0; n < 500; n++) { const value = await check(); if (value) return value; await new Promise(r => setTimeout(r, 10)); } assert.fail(`${what} did not happen in time`); };

test("threads on the real harness: talk, copy, stop, archive, search, restart and clean up", {timeout: 60_000}, async () => {
  const root = await mkdtemp(join(tmpdir(), "hub-eval-threads-")), running = [];
  await mkdir(join(root, "projects"), {recursive: true});
  const boot = async script => { const hub = await start(root, script); running.push(hub); return hub; };
  try {
    let hub = await boot([textResponse("Three beds fit there."), "hang"]);
    await hub.store.change({action: "create", name: "Garden"}); const project = hub.store.snapshot().projects[0];
    await hub.create("session-talk"); await hub.create("session-unused");
    hub.store.draft("session-talk", project.id);
    assert.deepEqual((await hub.threads.list()).threads, [], "an unused chat is not a thread yet");

    await hub.ask("session-talk", "How many tomato beds fit?");
    const done = await until("the reply", async () => { const r = await hub.row("session-talk"); return r?.lineRole === "assistant" && r.state === "idle" && r; });
    assert.deepEqual([done.line, done.unread, done.projectId], ["Three beds fit there.", true, project.id]);
    await hub.threads.act({action: "unread", sessionId: "session-talk", unread: false});
    await hub.threads.act({action: "rename", sessionId: "session-talk", title: "Beds"});

    const made = await hub.threads.act({action: "copy", sessionId: "session-talk"}), copyId = made.sessionId;
    const copy = made.threads.find(t => t.sessionId === copyId);
    assert.deepEqual([copy.title, copy.line, copy.projectId, copy.unread], ["Beds (copy)", "Three beds fit there.", project.id, false]);
    await hub.threads.act({action: "move", sessionId: copyId, projectId: null});

    await hub.ask(copyId, "And in the sun?");
    await until("the work", async () => (await hub.row(copyId)).state === "working");
    await hub.threads.act({action: "stop", sessionId: copyId});
    const stopped = await until("the stop", async () => { const r = await hub.row(copyId); return r.state === "idle" && r; });
    assert.deepEqual([stopped.line, stopped.unread], ["partial", false], "what was written before the stop is the last message");
    assert.equal((await hub.row("session-talk")).line, "Three beds fit there.", "the original is untouched");
    await hub.threads.act({action: "archive", sessionId: "session-talk", archived: true});

    const header = hub.ctx.sessions.get("session-unused").header, file = hub.ctx.sessionPersistence.locate(header).path;
    await hub.ctx.sessions.flush(hub.ctx.sessions.get("session-unused"));
    assert.deepEqual([...hub.threads.marks.unused], ["session-unused"]);
    await hub.stop(); running.pop();

    hub = await boot([]);
    const list = await until("the facts of the closed copy", async () => { const l = await hub.threads.list(); return !l.partial && l; });
    const talk = list.threads.find(t => t.sessionId === "session-talk"), other = list.threads.find(t => t.sessionId === copyId);
    assert.deepEqual([talk.title, talk.line, talk.state, talk.unread, talk.archived, talk.projectId], ["Beds", "Three beds fit there.", "idle", false, true, project.id]);
    assert.deepEqual([other.title, other.line, other.state, other.projectId], ["Beds (copy)", "partial", "idle", undefined]);
    assert.equal(list.threads.length, 2);
    const found = await hub.threads.list("tomato");
    assert.ok(found.threads.some(t => t.sessionId === "session-talk" && t.snippet), "text search reaches archived chats");
    await hub.threads.act({action: "archive", sessionId: "session-talk", archived: false});
    assert.equal((await hub.row("session-talk")).archived, false);

    await hub.threads.sweep();
    await assert.rejects(stat(file), {code: "ENOENT"});
    await assert.rejects(stat(dirname(file)), {code: "ENOENT"});
    assert.deepEqual((await hub.api.list({}, AbortSignal.timeout(10_000))).items.map(i => i.sessionId).sort(), [copyId, "session-talk"].sort());
  } finally {
    for (const hub of running) await hub.stop();
    assert.ok(root.startsWith(join(tmpdir(), "hub-eval-threads-")));
    await rm(root, {recursive: true, force: true, maxRetries: 5, retryDelay: 100});
  }
});
