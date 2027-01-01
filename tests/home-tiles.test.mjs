import assert from "node:assert/strict";
import {mkdir, mkdtemp, readFile, readdir, rm, writeFile} from "node:fs/promises";
import {createServer, request} from "node:http";
import {tmpdir} from "node:os";
import {join} from "node:path";
import test from "node:test";
import {HOME_BUILT_IN, HOME_TILES_TOOLS, HomeTilesService, homeTileContent, installHomeTiles} from "../packages/harness-overlay/src/host/home-tiles.ts";

const NOW = 1798040000000, UUID = "11111111-1111-4111-8111-111111111111";
const SAMPLES = {
  number: {kind: "number", title: "Weight", value: "71.4 kg", detail: "Since Monday"},
  countdown: {kind: "countdown", title: "Trip to Rome", date: "2027-03-14", tint: "warm", icon: "plane"},
  list: {kind: "list", title: "Shopping", items: ["Milk", "Bread"], wide: true},
  progress: {kind: "progress", title: "Book", progress: 0.4, icon: "book"},
  chart: {kind: "chart", title: "Sleep", points: [7, 6.5, 8]},
  shortcut: {kind: "shortcut", title: "Snake", open: {type: "app", id: UUID}},
};
async function fixture(t, waitMs = 60_000, hiddenAtFirst = []) {
  const root = await mkdtemp(join(tmpdir(), "hub-home-tiles-"));
  t.after(() => rm(root, {recursive: true, force: true}));
  let now = NOW;
  const make = () => new HomeTilesService(root, () => now, waitMs, hiddenAtFirst);
  return {root, file: join(root, "tiles.json"), service: make(), make, later: ms => { now += ms; }};
}
/** The real route over a real local connection. */
async function served(t, f) {
  let route, tool, reject, removed = 0;
  const off = installHomeTiles({webServer: {register: r => { route = r; return () => { removed++; }; }}, connection: {requestRejection: () => reject}, tools: {register: x => { tool = x; return () => { removed++; }; }}}, f.service);
  const server = createServer((req, res) => void route.handler(req, res));
  await new Promise(done => server.listen(0, "127.0.0.1", done));
  t.after(() => { off(); server.closeAllConnections(); server.close(); });
  const url = `http://127.0.0.1:${server.address().port}/api/hub/home-tiles`;
  const call = async (method, input, {query = "", headers = {"x-hub-home-tiles": "1"}} = {}) => {
    const res = await fetch(url + query, {method, headers, body: input === undefined ? undefined : typeof input === "string" ? input : JSON.stringify(input)});
    return {code: res.status, body: await res.json()};
  };
  return {url, call, off, route, tool, removed: () => removed, reject: value => { reject = value; }, use: async args => JSON.parse(await tool.execute(args))};
}
const until = async check => { for (let i = 0; i < 400; i++) { if (check()) return; await new Promise(done => setTimeout(done, 5)); } assert.fail("timed out"); };
const shown = view => view.order.filter(id => !view.hidden.includes(id));

test("each kind is checked, with its defaults", () => {
  assert.deepEqual(homeTileContent({kind: "number", title: " Wei\u0007ght ", value: " 71 "}), {kind: "number", title: "Weight", tint: "blue", icon: "star", wide: false, value: "71"});
  for (const [kind, input] of Object.entries(SAMPLES)) assert.equal(homeTileContent(input).kind, kind);
  const needs = {number: "value", countdown: "date", list: "items", progress: "progress", chart: "points", shortcut: "open"};
  for (const [kind, field] of Object.entries(needs)) assert.throws(() => homeTileContent({kind, title: "X"}), new RegExp(`needs ${field}`));
  const bad = (change, message) => assert.throws(() => homeTileContent({...SAMPLES.number, ...change}), error => error.status === 400 && message.test(error.message), JSON.stringify(change));
  bad({kind: "weather"}, /kind must be one of: number/);
  bad({title: "  "}, /title/); bad({title: undefined}, /title/); bad({title: "x".repeat(41)}, /at most 40/); bad({title: 5}, /must be text/);
  bad({value: "x".repeat(17)}, /at most 16/); bad({detail: "x".repeat(81)}, /at most 80/);
  bad({tint: "pink"}, /tint/); bad({wide: "yes"}, /wide/);
  for (const date of ["2027-02-30", "2027-13-01", "14.03.2027", 20270314]) bad({date}, /real day/);
  for (const items of [[], ["a", "b", "c", "d", "e"], "Milk"]) bad({items}, /one to four/);
  bad({items: [" "]}, /empty/); bad({items: ["x".repeat(61)]}, /at most 60/);
  for (const progress of [-0.1, 1.1, NaN, "0.5"]) bad({progress}, /0 to 1/);
  for (const points of [[1], Array(41).fill(1), [1, Infinity], [1, "2"], "12"]) bad({points}, /2 to 40/);
  assert.equal(homeTileContent({kind: "progress", title: "None yet", progress: 0}).progress, 0);
  assert.equal(homeTileContent({...SAMPLES.number, icon: "unicorn"}).icon, "star", "an unknown icon is not an error");
  assert.ok(homeTileContent({...SAMPLES.number, title: "Half \ud83d"}).title.isWellFormed());
});

