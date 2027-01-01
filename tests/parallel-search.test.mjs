import test from "node:test";
import assert from "node:assert/strict";
import {ParallelSearch, parseParallel} from "../packages/harness-overlay/src/host/research-parallel.ts";
import {createResearchTools} from "../packages/harness-overlay/src/host/research-browser.ts";
import {wakeSites} from "../packages/harness-overlay/src/host/research-search.ts";

const page = (n, more = {}) => ({url: `https://site${n}.example/tower`, title: `Galata Tower height ${n}`, publish_date: null, excerpts: ["| **The tower** is [63 metres](https://x.example) high and was built in 1348. |"], ...more});
function service(results, {status = 200, wait = 0} = {}) {
  const sent = [];
  const fetcher = async (url, init) => {
    if (!String(url).startsWith("https://search.parallel.ai/")) { sent.push({other: String(url)}); return new Response("", {status: 500}); }
    const body = JSON.parse(init.body); sent.push(body);
    if (body.method !== "tools/call") return new Response(JSON.stringify({jsonrpc: "2.0", id: body.id, result: {}}), {headers: {"mcp-session-id": "s1"}});
    if (wait) await new Promise(r => setTimeout(r, wait));
    return new Response("event: message\ndata: " + JSON.stringify({jsonrpc: "2.0", id: body.id, result: {content: [{type: "text", text: JSON.stringify({results})}]}}) + "\n\n", {status});
  };
  return {sent, fetcher, calls: () => sent.filter(b => b.method === "tools/call")};
}
const signal = () => AbortSignal.timeout(10_000);

test("only the words of the search are sent, and the answer is plain text", async () => {
  wakeSites();
  const s = service([page(1), page(1), page(2, {publish_date: "2026-12-30"}), {url: "javascript:x", title: "no"}, page(3, {url: "https://www.youtube.com/watch?v=1"})]), search = new ParallelSearch(s.fetcher);
  const answer = await search.search("Galata Tower height", "any", signal());
  assert.deepEqual(answer.results.map(r => [r.url, r.snippet, r.published]), [["https://site1.example/tower", "The tower is 63 metres high and was built in 1348.", undefined], ["https://site2.example/tower", "The tower is 63 metres high and was built in 1348.", "2026-12-30"]]);
  const {arguments: args} = s.calls()[0].params;
  assert.deepEqual(Object.keys(args).sort(), ["objective", "search_queries", "session_id"]);
  assert.deepEqual([args.objective, args.search_queries], ["Galata Tower height", ["Galata Tower height"]]);
  await search.search("Galata Tower built", "any", signal());
  assert.equal(s.sent.filter(b => b.method === "initialize").length, 1, "one session for many searches");
  assert.deepEqual(parseParallel('{"results":[]}'), []);
});

test("a wish for recent pages keeps only pages with a recent date", async () => {
  wakeSites();
  const day = n => new Date(Date.now() - n * 86_400_000).toISOString().slice(0, 10), s = service([page(1, {publish_date: day(3)}), page(2, {publish_date: day(60)}), page(3)]);
  const answer = await new ParallelSearch(s.fetcher).search("Galata Tower height", "week", signal());
  assert.deepEqual(answer.results.map(r => r.url), ["https://site1.example/tower"]);
  assert.match(s.calls()[0].params.arguments.objective, /last week/);
});

test("the quick search answers alone; the browser search steps in when it fails or is slow", async () => {
  const google = [1, 2, 3, 4].map(n => ({title: `Galata Tower height ${n}`, url: `https://google${n}.example/`, text: "The Galata Tower height is given on this page as 63 metres."}));
  const runtime = () => { const used = []; return {used, request: async (path, method) => { used.push(path); return path.endsWith("/evaluate") ? {result: {results: google, ready: "complete", page: ""}} : method === "POST" ? {tabId: "t1"} : {}; }}; };
  const ask = async s => {
    wakeSites();
    const r = runtime(), tools = createResearchTools(r, s.fetcher, u => u, () => false);
    try { return {answer: await tools.search("Galata Tower height", "any", signal()), browser: r.used.length}; } finally { tools.dispose(); }
  };
  const good = await ask(service([page(1), page(2), page(3)])), bad = await ask(service([], {status: 429}));
  assert.deepEqual([good.answer.engine, good.browser], ["Parallel", 0]);
  assert.equal(bad.answer.engine, "Google");
  assert.equal((await ask(service([page(1), page(2), page(3)], {wait: 6000}))).answer.engine, "Google");
});
