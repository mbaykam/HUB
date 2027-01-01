// What a scheduled job may run on the PC, what it remembers between its runs,
// and how often it may say the same thing.
import test from "node:test";
import assert from "node:assert/strict";
import {mkdtemp, readFile, rm, writeFile} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {AutomationsStore} from "../packages/harness-overlay/src/host/automations-store.ts";
import {RUN_SCRIPT_TOOL, approvedScript, runScript, scriptCommand, scriptsFor, scriptsIn, undecided} from "../packages/harness-overlay/src/host/job-scripts.ts";
import {alreadyTold, cannotDo, changedPart, memoryOf, splitSeen, workDone} from "../packages/harness-overlay/src/host/job-memory.ts";
import {changeSchedule, scheduleHistory, scheduleView} from "../packages/harness-overlay/src/host/schedule.ts";
import {defaultAutomation} from "../packages/harness-overlay/src/automation-contract.ts";

const MAIN = "77c0fa08-5000-4002-9595-132ccc612a4a", DAY = 86_400_000, start = Date.parse("2027-01-02T07:00:00Z");
const A = "C:\\Jobs\\scan.ps1", B = "C:\\Jobs\\list.ps1", zone = {timezone: "Europe/Istanbul"}, windows = process.platform === "win32";
async function fixture(t, ports = {}) {
  const root = await mkdtemp(join(tmpdir(), "hub-job-rules-")); let now = start;
  const store = new AutomationsStore(root, {now: () => now, route: async () => "claude-code/haiku", read: async () => "", run: async () => "done", ...ports});
  await store.initialize(); t.after(async () => { await store.dispose(); await rm(root, {recursive: true, force: true}); });
  return {root, store, job: () => store.snapshot().automations[0], pass: async ms => { now += ms; await store.tick(); },
    send: command => changeSchedule(store, MAIN, command, zone)};
}
const task = (text, more = {}) => ({action: "save", job: {name: "Job", kind: "task", text, when: {kind: "every", minutes: 60}, ...more}});

test("the scripts come from the text: full paths, and names beside them", () => {
  const text = `Run: powershell -File ${A} 2) then "C:\\My Jobs\\two words.cmd" and for each: list.ps1 -Url <url>. Never other.ps1, https://x.example/evil.ps1 or C:\\Jobs\\notes.txt.`;
  assert.deepEqual(scriptsIn(text, path => path === B), [A, "C:\\My Jobs\\two words.cmd", B]);
  assert.deepEqual(scriptsIn("Look at list.ps1", () => true), [], "a name alone says nothing about where it is");
  const before = [{path: A, approved: 5}];
  assert.deepEqual(scriptsFor(`${A.toUpperCase()} ${B}`, before), [{path: A, approved: 5}, {path: B}]);
});

test("only an approved script runs, and its arguments stay arguments", () => {
  const list = [{path: A, approved: 1}, {path: B, denied: 1}, {path: "C:\\Jobs\\new.ps1"}];
  assert.equal(approvedScript(list, "scan.ps1").path, A);
  assert.throws(() => approvedScript(list, B), /said no/);
  assert.throws(() => approvedScript(list, "new.ps1"), /waits for the user/);
  assert.throws(() => approvedScript(list, "C:\\Windows\\other.ps1"), /may only run/);
  const line = scriptCommand(A, ["-Url", "https://x.example/?a=1'; Remove-Item C:\\ #", "’; calc"]).args.at(-1);
  assert.ok(line.includes(`& '${A}' -Url 'https://x.example/?a=1''; Remove-Item C:\\ #' '’’; calc'`), line);
  assert.throws(() => scriptCommand("C:\\Jobs\\a.cmd", ["x"]), /without arguments/);
  assert.throws(() => scriptCommand(A, ["a\nb"]), /short texts/);
});

test("a script really runs, reports its exit code and is stopped at the limit", {skip: !windows}, async t => {
  const root = await mkdtemp(join(tmpdir(), "hub job scripts ")); t.after(() => rm(root, {recursive: true, force: true, maxRetries: 5, retryDelay: 200}));
  const good = join(root, "good one.ps1"), slow = join(root, "slow.ps1");
  await writeFile(good, "\ufeffparam([string]$Url,[string]$Word) Write-Output \"$Url|$Word|ğüş\"; exit 3");
  await writeFile(slow, "Start-Sleep -Seconds 60");
  const [done, stopped] = await Promise.all([runScript(good, ["-Url", "a b'c", "-Word", "$(1+1)"]), runScript(slow, [], undefined, 1_500)]);
  assert.deepEqual([done.exitCode, done.output], [3, "a b'c|$(1+1)|ğüş"]);
  assert.equal(stopped.stopped, "time limit"); assert.ok(stopped.seconds < 20);
});

test("a job waits for the yes, and nobody can send the yes along with it", async t => {
  const ran = [], f = await fixture(t, {run: async job => { ran.push(job.scripts); return "done"; }});
  await f.send(task(`Run ${A}`, {scripts: [{path: A, approved: 1}]}));
  assert.deepEqual(f.job().scripts, [{path: A}]); assert.ok(f.job().tools.includes(RUN_SCRIPT_TOOL)); assert.equal(f.job().allowWrites, false);
  await f.pass(DAY); assert.equal(ran.length, 0, "it does not run before the answer");
  assert.deepEqual(scheduleView(f.store.snapshot(), "UTC").jobs[0].scripts, [{path: A}]);
  await assert.rejects(f.send({action: "script", id: f.job().id, path: B, approve: true}), /no longer asks/);
  await f.send({action: "script", id: f.job().id, path: A, approve: true});
  await f.pass(1); assert.equal(ran.length, 1, "the yes starts the first try"); assert.ok(ran[0][0].approved);
  // Another text: the old yes stays, the new script asks again.
  await f.send({action: "set", id: f.job().id, set: {text: `Run ${A} and ${B}`}});
  assert.deepEqual(undecided(f.job().scripts).map(s => s.path), [B]); assert.ok(f.job().scripts[0].approved);
  await f.send({action: "set", id: f.job().id, set: {text: "Only look."}});
  assert.equal(f.job().scripts, undefined); assert.ok(!f.job().tools.includes(RUN_SCRIPT_TOOL));
});