test("what a tile opens is checked", () => {
  const open = value => homeTileContent({kind: "shortcut", title: "Go", open: value}).open;
  assert.deepEqual(open({type: "calendar", id: "ignored"}), {type: "calendar"});
  assert.deepEqual(open({type: "notes"}), {type: "notes"});
  assert.deepEqual(open({type: "project", id: UUID}), {type: "project", id: UUID});
  assert.deepEqual(open({type: "link", url: "https://example.com/a?b=1"}), {type: "link", url: "https://example.com/a?b=1"});
  for (const value of [{type: "app"}, {type: "project", id: "../x"}, {type: "link"}, {type: "link", url: "http://example.com"}, {type: "link", url: "javascript:alert(1)"},
    {type: "link", url: "https://me:pw@example.com"}, {type: "link", url: "https://me@example.com"}, {type: "link", url: "nonsense"}, {type: "link", url: "https://example.com/" + "a".repeat(2000)}, {type: "settings"}, "app", {}])
    assert.throws(() => open(value), error => error.status === 400, JSON.stringify(value));
});

test("a new Home has the built-in tiles and saves nothing until a change", async t => {
  const f = await fixture(t);
  assert.deepEqual(await f.service.view(), {revision: 0, order: ["stocks", "coming", "todo", "schedule", "usage", "work", "pc", "steps", "notes"], hidden: [], tiles: [], removed: [], sizes: {}, canUndo: false});
  const real = new HomeTilesService(f.root);
  assert.deepEqual(shown(await real.view()), ["stocks", "coming", "todo", "schedule", "usage", "work"], "the rest waits in the menu");
  assert.deepEqual(await readdir(f.root), []);
  await f.service.show("usage"); await f.service.move("stocks", 0); await f.service.place("stocks", "top");
  assert.equal((await f.service.view()).revision, 0, "a change that changes nothing does not count");
});

test("hide, show, move, remove and restore, and they survive a restart", async t => {
  const f = await fixture(t);
  await f.service.hide("usage"); await f.service.hide("usage");
  await f.service.move("notes", 0); await f.service.move("stocks", 99); await f.service.move("work", -5);
  let view = await f.make().view();
  assert.equal(view.revision, 4);
  assert.deepEqual(view.order, ["work", "notes", "coming", "todo", "schedule", "usage", "pc", "steps", "stocks"]);
  assert.deepEqual(view.hidden, ["usage"]);
  await f.service.show("usage");
  const {result: id} = await f.service.add(SAMPLES.list, "assistant");
  assert.match(id, /^c-[0-9a-f]{8}$/);
  await f.service.move(id, 1); await f.service.hide(id); await f.service.remove(id);
  await f.service.remove("pc");
  view = await f.make().view();
  assert.deepEqual([view.hidden, view.tiles, view.removed.map(x => x.id), view.order.includes(id)], [["pc"], [], [id], false]);
  await assert.rejects(f.service.show(id), error => error.status === 404 && /Restore/.test(error.message));
  await f.service.restore(id);
  view = await f.service.view();
  assert.deepEqual([view.order.at(-1), view.hidden, view.removed], [id, ["pc"], []]);
  assert.equal(view.tiles[0].createdAt, NOW);
  for (const work of [() => f.service.hide("nope"), () => f.service.restore("nope"), () => f.service.move(undefined, 1)]) await assert.rejects(work(), error => error.status === 404);
  await assert.rejects(f.service.move("usage", "2"), error => error.status === 400);
});

