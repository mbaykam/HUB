// What makes an answer from the web trustworthy: results that are about the
// question, dated pages, passages that answer, claims looked up in the pages.
import test from "node:test";
import assert from "node:assert/strict";
import { webResearch, researchReport, researchPresentation, checkClaims, claimReport, orderCandidates, PageMemory } from "../packages/harness-overlay/src/host/web-research.ts";
import { coverage, isoDay, isResting, parseGoogleResults, parseNewsFeed, plainSearch, publisher, relevantHits, sourceKind, wakeSites } from "../packages/harness-overlay/src/host/research-search.ts";
import { decodePage, htmlToText, readPage, servesPicture } from "../packages/harness-overlay/src/host/research-page.ts";
import { sameText, splitPassages } from "../packages/harness-overlay/src/host/research-rank.ts";
import { currentResearchRun, endResearchRuns, noteResearchEvent, researchLive, startResearchRun, waitForResearch } from "../packages/harness-overlay/src/host/research-live.ts";
import { createResearchTools } from "../packages/harness-overlay/src/host/research-browser.ts";
import { externalWebUrl } from "../packages/harness-overlay/src/host/camofox.ts";

const soon = () => AbortSignal.timeout(10000);
const filler = "The surrounding text talks about other matters at some length. ".repeat(12);
const html = (title, body, head = "") => `<html><head><title>${title}</title>${head}</head><body><article><h1>${title}</h1><p>${body}</p><p>${filler}</p></article></body></html>`;
const serve = pages => async url => pages[url] === undefined ? new Response("", { status: 404 }) : typeof pages[url] === "number" ? new Response("", { status: pages[url] }) : new Response(pages[url], { headers: { "content-type": "text/html; charset=utf-8" } });
const found = urls => async () => ({ engine: "Fixture", results: urls.map((url, i) => ({ title: "Result " + i, url, snippet: "" })) });

test("a result list about something else is thrown away, in Turkish too", () => {
  const junk = ["Download Chrome", "Google Chrome help", "Browser settings", "Chrome web store"].map((title, i) => ({ title, url: "https://junk.example/" + i, snippet: "" }));
  assert.deepEqual(relevantHits("central bank deposit rate December", junk), []);
  const good = { title: "Asgari ücretin yeni tutarı açıklandı", url: "https://haber.example/a", snippet: "Net ücret 2030 yılında" };
  assert.deepEqual(relevantHits("asgari ücret 2030 net", [good]), [good]);
  assert.ok(coverage("faiz oranı", "Yeni faiz oranları") === 1, "endings do not hide a match");
});

test("a search site that asks for a human check is left alone afterwards", async () => {
  wakeSites();
  const asked = [];
  const fetcher = async url => { asked.push(new URL(url).hostname); return new Response("Please complete the following challenge to confirm you are human", { status: 202 }); };
  await assert.rejects(plainSearch("solar panels", soon(), fetcher), /without a browser/);
  await assert.rejects(plainSearch("wind power", soon(), fetcher), /earlier/);
  assert.deepEqual(asked, ["html.duckduckgo.com", "www.bing.com"], "each site is asked once, not again");
  wakeSites();
});

test("results from Google's page keep title, date and publisher and leave videos out", () => {
  const items = [
    { title: "New battery study", url: "https://www.google.com/goto?url=abc", cite: "https://www.lab.example › news", text: "New battery study\nLab\nhttps://www.lab.example › news\nAug 31, 2025 — The cells kept ninety percent of their capacity after a thousand cycles." },
    { title: "Watch it", url: "https://www.youtube.com/watch?v=1", cite: "https://www.youtube.com › watch", text: "" },
    { title: "Maps", url: "https://maps.google.com/x", cite: "", text: "" },
  ];
  const [only, ...rest] = parseGoogleResults(items);
  assert.equal(rest.length, 0);
  assert.equal(only.published, "2025-08-31");
  assert.equal(only.shownAs, "https://www.lab.example");
  assert.match(only.snippet, /^The cells kept/);
  const feed = parseNewsFeed("<rss><item><title>Rate &amp; outlook</title><link>http://www.bing.com/news/apiclick.aspx?url=https%3a%2f%2fpaper.example%2frate&amp;c=1</link><pubDate>Thu, 17 Dec 2026 10:00:00 GMT</pubDate></item></rss>");
  assert.deepEqual(feed.map(f => [f.title, f.url, f.published]), [["Rate & outlook", "https://paper.example/rate", "2026-12-17"]]);
});

