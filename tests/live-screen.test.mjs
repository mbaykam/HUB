import test from "node:test";
import assert from "node:assert/strict";
import {createServer} from "node:http";
import WebSocket from "ws";
import {createLiveScreen, LinkPace, readHands} from "@minke/harness-overlay/host/live-screen.ts";
import {PictureTrouble} from "@minke/harness-overlay/host/live-picture.ts";
import {describeWork, WorkFeed} from "@minke/harness-overlay/host/live-work.ts";
import {DesktopBehind} from "@minke/harness-overlay/host/desktop-helper.ts";
import {DesktopLock} from "@minke/harness-overlay/host/desktop-lock.ts";
import {CloudflareAccessGateway} from "../packages/remote-access/src/cloudflare.ts";

const wait = ms => new Promise(resolve => setTimeout(resolve, ms));
async function until(check, what, ms = 4000) {
  const end = Date.now() + ms;
  for (;;) { const value = check(); if (value) return value; if (Date.now() > end) assert.fail("Timed out: " + what); await wait(5); }
}
const listen = server => new Promise(resolve => server.listen(0, "127.0.0.1", () => resolve(server.address().port)));
const HEADERS = {cookie: "fixture=allowed", "x-hub-live-screen": "1"};

/** A 1000x500 screen; whole pictures carry one area. */
function screenPicture(whole) {
  const head = Buffer.alloc(15);
  head[0] = whole ? 1 : 0; head.writeUInt16LE(1000, 1); head.writeUInt16LE(500, 3); head.writeUInt16LE(1000, 5); head.writeUInt16LE(500, 7); head[13] = 1;
  if (!whole) return head;
  head[14] = 1;
  const area = Buffer.alloc(12); area.writeUInt16LE(1000, 4); area.writeUInt16LE(500, 6); area.writeUInt32LE(4, 8);
  return Buffer.concat([head, area, Buffer.from([0xff, 0xd8, 0xff, 0xd9])]);
}

async function setup(t, options = {}) {
  const hands = [], wishes = [], lock = new DesktopLock(), work = options.work ?? new WorkFeed();
  const state = {signedIn: true, ready: undefined, trouble: undefined, watched: 0, woken: 0, aside: 0, done: 0};
  const live = createLiveScreen({
    reject: request => request.headers.cookie === "fixture=allowed" && state.signedIn ? undefined : 401,
    picture: {
      async next(viewer, wish) { wishes.push({viewer, ...wish}); await wait(wish.whole ? 1 : 20); if (state.trouble) throw new PictureTrouble(state.trouble); return screenPicture(wish.whole); },
      forget() {}, dispose() {},
    },
    hands: {async handReady() { if (state.ready) throw state.ready; }, hand: event => hands.push(event), async aside() { state.aside++; state.ready = undefined; }, done() { state.done++; }},
    lock, work, browser: options.browser, watched: () => state.watched++, wake: async () => { state.woken++; }, limits: options.limits,
  });
  const server = createServer((_, response) => { response.writeHead(404); response.end(); });
  server.on("upgrade", live.upgrade);
  const port = await listen(server), phones = [];
  t.after(async () => { for (const phone of phones) phone.socket.terminate(); live.dispose(); lock.giveBack(); server.closeAllConnections(); await new Promise(resolve => server.close(resolve)); });

  const connect = async (extra = {}) => {
    const socket = new WebSocket(extra.url ?? `ws://127.0.0.1:${port}/api/hub/live-screen`, {headers: {...HEADERS, ...extra.headers}});
    const phone = {socket, said: [], pictures: [], closed: undefined, ack: extra.ack ?? true, n: 0, clock: 0,
      send: value => socket.send(JSON.stringify(value)),
      last: kind => phone.said.filter(one => one.t === kind).at(-1),
      in(e, more = {}) { phone.send({t: "in", id: phone.last("control").id, n: ++phone.n, at: Date.now() - phone.clock, e, ...more}); }};
    phones.push(phone);
    socket.on("message", (data, binary) => {
      if (!binary) { phone.said.push(JSON.parse(String(data))); return; }
      phone.pictures.push(data); if (phone.ack) phone.send({t: "ack", n: data.readUInt32LE(1)});
    });
    socket.on("close", code => { phone.closed = code; });
    const refused = await new Promise(resolve => { socket.once("open", () => resolve(undefined)); socket.once("unexpected-response", (_, response) => resolve(response.statusCode)); socket.on("error", () => resolve("error")); });
    if (refused) return {refused};
    phone.send({t: "beat", at: Date.now()});
    await until(() => phone.last("hello"), "greeting");
    return phone;
  };
  const control = async phone => {
    phone.send({t: "watch", source: "pc", size: "full"});
    await until(() => phone.pictures.length, "first picture");
    phone.send({t: "control", key: phone.last("hello").key});
    await until(() => phone.last("control")?.on, "control");
  };
  return {hands, wishes, lock, state, connect, control, port, live};
}

