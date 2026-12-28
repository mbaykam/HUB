import assert from "node:assert/strict";
import {execFile, spawn} from "node:child_process";
import {mkdtemp, rm} from "node:fs/promises";
import {createServer} from "node:http";
import {tmpdir} from "node:os";
import {join} from "node:path";
import test from "node:test";
import {fileURLToPath} from "node:url";
import WebSocket from "ws";
import {createLiveScreen} from "@minke/harness-overlay/host/live-screen.ts";
import {PictureGuarded} from "@minke/harness-overlay/host/live-picture.ts";
import {DesktopUnavailable} from "@minke/harness-overlay/host/desktop-helper.ts";
import {DesktopLock} from "@minke/harness-overlay/host/desktop-lock.ts";
import {WorkFeed} from "@minke/harness-overlay/host/live-work.ts";
import {PermissionScreens} from "@minke/harness-overlay/host/permission-screens.ts";

const windows = process.platform === "win32" ? false : "Windows only";
const wait = ms => new Promise(resolve => setTimeout(resolve, ms));
async function until(check, what, ms = 4000) {
  for (const end = Date.now() + ms;;) { const value = check(); if (value) return value; if (Date.now() > end) assert.fail("Timed out: " + what); await wait(10); }
}
const still = (width, height) => { const body = Buffer.alloc(14); body[0] = 1; for (const [at, value] of [[1, width], [3, height], [5, width], [7, height]]) body.writeUInt16LE(value, at); return body; };

/** HUB's live screen, a 1000x500 desktop, and a stand-in for the program that opens Windows' own 800x600 screen. */
async function setup(t, {installed = true} = {}) {
  const state = {guarded: false, opened: 0, closed: 0, comes: true, gone: false, own: [], permission: []};
  const lock = new DesktopLock(), live = createLiveScreen({
    reject: () => undefined, lock, work: new WorkFeed(),
    picture: {async next() { await wait(10); if (state.guarded) throw new PictureGuarded("Needs its extra program."); return still(1000, 500); }, forget() {}, dispose() {}},
    hands: {async handReady() { if (state.guarded) throw new DesktopUnavailable("Lock, sign-in or permission screen."); }, hand: event => state.own.push(event)},
    permission: {installed: async () => installed, async open() {
      if (!installed || !state.comes) return undefined;
      state.opened++;
      return {async look() { await wait(10); if (state.gone) throw Error("gone"); return state.guarded ? still(800, 600) : undefined; }, hand: event => state.permission.push(event), close: () => { state.closed++; }};
    }},
  });
  const server = createServer(); server.on("upgrade", live.upgrade); await new Promise(resolve => server.listen(0, "127.0.0.1", resolve));
  const phones = [];
  t.after(async () => { for (const phone of phones) phone.socket.terminate(); live.dispose(); lock.giveBack(); server.closeAllConnections(); await new Promise(resolve => server.close(resolve)); });
  const connect = async () => {
    const socket = new WebSocket(`ws://127.0.0.1:${server.address().port}/api/hub/live-screen`, {headers: {"x-hub-live-screen": "1"}});
    const phone = {socket, said: [], width: 0, ack: true, n: 0, send: value => socket.send(JSON.stringify(value)), last: kind => phone.said.filter(one => one.t === kind).at(-1),
      tap(...e) { phone.send({t: "in", id: phone.last("control").id, n: ++phone.n, at: Date.now(), e}); }};
    phones.push(phone);
    socket.on("message", (data, binary) => { if (!binary) { phone.said.push(JSON.parse(String(data))); return; } phone.width = data.readUInt16LE(6); phone.whole = data[5]; if (phone.ack) phone.send({t: "ack", n: data.readUInt32LE(1)}); });
    await until(() => phone.last("hello"), "greeting"); phone.send({t: "beat", at: Date.now()}); phone.send({t: "watch", source: "pc", size: "full"}); await until(() => phone.width || phone.last("screen"), "picture");
    return phone;
  };
  const control = async phone => { phone.send({t: "control", key: phone.last("hello").key}); await until(() => phone.last("control")?.on, "control"); };
  return {state, connect, control};
}