test("dates, publishers and kinds of source are recognised", () => {
  const now = Date.UTC(2026, 11, 24);
  assert.deepEqual(["24 Aralık 2026", "Dec 17, 2026", "17.12.2026", "3 days ago", "31.02.2026", "1 January 2031"].map(d => isoDay(d, now)), ["2026-12-24", "2026-12-17", "2026-12-17", "2026-12-21", undefined, undefined]);
  assert.equal(publisher("https://data.ecb.europa.eu/x"), publisher("https://www.ecb.europa.eu/y"));
  assert.notEqual(publisher("https://one.gov.tr/"), publisher("https://two.gov.tr/"));
  assert.deepEqual(["https://www.rfc-editor.org/rfc/rfc9001", "https://pmc.ncbi.nlm.nih.gov/a", "https://www.tiktok.com/x", "https://shop.example"].map(sourceKind), ["official", "study", "social", undefined]);
});

test("official and recent pages are read before others found at the same place", () => {
  const hit = (url, published) => ({ title: "Interest rate decision", url, snippet: "", ...(published ? { published } : {}) });
  const day = n => new Date(Date.now() - n * 864e5).toISOString().slice(0, 10);
  const order = orderCandidates("interest rate decision", [
    { query: "interest rate decision", results: [hit("https://blog.example/a", day(400))] }, { query: "interest rate decision", results: [hit("https://www.ecb.europa.eu/b", day(3))] },
  ], "month").map(c => new URL(c.url).hostname);
  assert.deepEqual(order, ["www.ecb.europa.eu", "blog.example"]);
});

test("Turkish pages in an old character set, page dates and pictures are read correctly", async () => {
  const bytes = Buffer.concat([Buffer.from('<html><head><meta charset="iso-8859-9"><title>'), Buffer.from([0xde, 0x65, 0x68, 0x69, 0x72]), Buffer.from("</title></head><body><p>" + filler + "</p></body></html>")]);
  assert.match(decodePage(bytes, "text/html"), /Şehir/);
  const page = htmlToText(html("Report", "Text", '<meta property="article:published_time" content="2026-03-02T08:00:00Z"><meta property="article:modified_time" content="2026-05-01"><meta property="og:image" content="/a.jpg">'), "https://site.example/x");
  assert.equal(page.published, "2026-03-02"); assert.equal(page.updated, "2026-05-01"); assert.equal(page.image, "https://site.example/a.jpg");
  const pdf = await readPage("https://site.example/report.pdf", soon(), async () => new Response("%PDF", { headers: { "content-type": "application/pdf" } }), externalWebUrl, async () => "Annual report of the river board\n" + filler);
  assert.equal(pdf.pdf, true); assert.equal(pdf.title, "Annual report of the river board");
});

