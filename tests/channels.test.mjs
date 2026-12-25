import test from "node:test";
import assert from "node:assert/strict";
import {mkdtemp, mkdir, writeFile, readFile, rm, symlink} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {ProjectsStore, installProjects, MAIN_CHANNEL} from "../packages/harness-overlay/src/host/projects.ts";
import {
  dayKey, threadDayRecords, threadDayArchiveId, chatArchiveId, channelScope, listChannelFiles, readChannelFile,
  keepAttachment, createThreadOpener, createBackgroundDelivery, finishedTurnText, threadPrompt, THREAD_STATE_FILE,
} from "../packages/harness-overlay/src/host/channels.ts";
import {KnowledgeStore, digest} from "../packages/harness-overlay/src/host/knowledge-store.ts";

const fresh = async t => {
  const dir = await mkdtemp(join(tmpdir(), "hub-channels-"));
  t.after(() => rm(dir, {recursive: true, force: true}));
  const store = new ProjectsStore(join(dir, "state", "projects.json"), join(dir, "HUB Projects"));
  await store.load();
  return {dir, store};
};

test("sub-channels live inside their parent's folder, nest three deep and move up when the parent goes", async t => {
  const {dir, store} = await fresh(t);
  const work = (await store.change({action: "create", name: "Work"})).projects[0];
  const client = (await store.change({action: "create", name: "Client A", parentId: work.id})).projects[0];
  assert.equal(client.parentId, work.id);
  assert.equal(client.folder, join(work.folder, "Client A"));
  const deep = (await store.change({action: "create", name: "Launch", parentId: client.id})).projects[0];
  await assert.rejects(store.change({action: "create", name: "Too deep", parentId: deep.id}), /at most 3 levels/);
  assert.deepEqual(store.subtree(work.id).map(p => p.name), ["Work", "Client A", "Launch"]);
  assert.deepEqual(store.lineage(deep.id), [deep.id, client.id, work.id]);
  await store.change({action: "remove", id: client.id});
  assert.equal(store.snapshot().projects.find(p => p.id === deep.id).parentId, work.id);
  // Main keeps its own folder; a channel called Main does not take it.
  const named = (await store.change({action: "create", name: "Main"})).projects[0];
  assert.equal(store.mainFolder(), join(dir, "HUB Projects", "Main"));
  assert.notEqual(named.folder, store.mainFolder());
});

test("each channel's thread opens once, even when asked twice at the same moment", async t => {
  const {store} = await fresh(t);
  const created = [];
  const open = createThreadOpener(store, () => ({async create({sessionId}) { created.push(sessionId); await new Promise(r => setTimeout(r, 5)); return {sessionId}; }}));
  const [a, b] = await Promise.all([open(MAIN_CHANNEL), open(MAIN_CHANNEL)]);
  assert.equal(a, b);
  assert.equal(created.length, 1);
  assert.equal(store.threadOf(a), MAIN_CHANNEL);
  assert.equal(store.channelOf(a), MAIN_CHANNEL);
  const garden = (await store.change({action: "create", name: "Garden"})).projects[0];
  const thread = await open(garden.id);
  assert.equal(store.threadOf(thread), garden.id);
  assert.equal(store.projectFor(thread).id, garden.id);
  assert.equal(await open(garden.id), thread);
  await assert.rejects(store.change({action: "add", id: garden.id, sessionId: a}), /stays in its channel/);
  await assert.rejects(open("missing"), /no longer exists/);
});