test("the live screen opens only for the signed-in app, never for a web page", async t => {
  const {connect, port} = await setup(t);
  assert.equal((await connect({headers: {cookie: "fixture=other"}})).refused, 401);
  assert.equal((await connect({headers: {origin: "https://hub.example"}})).refused, 403, "Another site");
  assert.equal((await connect({headers: {origin: "null"}})).refused, 403);
  assert.equal((await connect({headers: {origin: `http://127.0.0.1:${port}`, "x-hub-live-screen": ""}})).refused, 403, "HUB's own page, which cannot add the header");
  assert.equal((await connect({headers: {"sec-fetch-site": "same-origin"}})).refused, 403);
  assert.equal((await connect({headers: {"x-hub-live-screen": "0"}})).refused, 403);
  assert.ok((await connect()).last("hello").key);
});

test("oversized, binary and broken messages end the connection", async t => {
  const {connect} = await setup(t);
  const large = await connect(); large.send({t: "beat", at: 1, pad: "x".repeat(20_000)});
  assert.equal(await until(() => large.closed, "too large"), 1009);
  const broken = await connect(); broken.socket.send("{");
  assert.equal(await until(() => broken.closed, "broken"), 1008);
  const binary = await connect(); binary.socket.send(Buffer.from("{}"), {binary: true});
  assert.equal(await until(() => binary.closed, "binary"), 1008);
});

test("the connection and control end when the sign-in ends", async t => {
  const {connect, control, state, lock, hands} = await setup(t, {limits: {signInCheckMs: 30, letGoMs: 60, lostMs: 100_000}});
  const phone = await connect(); await control(phone);
  phone.in([["d", "l"]]); await until(() => hands.length, "press");
  state.signedIn = false;
  assert.equal(await until(() => phone.closed, "closed"), 4401);
  assert.equal(lock.held, false);
  assert.ok(hands.some(event => event.kind === "up"), "A held button is let go");
});

test("pictures wait for the phone to confirm them and carry only changes after the first", async t => {
  const {connect, wishes, state} = await setup(t, {limits: {underWay: 3}});
  const phone = await connect({ack: false});
  phone.send({t: "watch", source: "pc", size: "full"});
  await until(() => phone.pictures.length === 3, "three pictures"); await wait(120);
  assert.equal(phone.pictures.length, 3, "No more unconfirmed pictures than agreed");
  assert.deepEqual(wishes.slice(0, 2).map(wish => wish.whole), [true, false]);
  assert.deepEqual([phone.pictures[0][0], phone.pictures[0].readUInt32LE(1), phone.pictures[0].readUInt16LE(6)], [1, 1, 1000]);
  phone.ack = true; phone.send({t: "ack", n: 3});
  await until(() => phone.pictures.length > 4, "goes on");
  assert.ok(state.watched > 0);
});

