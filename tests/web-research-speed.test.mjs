import test from "node:test";
import assert from "node:assert/strict";
import { webResearch, researchPresentation } from "../packages/harness-overlay/src/host/web-research.ts";
import { directGoogleLinks } from "../packages/harness-overlay/src/host/camofox.ts";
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
