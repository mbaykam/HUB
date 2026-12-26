import test from "node:test";
import assert from "node:assert/strict";
import {mkdtemp, mkdir, writeFile, rm} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {ProjectsStore} from "../packages/harness-overlay/src/host/projects.ts";
import {createProjectWork, foundOnline} from "../packages/harness-overlay/src/host/project-work.ts";
import {compactEvent} from "../packages/harness-overlay/src/host/chat-history.ts";

const result = (time, meta, error) => ({type: "tool/result", seq: time, time, data: {turn: 1, meta, ...(error ? {error} : {})}});
const pages = (time, ...urls) => result(time, {kind: "hub-research", queries: ["desks"], sources: urls.map((url, i) => ({n: i + 1, title: "Page " + url.slice(-1), url, site: "shop.example"}))});

test("what a chat read and put on cards is found once, newest first, and search hits are not", () => {
  const events = [pages(1, "https://shop.example/a", "https://shop.example/b"),
    result(2, {kind: "hub-research", search: true, sources: [{title: "Hit", url: "https://hit.example/", site: "hit.example"}]}),
    result(3, {kind: "hub-results", items: [{name: "Oak desk", url: "https://shop.example/a", site: "shop.example", image: "https://shop.example/a.jpg", price: "310 EUR"}, {name: "Bad", url: "javascript:alert(1)"}]}),
    result(4, {kind: "hub-research", sources: [{title: "Failed", url: "https://no.example/", site: "no.example"}]}, {code: "X"})];
  assert.deepEqual(foundOnline(events, "s").map(f => [f.title, f.price, f.at]), [["Oak desk", "310 EUR", 3], ["Page b", undefined, 1]]);
});

test("a project's page lists what its own chats made and found, and reads a closed chat once", async t => {
  const dir = await mkdtemp(join(tmpdir(), "hub-project-work-"));
  t.after(() => rm(dir, {recursive: true, force: true}));
  const store = new ProjectsStore(join(dir, "state", "projects.json"), join(dir, "HUB Projects"));
  await store.load();
  const project = (await store.change({action: "create", name: "Office"})).projects[0];
  await writeFile(join(project.folder, "plan.md"), "plan");
  await mkdir(join(project.folder, "Attachments"));
  await writeFile(join(project.folder, "Attachments", "photo.png"), "photo");
  const reads = [], rows = [{sessionId: "session-in", projectId: project.id, updatedAt: 5, state: "idle"}, {sessionId: "session-out", updatedAt: 6, state: "idle"}];
  const work = createProjectWork(store, {async list() { return {revision: 1, threads: rows}; }}, {
    apps: () => [{id: "app-1", title: "Desk planner", updatedAt: 9, sourceSessionId: "session-in"}, {id: "app-2", title: "Other", updatedAt: 9, sourceSessionId: "session-out"}],
    builds: () => [{id: "build-1", title: "Cable clip", updatedAt: 8, sessionId: "session-in"}],
    async events(id) { reads.push(id); return [pages(3, "https://shop.example/a")]; },
  });
  const first = await work(project.id);
  await work(project.id);
  assert.deepEqual(first.made.map(m => [m.kind, m.title]).sort(), [["app", "Desk planner"], ["file", "plan.md"], ["model", "Cable clip"]]);
  assert.equal(first.files, 2, "attached files count as files of the project");
  assert.deepEqual(first.found.map(f => f.url), ["https://shop.example/a"]);
  assert.deepEqual(reads, ["session-in"]);
  rows[0].updatedAt = 7;
  await work(project.id);
  assert.equal(reads.length, 2, "read again after something new");
  await assert.rejects(work("missing"), /no longer exists/);
});

test("older messages keep their sources, their cards and the thread a reply came from", () => {
  const items = [{name: "Oak desk", url: "https://shop.example/a", site: "shop.example"}];
  assert.deepEqual(compactEvent(result(3, {kind: "hub-results", items})).data.meta, {kind: "hub-results", items});
  const back = compactEvent({type: "user/message", seq: 4, data: {source: {kind: "plugin", plugin: "hub-background-result"}, content: [{type: "text", text: "HUB_BACKGROUND_RESULT session-in\nThe whole long result"}]}});
  assert.deepEqual(back.data.content, [{type: "text", text: "HUB_BACKGROUND_RESULT session-in"}]);
  assert.equal(compactEvent({type: "user/message", seq: 5, data: {source: {kind: "plugin", plugin: "hub-memory"}, content: []}}), undefined);
});
