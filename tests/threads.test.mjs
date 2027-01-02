import test from "node:test";
import assert from "node:assert/strict";
import {mkdtemp, mkdir, writeFile, readFile, rm, stat} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join, dirname} from "node:path";
import {Readable} from "node:stream";
import {installProjects, ProjectsStore} from "../packages/harness-overlay/src/host/projects.ts";
import {applyThreadFacts, noThreadFacts, threadState, THREAD_FACTS} from "../packages/harness-overlay/src/host/threads.ts";
import {sharedBookmarks} from "../packages/harness-overlay/src/host/bookmarks.ts";
import {channelScope, chatArchiveId, threadDayArchiveId, dayKey} from "../packages/harness-overlay/src/host/channels.ts";

const FUTURE = Date.now() + 60_000;
const user = (text, time = FUTURE) => ({type: "user/message", time, data: {source: {kind: "user"}, content: [{type: "text", text}]}});
const reply = (text, time = FUTURE + 1) => ({type: "assistant/message", time, data: {message: {content: [{type: "text", text}]}}});
const start = {type: "turn/start", data: {turn: 0}};
const end = (reason = {kind: "completed"}, time = FUTURE + 2) => ({type: "turn/end", time, data: {turn: 0, reason}});
const fold = events => events.reduce(applyThreadFacts, noThreadFacts());
const talk = (text = "Plan the beds", answer = "Three beds fit.") => [start, user(text), reply(answer), end()];

/** The parts of the harness this list uses, with invented chats. */
async function harness(t, chats = [], saved) {
  const dir = await mkdtemp(join(tmpdir(), "hub-threads-"));
  t.after(() => rm(dir, {recursive: true, force: true}));
  if (saved) { await mkdir(join(dir, "hub-projects"), {recursive: true}); await writeFile(join(dir, "hub-projects", "projects.json"), JSON.stringify(saved(dir))); }
  const live = new Map(), agents = new Map(), cold = new Map(chats.map(c => [c.id, c])), archived = [], handlers = {}, routes = {}, tools = {};
  const calls = {list: 0, observe: 0, cancel: 0};
  let copies = 0;
  const emit = (name, ...args) => { for (const h of handlers[name] ?? []) h(...args); };
  const open = (id, events = [], extra = {}) => {
    const session = {header: {id, createdAt: Date.now(), ...extra}, events: [...events], snapshotEvents() { return this.events; }};
    live.set(id, session); agents.set(id, {id, session, status: "idle"});
    emit("session/created", session);
    return session;
  };
  const push = (id, event) => { live.get(id).events.push(event); emit("session/event", live.get(id), event); };
  const values = c => ({title: c.title ?? c.events?.findLast?.(e => e.type === "session/title")?.data.title, [THREAD_FACTS]: c.facts === false ? undefined : fold(c.events)});
  const services = {
    sessions: {list: () => [...live.values()], get: id => live.get(id)},
    agents: {get: id => agents.get(id)},
    sessionProjections: {register: () => () => {}, cachedSnapshot: s => ({values: values(s)}), stateOf: s => fold(s.events)},
    sessionQuery: {async observeSession(id) {
      calls.observe++;
      const c = live.get(id) ?? cold.get(id);
      if (!c) throw Object.assign(Error("missing"), {code: "SESSION_QUERY_SESSION_NOT_FOUND"});
      if (c.broken) throw Error("unreadable");
      return {header: c.header ?? {id, createdAt: 1}, inheritedEventCount: 0, events: c.events, [Symbol.dispose]() {}};
    }},
    sessionPersistence: {locate: h => ({path: join(dir, "sessions", h.id, "session.jsonl.zstd")})},
    workspaceRegistry: {get archivedSessionIds() { return archived; }, async archiveSession(id) { archived.push(id); }, async unarchiveSession(id) { archived.splice(archived.indexOf(id), 1); }},
  };
  const sessionController = {
    async list() { calls.list++; return {items: [...cold.values()].map(c => ({sessionId: c.id, updatedAt: c.at ?? 1, running: false, blank: !!c.blank, origin: c.origin, parentSessionId: c.parent, projections: {values: values(c)}}))}; },
    async create({sessionId}) { if (!live.has(sessionId)) open(sessionId); return {sessionId}; },
    async rename({sessionId, title}) { if (!live.has(sessionId)) open(sessionId, cold.get(sessionId).events); push(sessionId, {type: "session/title", data: {title}}); },
    async fork({sessionId}) {
      const from = live.get(sessionId) ?? cold.get(sessionId);
      if (!from.events.some(e => e.type === "turn/end")) throw Error("session has no completed turn to fork from");
      const id = `session-copy-${++copies}`; open(id, from.events, {parentSession: sessionId}); return {sessionId: id};
    },
    async cancel({sessionId}) { calls.cancel++; setTimeout(() => { agents.get(sessionId).status = "idle"; push(sessionId, end({kind: "aborted", reason: {kind: "user"}})); }, 5); },
    async search({query}) { return {items: [...cold.values()].filter(c => JSON.stringify(c.events).includes(query)).map(c => ({sessionId: c.id, snippet: `…${query}…`})), hasMore: false}; },
  };
  const ctx = {
    ...services, get: name => services[name],
    systemPrompt: {section(s) { ctx.section = s; return () => {}; }},
    tools: {register(tool) { tools[tool.name] = tool; return () => {}; }},
    webServer: {register(route) { routes[route.path] = route; return () => {}; }},
    connection: {requestRejection: req => req.headers.authorization === "fixture" ? undefined : 401},
    on(name, handler) { (handlers[name] ??= []).push(handler); return () => {}; },
  };
  const characters = {store: {root: join(dir, "hub-characters")}, host: {sessionController}, bookmarkStorePath: join(dir, "bookmarks.json")};
  const dispose = installProjects(ctx, characters, join(dir, "HUB Projects"));
  t.after(dispose);
  const request = async (path, body, headers = {}) => {
    const req = Object.assign(Readable.from(body ? [Buffer.from(JSON.stringify(body))] : []), {method: body ? "POST" : "GET", headers: {authorization: "fixture", "x-hub-projects": "1", "content-type": "application/json", ...headers}});
    let status, value;
    await routes[path].handler(req, {writeHead(code) { status = code; }, end(s) { value = JSON.parse(s); }});
    return {status, ...value};
  };
  const threads = (body, headers) => request("/api/hub/threads", body, headers);
  await threads();
  return {dir, ctx, live, agents, cold, archived, tools, calls, open, push, emit, store: characters.projects, bookmarks: sharedBookmarks(characters.bookmarkStorePath), threads,
    projects: body => request("/api/hub/projects", body), row: async id => (await threads()).threads.find(x => x.sessionId === id)};
}
const until = async check => { for (const end = Date.now() + 15_000; Date.now() < end;) { const value = await check(); if (value) return value; await new Promise(r => setTimeout(r, 10)); } assert.fail("did not happen in time"); };

