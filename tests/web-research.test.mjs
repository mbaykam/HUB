import test from "node:test";
import assert from "node:assert/strict";
import { webResearch, htmlToText, bestPassages, canonicalUrl } from "../packages/harness-overlay/src/host/web-research.ts";

const page = (title, body) => `<html><head><title>${title}</title><script>evil()</script></head><body><nav>Menu Home</nav><article><p>${body}</p><p>${"Filler text about unrelated matters. ".repeat(20)}</p></article></body></html>`;

test("searches run together and many pages are fetched in parallel with cited passages", async () => {
  let active = 0, peak = 0;
  const fetcher = async url => {
    active++; peak = Math.max(peak, active);
    await new Promise(r => setTimeout(r, 30));
    active--;
    if (url.includes("broken")) return new Response("no", { status: 500 });
    if (url.includes("moved")) return new Response(null, { status: 302, headers: { location: "http://127.0.0.1/admin" } });
    const n = /p(\d+)/.exec(url)?.[1];
    return new Response(page("Page " + n, `Electric bicycles in Istanbul cost about ${n}000 lira and battery range matters most.`), { headers: { "content-type": "text/html; charset=utf-8" } });
  };
  const search = async query => ({ engine: "Fake", results: Array.from({ length: 10 }, (_, i) => ({ title: "R" + i, url: `https://site${i % 7}.example/${query.length}/p${i}?utm_source=x`, snippet: "" })) });
  const result = await webResearch({ question: "electric bicycle price Istanbul battery range", queries: ["e-bike price istanbul", "elektrikli bisiklet fiyat", "e-bike battery range"], urls: ["https://news.example/broken", "https://news.example/moved"], maxPages: 20 }, AbortSignal.timeout(10000), fetcher, search);
  assert.equal(result.searched.length, 3);
  assert.ok(peak > 3, "pages are fetched concurrently, peak " + peak);
  assert.ok(peak <= 10, "concurrency stays bounded");
  assert.ok(result.sources.length >= 12, "many sources: " + result.sources.length);
  const perSite = new Map();
  for (const s of result.sources) perSite.set(s.site, (perSite.get(s.site) ?? 0) + 1);
  assert.ok([...perSite.values()].every(n => n <= 2), "at most two pages per site");
  assert.deepEqual(result.sources.map(s => s.n), result.sources.map((_, i) => i + 1));
  assert.match(result.sources[0].excerpts[0], /battery range/);
  assert.ok(result.sources.every(s => !s.excerpts.join(" ").includes("evil()")));
  assert.ok(result.failed.some(f => f.url.includes("broken") && /500/.test(f.reason)));
  assert.ok(result.failed.some(f => f.url.includes("moved") && /Private-network/.test(f.reason)), "redirects into the private network are refused");
});

test("one failing search does not stop the others and the reply stays within budget", async () => {
  const fetcher = async () => new Response(page("Long", "battery ".repeat(3000)), { headers: { "content-type": "text/html" } });
  const search = async q => { if (q === "bad") throw Error("blocked"); return { engine: "Fake", results: Array.from({ length: 10 }, (_, i) => ({ title: "x", url: `https://s${i}.example/${q}`, snippet: "" })) }; };
  const result = await webResearch({ question: "battery", queries: ["bad", "good", "more"], maxPages: 40 }, AbortSignal.timeout(10000), fetcher, search);
  assert.equal(result.searched.find(s => s.query === "bad").error, "blocked");
  assert.ok(result.sources.length >= 10);
  assert.ok(JSON.stringify(result).length < 32000);
});

test("text extraction, passage choice and URL canonicalization", () => {
  const { title, text } = htmlToText(page("Hello &amp; welcome", "Ankara weather is sunny"));
  assert.equal(title, "Hello & welcome");
  assert.ok(!text.includes("Menu Home") && text.includes("Ankara weather"));
  assert.match(bestPassages("intro line that is long enough to count as a paragraph ".repeat(6) + "\n" + "the ankara weather report is sunny ".repeat(10), ["ankara weather"], 1)[0], /ankara weather/);
  assert.equal(canonicalUrl("https://www.a.com/x/?utm_source=t#top"), canonicalUrl("https://a.com/x"));
});

import { parseGoogleSnapshot } from "../packages/harness-overlay/src/host/camofox.ts";
import { snapshotText } from "../packages/harness-overlay/src/host/web-research.ts";

test("Google result snapshots yield organic links, skipping videos and Google's own pages", () => {
  const snap = [
    '- heading "Search Results" [level=1]',
    '  - link "AI Mode" [e12]:', '    - /url: /search?q=x&udm=50',
    '  - heading "Web results" [level=2]',
    '  - \'link "Fasting study raises questions BBC https://www.bbc.com › news"\':',
    '    - /url: /goto?url=CAESabc&gsessionid=1',
    '    - \'heading "Fasting study raises questions" [level=3]\'',
    '    - text: BBC https://www.bbc.com › news',
    '  - text: Aug 31, 2025 — A new study of 19000 adults',
    '  - link "Fasting explained YouTube Dr X Mar 1, 2025" [e40]:',
    '    - /url: /goto?url=CAESvid',
    '    - heading "Fasting explained YouTube Dr X Mar 1, 2025" [level=3]',
    '  - link "Review - PMC NIH https://pmc.ncbi.nlm.nih.gov › PMC1" [e41]:',
    '    - /url: https://pmc.ncbi.nlm.nih.gov/articles/PMC1/',
    '    - heading "Review - PMC" [level=3]',
  ].join("\n");
  const results = parseGoogleSnapshot(snap);
  assert.deepEqual(results.map(r => r.title), ["Fasting study raises questions", "Review - PMC"]);
  assert.equal(results[0].url, "https://www.google.com/goto?url=CAESabc&gsessionid=1");
  assert.match(results[0].snippet, /19000 adults/);
  assert.equal(results[1].url, "https://pmc.ncbi.nlm.nih.gov/articles/PMC1/");
});

test("search redirects are read through the browser, and refused plain fetches fall back to it", async () => {
  const fetcher = async url => url.includes("refuses") ? new Response("no", { status: 403 }) : new Response(page("Plain", "Sleep research shows adults need seven hours of sleep for health."), { headers: { "content-type": "text/html" } });
  const opened = [];
  const browser = async url => { opened.push(url); return { url: url.includes("goto") ? "https://journal.example/sleep" : url, text: "Sleep research in the browser: adults need seven hours of sleep. ".repeat(12) }; };
  const search = async () => ({ engine: "Google", results: [{ title: "Journal", url: "https://www.google.com/goto?url=CAESx", snippet: "" }, { title: "Refuses", url: "https://refuses.example/a", snippet: "" }, { title: "Plain", url: "https://plain.example/b", snippet: "" }] });
  const result = await webResearch({ question: "how much sleep do adults need", queries: ["adult sleep hours"] }, AbortSignal.timeout(10000), fetcher, search, browser);
  assert.deepEqual(result.sources.map(s => s.site).sort(), ["journal.example", "plain.example", "refuses.example"]);
  assert.deepEqual(opened.sort(), ["https://refuses.example/a", "https://www.google.com/goto?url=CAESx"]);
  assert.equal(result.failed.length, 0);
});

test("accessibility snapshots become plain text", () => {
  const text = snapshotText('- heading "Title here" [level=1]\n- paragraph: First paragraph text.\n- link "Read more" [e3]:\n  - /url: https://a.example\n- button "Share" [e4]\n- text: Closing words');
  assert.equal(text, "Title here\nFirst paragraph text.\nRead more\nClosing words");
});
