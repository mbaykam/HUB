import test from "node:test";
import assert from "node:assert/strict";
import {needsYou, installNeedsYou} from "../packages/harness-overlay/src/host/needs-you.ts";

const NOW = 1_800_000_000_000, hour = 3_600_000;
const row = (sessionId, state, more = {}) => ({sessionId, title: sessionId, updatedAt: NOW - hour, state, unread: false, pinned: false, archived: false, resolved: false, ...more});
const projects = [{id: "p1", name: "Garden"}, {id: "p2", name: "Old", archived: true}];
const none = {threads: [], projects, goals: [], drafts: [], jobs: []};

test("questions, approvals, drafts and failing jobs stand in one list, newest first", () => {
  const list = needsYou({
    projects,
    threads: [row("session-a", "waiting", {projectId: "p1", line: "Oak or birch?", lineRole: "assistant"}), row("session-b", "working"), row("session-c", "waiting", {archived: true}), row("session-d", "waiting", {projectId: "p2"})],
    goals: [{id: "g1", title: "Site", state: "active", revision: 3, cycles: [{sessionId: "session-goal"}], approvals: [{id: "old", status: "pending", revision: 2, at: 1}, {id: "ap", status: "pending", revision: 3, at: NOW - 2 * hour, description: "Publish  it"}]}],
    drafts: [{id: "d1", sessionId: "session-a", to: "a@example.com", subject: "Offer", createdAt: NOW - 3 * hour, dismissed: false}, {id: "d2", sessionId: "x", to: "b@example.com", subject: "Sent", createdAt: NOW, dismissed: true}, {id: "d3", sessionId: "x", to: "c", subject: "Old", createdAt: NOW - 20 * 24 * hour, dismissed: false}],
    jobs: [{id: "j1", title: "Backup", state: "active", kind: "task", sourceSessionId: "session-a", lastError: "No folder", runs: [{status: "failed", at: NOW - 30 * hour}, {status: "failed", at: NOW - 4 * hour}]}],
  }, NOW);
  assert.deepEqual(list.map(i => [i.kind, i.title, i.detail, i.project]), [["question", "session-a", "Oak or birch?", "Garden"], ["approval", "Site", "Publish it", undefined], ["mail", "Offer", "a@example.com", "Garden"], ["job", "Backup", "No folder", "Garden"]]);
  assert.deepEqual([list[1].goalId, list[1].approvalId, list[1].revision, list[1].sessionId], ["g1", "ap", 3, "session-goal"]);
});

test("a job that failed once after good runs, is paused, or runs again does not ask for a look", () => {
  const job = (runs, more = {}) => ({id: "j", title: "J", state: "active", kind: "task", runs: runs.map((status, n) => ({status, at: n})), ...more});
  const shown = value => needsYou({...none, jobs: [value]}, NOW).length;
  assert.equal(shown(job(["completed", "failed"])), 0);
  assert.equal(shown(job(["failed"])), 1);
  assert.equal(shown(job(["failed", "failed", "running"])), 1);
  assert.equal(shown(job(["failed", "failed", "completed"])), 0);
  assert.equal(shown(job(["failed", "failed"], {state: "paused"})), 0, "the user paused it");
  assert.equal(shown(job(["completed", "failed"], {state: "paused", failures: 6})), 1, "HUB paused it");
  const asks = needsYou({...none, jobs: [job([], {scripts: [{path: "C:\\a.ps1", approved: 1}, {path: "C:\\b.ps1"}, {path: "C:\\c.ps1", denied: 1}]})]}, NOW);
  assert.deepEqual(asks.map(i => [i.kind, i.jobId, i.path]), [["script", "j", "C:\\b.ps1"]]);
});

test("the phone reads it, signed in only, and one broken source does not hide the rest", async () => {
  let route;
  const ctx = {webServer: {register(r) { route = r; return () => {}; }}, connection: {requestRejection: req => req.headers.authorization ? undefined : 401}};
  installNeedsYou(ctx, {threadList: async () => ({threads: [row("session-a", "waiting")]}), goals: {snapshot() { throw Error("x"); }}, projects: {snapshot: () => ({projects})}});
  const ask = async headers => { let code, body; await route.handler({method: "GET", headers}, {writeHead(c) { code = c; }, end(s) { body = JSON.parse(s); }}); return {code, body}; };
  assert.equal((await ask({"x-hub-projects": "1"})).code, 401);
  assert.equal((await ask({authorization: "x"})).code, 403);
  const {code, body} = await ask({authorization: "x", "x-hub-projects": "1"});
  assert.deepEqual([code, body.items.map(i => i.sessionId), body.missing], [200, ["session-a"], ["goals"]]);
});