test("the last line and the state follow from the chat's own log", () => {
  const done = fold(talk("**Which** beds?", "See [the plan](https://example.com).\n```js\nx\n```"));
  assert.deepEqual([done.line, done.role], ["See the plan .".replace(" .", "."), "assistant"]);
  assert.equal(threadState(done, false), "idle");
  assert.equal(threadState(fold([start, user("Hi")]), true), "working");
  assert.equal(threadState(fold([start, user("Hi")]), false), "failed", "a turn that broke off");
  assert.equal(threadState(fold([start, user("Hi"), end({kind: "error", error: {}})]), false), "failed");
  assert.equal(threadState(fold([start, user("Hi"), end({kind: "interrupted"})]), false), "failed");
  assert.equal(threadState(fold([start, user("Hi"), end({kind: "aborted", reason: {kind: "user"}})]), false), "idle");
  assert.equal(threadState(fold([start, {type: "approval/asked", data: {id: "a"}}]), true), "waiting");
  assert.equal(threadState(fold([start, {type: "approval/asked", data: {id: "a"}}, {type: "approval/decided", data: {id: "a"}}]), true), "working");
  const asked = [start, user("Book it"), {type: "tool/call", data: {name: "hub_ask_choice"}}, reply("Which day?"), end()];
  assert.equal(threadState(fold(asked), false), "waiting");
  assert.equal(threadState(fold([...asked, user("Friday"), start, end()]), false), "idle");
  const state = noThreadFacts();
  assert.equal(applyThreadFacts(state, {type: "assistant/chunk", data: {}}), state, "streaming costs nothing");
});

