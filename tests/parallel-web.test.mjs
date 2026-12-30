import assert from "node:assert/strict";
import test from "node:test";
import { externalWebUrl, installCamofoxTools } from "../packages/harness-overlay/src/host/camofox.ts";
import { lanes } from "../packages/harness-overlay/src/host/lanes.ts";
import { createResearchTools } from "../packages/harness-overlay/src/host/research-browser.ts";
import { endResearchRuns, researchLive } from "../packages/harness-overlay/src/host/research-live.ts";
import { wakeSites } from "../packages/harness-overlay/src/host/research-search.ts";

const soon = () => AbortSignal.timeout(8000), pause = ms => new Promise(r => setTimeout(r, ms));
function browserTools(request) {
  const tools = new Map();
  installCamofoxTools({ register(tool) { tools.set(tool.name, tool); return () => tools.delete(tool.name); } }, { request });
  return tools;
}

test("searching and reading may run side by side; steps that change a page may not", () => {
  const tools = browserTools(async () => ({})), together = (name, args = {}) => tools.get(name).isConcurrencySafe?.(args) === true;
  for (const name of ["hub_web_search", "hub_web_research", "hub_image_search", "camofox_search", "camofox_open", "camofox_snapshot"]) assert.equal(together(name), true, name);
  assert.equal(together("camofox_snapshot", { tabId: "t", offset: 5000 }), false, "later parts of one page keep their order");
  for (const [name, tool] of tools) if (/click|type|press|navigate|scroll|close/.test(name)) assert.notEqual(tool.isConcurrencySafe?.({}), true, name);
});

test("a few jobs run at once, the rest follow in order, and a stopped one gives up its place", async () => {
  const lane = lanes(2), order = []; let now = 0, most = 0;
  const job = (name, signal = soon()) => lane(signal, async () => { order.push(name); most = Math.max(most, ++now); await pause(20); now--; return name; });
  const stop = new AbortController(), jobs = [job("a"), job("b"), job("c", stop.signal), job("d"), job("e")];
  stop.abort(Error("stopped"));
  const ends = await Promise.allSettled(jobs);
  assert.deepEqual(ends.map(e => e.value ?? e.reason.message), ["a", "b", "stopped", "d", "e"]);
  assert.deepEqual(order, ["a", "b", "d", "e"]); assert.equal(most, 2);
  await assert.rejects(lane(soon(), async () => { throw Error("failed"); }), /failed/);
  assert.equal(await job("f"), "f", "a failed job frees its place");
});

test("searches of one answer overlap, at most four at a time, in one view on the phone", async () => {
  wakeSites();
  let n = 0, searching = 0, most = 0;
  const runtime = { async request(path, method, body) {
    if (path === "/tabs" && method === "POST") return { tabId: "t" + ++n, url: body.url };
    if (path.endsWith("/evaluate")) return { result: { ready: "complete", page: "", results: Array.from({ length: 4 }, (_, i) => ({ title: `Harbour ferry ${i}`, url: `https://f${i}.example/ferry`, cite: `https://f${i}.example`, text: "" })) } };
    return {};
  } };
  const slow = { async request(path, method, body, signal) { if (path === "/tabs" && method === "POST") { most = Math.max(most, ++searching); await pause(40); searching--; } return runtime.request(path, method, body, signal); } };
  const tools = createResearchTools(slow, async () => new Response("", { status: 403 }), externalWebUrl, () => false);
  const exec = { agent: { id: "chat-many" } }, words = ["one", "two", "three", "four", "five", "six"].map(w => "harbour ferry " + w);
  const work = words.map((query, i) => tools.search(query, "any", soon(), { ...exec, callId: "s" + i }));
  await work[0];
  assert.equal(researchLive("chat-many").endedAt, undefined);
  assert.notEqual(researchLive("chat-many").phase, "writing", "the answer is not being written while searches go on");
  const answers = await Promise.all(work);
  assert.ok(answers.every(a => a.results.length === 4)); assert.ok(most > 1 && most <= 4, "saw " + most);
  const live = researchLive("chat-many");
  assert.deepEqual(live.searches.map(s => [s.query, s.state]).sort(), words.map(w => [w, "done"]).sort());
  assert.equal(live.phase, "writing");
  endResearchRuns("chat-many"); tools.dispose(); wakeSites();
});

