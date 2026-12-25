import test from "node:test";
import assert from "node:assert/strict";
import {mkdir, mkdtemp, readdir, rm, writeFile} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {Readable} from "node:stream";
import {BUILDS_GUIDE, buildStatus, installBuilds} from "../packages/harness-overlay/src/host/builds.ts";
import {BuildScriptError} from "../packages/harness-overlay/src/host/builds-engine.ts";
import {BuildsStore, buildFile} from "../packages/harness-overlay/src/host/builds-store.ts";

const PNG = Buffer.from("invented picture");
/** Stands in for the 3D kernel: a "script" is JSON with what the run should give. */
class FakeEngine {
  jobs = []; prepared = 0;
  installed() { return true; } prepare() { this.prepared++; } async dispose() {} async clean() {}
  async run(job, target) {
    this.jobs.push(job);
    const script = JSON.parse(job.code);
    if (script.error) throw new BuildScriptError(script.error);
    const width = job.values?.Width ?? script.width ?? 60;
    if (width > 150) throw new BuildScriptError("Line 3: ValueError: fillet failed");
    await mkdir(target, {recursive: true});
    await writeFile(join(target, "model.glb"), "glb " + width);
    if (job.full) { await writeFile(join(target, "views.png"), PNG); await writeFile(join(target, "thumb.png"), PNG); }
    const files = (job.exports ?? []).map(f => f === "step" ? "model.step" : f === "3mf" ? "print.3mf" : "Box.stl");
    for (const f of files) await writeFile(join(target, f), f);
    return {parts: [{name: "Box", color: "#fff", made: script.made ?? "print", material: "", explode: [0, 0, 0], size: [width, 40, 30], low: [0, 0, 0], volume: 1, pieces: 1, wall: 2}], size: [width, 40, 30],
      sizes: [{name: "Width", value: width, default: 60, min: 20, max: 200, step: 1, note: ""}], measures: [{label: "Outside", value: width, wanted: 60, ok: true}],
      problems: script.problems ?? [], warnings: [], pairs: 0, steps: [], buy: [], guesses: [], cut: [], files, triangles: 12, printed: "", buildSeconds: 0.1, seconds: 0.2};
  }
}

async function setup({vision = true} = {}) {
  const root = await mkdtemp(join(tmpdir(), "hub-builds-test-")), engine = new FakeEngine(), tools = new Map(), routes = new Map(), listeners = [], agents = new Map();
  let section;
  const ctx = {
    tools: {register: spec => { tools.set(spec.name, spec); return () => tools.delete(spec.name); }},
    webServer: {register: route => { routes.set(route.path, route.handler); return () => routes.delete(route.path); }},
    systemPrompt: {section: s => { section = s; return () => {}; }},
    connection: {requestRejection: req => req.headers.authorization ? undefined : 401},
    on: (_name, fn) => { listeners.push(fn); return () => {}; },
    agents: {get: id => agents.get(id)},
    llm: {resolveModelInfo: async () => ({inputModalities: vision ? ["text", "image"] : ["text"]})},
    attachments: {saveImage: async input => ({attachmentId: "picture", bytes: input.data.length})},
  };
  const dispose = installBuilds(ctx, {root, engine});
  const exec = sessionId => ({agent: {session: {header: {id: sessionId}, requestHeader: () => ({config: {provider: "p", model: "m"}})}}, signal: new AbortController().signal});
  const call = async (name, args, e = exec("chat-1")) => { const spec = tools.get(name), value = await spec.execute(args, e); return {value, content: spec.finalizeContent?.(e, {isError: false})}; };
  const http = async (path, {method = "GET", body, headers = {}} = {}) => {
    const req = Object.assign(Readable.from(body ? [Buffer.from(JSON.stringify(body))] : []), {method, url: path, headers: {authorization: "x", "x-hub-builds": "1", ...headers}});
    const out = {status: 0, data: undefined, headers: {}};
    await routes.get(path.split("?")[0])(req, {writeHead: (s, h) => { out.status = s; out.headers = h; }, end: d => { out.data = d; }});
    return {...out, json: typeof out.data === "string" ? JSON.parse(out.data) : undefined};
  };
  const post = body => http("/api/hub/builds", {method: "POST", body});
  return {root, engine, tools, agents, call, exec, post, http, section: id => section.text({scope: {id}}), event: (s, e) => listeners.forEach(l => l(s, e)), done: async () => { await dispose(); await rm(root, {recursive: true, force: true}); }};
}
const good = (extra = {}) => JSON.stringify({width: 60, ...extra});