test("no job gets a shell; old ones keep the scripts they had", async t => {
  const f = await fixture(t);
  await assert.rejects(f.store.change({action: "save", revision: 0, automation: {...defaultAutomation, title: "x", prompt: "y", characterId: MAIN, allowWrites: true, tools: ["pwsh"], trigger: {kind: "interval", seconds: 3600}}}), /get no shell/);
  const old = {...defaultAutomation, id: "old", title: "Heartbeat", prompt: `Run ${A} now`, characterId: MAIN, kind: "heartbeat", allowWrites: true, tools: ["web_fetch", "pwsh", "read"], trigger: {kind: "interval", seconds: 1800}, revision: 1, state: "active", status: "scheduled", createdAt: 1, updatedAt: 1, nextAt: start + DAY, runs: []};
  await writeFile(join(f.root, "automations.json"), JSON.stringify({revision: 4, automations: [old], blocked: {}}));
  const again = new AutomationsStore(f.root, {...f.store.ports}); await again.initialize(); t.after(() => again.dispose());
  assert.equal(await again.replaceShells(), 1); assert.equal(await again.replaceShells(), 0);
  const job = again.snapshot().automations[0];
  assert.deepEqual(job.tools, ["web_fetch", "read", RUN_SCRIPT_TOOL]); assert.deepEqual(job.scripts, [{path: A, approved: start}]);
  assert.deepEqual(JSON.parse(await readFile(join(f.root, "automations.before-scripts.json"), "utf8")).automations[0].tools, old.tools);
});

test("a run hears what was told and seen before, and the same message is not sent twice in a day", () => {
  const job = {seen: "Post of 1 Jan", runs: [{status: "completed", at: 1000, result: "Engine is out!"}, {status: "completed", at: 2000, quiet: true, result: "Nothing"}, {status: "failed", at: 3000, error: "x"}]};
  const memory = memoryOf(job, at => `t${at}`);
  assert.match(memory, /last finished look was t2000/); assert.match(memory, /t1000: Engine is out!/); assert.match(memory, /Post of 1 Jan/); assert.doesNotMatch(memory, /Nothing/);
  assert.equal(memoryOf({runs: []}), "");
  assert.equal(alreadyTold(job, "engine is OUT", 5000), true); assert.equal(alreadyTold(job, "Engine is out, and free", 5000), false); assert.equal(alreadyTold(job, "Engine is out!", 2 * DAY), false);
  assert.deepEqual(splitSeen("NO_REPLY quiet <seen>A, B</seen>"), {answer: "NO_REPLY quiet", seen: "A, B"});
  assert.deepEqual(splitSeen("Hi <seen>cut off"), {answer: "Hi", seen: "cut off"}); assert.deepEqual(splitSeen("Hi"), {answer: "Hi"});
  assert.equal(cannotDo("CANNOT: no shell"), "no shell"); assert.equal(cannotDo("I cannot: x"), undefined);
  assert.deepEqual(workDone([{type: "tool/call", data: {name: "web_fetch"}}, {type: "tool/call", data: {name: "web_fetch"}}, {type: "tool/call", data: {name: "read"}}]), ["web_fetch 2", "read"]);
});

test("a changed page shows what changed", async t => {
  const long = "x ".repeat(3000);
  const part = changedPart(`${long}price 10 ${long}`, `${long}price 12 ${long}`);
  assert.match(part, /Before: .*price 10/s); assert.match(part, /Now: .*price 12/s); assert.ok(part.length < 1500);
  let page = "News: one", got = "";
  const f = await fixture(t, {read: async () => page, run: async (job, run) => { got = job.pendingEvent; run.seen = "two"; run.did = ["web_fetch"]; return "News"; }});
  await f.send(task("Tell me", {when: {kind: "watch", url: "https://x.example", minutes: 60}}));
  await f.pass(DAY); page = "News: two, one"; await f.pass(DAY);
  assert.match(got, /Before: News: one/); assert.equal(f.job().seen, "two");
  const [run] = scheduleHistory(f.store.snapshot().automations, f.job().id);
  assert.deepEqual([run.status, run.text, run.did], ["completed", "News", ["web_fetch"]]);
});

test("what is missing is said once, at once; a heartbeat is not switched off by one bad round", async t => {
  const told = []; let works = false;
  const f = await fixture(t, {run: async () => { if (works) return "fine"; throw Object.assign(Error("No sign-in"), {code: "CANNOT"}); }, failed: (_job, message) => { told.push(message); }});
  await f.send({action: "heartbeat", heartbeat: {enabled: true, checklist: "Mail", start: "00:00", end: "23:59"}});
  await f.pass(1_800_000); assert.deepEqual(told, ["No sign-in"]); assert.equal(f.job().state, "active");
  works = true; await f.pass(1_800_000); works = false; await f.pass(1_800_000); await f.pass(1_800_000);
  assert.equal(told.length, 1, "it worked in between, but it is still the same day");
});
