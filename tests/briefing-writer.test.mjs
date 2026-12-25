import assert from "node:assert/strict";
import {mkdtemp, rm} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import test from "node:test";
import {assistantBriefingWriter, linkOpens, withWorkingLinks, BriefingService, installBriefing} from "../packages/harness-overlay/src/host/briefing.ts";

test("the briefing run asks only for tools that exist, and reports why the model stopped", async () => {
  const known = new Set(["hub_web_search", "hub_web_research", "camofox_open"]);
  let allowed, events = [];
  const ctx = {
    tools: {get: name => known.has(name) ? {name} : undefined},
    agents: {async create({setup}) {
      setup({
        tools: {presentAs() {}, restrict({allow}) {
          // The real runtime refuses the whole run when one name is unknown.
          const unknown = allow.filter(name => !known.has(name));
          if (unknown.length) throw Error("tools.restrict() names unknown global tools " + unknown);
          allowed = allow;
        }},
        systemPrompt: {section() {}},
        on() {},
      });
      return {agent: {followup() {}, async whenIdle() {}, cancel() {}, session: {snapshotEvents: () => events}}, async dispose() {}};
    }},
  };
  const main = {id: "m", name: "Vera", instructions: "", route: {provider: "p", model: "x"}};
  const characters = {ready: Promise.resolve(), store: {snapshot: () => ({mainId: "m", characters: [main]})}};
  const write = () => assistantBriefingWriter(ctx, characters)({topics: [], headlines: []}, AbortSignal.timeout(2000));

  events = [{type: "assistant/message", data: {message: {content: [{type: "text", text: "{}"}]}}}, {type: "turn/end", data: {reason: {kind: "completed"}}}];
  assert.deepEqual(await write(), {text: "{}", by: "Vera"});
  assert.deepEqual([...allowed].sort(), ["camofox_open", "hub_web_research", "hub_web_search"]);

  events = [{type: "turn/end", data: {reason: {kind: "error", error: {message: "The usage limit has been reached"}}}}];
  await assert.rejects(write(), error => !/did not return/.test(error.message));

  known.clear();
  await assert.rejects(write(), /Web search is not available/);
});

test("only stories whose link opens are kept", async () => {
  const pages = {
    "https://news.example/ok": [200], "https://news.example/gone": [404], "https://news.example/robots": [403],
    "https://news.example/moved": [200, "https://news.example/"],
  };
  const fetcher = async url => {
    if (!pages[url]) throw TypeError("fetch failed");
    const [status, to] = pages[url], response = new Response("x", {status});
    if (to) Object.defineProperties(response, {redirected: {value: true}, url: {value: to}});
    return response;
  };
  const opens = async url => linkOpens(url, fetcher);
  assert.equal(await opens("https://news.example/robots"), true, "a page that refuses robots still opens on the phone");
  assert.equal(await opens("https://192.168.1.2/x"), false);
  const story = path => ({title: path, summary: "", source: "Example", url: "https://news.example/" + path});
  const written = {at: 1, intro: "", sections: [{topicId: "a", title: "A", stories: ["ok", "gone", "moved", "dead"].map(story)}, {topicId: "b", title: "B", stories: [story("gone")]}]};
  assert.deepEqual((await withWorkingLinks(written, opens)).sections.map(s => [s.topicId, s.stories.map(x => x.title)]), [["a", ["ok"]]]);
  await assert.rejects(withWorkingLinks({...written, sections: written.sections.slice(1)}, opens), /None of the links/);
});

test("waiting for a free moment is not a failed morning", async t => {
  const root = await mkdtemp(join(tmpdir(), "hub-briefing-busy-"));
  t.after(() => rm(root, {recursive: true, force: true}));
  let now = Date.parse("2026-12-02T10:00:00Z");
  const page = async () => new Response("<rss></rss>"), service = new BriefingService(root, page, () => now);
  await service.addTopic("Trains", "user");
  await assert.rejects(service.write(async () => { throw Object.assign(Error("busy"), {code: "busy"}); }));
  assert.equal(await service.shouldWrite(10, "UTC"), true, "tries again at the next look");
  const told = [];
  const write = title => service.write(async input => { told.push(input.told); return {text: JSON.stringify({intro: "", sections: [{topic: "Trains", stories: [{title, url: "https://news.example/a"}]}]})}; });
  await write("New line opens");
  assert.equal(await service.shouldWrite(11, "UTC"), false);
  // Written late one day, it is still due early the next morning.
  now = Date.parse("2026-12-03T06:05:00Z");
  assert.equal(await service.shouldWrite(6, "UTC"), true);
  await write("Second day");
  assert.deepEqual(told, [undefined, ["New line opens"]]);
});

test("the briefing is written in the morning without anyone opening Home", async t => {
  t.mock.timers.enable({apis: ["setInterval"]});
  let due = true, wrote = 0;
  const service = {async shouldWrite() { return due; }, async write() { wrote++; due = false; }};
  const characters = {}, off = installBriefing({webServer: {register: () => () => {}}, tools: {register: () => () => {}}}, characters, service);
  assert.equal(characters.briefing, service);
  t.mock.timers.tick(5 * 60_000); await new Promise(setImmediate);
  t.mock.timers.tick(5 * 60_000); await new Promise(setImmediate);
  assert.equal(wrote, 1);
  off(); assert.equal(characters.briefing, undefined);
});