test("the list shows every chat a person can open, newest first, and nothing else", async t => {
  const h = await harness(t, [
    {id: "session-old", title: "Old", at: 5, events: [start, user("a", 5), reply("b", 6), end(undefined, 7)]},
    {id: "session-new", title: "New", at: FUTURE, events: talk()},
    {id: "session-blank", events: [], blank: true}, {id: "session-helper", origin: "subagent", events: talk()}, {id: "hub-goal-1", events: talk()},
  ]);
  const list = await h.threads();
  assert.deepEqual(list.threads.map(x => x.sessionId), ["session-new", "session-old"]);
  const [fresh, old] = list.threads;
  assert.equal(fresh.updatedAt, FUTURE + 2);
  assert.deepEqual([fresh.title, fresh.line, fresh.lineRole, fresh.state, fresh.unread, fresh.pinned, fresh.archived, "projectId" in fresh], ["New", "Three beds fit.", "assistant", "idle", true, false, false, false]);
  assert.equal(old.unread, false, "finished before this version started: read");
  const denied = await h.threads(undefined, {authorization: "none"});
  assert.equal(denied.status, 401);
});

test("a failed turn counts until the chat was opened, and an old one not at all", async t => {
  const now = Date.now(), broke = at => [start, user("Go on", at)], failed = at => [start, user("Go on", at), end({kind: "error", error: {}}, at + 1)];
  const h = await harness(t, [
    {id: "session-before", title: "Before", at: 5, events: failed(5)}, {id: "session-broken", title: "Broken", at: 6, events: broke(6)},
    {id: "session-now", title: "Now", at: now + 60_000, events: failed(now + 60_000)},
  ]);
  const state = async id => (await h.row(id)).state;
  assert.deepEqual([await state("session-before"), await state("session-broken"), await state("session-now")], ["idle", "idle", "failed"]);
});

test("hundreds of chats are read once; later requests look only at the open ones", async t => {
  const h = await harness(t, Array.from({length: 600}, (_, n) => ({id: `session-${n}`, title: `Chat ${n}`, at: n + 1, events: talk()})));
  h.open("session-live", talk("Now"));
  const began = performance.now();
  for (let n = 0; n < 10; n++) assert.equal((await h.threads()).threads.length, 601);
  assert.ok(performance.now() - began < 2_000);
  assert.deepEqual([h.calls.list, h.calls.observe], [1, 0]);
  h.push("session-live", reply("Changed."));
  assert.equal((await h.row("session-live")).line, "Changed.");
  h.emit("session/disposed", h.live.get("session-live")); h.live.delete("session-live"); h.agents.delete("session-live");
  assert.equal((await h.row("session-live")).line, "Changed.", "still listed after it was closed");
  assert.equal(h.calls.list, 1);
});

test("chats from before this list get their facts in the background; an unreadable one does not stop it", async t => {
  const h = await harness(t, [{id: "session-a", title: "A", facts: false, events: talk()}, {id: "session-b", title: "B", facts: false, broken: true, events: talk()}, {id: "session-empty", title: "E", facts: false, events: [{type: "sandbox/policy", data: {}}]}]);
  const list = await until(async () => { const l = await h.threads(); return !l.partial && l; });
  assert.equal(list.threads.find(x => x.sessionId === "session-a").line, "Three beds fit.");
  assert.equal(list.threads.find(x => x.sessionId === "session-b").title, "B");
  assert.ok(!list.threads.some(x => x.sessionId === "session-empty"), "it turned out to be unused");
  assert.equal(h.calls.observe, 3);
});

test("rename, pin, read, archive and stop", async t => {
  const h = await harness(t, [{id: "session-a", title: "A", events: talk()}]);
  const act = async body => (await h.threads({sessionId: "session-a", ...body})).threads.find(x => x.sessionId === "session-a");
  assert.equal((await act({action: "rename", title: " Garden  plan "})).title, "Garden plan");
  assert.equal((await act({action: "pin", pinned: true})).pinned, true);
  assert.deepEqual((await h.bookmarks.read()).sessionIds, ["session-a"], "the same pins as before");
  assert.equal((await act({action: "pin", pinned: false})).pinned, false);
  // The reply ends in the future of this test, so only an unread mark is certain here.
  assert.equal((await act({action: "unread", unread: true})).unread, true);
  assert.equal((await act({action: "archive", archived: true})).archived, true);
  assert.equal((await act({action: "archive", archived: false})).archived, false);
  h.agents.get("session-a").status = "running"; h.push("session-a", start);
  assert.equal((await h.row("session-a")).state, "working");
  assert.equal((await act({action: "stop"})).state, "idle");
  await act({action: "stop"});
  assert.equal(h.calls.cancel, 1, "nothing to stop the second time");
  assert.equal((await h.threads({action: "rename", sessionId: "session-a", title: " "})).status, 409);
  assert.equal((await h.threads({action: "pin", sessionId: "session-gone", pinned: true})).status, 409);
  assert.equal((await h.threads({action: "erase", sessionId: "session-a"})).status, 409);
});