test("passages are whole sentences, and meaning can outweigh shared words", async () => {
  const long = Array.from({ length: 60 }, (_, i) => `Sentence number ${i} says something of its own about the topic.`).join(" ");
  for (const p of splitPassages(long)) { assert.match(p.text, /^Sentence number/); assert.match(p.text, /topic\.$/); }
  const words = "How long do cats live? This page lists how long cats live by cats and more cats. " + "Buy cat food here today with a discount for you. ".repeat(8);
  const answer = "Indoor felines typically reach thirteen to seventeen years of age, according to the veterinary survey. " + "Outdoor animals die much younger because of traffic. ".repeat(8);
  const pages = { "https://a.example/": `<html><title>Cats</title><body><p>${words}</p><p>${answer}</p><p>${filler}</p></body></html>` };
  const meaning = async (_q, texts) => texts.map(t => /felines/.test(t) ? 0.95 : 0.05);
  const result = await webResearch({ question: "how long do cats live", queries: ["cats lifespan"] }, soon(), serve(pages), found(Object.keys(pages)), undefined, { meaning });
  assert.ok(result.sources[0].excerpts.some(e => e.includes("thirteen to seventeen")));
  const slow = await webResearch({ question: "how long do cats live", queries: ["cats lifespan"] }, soon(), serve(pages), found(Object.keys(pages)), undefined, { meaning: async () => [] });
  assert.equal(slow.sources.length, 1, "without the local model the words still choose");
});

test("one article on two sites counts once, and old pages are marked", async () => {
  const agency = "The bridge over the northern strait reopened on Monday after eleven weeks of repairs, the transport office said, and lorries may use it again from Thursday morning. Engineers replaced forty cables and two bearings while ferries carried the traffic across the water every twenty minutes. The office expects the remaining painting work to end before the summer holidays begin.";
  const date = d => `<meta property="article:published_time" content="${d}">`;
  const pages = { "https://first.example/a": html("Bridge reopens", agency, date("2020-01-05")), "https://copy.example/b": html("Bridge open again", agency, date("2020-01-06")), "https://other.example/c": html("Traffic over the bridge", "The reopened bridge now carries nine thousand vehicles a day, said the harbour master.", "") };
  assert.ok(sameText(agency.repeat(2), agency.repeat(2)) > 0.9);
  const result = await webResearch({ question: "bridge reopened repairs", queries: ["bridge reopened"], freshness: "month" }, soon(), serve(pages), found(Object.keys(pages)));
  const urls = result.sources.map(s => s.url);
  assert.equal(urls.filter(u => /first|copy/.test(u)).length, 1);
  const kept = result.sources.find(s => /first|copy/.test(s.url));
  assert.equal(kept.alsoOn.length, 1); assert.equal(kept.old, true);
  assert.match(researchReport(result), /OLDER THAN ASKED FOR/);
});