test("a tile keeps the size it was given", async t => {
  const f = await fixture(t), s = await served(t, f);
  assert.deepEqual((await s.call("POST", {action: "size", id: "stocks", size: "large"})).body.sizes, {stocks: "large"});
  for (const [id, size, code] of [["stocks", "huge", 400], ["stocks", undefined, 400], ["nope", "wide", 404]]) assert.equal((await s.call("POST", {action: "size", id, size})).code, code);
  const {id} = await s.use({action: "add", ...SAMPLES.chart});
  await s.use({action: "resize", id, size: "wide"});
  assert.deepEqual((await f.make().view()).sizes, {stocks: "large", [id]: "wide"}, "a restart keeps them");
  assert.deepEqual((await s.use({action: "list"})).shown[0], {id: "stocks", title: "Stocks", size: "large"});
  await f.service.remove(id);
  assert.deepEqual((await f.service.view()).sizes, {stocks: "large"});
  assert.deepEqual((await f.service.undo()).view.sizes, {stocks: "large", [id]: "wide"});
  await f.service.undo(); await f.service.undo();
  assert.deepEqual((await f.service.undo()).view.sizes, {});
  await writeFile(f.file, JSON.stringify({revision: 3, order: [], hidden: [], tiles: [], removed: [], undo: [], sizes: {todo: "large", usage: "huge", "c-00000000": "wide"}}));
  assert.deepEqual((await f.make().view()).sizes, {todo: "large"}, "what is not known is left out");
  // A Home saved before the schedule had a tile gets it below the to-dos.
  await writeFile(f.file, JSON.stringify({revision: 4, order: ["work", "todo", "stocks"], hidden: [], tiles: [], removed: [], undo: []}));
  assert.deepEqual((await f.make().view()).order.slice(0, 4), ["work", "todo", "schedule", "stocks"]);
  await writeFile(f.file, JSON.stringify({revision: 5, order: ["schedule", "work", "todo"], hidden: ["schedule"], tiles: [], removed: [], undo: []}));
  assert.deepEqual((await f.make().view()).order.slice(0, 3), ["schedule", "work", "todo"], "and stays where it was put");
});

test("at most twelve custom tiles, and the last ten removed are kept", async t => {
  const f = await fixture(t), ids = [];
  for (let i = 0; i < 12; i++) ids.push((await f.service.add({...SAMPLES.number, title: "Tile " + i}, "assistant")).result);
  await assert.rejects(f.service.add(SAMPLES.number, "assistant"), /at most 12/);
  const {result: swapped} = await f.service.add(SAMPLES.chart, "assistant", ids[0]);
  await assert.rejects(f.service.restore(ids[0]), /at most 12/);
  for (const id of [...ids.slice(1), swapped]) await f.service.remove(id);
  const view = await f.service.view();
  assert.equal(view.removed.length, 10);
  assert.deepEqual(view.removed.slice(0, 2).map(x => x.id), [swapped, ids[11]], "newest first");
  await f.service.undo();
  assert.equal((await f.service.view()).tiles[0].id, swapped);
});

test("replace takes the place of a tile and is one step to undo", async t => {
  const f = await fixture(t), before = await f.service.view();
  const {result: first, view: one} = await f.service.add(SAMPLES.number, "assistant", "coming");
  assert.deepEqual(shown(one), ["stocks", first, "todo", "schedule", "usage", "work", "pc", "steps", "notes"]);
  assert.deepEqual(one.hidden, ["coming"]);
  const {result: second, view: two} = await f.service.add(SAMPLES.chart, "assistant", first);
  assert.equal(two.order.indexOf(second), 1);
  assert.deepEqual([two.tiles.map(x => x.id), two.removed.map(x => x.id)], [[second], [first]]);
  const {view: back} = await f.service.undo();
  assert.deepEqual([back.order, back.hidden, back.tiles], [one.order, one.hidden, one.tiles]);
  assert.equal(back.revision, 3);
  const {view: start} = await f.service.undo();
  assert.deepEqual([start.order, start.hidden, start.tiles, start.canUndo], [before.order, [], [], false]);
  assert.deepEqual(start.removed.map(x => x.id).sort(), [first, second].sort(), "an undone tile can still be restored");
  await assert.rejects(f.service.undo(), error => error.status === 409);
  await assert.rejects(f.service.add(SAMPLES.number, "assistant", "c-00000000"), error => error.status === 404);
  await assert.rejects(f.service.add({...SAMPLES.number, value: ""}, "assistant", "usage"), /needs value/);
  assert.deepEqual((await f.service.view()).hidden, [], "a refused tile leaves Home alone");
});

