import assert from "node:assert/strict";
import {execFile, spawn} from "node:child_process";
import {randomBytes} from "node:crypto";
import {mkdir, mkdtemp, readFile, rm, stat, writeFile} from "node:fs/promises";
import {createServer} from "node:http";
import {connect as connectPipe} from "node:net";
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
import {permissionKey, PermissionScreens} from "@minke/harness-overlay/host/permission-screens.ts";
import {makeKey, phoneCode, PhoneLine} from "./permission-phone.mjs";

const windows = process.platform === "win32" ? false : "Windows only";
const wait = ms => new Promise(resolve => setTimeout(resolve, ms));
async function until(check, what, ms = 4000) {
  for (const end = Date.now() + ms;;) { const value = await check(); if (value) return value; if (Date.now() > end) assert.fail("Timed out: " + what); await wait(10); }
}
const key64 = key => key.getPublicKey("base64");

/** HUB's live screen with a stand-in for the program that can see Windows' own screens. */
async function setup(t, options = {}) {
  const state = {guarded: false, installed: options.installed ?? true, offer: undefined, paired: [], opened: 0, closed: 0, heard: [], comes: true, hands: []};
  const picture = Buffer.alloc(15); picture[0] = 1; picture.writeUInt16LE(1000, 1); picture.writeUInt16LE(500, 3); picture.writeUInt16LE(1000, 5); picture.writeUInt16LE(500, 7);
  const lock = new DesktopLock(), live = createLiveScreen({
    reject: () => undefined, lock, work: new WorkFeed(), limits: {letGoMs: 400, ...options.limits},
    picture: {async next() { await wait(10); if (state.guarded) throw new PictureGuarded("Windows is showing a permission or sign-in screen."); return picture; }, forget() {}, dispose() {}},
    hands: {async handReady() { if (state.guarded) throw new DesktopUnavailable("No program can see it."); }, hand: event => state.hands.push(event)},
    permission: {installed: async () => state.installed, offer: async () => state.offer, pair: async key => { state.paired.push(key); },
      async open(heard, ended) { state.opened++; if (!state.comes) return undefined; state.say = heard; state.end = ended; return {send: data => state.heard.push(data), close: () => { state.closed++; }}; }},
  });
  const server = createServer(); server.on("upgrade", live.upgrade); await new Promise(resolve => server.listen(0, "127.0.0.1", resolve));
  const phones = [];
  t.after(async () => { for (const phone of phones) phone.socket.terminate(); live.dispose(); lock.giveBack(); server.closeAllConnections(); await new Promise(resolve => server.close(resolve)); });
  const connect = async () => {
    const socket = new WebSocket(`ws://127.0.0.1:${server.address().port}/api/hub/live-screen`, {headers: {"x-hub-live-screen": "1"}});
    const phone = {socket, said: [], sealed: [], send: value => socket.send(JSON.stringify(value)), last: kind => phone.said.filter(one => one.t === kind).at(-1)};
    phones.push(phone);
    socket.on("message", (data, binary) => { if (!binary) phone.said.push(JSON.parse(String(data))); else if (data[0] === 2) phone.sealed.push(data.subarray(1)); else phone.send({t: "ack", n: data.readUInt32LE(1)}); });
    await until(() => phone.last("hello"), "greeting"); phone.send({t: "beat", at: Date.now()}); phone.send({t: "watch", source: "pc", size: "full"});
    return phone;
  };
  const control = async phone => { phone.send({t: "control", key: phone.last("hello").key}); await until(() => phone.last("control")?.on, "control"); return phone.last("control").id; };
  return {state, connect, control, lock};
}

test("Windows' own screen is announced in words, and control can start in front of it", async t => {
  const {state, connect, control} = await setup(t), phone = await connect();
  assert.deepEqual(await until(() => phone.last("guard"), "told"), {t: "guard", shown: false, ready: true});
  state.guarded = true;
  await until(() => phone.last("guard").shown, "screen came up");
  assert.match((await until(() => phone.last("screen"), "words")).text, /permission or sign-in screen/);
  await control(phone); assert.match((await until(() => phone.last("notice"), "told")).text, /taps do nothing/);
  state.guarded = false; await until(() => !phone.last("guard").shown, "screen went away"); await until(() => phone.last("notice").text === "", "note went away");
});