test("a thread sees its channel, folder and state note, and keeps the note current through its tool", async t => {
  const dir = await mkdtemp(join(tmpdir(), "hub-channels-install-"));
  t.after(() => rm(dir, {recursive: true, force: true}));
  let section; const tools = {}, routes = {};
  const ctx = {
    systemPrompt: {section(s) { section = s; return () => {}; }},
    tools: {register(tool) { tools[tool.name] = tool; return () => {}; }},
    webServer: {register(route) { routes[route.path] = route; return () => {}; }},
    connection: {requestRejection() { return undefined; }},
  };
  const characters = {store: {root: join(dir, "hub-characters")}, host: {sessionController: {async create({sessionId}) { return {sessionId}; }}}};
  const dispose = installProjects(ctx, characters, join(dir, "HUB Projects"));
  const store = characters.projects;
  await store.load();
  const trip = (await store.change({action: "create", name: "Trip"})).projects[0];
  const thread = await createThreadOpener(store, () => characters.host.sessionController)(trip.id);
  assert.match(section.text({scope: {id: thread, session: {header: {id: thread}}}}), /ongoing thread of the user's "Trip" channel/);
  await tools.hub_thread_state.execute({action: "replace", content: "Focus: hotel in Lisbon.\nOpen: train tickets."}, {agent: {session: {header: {id: thread}}}});
  assert.ok((await readFile(join(trip.folder, THREAD_STATE_FILE), "utf8")).includes("hotel in Lisbon"), "the note is saved in the project's folder");
  assert.match(section.text({scope: {id: thread, session: {header: {id: thread}}}}), /Open: train tickets/);
  await assert.rejects(tools.hub_thread_state.execute({action: "read"}, {agent: {session: {header: {id: "session-old"}}}}), /not a channel's thread/);
  assert.ok(routes["/api/hub/channel-files"], "the phone can list channel files");
  assert.doesNotMatch(threadPrompt("Main", "C:/x", ""), /undefined/);
  await dispose();
});

test("a channel lists its own and its sub-channels' files, and opens none outside its folder", async t => {
  const {dir, store} = await fresh(t);
  const work = (await store.change({action: "create", name: "Work"})).projects[0];
  const client = (await store.change({action: "create", name: "Client", parentId: work.id})).projects[0];
  await writeFile(join(work.folder, "plan.md"), "plan");
  await writeFile(join(client.folder, "brief.pdf"), "brief");
  // A folder link (a junction on Windows, which needs no special rights there).
  await mkdir(join(dir, "outside"), {recursive: true});
  await writeFile(join(dir, "outside", "secret.txt"), "no");
  await symlink(join(dir, "outside"), join(work.folder, "link"), "junction");
  const files = await listChannelFiles(store, work.id);
  assert.deepEqual(files.map(f => f.path).sort(), ["Client/brief.pdf", "plan.md"]);
  assert.equal(files.find(f => f.name === "brief.pdf").channelId, client.id);
  assert.deepEqual((await listChannelFiles(store, client.id)).map(f => f.path), ["brief.pdf"]);
  const opened = await readChannelFile(store, work.id, "Client/brief.pdf");
  assert.equal(Buffer.from(opened.data, "base64").toString(), "brief");
  await assert.rejects(readChannelFile(store, work.id, "../secret.txt"), /in this channel/);
  await assert.rejects(readChannelFile(store, work.id, "link/secret.txt"), /in this channel/);
  // A file attached in a channel's chat is kept with that channel; others go to Main.
  await store.change({action: "add", id: client.id, sessionId: "session-client"});
  await keepAttachment(store, "session-client", "photo.png", Buffer.from("a"));
  await keepAttachment(store, "session-client", "photo.png", Buffer.from("b"));
  // The same file sent again is not stored twice, whichever copy it matches.
  assert.equal(await keepAttachment(store, "session-client", "photo.png", Buffer.from("a")), join(client.folder, "Attachments", "photo.png"));
  assert.equal(await keepAttachment(store, "session-client", "photo.png", Buffer.from("b")), join(client.folder, "Attachments", "photo (2).png"));
  await keepAttachment(store, "session-loose", "note.txt", Buffer.from("c"));
  assert.equal(await readFile(join(client.folder, "Attachments", "photo (2).png"), "utf8"), "b");
  assert.equal(await readFile(join(store.mainFolder(), "Attachments", "note.txt"), "utf8"), "c");
  await mkdir(store.mainFolder(), {recursive: true});
  assert.ok((await listChannelFiles(store, MAIN_CHANNEL)).some(f => f.path === "Attachments/note.txt"));
});

test("work started from a thread reports back into that thread once, as a result and not a request", async t => {
  const {store} = await fresh(t);
  const thread = await createThreadOpener(store, () => ({async create({sessionId}) { return {sessionId}; }}))(MAIN_CHANNEL);
  const followups = [];
  const delivery = createBackgroundDelivery(store, {async agent(id) { return id === thread ? {followup(m) { followups.push(m); }} : undefined; }, message: text => ({text})});
  delivery.track("session-bg", thread, "Compare three flights to Lisbon.");
  const events = [{type: "turn/start"}, {type: "assistant/message", data: {message: {content: [{type: "text", text: "TAP at 9:10 is cheapest."}]}}}, {type: "turn/end"}];
  assert.equal(finishedTurnText(events), "TAP at 9:10 is cheapest.");
  assert.equal(await delivery.finished("session-other", events), false);
  assert.equal(await delivery.finished("session-bg", events), true);
  assert.equal(await delivery.finished("session-bg", events), false, "only once");
  await delivery.settled();
  assert.equal(followups.length, 1);
  assert.match(followups[0].text, /not a new request/);
  assert.match(followups[0].text, /TAP at 9:10 is cheapest/);
  assert.match(followups[0].text, /Compare three flights/);
});

test("a thread that got more work while it was busy reports both pieces", async t => {
  const {store} = await fresh(t), followups = [];
  const thread = await createThreadOpener(store, () => ({async create({sessionId}) { return {sessionId}; }}))(MAIN_CHANNEL);
  const delivery = createBackgroundDelivery(store, {async agent() { return {followup(m) { followups.push(m.text); }}; }, message: text => ({text})});
  const said = text => [{type: "turn/start"}, {type: "assistant/message", data: {message: {content: [{type: "text", text}]}}}, {type: "turn/end"}];
  delivery.track("session-bg", thread, "Draw a box."); delivery.track("session-bg", thread, "Make it red.");
  await delivery.finished("session-bg", said("The box is drawn.")); await delivery.finished("session-bg", said("It is red now."));
  assert.equal(await delivery.finished("session-bg", said("Later.")), false);
  await delivery.settled();
  assert.equal(followups.length, 2);
  assert.match(followups[1], /It is red now/);
});

test("background work that failed, or broke off in a restart, is still reported to its thread", async t => {
  const {store} = await fresh(t);
  const thread = await createThreadOpener(store, () => ({async create({sessionId}) { return {sessionId}; }}))(MAIN_CHANNEL);
  const followups = [], past = {
    "session-failed": [{type: "turn/start"}, {type: "turn/end", data: {reason: {kind: "error", error: {code: "subscription-limit", message: "limit"}}}}],
    "session-broken": [{type: "turn/start"}, {type: "assistant/message", data: {message: {content: [{type: "text", text: "Halfway: two flights found."}]}}}],
  };
  const ports = {async agent() { return {followup(m) { followups.push(m.text); }}; }, message: text => ({text}), async past(id) { return {events: past[id], running: false}; }};
  const before = createBackgroundDelivery(store, ports);
  before.track("session-failed", thread, "Compare flights."); before.track("session-broken", thread, "Find a hotel.");
  await before.settled();
  const after = createBackgroundDelivery(store, ports);
  await after.recover(); await after.settled();
  assert.equal(followups.length, 2);
  assert.match(followups[0], /stopped before it was finished: The plan of this model is used up/);
  assert.match(followups[1], /HUB restarted while it was working/);
  const again = createBackgroundDelivery(store, ports);
  await again.recover();
  assert.equal(followups.length, 2, "reported once");
});

test("hub_new_chat from a thread starts background work that is tracked back to the thread", async t => {
  const dir = await mkdtemp(join(tmpdir(), "hub-channels-bg-"));
  t.after(() => rm(dir, {recursive: true, force: true}));
  const tools = {}, prompts = [], renamed = [];
  const sessionController = {async rename(r) { renamed.push(r); }, async create({sessionId}) { return {sessionId}; }, async prompt(r) { prompts.push(r); return {accepted: true}; }};
  const ctx = {systemPrompt: {section() { return () => {}; }}, tools: {register(t) { tools[t.name] = t; return () => {}; }}, webServer: {register() { return () => {}; }}, connection: {requestRejection() {}}};
  const characters = {store: {root: join(dir, "c")}, host: {sessionController}};
  installProjects(ctx, characters, join(dir, "HUB Projects"));
  await characters.projects.load();
  const thread = await createThreadOpener(characters.projects, () => sessionController)(MAIN_CHANNEL);
  const exec = {agent: {session: {header: {id: thread}, snapshotEvents: () => [{type: "user/message", data: {source: {kind: "user"}}}]}}};
  const result = await tools.hub_new_chat.execute({message: "Research standing desks under 400 EUR."}, exec);
  assert.equal(result.background, true);
  // The work itself never hands its work on, and a memory note does not hide who asked.
  await assert.rejects(tools.hub_new_chat.execute({message: "More."}, {agent: {session: {header: {id: result.sessionId}, snapshotEvents: () => [{type: "user/message", data: {source: {kind: "user"}}}]}}}), /Do it here/);
  exec.agent.session.snapshotEvents = () => [{type: "user/message", data: {source: {kind: "user"}}}, {type: "user/message", data: {source: {kind: "plugin", plugin: "hub-memory"}}}];
  assert.equal((await tools.hub_new_chat.execute({message: "Compare desk lamps.", title: "Desk\n lamps"}, exec)).title, "Desk lamps");
  await new Promise(resolve => setTimeout(resolve, 100));
  assert.match(prompts[0].content[0].text, /passed back to that chat/);
  assert.deepEqual(renamed, [{sessionId: prompts[1].sessionId, title: "Desk lamps"}]);
});

test("a thread's archive is one record per day; a channel's recall scope covers its chats, threads and sub-channels", async t => {
  const {store} = await fresh(t);
  const day1 = new Date(2026, 11, 10, 22, 0).getTime(), day2 = new Date(2026, 11, 11, 9, 0).getTime();
  const record = {id: "conversation-x", externalId: "s", title: "t", channel: "pwa", createdAt: day1, updatedAt: day2,
    messages: [{id: "1", role: "user", text: "a", at: day1}, {id: "2", role: "assistant", text: "b", at: day1 + 60_000}, {id: "3", role: "user", text: "c", at: day2}]};
  const days = threadDayRecords(record, "session-thread", "Main");
  assert.deepEqual(days.map(d => [d.day, d.messages.length]), [[dayKey(day1), 2], [dayKey(day2), 1]]);
  assert.equal(days[1].id, threadDayArchiveId("session-thread", dayKey(day2)));
  assert.match(days[0].id, /^conversation-[a-f0-9]{32}$/);
  assert.equal(days[0].title, `Main · ${dayKey(day1)}`);

  const opener = createThreadOpener(store, () => ({async create({sessionId}) { return {sessionId}; }}));
  const work = (await store.change({action: "create", name: "Work"})).projects[0];
  const sub = (await store.change({action: "create", name: "Sub", parentId: work.id})).projects[0];
  await store.change({action: "add", id: sub.id, sessionId: "session-sub-old"});
  const workThread = await opener(work.id), mainThread = await opener(MAIN_CHANNEL);
  const scope = channelScope(store, workThread);
  assert.equal(scope.name, "Work");
  assert.ok(scope.has(chatArchiveId("session-sub-old")), "sub-channel chats count for the parent");
  assert.ok(scope.has(threadDayArchiveId(workThread, dayKey(Date.now()))));
  assert.ok(!scope.has(chatArchiveId("session-loose")));
  const main = channelScope(store, mainThread);
  assert.ok(main.has(chatArchiveId("session-loose")), "chats in no project belong to Main");
  assert.ok(main.has(threadDayArchiveId(mainThread, dayKey(Date.now()))));
  assert.ok(!main.has(chatArchiveId("session-sub-old")));
});

test("recall puts the asking channel's records first and still finds the rest", async t => {
  const root = await mkdtemp(join(tmpdir(), "hub-channel-recall-"));
  t.after(() => rm(root, {recursive: true, force: true}));
  const store = new KnowledgeStore(join(root, "vault"), join(root, "state"));
  await store.initialize();
  const at = 1791900000000;
  const chat = (session, words) => ({id: "conversation-" + digest("hub:" + session).slice(0, 32), externalId: session, sessionId: session, title: words, channel: "pwa", createdAt: at, updatedAt: at, messages: [{id: "u", role: "user", text: `Balcony tomato watering ${words}`, at}]});
  const other = chat("session-other", "schedule from the other channel"), mine = chat("session-mine", "schedule for this channel");
  await store.archive.put(other);
  await store.archive.put(mine);
  const plain = (await store.recall("balcony tomato watering schedule")).map(r => r.note.id);
  assert.ok(plain.includes(other.id) && plain.includes(mine.id));
  const scoped = await store.recall("balcony tomato watering schedule", "", undefined, {has: id => id === mine.id});
  assert.equal(scoped[0].note.id, mine.id);
  assert.equal(scoped[0].thisChannel, true);
  assert.ok(scoped.some(r => r.note.id === other.id && !r.thisChannel), "other channels still follow");
});