test("one large picture is confirmed before the next is sent", async t => {
  const {connect} = await setup(t, {limits: {underWayBytes: 20}});
  const phone = await connect({ack: false}); phone.send({t: "watch", source: "pc", size: "full"});
  await until(() => phone.pictures.length, "picture"); await wait(150); assert.equal(phone.pictures.length, 1);
  phone.send({t: "ack", n: 1}); await until(() => phone.pictures.length > 1, "next");
});

test("the small window asks for a small picture and does not count as watching", async t => {
  const {connect, wishes, state} = await setup(t);
  const phone = await connect(); phone.send({t: "watch", source: "pc", size: "small"});
  await until(() => phone.pictures.length, "picture");
  assert.equal(wishes[0].width, 640); assert.equal(state.watched, 0);
  phone.send({t: "control", key: phone.last("hello").key});
  assert.equal((await until(() => phone.last("control"), "answer")).why, "not-watching");
});

test("a screen that cannot be shown says why, wakes the screen saver and recovers with a whole picture", async t => {
  const {connect, state, wishes} = await setup(t);
  state.trouble = "Windows is locked.";
  const phone = await connect(); phone.send({t: "watch", source: "pc", size: "full"});
  assert.equal((await until(() => phone.last("screen"), "reason")).text, "Windows is locked.");
  await until(() => state.woken === 1, "woken");
  state.trouble = undefined;
  await until(() => phone.pictures.length, "recovers");
  assert.equal(phone.pictures[0][5], 1); assert.ok(wishes.at(-1));
});

test("control needs the key of this connection, pauses the assistant and gives the PC back", async t => {
  const {connect, control, lock, hands} = await setup(t);
  const phone = await connect(), other = await connect();
  phone.send({t: "watch", source: "pc", size: "full"}); await until(() => phone.pictures.length, "picture");
  phone.send({t: "control", key: other.last("hello").key});
  assert.equal((await until(() => phone.last("control"), "refusal")).why, "refused"); assert.equal(lock.held, false);
  phone.send({t: "control"}); await until(() => phone.said.filter(one => one.why === "refused").length === 2, "no key");
  await control(phone); assert.equal(lock.held, true);
  await until(() => other.last("work").owner === true, "others see that the owner is in control");
  phone.in([["m", 250, 100], ["d", "l"], ["u", "l"]]);
  await until(() => hands.length === 3, "click");
  assert.deepEqual(hands, [{kind: "move", x: 250, y: 100}, {kind: "down", button: "left"}, {kind: "up", button: "left"}]);
  let resumed; void lock.free(new AbortController().signal).then(value => { resumed = value; });
  phone.send({t: "release"}); await until(() => resumed, "assistant carries on");
  assert.equal(resumed, "resumed"); assert.equal(lock.held, false); assert.equal(phone.last("control").on, false);
});

test("control that Windows refuses is explained and does not block the assistant", async t => {
  const {connect, state, lock} = await setup(t); state.ready = new Error("The window in front runs as administrator.");
  const phone = await connect(); phone.send({t: "watch", source: "pc", size: "full"}); await until(() => phone.pictures.length, "picture");
  phone.send({t: "control", key: phone.last("hello").key});
  const answer = await until(() => phone.last("control"), "answer");
  assert.deepEqual([answer.on, answer.why, answer.text], [false, "unavailable", "The window in front runs as administrator."]); assert.equal(lock.held, false);
  assert.equal(state.done, 1);
});

test("an administrator window in front does not lock the owner out, and showing the desktop gets past it", async t => {
  const {connect, control, state, lock} = await setup(t); state.ready = new DesktopBehind("In front.");
  const phone = await connect(); phone.send({t: "aside"}); await control(phone); assert.equal(lock.held, true);
  assert.equal((await until(() => phone.last("notice"), "told")).behind, true); assert.equal(state.aside, 0, "Only the owner in control can do this");
  phone.send({t: "aside"}); await until(() => state.aside === 1, "desktop shown");
  await until(() => phone.last("notice").text === "", "the note goes away"); assert.equal(phone.last("notice").behind, undefined);
  assert.equal(state.done, 0); phone.send({t: "release"}); await until(() => state.done === 1, "the administrator program is let go");
});