test("a build that fails its checks goes back to the assistant, and a repaired one reaches the phone", async () => {
  const h = await setup();
  try {
    const made = await h.post({action: "create", sessionId: "chat-1", request: "A box for my invented radio"});
    const id = made.json.build.id;
    assert.equal(made.json.build.current, 0);
    assert.match(h.section("chat-1"), new RegExp(id));
    assert.equal(h.section("chat-2"), "", "other chats pay nothing for builds");
    await assert.rejects(h.call("hub_build_save", {code: JSON.stringify({error: "Line 2: NameError: x"})}), error => error.message.includes("Line 2") && error.message.includes(id) && /Nothing was saved/.test(error.message));
    const bad = await h.call("hub_build_save", {name: "Radio box", code: good({problems: ["Box and Lid run into each other"]})});
    assert.match(bad.value, /Not saved: fix the problems/);
    assert.deepEqual(bad.content.map(c => c.type), ["text", "image"], "it sees what is wrong");
    h.agents.set("chat-1", {status: "running"});
    assert.deepEqual((await h.http("/api/hub/builds?id=" + id)).json.build.status, {state: "working", text: "Fixing a mistake it found", tries: 2});
    const ok = await h.call("hub_build_save", {name: "Radio box", code: good()});
    assert.match(ok.value, /Saved "Radio box" version 1/);
    h.agents.set("chat-1", {status: "idle"});
    const shown = (await h.http("/api/hub/builds?id=" + id)).json.build;
    assert.deepEqual([shown.title, shown.current, shown.status.state, shown.report.parts[0].name], ["Radio box", 1, "ready", "Box"]);
    assert.equal((await h.http("/api/hub/builds")).json.builds.length, 1, "the tries did not leave extra builds");
    assert.equal(String((await h.http(`/api/hub/builds/file?id=${id}&name=model.glb&version=1`)).data), "glb 60");
  } finally { await h.done(); }
});

test("a model that cannot look at pictures is told so", async () => {
  const h = await setup({vision: false});
  try {
    const r = await h.call("hub_build_save", {name: "Box", code: good()});
    assert.equal(r.content, undefined);
    assert.match(r.value, /cannot look at pictures/);
  } finally { await h.done(); }
});

test("sizes are tried without saving, kept as a version, and carried into the next change", async () => {
  const h = await setup();
  try {
    await h.call("hub_build_save", {name: "Box", code: good()});
    const id = (await h.http("/api/hub/builds")).json.builds[0].id;
    const tried = (await h.post({action: "try", id, version: 1, values: {Width: 90, junk: "x"}})).json;
    assert.equal(tried.report.size[0], 90);
    assert.equal(String((await h.http(`/api/hub/builds/file?id=${id}&name=model.glb&trial=${tried.trial}`)).data), "glb 90");
    assert.equal((await h.http("/api/hub/builds?id=" + id)).json.build.versions.length, 1);
    const impossible = await h.post({action: "try", id, version: 1, values: {Width: 190}});
    assert.equal(impossible.status, 422);
    assert.match(impossible.json.error, /do not give a sound shape/);
    assert.doesNotMatch(impossible.json.error, /ValueError/, "the phone shows no program text");
    const kept = (await h.post({action: "keep", id, version: 1, values: {Width: 90}})).json.build;
    assert.deepEqual([kept.current, kept.versions[1].title], [2, "Width 90 mm"]);
    const read = await h.call("hub_builds", {action: "read", id});
    assert.match(read.value, /The user set: \{"Width":90\}/);
    await h.call("hub_build_save", {id, code: JSON.stringify({width: 60, note: "Width"}), change: "Rounder"});
    assert.deepEqual(h.engine.jobs.at(-1).values, {Width: 90});
  } finally { await h.done(); }
});

