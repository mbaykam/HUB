import test from "node:test";
import assert from "node:assert/strict";
import {mkdtemp, readFile, stat} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {ProjectsStore, folderName, projectPrompt, installProjects, createThreadStarter, editedNote, relatedLines, NOTE_FILE} from "../packages/harness-overlay/src/host/projects.ts";

const fresh = async () => {
  const dir = await mkdtemp(join(tmpdir(), "hub-projects-"));
  const store = new ProjectsStore(join(dir, "state", "projects.json"), join(dir, "HUB Projects"));
  await store.load();
  return {dir, store};
};

test("creating a project makes its folder and an empty note, with no folder picking", async () => {
  const {dir, store} = await fresh();
  const snap = await store.change({action: "create", name: "  Thesis:  draft?  "});
  const project = snap.projects[0];
  assert.equal(project.name, "Thesis: draft?");
  assert.equal(project.folder, join(dir, "HUB Projects", "Thesis draft"));
  assert.ok((await stat(project.folder)).isDirectory());
  assert.equal(await readFile(join(project.folder, NOTE_FILE), "utf8"), "# Thesis: draft?\n\n");
  const twin = (await store.change({action: "create", name: "Thesis draft"})).projects[0];
  assert.equal(twin.folder, join(dir, "HUB Projects", "Thesis draft (2)"));
});

test("a chat belongs to one project; moving it takes it out of the other", async () => {
  const {store} = await fresh();
  const a = (await store.change({action: "create", name: "A"})).projects[0];
  const b = (await store.change({action: "create", name: "B"})).projects[0];
  await store.change({action: "add", id: a.id, sessionId: "session-1"});
  let snap = await store.change({action: "add", id: b.id, sessionId: "session-1"});
  assert.deepEqual(snap.projects.find(p => p.id === a.id).sessionIds, []);
  assert.deepEqual(snap.projects.find(p => p.id === b.id).sessionIds, ["session-1"]);
  assert.equal(store.projectFor("session-1").id, b.id);
  snap = await store.change({action: "detach", sessionId: "session-1"});
  assert.equal(store.projectFor("session-1"), undefined);
});

test("removing a project keeps its folder and note; state survives a reload", async () => {
  const {dir, store} = await fresh();
  const p = (await store.change({action: "create", name: "Garden", instructions: "Answer in Turkish."})).projects[0];
  await store.change({action: "note", id: p.id, content: "# Garden\n\nTomatoes on the balcony."});
  const again = new ProjectsStore(join(dir, "state", "projects.json"), join(dir, "HUB Projects"));
  await again.load();
  assert.equal(again.snapshot().projects[0].instructions, "Answer in Turkish.");
  assert.equal(again.readNoteNow(again.snapshot().projects[0]), "# Garden\n\nTomatoes on the balcony.");
  await store.change({action: "remove", id: p.id});
  assert.equal(store.snapshot().projects.length, 0);
  assert.ok((await stat(join(p.folder, NOTE_FILE))).isFile());
  await assert.rejects(store.change({action: "rename", id: p.id, name: "x"}), /no longer exists/);
});

test("names are validated and folder names are safe on Windows", async () => {
  const {store} = await fresh();
  await assert.rejects(store.change({action: "create", name: "   "}), /Give the project a name/);
  assert.equal(folderName("con"), "Project con");
  assert.equal(folderName("a/b\\c|d."), "a b c d");
});

test("the prompt carries name, folder, instructions and the note", () => {
  const text = projectPrompt({id: "x", name: "Thesis", folder: "C:\\P\\Thesis", instructions: "Be formal.", sessionIds: [], createdAt: 0, updatedAt: 0}, "Deadline: 1 March");
  for (const part of ["\"Thesis\"", "C:\\P\\Thesis", "Be formal.", "Deadline: 1 March", "hub_project_note"]) assert.ok(text.includes(part), part);
});