test("without the program an older or newer phone gets words, and control is refused as before", async t => {
  const {state, connect} = await setup(t, {installed: false}), phone = await connect(); await wait(100);
  assert.equal(phone.last("guard"), undefined, "Nothing to say");
  state.guarded = true; assert.deepEqual(await until(() => phone.last("guard"), "told"), {t: "guard", shown: true, ready: false});
  phone.send({t: "control", key: phone.last("hello").key}); assert.equal((await until(() => phone.last("control"), "answer")).why, "unavailable");
});

test("HUB passes sealed bytes on for the phone in control only, and stops with it", async t => {
  const {state, connect, control, lock} = await setup(t), phone = await connect(), other = await connect(), open = key64(makeKey());
  phone.send({t: "seal", open}); await until(() => phone.last("sealed")?.on === false, "not in control"); assert.equal(state.opened, 0);
  const id = await control(phone);
  other.send({t: "seal", id, open}); await until(() => other.last("sealed")?.on === false, "another phone"); assert.equal(state.opened, 0);
  phone.send({t: "seal", id, open}); phone.send({t: "seal", id, d: Buffer.from("one").toString("base64")}); phone.send({t: "seal", id, d: Buffer.from("two").toString("base64"), hands: true});
  await until(() => state.heard.length === 3, "passed on"); assert.deepEqual(state.heard.map(String).slice(1), ["one", "two"]); assert.equal(state.heard[0].toString("base64"), open);
  state.say(Buffer.from("sealed picture")); await until(() => phone.sealed.length, "back to the phone"); assert.equal(String(phone.sealed[0]), "sealed picture"); assert.equal(other.sealed.length, 0);
  assert.deepEqual(state.hands, [], "Nothing of it reaches HUB's own hands");
  phone.send({t: "release"}); await until(() => state.closed === 1, "closed with control"); assert.equal(lock.held, false);
  state.say(Buffer.from("late")); await wait(50); assert.equal(phone.sealed.length, 1);
});

test("the phone is told when the program does not come or goes away", async t => {
  const {state, connect, control} = await setup(t), phone = await connect(), id = await control(phone);
  state.comes = false; phone.send({t: "seal", id, open: key64(makeKey())}); await until(() => phone.last("sealed")?.on === false, "did not come");
  state.comes = true; phone.said.length = 0; phone.send({t: "seal", id, open: key64(makeKey())}); await until(() => state.heard.length, "open");
  state.end(); await until(() => phone.last("sealed")?.on === false, "gone");
});

test("the installer's key reaches the phone, and only a key goes back", async t => {
  const {state, connect} = await setup(t, {installed: false}), phone = await connect(), offer = key64(makeKey()), mine = key64(makeKey());
  state.offer = offer; assert.equal((await until(() => phone.last("guard"), "offer")).offer, offer);
  phone.send({t: "pair", key: "../../somewhere"}); phone.send({t: "pair", key: mine}); await until(() => state.paired.length, "key"); assert.deepEqual(state.paired, [mine]);
  assert.equal(permissionKey(mine), mine); for (const bad of [undefined, "", mine + "\n", Buffer.alloc(65).toString("base64"), mine.slice(4)]) assert.equal(permissionKey(bad), undefined);
});

test("the phone's side comes to the same values as in the iPhone app's own test", () => {
  const key = n => makeKey(Buffer.alloc(32, n)), pc = key(0x11).getPublicKey(), line = new PhoneLine(pc, key(0x22), key(0x33)); line.answer(key(0x44).getPublicKey());
  assert.equal(phoneCode(pc, key(0x22).getPublicKey()), "PAVP5TY7VHKSGVWG");
  assert.equal(line.outKey.toString("hex"), "627ebe1980e5f9448943d08450f9cfb5a85f7cf48aa5560fba984f2036679904"); assert.equal(line.inKey.toString("hex"), "d4320c4f580a2212b47ad59d0ba1f96fc3b2dd39c31f9b9fc4786e861863b26e");
  assert.equal(line.seal({k: "bye"}).toString("hex"), "94289a855fbc6427052ef47a4152b4c46989891f76ce12ec986119"); assert.equal(line.seal({k: "bye"}).toString("hex"), "a5414bfcf9f17a9e7d4957fc97d2a8d5c9565a7d2b50de3bea5468");
});