test("new content is no undo step, and an undo keeps it", async t => {
  const f = await fixture(t), {result: id} = await f.service.add(SAMPLES.number, "assistant");
  await f.service.hide("usage");
  f.later(1000);
  const {view} = await f.service.update(id, {value: "70 kg", detail: ""});
  assert.equal(view.revision, 3);
  assert.deepEqual([view.tiles[0].value, view.tiles[0].detail, view.tiles[0].title, view.tiles[0].createdAt, view.tiles[0].updatedAt], ["70 kg", undefined, "Weight", NOW, NOW + 1000]);
  f.later(1000);
  assert.equal((await f.service.update(id, {value: "70 kg"})).changed, false);
  assert.equal((await f.service.view()).tiles[0].updatedAt, NOW + 1000);
  let undone = (await f.service.undo()).view;
  assert.deepEqual([undone.hidden, undone.tiles[0].value, undone.canUndo], [[], "70 kg", true]);
  await f.service.remove(id);
  undone = (await f.make().undo()).view;
  assert.equal(undone.tiles[0].value, "70 kg");
  for (const [input, message] of [[{}, /what to change/], [{kind: "chart", points: [1, 2]}, /keeps its kind/], [{value: ""}, /needs value/]]) await assert.rejects(f.make().update(id, input), message);
  await assert.rejects(f.service.update("usage", {title: "X"}), /custom tile/);
});

test("at least ten steps can be undone after a restart", async t => {
  const f = await fixture(t), start = await f.service.view();
  for (let i = 0; i < 12; i++) await f.service.move("stocks", i % 2 ? 0 : 7);
  await f.service.hide("pc");
  const again = f.make();
  for (let i = 0; i < 13; i++) await again.undo();
  const view = await again.view();
  assert.deepEqual([view.order, view.hidden, view.revision], [start.order, [], 26]);
});

test("a file from another version is repaired; a broken one is never overwritten", async t => {
  const f = await fixture(t), tile = {id: "c-0a1b2c3d", ...homeTileContent(SAMPLES.list), by: "user", createdAt: 1, updatedAt: 2};
  await writeFile(f.file, JSON.stringify({revision: 7, order: ["notes", "weather", "c-0a1b2c3d", "notes", "stocks", "c-ffffffff"], hidden: ["weather", "stocks", "stocks"], tiles: [tile, tile], removed: [tile],
    undo: [{order: ["weather"], hidden: ["weather"], tiles: [], removed: []}]}));
  const view = await f.service.view();
  assert.deepEqual(view, {revision: 7, order: ["notes", "c-0a1b2c3d", "stocks", "coming", "todo", "schedule", "usage", "work", "pc", "steps"], hidden: ["stocks"], tiles: [tile], removed: [], sizes: {}, canUndo: true});
  assert.deepEqual((await f.service.undo()).view.order, HOME_BUILT_IN);
  for (const broken of ["{not json", "", "[]", "null", JSON.stringify({revision: 1}), JSON.stringify({revision: 1, order: [], hidden: [], tiles: [{id: "c-0a1b2c3d", kind: "?"}], removed: []})]) {
    await writeFile(f.file, broken);
    const service = f.make();
    await assert.rejects(service.view(), error => error.status === 500 && /cannot be read/.test(error.message));
    await assert.rejects(service.hide("usage"), /cannot be read/);
    await assert.rejects(service.import([], []), /cannot be read/);
    assert.equal(await readFile(f.file, "utf8"), broken);
  }
});

test("simultaneous changes are all kept, and no temporary file stays", async t => {
  const f = await fixture(t);
  const added = await Promise.all([...Array.from({length: 10}, (_, i) => f.service.add({...SAMPLES.number, title: "T" + i}, "assistant")), f.service.hide("usage"), f.service.hide("pc"), f.service.hide("nope").catch(() => {}), f.service.view()]);
  const view = await f.make().view();
  assert.equal(view.revision, 12);
  assert.equal(view.tiles.length, 10);
  assert.deepEqual(view.hidden, ["usage", "pc"]);
  assert.equal(new Set(added.slice(0, 10).map(x => x.result)).size, 10);
  assert.deepEqual(await readdir(f.root), ["tiles.json"]);
});

