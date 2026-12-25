import assert from "node:assert/strict";
import {mkdtemp, rm} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import test from "node:test";
import {CheckInService, checkInAllowed, checkInFacts, parseCheckIn} from "../packages/harness-overlay/src/host/check-in.ts";

const HOUR = 3600_000, DAY = 24 * HOUR, START = Date.parse("2026-12-23T09:00:00Z"); // 12:00 in Istanbul
const zone = "Europe/Istanbul";
const birthday = {id: "b", kind: "event", title: "Ada's birthday", details: "", date: "1990-12-25", repeat: "yearly", timeZone: zone, state: "open", deleted: false};

async function fixture(t, {items = [birthday], answer = '{"say":"Ada turns a year older on Friday. Shall I look for a gift?"}', markets} = {}) {
  const root = await mkdtemp(join(tmpdir(), "hub-check-in-")), f = {now: START, prompts: [], delivered: [], items, answer, quiet: undefined};
  f.ports = {now: () => f.now, zone: () => zone, quiet: () => f.quiet, items: () => f.items, agenda: () => "AGENDA", markets: async () => markets,
    decide: async prompt => { f.prompts.push(prompt); if (f.answer instanceof Error) throw f.answer; return typeof f.answer === "function" ? f.answer() : f.answer; },
    deliver: async text => { f.delivered.push(text); return text; }};
  f.service = new CheckInService(root, f.ports); f.root = root;
  t.after(async () => { await f.service.dispose(); await rm(root, {recursive: true, force: true}); });
  return f;
}

test("she writes once about a birthday, and never again about the same one", async t => {
  const f = await fixture(t);
  assert.match(await f.service.tick(), /^said/);
  assert.match(f.prompts[0], /Yearly date on 2026-12-25: Ada's birthday/);
  f.now += 4 * HOUR;
  assert.equal(await f.service.tick(), "nothing new");
  assert.equal(f.prompts.length, 1, "no model is asked when nothing is new");
  // A restart does not make her repeat herself.
  const again = new CheckInService(f.root, f.ports);
  assert.equal(await again.tick(), "nothing new");
  assert.equal((await again.view()).said.length, 1);
  await again.dispose();
});

test("staying quiet and failing both cost only one look", async t => {
  const f = await fixture(t, {answer: '{"say":""}'});
  assert.equal(await f.service.tick(), "stayed quiet");
  assert.equal(f.delivered.length, 0);
  f.now += 4 * HOUR; f.items = [birthday, {...birthday, id: "c", title: "Second"}]; f.answer = Error("usage limit");
  assert.equal(await f.service.tick(), "failed");
  assert.match((await f.service.view()).lastError.message, /usage limit/);
  f.now += 4 * HOUR;
  assert.equal(await f.service.tick(), "nothing new");
});

test("she keeps away at night, while the user is here, and when switched off", async t => {
  const f = await fixture(t);
  f.now = Date.parse("2026-12-23T20:00:00Z"); assert.equal(await f.service.tick(), "quiet hours"); // 23:00
  f.now = Date.parse("2026-12-23T05:00:00Z"); assert.equal(await f.service.tick(), "quiet hours"); // 08:00
  f.now = START; f.quiet = {enabled: true, start: "11:00", end: "13:00"}; assert.equal(await f.service.tick(), "quiet hours");
  f.quiet = undefined; await f.service.userWrote(false);
  assert.equal(await f.service.tick(), "the user is here");
  f.now += HOUR; await f.service.set({enabled: false});
  assert.equal(await f.service.tick(), "off");
  await f.service.set({enabled: true});
  assert.match(await f.service.tick(), /^said/);
  await assert.rejects(f.service.set({perDay: 50}), /1 to 5/);
});

test("nothing is sent if the user starts writing while she is thinking", async t => {
  const f = await fixture(t);
  f.answer = async () => { await f.service.userWrote(true); return '{"say":"Hello"}'; };
  assert.equal(await f.service.tick(), "the user is here");
  assert.equal(f.delivered.length, 0);
});

test("limits: looks and messages per day, and less when she is not answered", () => {
  const base = {enabled: true, perDay: 2, considered: {}, checks: [], said: [], chats: []};
  const allowed = extra => checkInAllowed({...base, ...extra}, START, zone);
  assert.equal(allowed({}), undefined);
  assert.equal(allowed({checks: [START - HOUR]}), "looked recently");
  assert.equal(allowed({perDay: 1, said: [{at: START - 2.5 * HOUR, text: "x"}]}), "said enough today");
  const said = days => days.map(d => ({at: START - d * DAY, text: "x"}));
  assert.equal(allowed({said: said([3, 2, 1])}), "not answered lately");
  assert.equal(allowed({said: said([5, 4, 3])}), undefined);
  assert.equal(allowed({said: said([3, 2, 1]).map((s, i) => i === 2 ? {...s, answered: true} : s)}), undefined);
});

test("an answer in the main chat counts; a chat elsewhere does not", async t => {
  const f = await fixture(t);
  await f.service.tick(); f.now += HOUR;
  await f.service.userWrote(false); assert.ok(!(await f.service.view()).said[0].answered);
  await f.service.userWrote(true); assert.equal((await f.service.view()).said[0].answered, true);
});

test("what counts as new: dates near, to-dos due, large moves, chats from the last days", () => {
  const todo = {...birthday, id: "t", kind: "todo", title: "Pay rent", date: "2026-12-22", repeat: undefined};
  const meeting = {...birthday, id: "m", title: "Meeting", date: "2026-12-26", repeat: undefined};
  const markets = {updatedAt: START, entries: [["UP", 7.2], ["FLAT", 1]].map(([symbol, changePercent]) => ({symbol, name: symbol, quote: {changePercent, price: 10, currency: "TRY", at: START - HOUR}}))};
  const chat = (id, at) => ({id, asked: "Which oak?", answered: "Let me know the size.", at});
  const keys = checkInFacts({items: [todo, meeting, birthday], markets, chats: [chat("fresh", START - HOUR), chat("old", START - DAY)], now: START, zone}).map(f => f.key.split(":").slice(0, 2).join(":"));
  assert.deepEqual(keys, ["event:b", "todo:t", "price:UP", "chat:old"]);
});

test("only the expected answer is used", () => {
  assert.equal(parseCheckIn('```json\n{"say":"  Hi \\n there "}\n```'), "Hi there");
  assert.equal(parseCheckIn('{"say":""}'), "");
  assert.throws(() => parseCheckIn("I would say hello"), /expected form/);
});

test("a busy PC or a used-up plan only postpones the look", async t => {
  const f = await fixture(t);
  f.ports.blocked = async () => "usage limit";
  assert.equal(await f.service.tick(), "waiting");
  assert.equal((await f.service.view()).lastCheckAt, null);
  f.ports.blocked = async () => undefined;
  assert.match(await f.service.tick(), /^said/);
});

test("news the user follows can be worth a word, each story once", async t => {
  const f = await fixture(t, {items: [], answer: '{"say":""}'});
  f.ports.news = async () => [{topic: "Trains", title: "Night line returns", summary: "From March.", url: "https://news.example/a"}];
  assert.equal(await f.service.tick(), "stayed quiet");
  assert.match(f.prompts[0], /News on "Trains".*Night line returns\. From March\./);
  f.now += 4 * HOUR;
  assert.equal(await f.service.tick(), "nothing new");
});