test("the small window is a glance, not a film", async t => {
  const {connect} = await setup(t, {limits: {smallEveryMs: 400}});
  const phone = await connect(); phone.send({t: "watch", source: "pc", size: "small"}); await until(() => phone.pictures.length, "picture"); await wait(1_000);
  assert.ok(phone.pictures.length <= 4, String(phone.pictures.length));
});

test("a click can hold Ctrl or Shift, and the keys are let go when the phone goes quiet", async t => {
  const {connect, control, hands} = await setup(t);
  const phone = await connect(); await control(phone);
  phone.in([["m", 10, 20], ["d", "l", "ctrl+shift"], ["u", "l"]]); await until(() => hands.length === 3, "click");
  assert.deepEqual(hands[1], {kind: "down", button: "left", holding: [0x11, 0x10]});
  phone.in([["d", "l", "win"]]); assert.equal((await until(() => phone.last("dropped"), "refused")).why, "invalid");
  assert.equal(hands.length, 3, "Nothing is pressed when a key may not be held");
  phone.in([["d", "l", "ctrl"]]); await until(() => hands.length === 4, "press");
  phone.send({t: "release"}); await until(() => hands.at(-1).kind === "release", "let go");
  assert.deepEqual(hands.slice(4), [{kind: "up", button: "left"}, {kind: "release"}]);
});

test("repeated, late and foreign input is dropped, but a held button is always let go", async t => {
  const {connect, control, hands} = await setup(t);
  const phone = await connect(); await control(phone);
  phone.in([["t", "a"]]); await until(() => hands.length === 1, "first");
  phone.in([["t", "b"]], {n: 1}); phone.in([["t", "c"]], {id: "someone-else"});
  phone.n = 10; phone.in([["d", "l"]]); await until(() => hands.length === 2, "press");
  phone.in([["m", 1, 1], ["u", "l"], ["d", "l"]], {at: Date.now() - 4000});
  assert.equal((await until(() => phone.last("dropped"), "told")).why, "late");
  assert.deepEqual(hands.slice(1), [{kind: "down", button: "left"}, {kind: "up", button: "left"}]);
  phone.in([["t", "x"]], {at: undefined}); await until(() => phone.said.filter(one => one.t === "dropped").length === 2, "no time");
  phone.in([["t", "ığüşöçİ"]], {at: Date.now() - 3000}); await until(() => hands.length === 4, "slow text still arrives");
  assert.equal(hands[3].text, "ığüşöçİ");
});

test("input from an ended control does nothing on the next one", async t => {
  const {connect, control, hands} = await setup(t);
  const phone = await connect(); await control(phone);
  const old = phone.last("control").id;
  phone.send({t: "release"}); await until(() => phone.last("control").on === false, "ended");
  const before = hands.length; phone.send({t: "control", key: phone.last("hello").key}); await until(() => phone.last("control").on, "again");
  phone.in([["t", "replayed"]], {id: old}); phone.in([["t", "new"]]); await until(() => hands.length > before, "new input");
  assert.deepEqual(hands.slice(before), [{kind: "text", text: "new"}]);
});

test("a quiet phone lets go of buttons first and then loses control; no input ends it too", async t => {
  const quiet = await setup(t, {limits: {letGoMs: 100, lostMs: 260}});
  const phone = await quiet.connect(); phone.ack = false; await quiet.control(phone);
  phone.in([["d", "l"]]); await until(() => quiet.hands.some(event => event.kind === "up"), "let go"); assert.equal(phone.last("control").on, true);
  assert.equal((await until(() => phone.last("control").on === false && phone.last("control"), "lost")).why, "lost"); assert.equal(quiet.lock.held, false);
  const idle = await setup(t, {limits: {letGoMs: 100, idleMs: 200}});
  const other = await idle.connect(); await idle.control(other);
  assert.equal((await until(() => other.last("control").on === false && other.last("control"), "idle")).why, "idle");
});