test("Windows' own screen takes the place of the picture, takes the taps, and the picture comes back", async t => {
  const {state, connect, control} = await setup(t), phone = await connect(); await control(phone);
  state.guarded = true; await until(() => phone.width === 800, "Windows' own screen"); assert.equal(phone.last("screen"), undefined, "No words in the way");
  await wait(60); phone.tap(["m", 790, 590], ["d", "l"], ["u", "l"], ["t", "secret"], ["k", "enter"]); await until(() => state.permission.length === 5, "taps");
  assert.deepEqual(state.permission.slice(0, 3), [{kind: "move", x: 790, y: 590}, {kind: "down", button: "left"}, {kind: "up", button: "left"}]);
  assert.deepEqual(state.own, [{kind: "up", button: "left"}], "Nothing is pressed or typed on the normal desktop");
  state.guarded = false; await until(() => phone.width === 1000, "the desktop is back"); assert.equal(state.closed, 1);
  phone.tap(["m", 1, 2]); await until(() => state.own.length === 2 || state.own.at(-1)?.kind === "move", "taps go to the desktop again");
});

test("it can be opened and answered when it was there before the phone", async t => {
  const {state, connect, control} = await setup(t); state.guarded = true;
  const phone = await connect(); await until(() => phone.width === 800, "shown"); await control(phone);
  await until(() => phone.last("notice")?.text !== undefined || true, "no notice needed"); await wait(60);
  phone.tap(["k", "esc"]); await until(() => state.permission.some(event => event.kind === "keys"), "answered");
  phone.send({t: "unwatch"}); await until(() => state.closed === 1, "closed when the phone looks away");
});

test("a tap meant for the picture before does not land on a prompt", async t => {
  const {state, connect, control} = await setup(t), phone = await connect(); await control(phone); await wait(50);
  phone.ack = false; state.guarded = true; await until(() => phone.width === 800, "shown, not drawn yet"); phone.tap(["d", "l"], ["u", "l"], ["k", "enter"]); await wait(100);
  assert.deepEqual(state.permission, []);
});

test("without the program, or when it does not come, the phone gets words", async t => {
  const without = await setup(t, {installed: false}), phone = await without.connect(); without.state.guarded = true;
  assert.equal((await until(() => phone.last("screen"), "words")).text, "Needs its extra program.");
  without.state.guarded = false; const before = phone.said.length; phone.width = 0; await until(() => phone.width === 1000, "and the picture comes back"); assert.ok(before);
  const late = await setup(t), other = await late.connect(); late.state.comes = false; late.state.guarded = true;
  assert.match((await until(() => other.last("screen"), "words")).text, /Trying again/); late.state.comes = true; await until(() => other.width === 800, "it came");
});

// Run by a normal user the real program can open no protected screen, so
// nothing on this PC is shown or pressed.
test("the real program answers HUB, says that the normal desktop is there, and ends by itself", {skip: windows, timeout: 90_000}, async t => {
  const folder = await mkdtemp(join(tmpdir(), "hub-permission-")), exe = join(folder, "hub-permission.exe"), source = fileURLToPath(new URL("../scripts/admin-hands/hub-permission.cs", import.meta.url));
  const user = await new Promise((resolve, reject) => execFile("powershell.exe", ["-NoProfile", "-NonInteractive", "-Command",
    `Add-Type -TypeDefinition ([IO.File]::ReadAllText('${source}')) -ReferencedAssemblies System.Core, System.Drawing, System.Web.Extensions -OutputType WindowsApplication -OutputAssembly '${exe}'; [Security.Principal.WindowsIdentity]::GetCurrent().User.Value`], {windowsHide: true},
  (error, out, complaint) => error ? reject(Error(complaint || error.message)) : resolve(out.trim())));
  const children = [], run = (pipe, allowed) => { const child = spawn(exe, ["serve", pipe, user, allowed], {windowsHide: true}); child.code = new Promise(resolve => child.once("exit", resolve)); children.push(child); return child; };
  t.after(async () => { for (const child of children) { child.kill(); await child.code; } await rm(folder, {recursive: true, force: true, maxRetries: 5, retryDelay: 100}); });
  const pipe = `hub-permission-test-${process.pid}`, screens = new PermissionScreens({pipe, installed: async () => true, start: async () => { if (!children.length) run(pipe, process.execPath); }, startMs: 20_000});
  const screen = await screens.open(AbortSignal.timeout(20_000)); assert.ok(screen);
  assert.equal(await screen.look({quality: 60, waitMs: 0, whole: true}), undefined); screen.hand({kind: "keys", keys: [0x87], extended: [false]}); screen.close();
  assert.equal(await children[0].code, 0, "It ends when nobody comes back");
  const other = `hub-permission-other-${process.pid}`; run(other, "C:\\Somewhere\\HUB\\app-");
  assert.equal(await new PermissionScreens({pipe: other, installed: async () => true, start: async () => {}, startMs: 3_000}).open(AbortSignal.timeout(20_000)), undefined, "Another program gets no greeting");
});