test("a chat is unread from the end of a reply until it is opened, also after a restart", async t => {
  const h = await harness(t, []);
  const {marks} = await import("../packages/harness-overlay/src/host/threads.ts").then(m => ({marks: new m.ThreadMarks(join(h.dir, "marks.json"))}));
  await marks.load(100);
  const at = time => fold([start, user("a", time - 1), reply("b", time), end(undefined, time)]);
  assert.equal(marks.isUnread("s", at(90)), false);
  assert.equal(marks.isUnread("s", at(110)), true);
  await marks.mark("s", false, 120);
  assert.equal(marks.isUnread("s", at(110)), false);
  assert.equal(marks.isUnread("s", at(130)), true);
  const again = new marks.constructor(marks.file);
  await again.load(999);
  assert.deepEqual([again.since, again.isUnread("s", at(110)), again.isUnread("s", at(130))], [100, false, true]);
});

test("only the user closes work; new words open it again, and a restart keeps both", async t => {
  const h = await harness(t, [{id: "session-a", title: "A", events: talk(), at: FUTURE}, {id: "session-old", title: "Old", events: [start, user("x", 5), reply("y", 6), end(undefined, 7)], at: 7}]);
  const p = (await h.projects({action: "create", name: "Garden"})).projects[0];
  for (const sessionId of ["session-a", "session-old"]) await h.projects({action: "add", id: p.id, sessionId});
  assert.equal((await h.row("session-a")).resolved, false, "finished is not closed");
  assert.equal((await h.row("session-old")).resolved, true, "what ended before this existed does not wait for a tap");
  const act = async resolved => (await h.threads({action: "resolve", sessionId: "session-a", resolved})).threads.find(x => x.sessionId === "session-a");
  assert.equal((await act(true)).resolved, true);
  assert.equal((await act(false)).resolved, false);
  await act(true);
  h.open("session-a", talk()); h.push("session-a", user("One more thing")); h.push("session-a", start);
  await until(async () => (await h.row("session-a")).resolved === false);
  h.agents.get("session-a").status = "running";
  h.push("session-a", {type: "tool/call", data: {callId: "c1", name: "hub_web_search"}});
  assert.equal((await h.row("session-a")).doing, "hub_web_search");
  assert.equal((await h.threads({action: "resolve", sessionId: "session-a", resolved: true})).status, 409, "not while it works");
  const {ThreadMarks} = await import("../packages/harness-overlay/src/host/threads.ts"), file = join(h.dir, "closed.json");
  const first = new ThreadMarks(file); await first.load(100); await first.resolve("s", true); await first.resolve("r", false);
  const again = new ThreadMarks(file); await again.load(900);
  assert.deepEqual([again.isResolved("s", 500), again.isResolved("r", 50), again.isResolved("new", 50), again.isResolved("new", 150)], [true, false, true, false]);
});

test("a project holds many threads; new ones know it from the first message", async t => {
  const h = await harness(t, [{id: "session-a", title: "A", events: talk()}]);
  const p = (await h.projects({action: "create", name: "Garden", instructions: "Metric units only."})).projects[0];
  h.open("session-new");
  const added = await h.projects({action: "add", id: p.id, sessionId: "session-new"});
  assert.deepEqual(added.projects[0].sessionIds, [], "nothing is saved for an unused thread");
  assert.equal(await h.row("session-new"), undefined);
  assert.ok(h.ctx.section.text({scope: {id: "session-new", session: h.live.get("session-new")}}).includes("Metric units only"));
  h.push("session-new", user("How far apart?")); h.push("session-new", start);
  await until(() => h.store.snapshot().projects[0].sessionIds.includes("session-new"));
  assert.equal((await h.row("session-new")).projectId, p.id);
  const moved = await h.threads({action: "move", sessionId: "session-a", projectId: p.id});
  assert.equal(moved.threads.filter(x => x.projectId === p.id).length, 2);
  assert.equal((await h.threads({action: "move", sessionId: "session-a", projectId: null})).threads.find(x => x.sessionId === "session-a").projectId, undefined);
  assert.equal((await h.threads({action: "move", sessionId: "session-a", projectId: "missing"})).status, 409);
});

