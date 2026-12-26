import assert from "node:assert/strict";
import {execFile, spawn} from "node:child_process";
import {mkdtemp, rm} from "node:fs/promises";
import {connect, createServer} from "node:net";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {createInterface} from "node:readline";
import test from "node:test";
import {fileURLToPath} from "node:url";
import {AdminHands, ownerHands} from "../packages/harness-overlay/src/host/admin-hands.ts";
import {DesktopBehind, DesktopUnavailable} from "../packages/harness-overlay/src/host/desktop-helper.ts";

const windows = process.platform === "win32" ? false : "Windows only";
const wait = ms => new Promise(resolve => setTimeout(resolve, ms));
async function until(check, what, ms = 4000) {
  for (const end = Date.now() + ms;;) { const value = check(); if (value) return value; if (Date.now() > end) assert.fail("Timed out: " + what); await wait(10); }
}
const pipeName = () => `hub-hands-test-${process.pid}-${Math.random().toString(36).slice(2)}`;

/** Stands in for the program: greets, then writes down what it is told. */
function program(t, pipe) {
  const heard = [], state = {started: 0, open: 0};
  let server;
  const start = async () => {
    state.started++;
    if (server) return;
    server = createServer(socket => {
      state.open++; socket.on("error", () => {}); socket.once("close", () => state.open--);
      socket.write("{\"ready\":true}\n");
      createInterface({input: socket}).on("line", line => heard.push(JSON.parse(line)));
    });
    await new Promise(resolve => server.listen(`\\\\.\\pipe\\${pipe}`, resolve));
  };
  t.after(() => server?.close());
  return {heard, state, start};
}

test("the program is started once, told that HUB is there, and closed at the end", {skip: windows}, async t => {
  const pipe = pipeName(), p = program(t, pipe), admin = new AdminHands({pipe, installed: async () => true, start: p.start});
  t.after(() => admin.done());
  assert.equal(admin.hand({kind: "move", x: 1, y: 2}), false, "Nothing is sent before it is connected");
  assert.deepEqual(await Promise.all([admin.ready(), admin.ready()]), [true, true]);
  assert.equal(p.state.started, 1);
  assert.equal(admin.hand({kind: "move", x: 1, y: 2}), true); await admin.ready();
  await until(() => p.heard.length === 2, "input"); assert.deepEqual(p.heard, [{kind: "move", x: 1, y: 2}, {kind: "beat"}]);
  admin.done(); await until(() => p.state.open === 0, "closed"); assert.equal(admin.on, false);
  assert.equal(await admin.ready(), true, "The next time works at once");
});

test("without the program, or when it does not start, HUB goes on without it", {skip: windows}, async () => {
  let started = 0;
  const missing = new AdminHands({pipe: pipeName(), installed: async () => false, start: async () => { started++; }});
  assert.equal(await missing.ready(), false); assert.equal(started, 0);
  const broken = new AdminHands({pipe: pipeName(), installed: async () => true, start: async () => { started++; throw Error("no task"); }, startMs: 200});
  assert.equal(await broken.ready(), false); assert.equal(started, 1);
  assert.equal(await broken.ready(), false); assert.equal(started, 1, "Not tried again straight away");
});

function pair(ready) {
  const own = [], admin = [], state = {ready, own: undefined, done: 0};
  const hands = ownerHands({async handReady() { if (state.own) throw state.own; }, hand: e => own.push(e)},
    {ready: async () => state.ready, hand: e => state.ready && (admin.push(e), true), done: () => state.done++});
  return {own, admin, state, hands, signal: AbortSignal.timeout(2000)};
}

test("an administrator window is no trouble with the program, and is still told without it", async () => {
  const f = pair(true); f.state.own = new DesktopBehind("In front.");
  await f.hands.handReady(f.signal);
  f.state.ready = false; await assert.rejects(f.hands.handReady(f.signal), /In front/);
  f.state.ready = true; f.state.own = new DesktopUnavailable("Lock screen."); await assert.rejects(f.hands.handReady(f.signal), /Lock screen/);
});

test("a button comes up where it went down, and letting go reaches both", () => {
  const f = pair(false), down = {kind: "down", button: "left"}, up = {kind: "up", button: "left"};
  f.hands.hand(down); f.state.ready = true; f.hands.hand({kind: "move", x: 1, y: 1}); f.hands.hand(up);
  assert.deepEqual([f.own, f.admin], [[down, up], [{kind: "move", x: 1, y: 1}]]);
  f.hands.hand(down); f.hands.hand(up); f.hands.hand({kind: "release"});
  assert.deepEqual(f.own.at(-1), {kind: "release"}); assert.deepEqual(f.admin.slice(1), [down, up, {kind: "release"}]);
  f.hands.done(); assert.equal(f.state.done, 1);
});

test("the real program answers only to the program it was made for", {skip: windows, timeout: 90_000}, async t => {
  const folder = await mkdtemp(join(tmpdir(), "hub-hands-")), exe = join(folder, "hub-hands.exe");
  const source = fileURLToPath(new URL("../scripts/admin-hands/hub-hands.cs", import.meta.url));
  await new Promise((resolve, reject) => execFile("powershell.exe", ["-NoProfile", "-NonInteractive", "-Command",
    `Add-Type -TypeDefinition ([IO.File]::ReadAllText('${source}')) -ReferencedAssemblies System.Core, System.Web.Extensions -OutputType WindowsApplication -OutputAssembly '${exe}'`], {windowsHide: true},
  (error, _, complaint) => error ? reject(Error(complaint || error.message)) : resolve()));
  const children = [];
  const run = (pipe, allowed) => { const child = spawn(exe, [pipe, allowed], {windowsHide: true}); child.code = new Promise(resolve => child.once("exit", resolve)); children.push(child); return child; };
  t.after(async () => { for (const child of children) { child.kill(); await child.code; } await rm(folder, {recursive: true, force: true, maxRetries: 5, retryDelay: 100}); });

  const mine = pipeName(); let child;
  // No input is sent here: this test must never move the pointer of the PC it runs on.
  const admin = new AdminHands({pipe: mine, installed: async () => true, start: async () => { child ??= run(mine, process.execPath); }, startMs: 10_000});
  assert.equal(await admin.ready(), true); assert.equal(await admin.ready(), true);
  assert.equal(await run(mine, process.execPath).code, 3, "A second one with the same name does not run");
  admin.done(); await wait(100); assert.equal(await admin.ready(), true, "It takes the next connection too"); admin.done();

  const other = pipeName(), refused = [];
  run(other, "C:\\Somewhere\\HUB\\app-");
  const socket = await until(() => { if (refused.closed) return refused.closed; if (!refused.trying) { refused.trying = true; const s = connect(`\\\\.\\pipe\\${other}`); s.on("data", d => refused.push(String(d))); s.once("connect", () => { refused.met = true; }); s.on("error", () => {}); s.once("close", () => { refused.trying = false; if (refused.met) refused.closed = s; }); } }, "closed again", 10_000);
  assert.ok(socket); assert.deepEqual(refused.slice(), [], "Another program gets no greeting");
});