test("chats in a project get the project prompt and can update the note through the tool", async () => {
  const dir = await mkdtemp(join(tmpdir(), "hub-projects-install-"));
  let section, tool;
  const ctx = {
    systemPrompt: {section(s) { section = s; return () => {}; }},
    tools: {register(t) { if (t.name === "hub_project_note") tool = t; return () => {}; }},
    webServer: {register() { return () => {}; }},
    connection: {requestRejection() { return undefined; }},
  };
  const characters = {store: {root: join(dir, "hub-characters")}};
  const dispose = installProjects(ctx, characters, join(dir, "HUB Projects"));
  const store = characters.projects;
  await store.load();
  const p = (await store.change({action: "create", name: "Trip", instructions: "Budget is 500 EUR."})).projects[0];
  await store.change({action: "add", id: p.id, sessionId: "session-trip"});
  assert.equal(section.text({scope: {id: "session-other", session: {header: {id: "session-other"}}}}), "");
  assert.match(section.text({scope: {id: "session-trip", session: {header: {id: "session-trip"}}}}), /Budget is 500 EUR/);
  assert.match(section.text({scope: {id: "sub-1", session: {header: {id: "sub-1", parentSession: "session-trip"}}}}), /"Trip"/);
  const exec = {agent: {session: {header: {id: "session-trip"}}}};
  await tool.execute({action: "append", content: "Flights booked for 3 May"}, exec);
  assert.match(store.readNoteNow(p), /Flights booked for 3 May/);
  const again = await tool.execute({action: "append", content: "Flights booked for 5 May instead"}, exec);
  assert.match(again.check[0], /3 May/);
  await tool.execute({action: "edit", find: again.check[0], content: ""}, exec);
  assert.doesNotMatch(store.readNoteNow(p), /3 May/);
  assert.match(store.readNoteNow(p), /5 May/);
  await assert.rejects(tool.execute({action: "read"}, {agent: {session: {header: {id: "session-other"}}}}), /not part of a project/);
  await dispose();
});

const chatHarness = async () => {
  const dir = await mkdtemp(join(tmpdir(), "hub-chat-tools-"));
  const tools = {}, created = [], prompts = [];
  const sessionController = {
    async create({sessionId}) { created.push(sessionId); return {sessionId}; },
    async prompt(request) { prompts.push(request); return {accepted: true}; },
  };
  const ctx = {
    systemPrompt: {section() { return () => {}; }},
    tools: {register(t) { tools[t.name] = t; return () => {}; }},
    webServer: {register() { return () => {}; }},
    connection: {requestRejection() { return undefined; }},
  };
  const characters = {store: {root: join(dir, "hub-characters")}, host: {sessionController}};
  installProjects(ctx, characters, join(dir, "HUB Projects"));
  await characters.projects.load();
  const chat = (id, source = "user") => ({agent: {session: {header: {id}, snapshotEvents: () => [{type: "user/message", data: {source: {kind: source}}}]}}});
  return {tools, created, prompts, store: characters.projects, chat, sessionController};
};

test("a chat can open a new chat in its own project when the user asks", async () => {
  const {tools, created, prompts, store, chat} = await chatHarness();
  const p = (await store.change({action: "create", name: "Noodle stand"})).projects[0];
  await store.change({action: "add", id: p.id, sessionId: "session-a"});
  const result = await tools.hub_new_chat.execute({message: "Plan the menu prices."}, chat("session-a"));
  assert.equal(result.project, "Noodle stand");
  assert.equal(created.length, 1);
  assert.equal(prompts[0].sessionId, result.sessionId);
  assert.match(prompts[0].content[0].text, /Plan the menu prices\./);
  assert.ok(store.projectFor(result.sessionId)?.id === p.id);
  const loose = await tools.hub_new_chat.execute({message: "Unrelated.", project: "none"}, chat("session-a"));
  assert.equal(store.projectFor(loose.sessionId), undefined);
  await assert.rejects(tools.hub_new_chat.execute({message: "x", project: "Missing"}, chat("session-a")), /No project called/);
  await assert.rejects(tools.hub_new_chat.execute({message: "x"}, chat("session-a", "plugin")), /only when the user asks/);
  await assert.rejects(tools.hub_new_chat.execute({message: "x"}, {agent: {session: {header: {id: "sub", origin: "subagent"}, snapshotEvents: () => []}}}), /Only a chat/);
});

test("a line of the note is corrected in place, and a new entry names the lines it may replace", () => {
  const note = "# Trip\n\n- Hotel: Blue Harbour, two nights\n- Flights leave on 3 May\n- Budget 500 EUR\n";
  assert.equal(editedNote(note, "- Flights leave on 3 May", "- Flights leave on 5 May"), note.replace("3 May", "5 May"));
  assert.equal(editedNote(note, "- Flights leave on 3 May", ""), note.replace("- Flights leave on 3 May\n", ""), "the empty line goes too");
  assert.equal(editedNote(note.replace(/\n/g, "\r\n"), "- Budget 500 EUR", "- Budget 600 EUR"), note.replace("500", "600"));
  assert.throws(() => editedNote(note, "Train", "x"), /not in the note/);
  assert.throws(() => editedNote(note, "- ", "x"), /more than once/);
  assert.throws(() => editedNote(note, " ", "x"), /Give find/);
  assert.deepEqual(relatedLines(note, "The hotel is now Green Harbour"), ["- Hotel: Blue Harbour, two nights"]);
  assert.deepEqual(relatedLines(note, "Passport renewed"), []);
});