test("a change that cannot be saved changes nothing", async t => {
  const f = await fixture(t);
  await f.service.view();
  await mkdir(f.file);
  await assert.rejects(f.service.hide("usage"));
  assert.deepEqual([(await f.service.view()).hidden, (await f.service.view()).revision], [[], 0]);
  assert.deepEqual(await readdir(f.root), ["tiles.json"]);
  await rm(f.file, {recursive: true});
  assert.equal((await f.service.hide("usage")).view.revision, 1, "the next change works again");
});

test("the phone's old layout is taken over once", async t => {
  const f = await fixture(t), s = await served(t, f);
  assert.equal((await s.call("POST", {action: "import", order: "stocks"})).code, 400);
  const first = await s.call("POST", {action: "import", order: ["notes", "old", "stocks"], hidden: ["pc", "old"]});
  assert.deepEqual(first, {code: 200, body: {revision: 1, order: ["notes", "stocks", "coming", "todo", "schedule", "usage", "work", "pc", "steps"], hidden: ["pc"], tiles: [], removed: [], sizes: {}, canUndo: false}});
  assert.deepEqual((await s.call("POST", {action: "import", order: ["steps"], hidden: []})).body, first.body);
  const other = await fixture(t);
  const [, view] = await Promise.all([other.service.hide("usage"), other.service.import(["notes"], [])]);
  assert.deepEqual([view.view.order[0], view.view.revision], ["stocks", 1], "a change made first wins");
  const same = await fixture(t);
  assert.equal((await same.service.import(HOME_BUILT_IN, [])).view.revision, 1);
});

test("the phone route: guard, actions and errors", async t => {
  const f = await fixture(t), s = await served(t, f);
  assert.equal(s.route.path, "/api/hub/home-tiles"); assert.equal(s.route.kind, "exact");
  assert.equal((await s.call("GET", undefined, {headers: {}})).code, 403);
  assert.equal((await s.call("POST", {action: "hide", id: "usage"}, {headers: {"x-hub-home-tiles": "1", "sec-fetch-site": "cross-site"}})).code, 403);
  s.reject(401); assert.deepEqual(await s.call("POST", {action: "hide", id: "usage"}), {code: 401, body: {error: "unauthorized"}}); s.reject(undefined);
  assert.equal((await s.call("GET")).body.revision, 0, "refused requests changed nothing");
  assert.deepEqual((await s.call("POST", {action: "hide", id: "usage"})).body.hidden, ["usage"]);
  assert.deepEqual((await s.call("POST", {action: "show", id: "usage"})).body.hidden, []);
  assert.equal((await s.call("POST", {action: "move", id: "notes", to: 0})).body.order[0], "notes");
  assert.deepEqual((await s.call("POST", {action: "remove", id: "pc"})).body.hidden, ["pc"]);
  assert.deepEqual((await s.call("POST", {action: "undo"})).body.hidden, []);
  const {id} = await s.use({action: "add", ...SAMPLES.progress});
  assert.equal((await s.call("POST", {action: "remove", id})).body.removed[0].id, id);
  assert.equal((await s.call("POST", {action: "restore", id})).body.tiles[0].id, id);
  assert.equal((await s.call("POST", {action: "hide", id: "x"})).code, 404);
  assert.equal((await s.call("POST", {action: "add", ...SAMPLES.number})).code, 400);
  for (const text of ["{", "null", "5"]) assert.equal((await s.call("POST", text)).code, 400);
  assert.equal((await s.call("POST", {action: "hide", id: "x".repeat(5000)})).code, 413);
  assert.equal((await s.call("PUT", {})).code, 405);
  assert.equal((await s.call("GET", undefined, {query: "?after=-1"})).code, 400);
  const empty = await served(t, await fixture(t));
  assert.equal((await empty.call("POST", {action: "undo"})).code, 409);
});

test("a waiting phone hears of a change at once, or gets the same view when the wait ends", async t => {
  const f = await fixture(t), s = await served(t, f);
  assert.equal((await s.call("GET", undefined, {query: "?after=5"})).body.revision, 0, "another revision is answered at once");
  const waiting = [s.call("GET", undefined, {query: "?after=0"}), s.call("GET", undefined, {query: "?after=0"})];
  await until(() => f.service.waiting === 2);
  await s.use({action: "show", id: "usage"});
  assert.equal(f.service.waiting, 2, "nothing changed, so they keep waiting");
  await s.use({action: "hide", id: "usage"});
  for (const answer of await Promise.all(waiting)) assert.deepEqual([answer.code, answer.body.revision, answer.body.hidden], [200, 1, ["usage"]]);
  assert.equal(f.service.waiting, 0);
  const short = await fixture(t, 30), quick = await served(t, short);
  assert.deepEqual([(await quick.call("GET", undefined, {query: "?after=0"})).body.revision, short.service.waiting], [0, 0]);
});