test("one failing search does not end the others", async () => {
  wakeSites();
  let n = 0;
  const runtime = { async request(path, method, body) {
    if (path === "/tabs" && method === "POST") { if (body.url.includes("nothing")) throw Error("no tab"); await pause(60); return { tabId: "t" + ++n, url: body.url }; }
    if (path.endsWith("/evaluate")) return { result: { ready: "complete", page: "", results: [{ title: "Canal length", url: "https://c.example/canal", cite: "https://c.example", text: "" }] } };
    return {};
  } };
  const tools = createResearchTools(runtime, async () => new Response("", { status: 403 }), externalWebUrl, () => false), exec = { agent: { id: "chat-half" } };
  const [bad, good] = await Promise.allSettled([tools.search("nothing here", "any", soon(), { ...exec, callId: "a" }), tools.search("canal length", "any", soon(), { ...exec, callId: "b" })]);
  assert.equal(bad.status, "rejected"); assert.equal(good.value.results.length, 1);
  assert.equal(researchLive("chat-half").phase, "writing");
  endResearchRuns("chat-half"); tools.dispose(); wakeSites();
});

test("a new browser gets its first tab alone, then pages open side by side, five at most", async () => {
  let n = 0, going = 0, most = 0; const starts = [];
  const tools = browserTools(async (path, method, body) => {
    if (path === "/tabs" && method === "POST") { starts.push(going); most = Math.max(most, ++going); await pause(25); going--; return { tabId: "t" + ++n, url: body.url }; }
    return { url: "https://x.example/", snapshot: "text" };
  });
  const exec = { agent: { id: "opener" }, signal: soon() }, open = i => tools.get("camofox_open").execute({ url: `https://p${i}.example/` }, exec);
  const pages = await Promise.all(Array.from({ length: 9 }, (_, i) => open(i)));
  assert.equal(new Set(pages.map(p => p.tabId)).size, 9); assert.equal(starts[1], 0, "the second waits for the first"); assert.equal(most, 5);
  const read = await Promise.all(pages.map(p => tools.get("camofox_snapshot").execute({ tabId: p.tabId }, exec)));
  assert.ok(read.every(r => r.snapshot));
});

test("a first tab that fails lets the next one try, again alone", async () => {
  let n = 0, going = 0, clash = 0;
  const tools = browserTools(async (path, method, body) => {
    if (path !== "/tabs" || method !== "POST") return {};
    const nth = ++n; if (nth <= 2 && going) clash++; going++; await pause(15); going--;
    if (nth === 1) throw Error("browser did not start"); return { tabId: "t" + nth, url: body.url };
  });
  const exec = { agent: { id: "retry" }, signal: soon() };
  const ends = await Promise.allSettled([1, 2, 3].map(i => tools.get("camofox_open").execute({ url: `https://p${i}.example/` }, exec)));
  assert.deepEqual(ends.map(e => e.status), ["rejected", "fulfilled", "fulfilled"]); assert.equal(clash, 0);
});

test("a search does not wait for result links that never open once four work", async () => {
  wakeSites();
  let n = 0; const at = new Map();
  const runtime = { async request(path, method, body) {
    if (path === "/tabs" && method === "POST") { const id = "t" + ++n; at.set(id, body.url); return { tabId: id, url: body.url }; }
    const tab = path.split("/")[2];
    if (path.endsWith("/evaluate")) {
      if (body.expression.includes("a h3")) return { result: { ready: "complete", page: "", results: Array.from({ length: 7 }, (_, i) => ({ title: `Silk road ${i}`, url: `https://www.google.com/goto?url=${i}`, cite: `https://r${i}.example`, text: "" })) } };
      const to = /location\.assign\("[^"]*url=(\d)"\)/.exec(body.expression);
      if (to) { const before = at.get(tab); if (Number(to[1]) !== 2) at.set(tab, `https://r${to[1]}.example/road`); return { result: before }; }
      return { result: { url: at.get(tab), text: "" } };
    }
    return {};
  } };
  const tools = createResearchTools(runtime, async () => new Response("", { status: 403 }), externalWebUrl, () => false), begun = Date.now();
  const { results } = await tools.search("silk road", "any", soon());
  assert.ok(Date.now() - begun < 4000, "took " + (Date.now() - begun)); assert.deepEqual(results.map(r => r.title), [0, 1, 3, 4, 5, 6].map(i => `Silk road ${i}`), "the order of the search stays");
  tools.dispose(); wakeSites();
});