test("losing the connection or leaving the picture ends control at once", async t => {
  const {connect, control, lock, hands} = await setup(t);
  const phone = await connect(); await control(phone); phone.in([["d", "r"]]); await until(() => hands.length, "press");
  phone.socket.terminate(); await until(() => !lock.held, "given back");
  assert.deepEqual(hands.slice(-2), [{kind: "up", button: "right"}, {kind: "release"}]);
  const next = await connect(); await control(next); next.send({t: "watch", source: "pc", size: "small"});
  await until(() => next.last("control").on === false, "small window ends control"); assert.equal(lock.held, false);
});

test("the newest phone takes control over and the old one is told", async t => {
  const {connect, control, lock, hands} = await setup(t);
  const first = await connect(), second = await connect(); await control(first); await control(second);
  assert.equal(first.last("control").why, "moved"); assert.equal(lock.held, true);
  const before = hands.length; first.send({t: "in", id: "x", n: 5, at: Date.now(), e: [["t", "old"]]}); second.in([["t", "new"]]);
  await until(() => hands.length > before, "input"); assert.equal(hands.at(-1).text, "new");
});

test("a batch of input is checked completely before any of it happens", () => {
  const screen = {width: 1000, height: 500};
  assert.deepEqual(readHands([["m", -5, 9000], ["w", 99999, true]], screen), [{kind: "move", x: 0, y: 499}, {kind: "wheel", delta: 2400, horizontal: true}]);
  assert.deepEqual(readHands([["k", "ctrl+c"]], screen)[0].keys, [0x11, 0x43]);
  for (const bad of [[], [["d", "constructor"]], [["m", "1", 2]], [["m", NaN, 2]], [["t", ""]], [["t", "x".repeat(2001)]], [["run", "calc"]], [["k", "win+l"]], "text", Array(65).fill(["u", "l"])]) assert.throws(() => readHands(bad, screen));
});

test("a slow line gets coarser pictures and a good one keeps its quality", () => {
  const good = new LinkPace(), slow = new LinkPace();
  for (let i = 0; i < 20; i++) { good.confirmed(60 + i % 3, 40_000); slow.confirmed(i ? 900 : 60, 40_000); }
  assert.equal(good.quality, 78); assert.equal(slow.quality, 30); assert.equal(slow.slow, true);
  for (let i = 0; i < 20; i++) slow.confirmed(70, 40_000);
  assert.equal(slow.quality, 78, "It recovers");
  assert.equal(new LinkPace().room, 1, "An unknown line starts carefully"); assert.equal(good.room, 5);
  const bad = new LinkPace(); for (let i = 0; i < 20; i++) bad.confirmed(i ? 900 : 60, 40_000); assert.equal(bad.room, 1);
});

test("the assistant's browser is shown for the chat that works, and not sent again while it is still", async t => {
  const tab = (id, owner) => ({sessionId: id, ownerSessionId: owner, title: "", url: "https://example.com", status: "ready", owner: "agent"}), asked = [];
  const browser = {async query(query) { asked.push(query); return query.type === "list" ? [tab("b1", "chat-1"), tab("b2", "chat-2")] : {tab: tab(query.sessionId, query.ownerSessionId), capturedAt: 1, width: 800, height: 600, mimeType: "image/jpeg", data: "/9j/2Q=="}; }};
  const {connect} = await setup(t, {browser});
  const phone = await connect(); phone.send({t: "watch", source: "browser", size: "full", sessionId: "chat-1"});
  await until(() => phone.pictures.length === 2, "pictures");
  assert.equal(asked.find(query => query.type === "frame").sessionId, "b1");
  assert.deepEqual([phone.pictures[0][19], phone.pictures[1][19]], [1, 0]); assert.equal(phone.pictures[0].readUInt16LE(6), 800);
  phone.send({t: "control", key: phone.last("hello").key}); assert.equal((await until(() => phone.last("control"), "no control of a page")).on, false);
});

