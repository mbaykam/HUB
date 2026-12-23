import test from "node:test";
import assert from "node:assert/strict";
import { webResearch, researchPresentation, WEB_RESEARCH_LIMITS } from "../packages/harness-overlay/src/host/web-research.ts";
import { directGoogleLinks, imageSearch, CamofoxRuntime } from "../packages/harness-overlay/src/host/camofox.ts";
import { conversationPrompt, RECENT_TOOL_RESULTS } from "../packages/harness-overlay/src/host/claude-code-provider.ts";

const html = n => `<html><head><title>Saylor ${n}</title></head><body><article><p>Michael Saylor said bitcoin crash buying more ${n}. ${"Context about the market. ".repeat(40)}</p></article></body></html>`;
const fetcher = async url => new Response(html(url), { headers: { "content-type": "text/html" } });

test("a slow search still leaves time to read pages: reading has its own budget", async () => {
  // The Saylor chat: searches took 56 s and every page was skipped.
  const search = async q => { await new Promise(r => setTimeout(r, 120)); return { engine: "Fake", results: [0, 1, 2].map(i => ({ title: "t" + i, url: `https://s${i}.example/${q.length}`, snippet: "" })) }; };
  const result = await webResearch({ question: "Saylor bitcoin crash", queries: ["saylor crash"], maxPages: 3, readMs: 5000 }, AbortSignal.timeout(10000), fetcher, search);
  assert.equal(result.sources.length, 3);
  assert.ok(!result.failed.some(f => /time budget/.test(f.reason)));
  assert.ok(result.tokens > 100 && result.tokens < 10000, "reports its approximate token cost: " + result.tokens);
});

test("Google redirect links become direct links when another engine found the same page", () => {
  const google = [
    { title: "Saylor's Strategy Is Feeling the Heat - CoinDesk", url: "https://www.google.com/goto?url=abc", snippet: "" },
    { title: "Something only Google found", url: "https://www.google.com/goto?url=def", snippet: "" },
  ];
  const other = [{ title: "Saylor's Strategy is feeling the heat | CoinDesk", url: "https://www.coindesk.com/markets/x" }];
  const out = directGoogleLinks(google, other);
  assert.equal(out[0].url, "https://www.coindesk.com/markets/x");
  assert.equal(out[1].url, "https://www.google.com/goto?url=def");
});