test("saved projects load unchanged: ongoing threads are ordinary rows, and moving one keeps its archive", async t => {
  const since = Date.now() - 86_400_000;
  const old = dir => ({revision: 7, main: {threadSessionId: "session-main", threadStartedAt: since}, projects: [
    {id: "p1", name: "Work", folder: join(dir, "Work"), instructions: "", sessionIds: ["session-x"], createdAt: 1, updatedAt: 1, threadSessionId: "session-t", threadStartedAt: since},
    {id: "p2", name: "Home", folder: join(dir, "Home"), instructions: "", sessionIds: [], createdAt: 1, updatedAt: 1}]});
  const h = await harness(t, ["session-main", "session-t", "session-x"].map(id => ({id, title: id, events: talk()})), old);
  const before = JSON.parse(await readFile(h.store.file, "utf8"));
  assert.deepEqual(before, old(h.dir), "reading changes nothing");
  const list = await h.threads();
  assert.equal(list.revision, 7);
  assert.deepEqual(Object.fromEntries(list.threads.map(x => [x.sessionId, x.projectId])), {"session-main": undefined, "session-t": "p1", "session-x": "p1"});
  assert.equal((await h.threads({action: "archive", sessionId: "session-main", archived: true})).status, 409);
  assert.equal((await h.threads({action: "move", sessionId: "session-main", projectId: "p1"})).status, 409);
  await h.threads({action: "archive", sessionId: "session-t", archived: true});
  assert.equal(h.store.threadOf("session-t"), "p1", "undo puts it back exactly");
  await h.threads({action: "move", sessionId: "session-t", projectId: "p2"});
  assert.equal(h.store.threadOf("session-t"), undefined);
  assert.equal(h.store.dayThreadOf("session-t"), "p2");
  const scope = channelScope(h.store, "session-t");
  assert.ok(scope.has(threadDayArchiveId("session-t", dayKey(since))) && scope.has(chatArchiveId("session-t")));
  assert.ok(!channelScope(h.store, "session-x").has(threadDayArchiveId("session-t", dayKey(since))));
  const again = new ProjectsStore(h.store.file, h.store.root); await again.load();
  assert.equal(again.dayThreadOf("session-t"), "p2");
});

test("a copy leaves the original alone, stays in its project and does not follow it later", async t => {
  const h = await harness(t, [{id: "session-a", title: "Beds", events: talk()}, {id: "session-open", title: "Open", events: [start, user("Hi")]}]);
  const p = (await h.projects({action: "create", name: "Garden"})).projects[0];
  await h.threads({action: "move", sessionId: "session-a", projectId: p.id});
  const made = await h.threads({action: "copy", sessionId: "session-a"});
  const copy = made.threads.find(x => x.sessionId === made.sessionId);
  assert.deepEqual([copy.title, copy.projectId], ["Beds (copy)", p.id]);
  assert.equal((await h.row("session-a")).title, "Beds");
  await h.threads({action: "move", sessionId: made.sessionId, projectId: null});
  assert.equal((await h.row(made.sessionId)).projectId, undefined, "the original is still in the project");
  const early = await h.threads({action: "copy", sessionId: "session-open"});
  assert.equal(early.detail, "This chat has no finished reply to continue from yet.");
});

test("search finds titles and text; without a text index it says so", async t => {
  const h = await harness(t, [{id: "session-a", title: "Tomato beds", events: talk()}, {id: "session-b", title: "Trip", events: talk("tomato soup in Lisbon")}, {id: "session-c", title: "Other", events: talk()}]);
  const find = q => h.threads(undefined, {"x-hub-thread-query": encodeURIComponent(q)});
  const found = await find("tomato");
  assert.deepEqual(found.threads.map(x => x.sessionId).sort(), ["session-a", "session-b"]);
  assert.equal(found.threads.find(x => x.sessionId === "session-b").snippet, "…tomato…");
  assert.equal(found.textSearch, undefined);
  h.ctx.sessionController = undefined;
  assert.equal((await find("x".repeat(121))).status, 400);
});