test("a phone that leaves, and HUB closing, end the wait", async t => {
  const f = await fixture(t), s = await served(t, f);
  const req = request(s.url + "?after=0", {headers: {"x-hub-home-tiles": "1"}});
  req.on("error", () => {}); req.end();
  await until(() => f.service.waiting === 1);
  req.destroy();
  await until(() => f.service.waiting === 0);
  const waiting = s.call("GET", undefined, {query: "?after=0"});
  await until(() => f.service.waiting === 1);
  s.off();
  assert.equal((await waiting).body.revision, 0);
  assert.deepEqual([f.service.waiting, s.removed()], [0, 2]);
});

test("the assistant's tool", async t => {
  const f = await fixture(t), s = await served(t, f);
  assert.deepEqual([s.tool.name], [...HOME_TILES_TOOLS]);
  await s.use({action: "hide", id: "stocks"});
  const {id, shown: now} = await s.use({action: "add", ...SAMPLES.countdown, replace: "coming"});
  assert.deepEqual(now, [id, "todo", "schedule", "usage", "work", "pc", "steps", "notes"]);
  assert.equal((await f.service.view()).tiles[0].by, "assistant");
  assert.deepEqual((await s.use({action: "move", id, to: "top"})).shown[0], id);
  assert.deepEqual((await s.use({action: "move", id, to: "bottom"})).shown.at(-1), id);
  assert.deepEqual((await s.use({action: "move", id, to: "after:todo"})).shown.slice(0, 3), ["todo", id, "schedule"]);
  assert.deepEqual((await s.use({action: "move", id, to: "before:pc"})).shown.slice(3, 6), ["work", id, "pc"]);
  assert.equal((await s.use({action: "move", id, to: "after:work"})).unchanged, true);
  assert.equal((await s.use({action: "move", id: "stocks", to: "bottom"})).hidden, true);
  for (const to of ["before:stocks", "after:" + id, "left", undefined]) await assert.rejects(s.tool.execute({action: "move", id, to}), error => error.status === 400, String(to));
  assert.deepEqual(await s.use({action: "update", id, title: "Rome"}), {done: "update", id});
  await s.use({action: "remove", id});
  const list = await s.use({action: "list"});
  assert.deepEqual(list.hidden, [{id: "stocks", title: "Stocks"}, {id: "coming", title: "Coming up"}]);
  assert.deepEqual(list.canRestore, [{id, title: "Rome"}]);
  assert.equal((await s.use({action: "undo"})).shown.includes(id), true);
  assert.deepEqual((await s.use({action: "list"})).shown.find(x => x.id === id), {id, title: "Rome", kind: "countdown"});
  await assert.rejects(s.tool.execute({action: "explode"}), /Unknown action/);
});

test("a scheduled job may refresh a tile but not change Home", async t => {
  const f = await fixture(t), s = await served(t, f), job = {agent: {id: "hub-automation-1-2"}};
  const {id} = await s.use({action: "add", ...SAMPLES.number});
  assert.deepEqual(JSON.parse(await s.tool.execute({action: "update", id, value: "5 left"}, job)), {done: "update", id});
  assert.equal(JSON.parse(await s.tool.execute({action: "list"}, job)).shown.at(-1).id, id);
  const before = await f.service.view();
  for (const args of [{action: "remove", id}, {action: "hide", id: "usage"}, {action: "add", ...SAMPLES.number}, {action: "undo"}, {action: "move", id, to: "top"}, {action: "resize", id, size: "large"},
    {action: "update", id, open: {type: "link", url: "https://example.com"}}]) await assert.rejects(s.tool.execute(args, job), error => error.status === 403, args.action);
  assert.deepEqual(await f.service.view(), before);
});

test("a sample view with every kind", async t => {
  const f = await fixture(t);
  for (const input of Object.values(SAMPLES)) await f.service.add(input, "assistant");
  const view = await f.make().view();
  assert.deepEqual(view.tiles.map(x => x.kind), Object.keys(SAMPLES));
  if (process.env.SHOW_SAMPLE) console.log(JSON.stringify(view));
});