test("versions can be undone, chosen again, and survive a restart; exports are made once", async () => {
  const h = await setup();
  try {
    await h.call("hub_build_save", {name: "Box", code: good()});
    const id = (await h.http("/api/hub/builds")).json.builds[0].id;
    await h.call("hub_build_save", {id, code: good({width: 70}), change: "Wider"});
    assert.equal((await h.post({action: "use", id, version: 1})).json.build.current, 1);
    await h.call("hub_build_save", {id, code: good({width: 80}), change: "Other way"});
    assert.deepEqual((await h.http("/api/hub/builds?id=" + id)).json.build.versions.map(v => v.n), [1, 2, 3], "undoing loses nothing");
    const before = h.engine.jobs.length;
    assert.deepEqual((await h.post({action: "export", id, version: 3, format: "3mf"})).json, {version: 3, files: ["print.3mf"]});
    await h.post({action: "export", id, version: 3, format: "3mf"});
    const files = (await h.post({action: "export", id, version: 3, format: "step"})).json.files;
    assert.deepEqual(files, ["model.step"]);
    assert.ok(h.engine.jobs.length - before <= 3);
    assert.equal((await h.post({action: "rename", id, title: "  Radio\nbox "})).json.build.title, "Radio box");
    const again = new BuildsStore(h.root); await again.load();
    assert.deepEqual([again.get(id).title, again.get(id).current], ["Radio box", 3]);
    assert.deepEqual((await h.post({action: "delete", id})).json.builds, []);
    assert.ok(!(await readdir(h.root)).includes(id));
    assert.equal((await h.http("/api/hub/builds?id=" + id)).status, 404);
  } finally { await h.done(); }
});

test("a build with only bought or cut parts says why there is nothing to print", async () => {
  const h = await setup();
  try {
    await h.call("hub_build_save", {name: "Shelf", code: good({made: "cut"})});
    const id = (await h.http("/api/hub/builds")).json.builds[0].id;
    assert.equal((await h.post({action: "export", id, format: "stl"})).status, 422);
    assert.equal((await h.post({action: "export", id, format: "step"})).status, 200);
  } finally { await h.done(); }
});

test("the page needs the app's sign-in and header, and serves only a build's own files", async () => {
  const h = await setup();
  try {
    await h.call("hub_build_save", {name: "Box", code: good()});
    const id = (await h.http("/api/hub/builds")).json.builds[0].id;
    assert.equal((await h.http("/api/hub/builds", {headers: {authorization: ""}})).status, 401);
    assert.equal((await h.http("/api/hub/builds", {headers: {"x-hub-builds": ""}})).status, 403);
    for (const name of ["model.py", "../build.json", "..%2Fbuild.json", "C:/x.glb", "a/b.glb"]) assert.equal((await h.http(`/api/hub/builds/file?id=${id}&name=${name}`)).status, 404, name);
    assert.equal((await h.http(`/api/hub/builds/file?id=../..&name=model.glb`)).status, 404);
    assert.equal((await h.http(`/api/hub/builds/file?id=${id}&name=model.glb&trial=unknown`)).status, 404);
    assert.ok(buildFile("Deckel-groß.stl") && !buildFile("a b.stl"));
    assert.equal((await h.post({action: "create", sessionId: "hub-voice-x", request: "x"})).status, 400);
  } finally { await h.done(); }
});

test("a question from the assistant is shown on the build's page", () => {
  const events = [{type: "user/message"}, {type: "assistant/message", data: {message: {content: [{type: "text", text: "How thick is the **shelf**?"}]}}}];
  const build = {versions: []}, agent = {status: "idle", session: {snapshotEvents: () => events}};
  assert.deepEqual(buildStatus(build, undefined, agent), {state: "waiting", text: "How thick is the shelf?", tries: 0});
  assert.equal(buildStatus(build, undefined, undefined).state, "empty");
  assert.deepEqual(buildStatus({versions: [{}]}, undefined, agent), {state: "ready", text: "How thick is the shelf?", tries: 0});
});

test("the guide keeps the promises of the page: honest about strength, no weapons, sizes measured", () => {
  assert.match(BUILDS_GUIDE, /does not calculate strength/);
  assert.match(BUILDS_GUIDE, /Never make weapons/);
  assert.match(BUILDS_GUIDE, /Measure the finished shape/);
});