// The real program, run by a normal user: it can then see no protected screen,
// so nothing on this PC is shown or pressed. scripts/permission-screens/README.md
// has the check with a real Windows prompt.
test("the real program connects only the phone whose code was typed, and listens to nobody else", {skip: windows, timeout: 120_000}, async t => {
  const folder = await mkdtemp(join(tmpdir(), "hub-permission-")), exe = join(folder, "hub-permission.exe"), phoneFile = join(folder, "phone.txt"), offer = join(folder, "offer.txt"), settings = join(folder, "private", "settings.json");
  const source = fileURLToPath(new URL("../scripts/permission-screens/hub-permission.cs", import.meta.url));
  const powershell = command => new Promise((resolve, reject) => execFile("powershell.exe", ["-NoProfile", "-NonInteractive", "-Command", command], {windowsHide: true}, (error, out, complaint) => error ? reject(Error(complaint || error.message)) : resolve(out.trim())));
  const user = await powershell(`Add-Type -TypeDefinition ([IO.File]::ReadAllText('${source}')) -ReferencedAssemblies System.Core, System.Drawing, System.Numerics, System.Web.Extensions -OutputType ConsoleApplication -OutputAssembly '${exe}'; [Security.Principal.WindowsIdentity]::GetCurrent().User.Value`);
  await mkdir(join(folder, "private"));
  const children = [], run = (...args) => { const child = spawn(exe, args, {windowsHide: true}); child.said = ""; child.stdout.on("data", d => { child.said += d; }); child.code = new Promise(resolve => child.once("exit", resolve)); children.push(child); return child; };
  t.after(async () => { for (const child of children) { child.kill(); await child.code; } await rm(folder, {recursive: true, force: true, maxRetries: 5, retryDelay: 100}); });

  // Another program swaps the phone's key for its own: the code from the phone no longer fits.
  const phone = makeKey(), thief = makeKey();
  const setup = run("setup", user, phoneFile), pcKey = await until(async () => { const text = await readFile(offer, "utf8").catch(() => ""); return text && Buffer.from(text, "base64"); }, "offer", 15_000);
  await writeFile(phoneFile, key64(thief)); setup.stdin.write(phoneCode(pcKey, phone.getPublicKey()) + "\n"); await until(() => setup.said.includes("not the code"), "swapped key refused", 10_000);
  await assert.rejects(stat(settings)); await writeFile(phoneFile, key64(phone));
  setup.stdin.write(phoneCode(pcKey, phone.getPublicKey()).toLowerCase().replace(/(.{4})/g, "$1 ").replaceAll("0", "o") + "\n"); assert.equal(await setup.code, 0, setup.said); await assert.rejects(stat(offer), "The offer is gone");

  const pipe = "hub-permission-test-" + randomBytes(6).toString("hex"); let started = 0;
  const screens = new PermissionScreens(folder, {pipe, exe, offer, start: async () => { started++; run("serve", pipe); }, startMs: 15_000});
  const meet = async key => {
    const heard = [], state = {ended: false}, line = new PhoneLine(pcKey, key);
    const wire = await screens.open(data => heard.push(Buffer.from(data)), () => { state.ended = true; }, AbortSignal.timeout(20_000)); assert.ok(wire);
    wire.send(line.opening); line.answer(await until(() => heard.shift(), "answer", 5000));
    return {heard, state, line, wire};
  };
  const good = await meet(phone); good.wire.send(good.line.seal({k: "look", whole: true, q: 60, wait: 0}));
  assert.deepEqual([...good.line.unseal(await until(() => good.heard.shift(), "look"))], [2], "The normal desktop is not shown");
  good.wire.send(good.line.seal({k: "hands", turn: 0, e: [["m", 1, 1], ["d", "l"], ["u", "l"], ["t", "x"]]})); await wait(200); assert.equal(good.state.ended, false);
  const again = good.line.seal({k: "look", whole: true, q: 60, wait: 0}); good.wire.send(again); assert.ok(await until(() => good.heard.shift(), "second look"));
  good.wire.send(again); await until(() => good.state.ended, "a repeated message ends the line");

  const bad = await meet(thief); bad.wire.send(bad.line.seal({k: "look", whole: true, q: 60, wait: 0}));
  await until(() => bad.state.ended, "another key ends the line"); assert.equal(bad.heard.length, 0, "It is told nothing");
  const noise = connectPipe(`\\\\.\\pipe\\${pipe}`), closed = new Promise(resolve => noise.once("close", resolve)); noise.on("error", () => {}); noise.write(Buffer.concat([Buffer.from([65, 0, 0, 0]), Buffer.alloc(65, 4)])); await closed;
  const last = await meet(phone); last.wire.send(last.line.seal({k: "look", whole: true, q: 60, wait: 0})); assert.ok(await until(() => last.heard.shift(), "the owner still gets in")); last.wire.close();
  assert.ok(started >= 1);
});