test("a site that refuses is named, with other sources and the way to go on", async () => {
  wakeSites();
  const pages = { "https://walled.example/a": 403, "https://open.example/b": html("Open page", "Tram tickets cost two coins in the old town.") };
  const result = await webResearch({ question: "tram ticket price old town", queries: ["tram ticket"] }, soon(), serve(pages), found(Object.keys(pages)));
  assert.deepEqual(result.blocked, ["walled.example"]);
  const text = researchReport(result);
  assert.match(text, /walled\.example/); assert.match(text, /PC's browser/); assert.match(text, /\[1\] Open page/);
  assert.deepEqual(researchPresentation(result).blocked, ["walled.example"]);
});

test("claims are looked up in the pages: figures, wording and independent publishers", async () => {
  const pages = [
    { url: "https://office.example/a", title: "", text: "The reservoir holds 36,521 cubic metres of water. " + filler },
    { url: "https://paper.example/b", title: "", text: "Officials said that the reservoir now holds 36.521 cubic metres of water after the work. " + filler },
    { url: "https://blog.example/c", title: "", text: "The reservoir holds 41,000 cubic metres of water, a reader wrote. " + filler },
  ];
  const [good, wrong, absent, single] = await checkClaims([{ text: "The reservoir holds 36521 cubic metres of water", urls: ["https://office.example/a"] }, { text: "The reservoir holds 99,000 cubic metres of water" }, { text: "Penguins nested beneath the cathedral organ" }, { text: "The reservoir holds 41000 cubic metres of water" }], pages);
  assert.equal(good.verdict, "supported by several publishers"); assert.equal(good.publishers, 2); assert.equal(good.sources[0].url, "https://office.example/a");
  assert.equal(wrong.verdict, "figures not found"); assert.deepEqual(wrong.sources[0].missingFigures, ["99,000"]);
  assert.equal(absent.verdict, "no matching passage"); assert.equal(single.verdict, "one publisher only");
  assert.match(claimReport([wrong]), /does not contain 99,000/);
  const notes = [{ url: "https://wiki.example/tower", title: "", text: "The harbour tower is 330 metres tall. " + filler + "The harbour tower, in: Sports and towers, p. 412. ISBN 0-87023-412-9. The harbour tower [ 412 ] is tall." }];
  const [cited, real] = await checkClaims([{ text: "The harbour tower is 412 metres tall" }, { text: "The harbour tower is 330 metres tall" }], notes);
  assert.equal(cited.verdict, "figures not found", "a page number in a footnote proves nothing"); assert.equal(real.verdict, "one publisher only");
});

test("the phone can follow a run: searches, pages with reasons, counts, end", async () => {
  const run = startResearchRun({ id: "call-1", sessionId: "chat-live", kind: "quick", question: "tram ticket" });
  const next = waitForResearch("chat-live", researchLive("chat-live").seq, undefined, 5000);
  const pages = { "https://walled2.example/a": 403, "https://open.example/b": html("Open page", "Tram tickets cost two coins in the old town.") };
  await webResearch({ question: "tram ticket price old town", queries: ["tram ticket"] }, soon(), serve(pages), found(Object.keys(pages)), undefined, { run });
  assert.equal((await next).phase, "searching", "a waiting phone hears of the first change at once");
  const live = researchLive("chat-live");
  assert.equal(live.phase, "writing"); assert.deepEqual(live.searches, [{ query: "tram ticket", state: "done", results: 2 }]);
  assert.deepEqual(live.pages.map(p => [p.site, p.state]).sort(), [["open.example", "used"], ["walled2.example", "skipped"]]);
  assert.match(live.pages.find(p => p.state === "skipped").reason, /refused/);
  assert.deepEqual({ ...live.counts }, { found: 2, read: 1, used: 1, skipped: 1, claimsChecked: 0 });
  assert.equal(researchLive("another-chat"), null);
  endResearchRuns("chat-live");
  assert.equal(researchLive("chat-live").phase, "done"); assert.equal(currentResearchRun("chat-live"), undefined);
});

test("research in the browser shares one tab budget, closes what it opened and stops at a human check", async () => {
  wakeSites();
  const open = new Set(), calls = []; let n = 0, most = 0, check = false, closedUnder = 0, together = 0, opening = 0;
  const runtime = { async request(path, method, body) {
    calls.push(method + " " + path);
    if (path === "/tabs" && method === "POST") { if (!open.size && opening) together++; opening++; await new Promise(r => setTimeout(r, 5)); opening--; const id = "t" + ++n; open.add(id); most = Math.max(most, open.size); return { tabId: id, url: body.url }; }
    if (method === "DELETE") { open.delete(path.split("/").pop()); if (!open.size && !check) closedUnder++; return {}; }
    if (path.endsWith("/evaluate")) return { result: check ? { results: [], page: "Our systems have detected unusual traffic", ready: "complete" }
      : body.expression.includes("a h3") ? { ready: "complete", page: "", results: Array.from({ length: 9 }, (_, i) => ({ title: `Lighthouse history ${i}`, url: `https://s${i}.example/lighthouse`, cite: `https://s${i}.example`, text: "" })) }
      : { url: "https://x.example/", title: "Rendered", text: "The lighthouse was built in 1861 by the harbour company. ".repeat(40), head: "" } };
    return {};
  } };
  const tools = createResearchTools(runtime, async () => new Response("", { status: 403 }), externalWebUrl, () => false);
  const exec = { agent: { id: "chat-browser" }, callId: "c", signal: soon() };
  const result = await tools.research({ question: "lighthouse history", queries: ["lighthouse history", "lighthouse built"] }, exec);
  assert.ok(result.sources.length >= 1); assert.ok(most <= 7, "at most seven working tabs at once, saw " + most);
  assert.equal(together, 0, "a new browser gets its first tab alone"); assert.equal(closedUnder, 0, "the last tab is not closed while research goes on");
  check = true;
  await assert.rejects(tools.search("lighthouse keeper", "any", soon()));
  assert.equal(isResting("Google"), true);
  const before = calls.length;
  await assert.rejects(tools.search("lighthouse keeper again", "any", soon()));
  assert.equal(calls.length, before, "Google is not opened again after the check");
  tools.dispose(); await new Promise(r => setTimeout(r, 20)); assert.equal(open.size, 0, "nothing stays open"); wakeSites();
});

test("a quick search can be watched too, with the pages opened after it", async () => {
  wakeSites();
  const runtime = { async request(path, method, body) {
    if (path === "/tabs" && method === "POST") return { tabId: "t", url: body.url };
    if (path.endsWith("/evaluate")) return { result: { ready: "complete", page: "", results: Array.from({ length: 3 }, (_, i) => ({ title: `Ferry timetable ${i}`, url: `https://s${i}.example/ferry`, cite: `https://s${i}.example`, text: "" })) } };
    return {};
  } };
  const tools = createResearchTools(runtime, async () => new Response("", { status: 403 }), externalWebUrl, () => false);
  const session = { header: { id: "chat-quick" } }, exec = { agent: { id: "chat-quick" }, callId: "q1" };
  const answer = await tools.search("ferry timetable", "any", soon(), exec);
  let live = researchLive("chat-quick");
  assert.equal(live.question, "ferry timetable"); assert.equal(live.endedAt, undefined); assert.equal(live.text, "Choosing what to read");
  assert.equal(live.pages.at(-1).url, answer.results[0].url, "the best result is the last one, which the phone shows first");
  const url = answer.results[1].url, call = (callId, address) => noteResearchEvent(session, { type: "tool/call", data: { name: "web_fetch", callId, arguments: JSON.stringify({ url: address }) } });
  const result = (toolCallId, isError) => noteResearchEvent(session, { type: "tool/result", data: { message: { content: [{ type: "tool-result", toolCallId, isError }] } } });
  call("f1", url); call("f2", "https://closed.example/x"); call("f3", "javascript:alert(1)");
  live = researchLive("chat-quick"); assert.equal(live.phase, "reading"); assert.equal(live.pages.find(p => p.url === url).state, "reading"); assert.equal(live.pages.length, 4);
  result("f1", false); assert.equal(researchLive("chat-quick").phase, "reading", "one page is still being read");
  result("f2", true); live = researchLive("chat-quick");
  assert.equal(live.text, "Writing the answer from 1 page"); assert.equal(live.pages.find(p => p.site === "closed.example").state, "skipped");
  noteResearchEvent(session, { type: "turn/end", data: { reason: { kind: "completed" } } });
  assert.equal(researchLive("chat-quick").text, "Done, 1 page used");
  const deep = startResearchRun({ id: "d1", sessionId: "chat-quick", kind: "deep", question: "ferries" });
  await tools.search("ferry prices", "any", soon(), { ...exec, callId: "q2" });
  assert.equal(currentResearchRun("chat-quick"), deep, "a quick search does not push out research that is going on");
  endResearchRuns("chat-quick"); tools.dispose(); wakeSites();
});

test("a claim check uses the pages already read and does not search again", async () => {
  wakeSites();
  let requests = 0;
  const fetcher = async url => { requests++; return url.includes("fact.example") ? new Response(html("Canal", "The canal is 42 kilometres long and was finished in 1903."), { headers: { "content-type": "text/html" } }) : new Response("", { status: 404 }); };
  const runtime = { request: async () => { throw Error("no browser here"); } };
  const tools = createResearchTools(runtime, fetcher, externalWebUrl, () => false), exec = { agent: { id: "chat-claims" }, callId: "one", signal: soon() };
  await tools.research({ question: "canal length", urls: ["https://fact.example/canal"] }, exec);
  const before = requests, checked = await tools.research({ question: "canal length", claims: [{ text: "The canal is 42 kilometres long", urls: ["https://fact.example/canal"] }] }, { ...exec, callId: "two" });
  assert.equal(requests, before); assert.equal(checked.claims[0].verdict, "one publisher only");
  assert.equal(researchLive("chat-claims").counts.claimsChecked, 1);
  tools.dispose(); wakeSites();
});

test("pictures are handed over only when the address really serves one", async () => {
  const fetcher = async url => url.includes("good") ? new Response("x".repeat(9000), { headers: { "content-type": "image/jpeg" } }) : url.includes("page") ? new Response("<html>", { headers: { "content-type": "text/html" } }) : new Response("", { status: 403 });
  assert.deepEqual(await Promise.all(["https://i.example/good.jpg", "https://i.example/page.jpg", "https://i.example/no.jpg", "http://i.example/good.jpg"].map(u => servesPicture(u, soon(), fetcher))), [true, false, false, false]);
});

test("pages stay in memory for a while and are bounded", () => {
  const memory = new PageMemory(60000, 3);
  for (let i = 0; i < 5; i++) memory.add({ url: `https://p${i}.example/`, title: "", text: "t" });
  assert.equal(memory.get("https://p0.example/"), undefined); assert.equal(memory.get("https://www.p4.example")?.url, "https://p4.example/");
  assert.equal(new PageMemory(-1).get("https://p0.example/"), undefined);
});

test("research calls of one answer run side by side, and hanging pages never keep a search waiting", async () => {
  wakeSites();
  const opened = [], hung = []; let n = 0, reading = 0, mostReading = 0;
  const runtime = { async request(path, method, body) {
    if (path === "/tabs" && method === "POST") {
      const id = "t" + ++n; opened.push(body.url);
      // Every ordinary page hangs until the end of the test, like a site that never finishes loading.
      if (!body.url.includes("google.com")) { reading++; mostReading = Math.max(mostReading, reading); await new Promise(r => hung.push(r)); reading--; }
      return { tabId: id, url: body.url };
    }
    if (path.endsWith("/evaluate")) return { result: { ready: "complete", page: "", results: Array.from({ length: 9 }, (_, i) => ({ title: `Harbour bridge ${i}`, url: `https://h${i}.example/bridge`, cite: `https://h${i}.example`, text: "" })) } };
    return {};
  } };
  const tools = createResearchTools(runtime, async () => new Response("", { status: 403 }), externalWebUrl, () => false);
  const stop = new AbortController(), exec = { agent: { id: "chat-side" }, signal: stop.signal };
  const calls = ["harbour bridge", "harbour bridge height"].map((question, i) => tools.research({ question, queries: [question] }, { ...exec, callId: "side" + i }).catch(() => {}));
  await new Promise(r => setTimeout(r, 600));
  const live = researchLive("chat-side");
  assert.deepEqual(live.searches.map(s => [s.query, s.state]), [["harbour bridge", "done"], ["harbour bridge height", "done"]], "both show in one live view");
  assert.equal(live.endedAt, undefined);
  assert.ok(mostReading >= 1 && mostReading <= 4, "tabs stay free for searching, saw " + mostReading);
  const begun = Date.now(), answer = await tools.search("harbour bridge toll", "any", soon());
  assert.ok(answer.results.length && Date.now() - begun < 2000, "a search still answers while pages hang");
  stop.abort(); await Promise.all(calls);
  assert.equal(researchLive("chat-side").phase, "stopped");
  const drain = setInterval(() => { for (const go of hung.splice(0)) go(); }, 5); await new Promise(r => setTimeout(r, 100)); clearInterval(drain);
  tools.dispose(); wakeSites();
});