test("an unused chat leaves nothing behind, in lists or on disk", async t => {
  const h = await harness(t, [{id: "session-kept", events: talk()}]);
  h.open("session-unused"); h.open("session-used");
  const p = (await h.projects({action: "create", name: "Garden"})).projects[0];
  await h.store.change({action: "add", id: p.id, sessionId: "session-unused"});
  const marksFile = join(h.dir, "hub-projects", "threads.json"), saved = async () => JSON.parse(await readFile(marksFile, "utf8"));
  await until(async () => (await saved()).unused.length === 2);
  h.push("session-used", user("Hello"));
  await until(async () => (await saved()).unused.join() === "session-unused");
  assert.equal((await h.threads({action: "discard", sessionId: "session-used"})).status, 409);
  await h.threads({action: "discard", sessionId: "session-unused"});
  assert.deepEqual(h.store.snapshot().projects[0].sessionIds, []);
  // The next start of HUB: the chats are closed files now.
  const file = id => join(h.dir, "sessions", id, "session.jsonl.zstd");
  for (const id of ["session-unused", "session-used", "session-kept"]) { await mkdir(dirname(file(id)), {recursive: true}); await writeFile(file(id), "log"); }
  const {installThreads} = await import("../packages/harness-overlay/src/host/threads.ts");
  h.cold.set("session-unused", {id: "session-unused", events: []});
  h.cold.set("session-used", {id: "session-used", events: [user("Hello")]});
  h.live.clear(); h.agents.clear();
  await writeFile(marksFile, JSON.stringify({...await saved(), unused: ["session-unused", "session-used"]}));
  const next = installThreads(h.ctx, {host: {sessionController: h.ctx.sessionController ?? {async list() { return {items: []}; }}}, bookmarkStorePath: join(h.dir, "bookmarks.json")}, h.store, Promise.resolve());
  await next.sweep(); next.dispose();
  await assert.rejects(stat(dirname(file("session-unused"))), {code: "ENOENT"});
  assert.ok(await stat(file("session-used")), "a chat with a message always stays");
  assert.ok(await stat(file("session-kept")));
  assert.deepEqual((await saved()).unused, []);
});

test("projects can be pinned, archived and put in the user's order", async t => {
  const h = await harness(t, []);
  for (const name of ["C", "B", "A"]) await h.projects({action: "create", name});
  const ids = Object.fromEntries(h.store.snapshot().projects.map(p => [p.name, p.id]));
  const names = answer => answer.projects.map(p => p.name).join("");
  assert.equal(names(await h.projects({action: "order", ids: [ids.C, ids.A]})), "CAB");
  assert.equal((await h.projects({action: "pin", id: ids.B, pinned: true})).projects[2].pinned, true);
  assert.equal((await h.projects({action: "archive", id: ids.B, archived: true})).projects[2].archived, true);
  const back = await h.projects({action: "archive", id: ids.B, archived: false});
  assert.ok(!("archived" in back.projects[2]) && back.projects[2].pinned);
  assert.equal((await h.projects({action: "forget", sessionId: "session-a"})).status, 409, "only HUB itself uses this");
});

test("the assistant can do the same when the user asks", async t => {
  const h = await harness(t, [{id: "session-a", title: "Beds", events: talk()}]);
  const exec = {agent: {session: {header: {id: "session-me"}, snapshotEvents: () => [user("Please")]}}};
  const chat = args => h.tools.hub_chat_manage.execute({sessionId: "session-a", ...args}, exec);
  await chat({action: "pin"}); await chat({action: "archive"});
  let row = await h.row("session-a");
  assert.deepEqual([row.pinned, row.archived], [true, true]);
  await chat({action: "restore"}); await chat({action: "unpin"});
  row = await h.row("session-a");
  assert.deepEqual([row.pinned, row.archived], [false, false]);
  const copy = await chat({action: "copy", title: "Beds, second try"});
  assert.equal((await h.row(copy.sessionId)).title, "Beds, second try");
  await assert.rejects(chat({action: "delete"}), /Unknown action/);
  await h.tools.hub_projects.execute({action: "create", name: "Garden"}, exec);
  await h.tools.hub_projects.execute({action: "archive", project: "Garden"}, exec);
  assert.equal((await h.tools.hub_projects.execute({action: "list"}, exec)).projects[0].archived, true);
});