test("picture search reads Bing Images and falls back to Wikimedia Commons", async () => {
  // The wardrobe chat (8 Dec): with no picture tool, scraping image search
  // pages by hand was blocked again and again.
  // Bing's grid is read in the browser tab: each result's `m` attribute.
  const m = n => JSON.stringify({ purl: `https://blog.example/${n}`, murl: `https://img.example/${n}.jpg`, turl: `https://tse.example/${n}`, t: `Workwear look ${n} &amp; jacket` });
  const browser = async () => [m(1), m(1), m(2), JSON.stringify({ murl: "javascript:alert(1)" }), m(3)];
  const noFetch = async () => { throw new Error("must not fetch"); };
  const found = await imageSearch("workwear", 2, AbortSignal.timeout(5000), noFetch, browser);
  assert.equal(found.engine, "Bing Images");
  assert.deepEqual(found.images.map(i => i.image), ["https://img.example/1.jpg", "https://img.example/2.jpg"]);
  assert.equal(found.images[0].page, "https://blog.example/1");
  assert.match(found.images[0].title, /Workwear look 1 & jacket/);
  // Browser down: Openverse; Openverse down too: Wikimedia Commons.
  const openverse = { results: [{ title: "Chore coat", url: "https://cdn.example/c.jpg", thumbnail: "https://api.example/t", foreign_landing_url: "https://flickr.example/c" }] };
  const down = async () => { throw new Error("Camofox did not become ready"); };
  const viaOpenverse = await imageSearch("chore coat", 3, AbortSignal.timeout(5000), async () => new Response(JSON.stringify(openverse)), down);
  assert.equal(viaOpenverse.engine, "Openverse");
  assert.equal(viaOpenverse.images[0].page, "https://flickr.example/c");
  assert.match(viaOpenverse.skipped[0], /Bing Images \(Camofox did not become ready/);
  const commons = { query: { pages: { 7: { title: "File:Chore coat.jpg", imageinfo: [{ url: "https://upload.example/a.jpg", thumburl: "https://upload.example/a-1200.jpg", descriptionurl: "https://commons.example/a" }] } } } };
  const fallback = await imageSearch("chore coat", 3, AbortSignal.timeout(5000), async url => url.includes("openverse") ? new Response("", { status: 429 }) : new Response(JSON.stringify(commons)));
  assert.equal(fallback.engine, "Wikimedia Commons");
  assert.deepEqual(fallback.images, [{ title: "Chore coat.jpg", image: "https://upload.example/a-1200.jpg", page: "https://commons.example/a" }]);
});

test("the phone gets a compact list of what was searched and read", () => {
  const meta = researchPresentation({ question: "q", searched: [{ query: "a", results: 3 }], sources: [{ n: 1, title: "T", url: "https://a.example/x", site: "a.example", excerpts: ["long text"] }], failed: [{ url: "u", reason: "r" }], elapsedMs: 9000, searchMs: 2000, note: "", tokens: 1200 });
  assert.deepEqual(meta, { kind: "hub-research", queries: ["a"], sources: [{ n: 1, title: "T", url: "https://a.example/x", site: "a.example" }], failed: 1, elapsedMs: 9000, tokens: 1200 });
  const search = researchPresentation({ engine: "Bing", results: [{ title: "B", url: "https://b.example/" }, { title: "bad", url: "javascript:x" }] }, "query");
  assert.equal(search.search, true);
  assert.deepEqual(search.sources.map(s => s.site), ["b.example"]);
});

test("the newest tool results reach a Claude Code model whole; older ones are shortened", () => {
  const big = "x".repeat(20000);
  const turn = { role: "user", content: [{ type: "tool-result", content: [{ type: "text", text: big }] }] };
  const prompt = conversationPrompt([{ role: "user", content: [{ type: "text", text: "hi" }] }, ...Array.from({ length: RECENT_TOOL_RESULTS.count + 1 }, () => turn)]);
  const shortened = prompt.match(/more characters/g) ?? [];
  assert.equal(shortened.length, 1, "only the oldest result is shortened");
});

test("a stuck browser or search never holds up the reply", async t => {
  // 9 to 10 December: calls with a 30-second budget ran for up to 509 seconds.
  const { searchMs, browserPageMs } = WEB_RESEARCH_LIMITS;
  Object.assign(WEB_RESEARCH_LIMITS, { searchMs: 300, browserPageMs: 300 });
  t.after(() => Object.assign(WEB_RESEARCH_LIMITS, { searchMs, browserPageMs }));
  const never = () => new Promise(() => {});
  const refuses = async () => new Response("", { status: 403 });
  const links = Array.from({ length: 20 }, (_, i) => ({ title: "t" + i, url: `https://stuck${i}.example/`, snippet: "" }));
  let opened = 0;
  const search = async q => q === "stuck" ? never() : { engine: "Fake", results: links.slice(0, 10) };
  const started = Date.now();
  const result = await webResearch({ question: "anything", queries: ["stuck", "works"], urls: links.slice(10).map(l => l.url), maxPages: 20, readMs: 500 }, AbortSignal.timeout(20000), refuses, search, () => { opened++; return never(); });
  assert.ok(Date.now() - started < 11000, `took ${Date.now() - started} ms`);
  assert.equal(result.searched.find(s => s.query === "stuck").error, "search timed out");
  assert.equal(result.searched.find(s => s.query === "works").results, 10);
  assert.equal(result.sources.length, 0);
  assert.equal(result.failed.length, 20, "every page is accounted for");
  assert.ok(opened <= WEB_RESEARCH_LIMITS.browserTabs, "stuck tabs keep their place, so the browser is not flooded");
});

test("a browser that is still starting can be stopped", async () => {
  const runtime = new CamofoxRuntime({}, new AbortController().signal, () => new Promise(() => {}));
  runtime.ensure = () => new Promise(() => {});
  const started = Date.now();
  await assert.rejects(runtime.request("/tabs", "POST", {}, AbortSignal.timeout(200)), { name: "TimeoutError" });
  assert.ok(Date.now() - started < 2000);
});