test("the live screen passes the gateway used from outside the house", async t => {
  const {port, connect, control, hands} = await setup(t);
  const free = createServer(), originPort = await listen(free); await new Promise(resolve => free.close(resolve));
  const gateway = new CloudflareAccessGateway({
    config: {hostname: "hub.example.com", teamDomain: "team.cloudflareaccess.com", audience: "a".repeat(32), tunnel: "hub", configPath: "/tmp/hub.yml", originPort},
    async verifyToken(token) { if (token !== "valid") throw new Error("invalid"); },
  });
  gateway.setTarget(`http://127.0.0.1:${port}`); await gateway.start(); t.after(() => gateway.stop());
  const url = `ws://127.0.0.1:${originPort}/api/hub/live-screen`;
  assert.equal((await connect({url, headers: {host: "hub.example.com", "cf-access-jwt-assertion": "other"}})).refused, 403);
  const outside = {host: "hub.example.com", "cf-access-jwt-assertion": "valid"};
  assert.notEqual((await connect({url, headers: {...outside, cookie: "fixture=other"}})).refused, undefined, "HUB's own sign-in still counts");
  assert.notEqual((await connect({url, headers: {...outside, origin: "https://other.example"}})).refused, undefined);
  const phone = await connect({url, headers: outside}); await control(phone); phone.in([["t", "ok"]]);
  await until(() => hands.length, "input through the gateway"); assert.equal(hands[0].text, "ok");
});

test("work is told in plain words without typed text or page content", () => {
  assert.deepEqual(describeWork("mcp__hub__hub_desktop_act", JSON.stringify({steps: [{action: "click"}, {action: "type", text: "secret words"}, {action: "click"}]})), {kind: "pc", text: "Clicking, typing"});
  assert.deepEqual(describeWork("browser_navigate", {url: "https://www.example.com/a?token=1"}), {kind: "browser", text: "Opening example.com"});
  assert.deepEqual(describeWork("browser_fill", "{broken"), {kind: "browser", text: "Filling in a field"});
  assert.equal(describeWork("read", {}), undefined); assert.equal(describeWork(undefined, {}), undefined);
});

test("work appears with the first step, follows it, ends with the reply and then leaves", async t => {
  let now = 1000;
  const feed = new WorkFeed({now: () => now});
  let changes = 0; t.after(feed.listen(() => changes++));
  const chat = {header: {id: "chat-1"}}, call = (name, args, seq) => feed.event(chat, {type: "tool/call", seq, data: {name, arguments: args}});
  call("read", {}, 1); assert.deepEqual(feed.list(), []);
  call("hub_desktop_look", {}, 2); now = 2000; call("hub_desktop_act", {action: "scroll"}, 3);
  assert.equal(feed.list().length, 1); assert.equal(feed.list()[0].text, "Scrolling"); assert.equal(feed.list()[0].startedAt, 1000);
  feed.event({header: {id: "hub-eval-1"}}, {type: "tool/call", seq: 1, data: {name: "browser_open"}}); assert.equal(feed.list().length, 1);
  now = 3000; feed.event(chat, {type: "turn/end", seq: 9}); assert.equal(feed.list()[0].endedAt, 3000); assert.equal(feed.list()[0].text, "Done");
  now = 12_000; assert.deepEqual(feed.list(), []);
  call("hub_desktop_look", {}, 20); assert.notEqual(feed.list()[0].id, "pc:chat-1:2", "New work has a new id"); assert.ok(changes > 3);
  now = 60_000; assert.ok(feed.list().find(work => work.kind === "pc").endedAt, "Work that went quiet ends");
});