test("a thread the user starts on a project runs at once, once, and reports to its main chat", async () => {
  const {created, prompts, store, sessionController} = await chatHarness(), tracked = [], pending = new Set();
  const p = (await store.change({action: "create", name: "Noodle stand"})).projects[0];
  const start = createThreadStarter(store, {controller: () => sessionController, openThread: async id => { assert.equal(id, p.id); return "session-lead"; },
    track(...args) { tracked.push(args); pending.add(args[0]); }, pending: id => pending.has(id)});
  const sessionId = "session-11111111-2222-4333-8444-555555555555", ask = {id: p.id, sessionId, message: " Compare three stoves "};
  assert.deepEqual(await Promise.all([start(ask), start(ask)]), [sessionId, sessionId]);
  await start(ask);
  assert.deepEqual([created.length, prompts.length, tracked], [1, 1, [[sessionId, "session-lead", "Compare three stoves"]]]);
  assert.match(prompts[0].content[0].text, /Work handed out[\s\S]*Compare three stoves$/);
  assert.equal(store.projectFor(sessionId).id, p.id);
  const other = sessionId.replace("session-1", "session-3");
  await assert.rejects(start({...ask, sessionId: "fixture"}), /Invalid thread/);
  await assert.rejects(start({...ask, sessionId: other, message: " "}), /Say what/);
  await assert.rejects(start({...ask, sessionId: other, id: "gone"}), /no longer exists/);
  // A task that did not get through can be sent again.
  const prompt = sessionController.prompt;
  sessionController.prompt = async () => { throw Error("busy"); };
  await assert.rejects(start({...ask, sessionId: other}), /busy/);
  assert.equal(store.projectFor(other), undefined);
  sessionController.prompt = prompt;
  await start({...ask, sessionId: other});
  assert.deepEqual([prompts.length, tracked.length], [2, 2]);
});

test("a chat can find another chat by archived content after its title changed, without mutating it", async () => {
  const {createHash}=await import('node:crypto');
  const {tools,sessionController,chat}=await chatHarness();
  const target='session-fixture-other',archiveId='conversation-'+createHash('sha256').update('hub:'+target).digest('hex').slice(0,32);
  const catalogue=[{sessionId:target,blank:false,updatedAt:1000,projections:{values:{title:'Later graphics driver investigation'}}}];
  sessionController.list=async()=>({items:catalogue});
  const exec=chat('session-fixture-current');exec.callId='fixture-find';exec.agent.ctx={tools:{async execute(request){assert.equal(request.name,'hub_knowledge_search');return {content:[{type:'text',text:JSON.stringify({records:[{id:archiveId}]})}]};}}};
  const before=structuredClone(catalogue),result=await tools.hub_find_chat.execute({query:'original greenhouse ventilation discussion'},exec);
  assert.equal(result.matches[0].sessionId,target);assert.equal(result.matches[0].archiveId,archiveId);
  assert.equal(result.matches[0].title,'Later graphics driver investigation');assert.deepEqual(catalogue,before);
  assert.equal((await tools.hub_find_chat.execute({open:target},exec)).open,true);
  await assert.rejects(tools.hub_find_chat.execute({open:'session-missing'},exec),/No such chat/);
  const helper=chat('fixture-helper');helper.agent.session.header.origin='subagent';
  await assert.rejects(tools.hub_find_chat.execute({query:'greenhouse'},helper),/Only a chat/);
  assert.ok(!Object.keys(tools).some(name=>/delete|rename|edit/.test(name)),'Project/chat discovery tools do not provide chat deletion or history rewriting');
});

test("a chat can create projects and move chats in and out of them", async () => {
  const {tools, store, chat} = await chatHarness();
  const made = await tools.hub_projects.execute({action: "create", name: "Thesis", instructions: "Be formal.", add_this_chat: true}, chat("session-t"));
  assert.equal(made.project, "Thesis");
  assert.equal(store.projectFor("session-t")?.name, "Thesis");
  await tools.hub_projects.execute({action: "create", name: "Garden"}, chat("session-t"));
  await tools.hub_projects.execute({action: "add", project: "garden", sessionId: "session-g"}, chat("session-t"));
  assert.equal(store.projectFor("session-g")?.name, "Garden");
  const listed = await tools.hub_projects.execute({action: "list"}, chat("session-t"));
  assert.equal(listed.thisChatProject, "Thesis");
  assert.equal(listed.projects.length, 2);
  await tools.hub_projects.execute({action: "detach"}, chat("session-t"));
  assert.equal(store.projectFor("session-t"), undefined);
  await tools.hub_projects.execute({action: "rename", project: "Garden", name: "Balcony garden"}, chat("session-t"));
  assert.ok(store.snapshot().projects.some(p => p.name === "Balcony garden"));
});
