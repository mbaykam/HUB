// Web research with HUB's own browser: Google's result pages, and the pages
// that a plain request cannot read. All research shares one browser profile,
// and the last tab stays open for a few minutes, because opening the browser
// again costs several seconds.
import { readPage, isRobotCheck, pageDates, PageError, type ReadPage } from "./research-page.ts";
import { encyclopediaSearch, googleAddress, GOOGLE_RESULTS_SCRIPT, isGoogleRedirect, isResting, newsSearch, paperSearch, parseGoogleResults, plainSearch, relevantHits, restSite, ROBOT_CHECK, type Freshness, type SearchAnswer, type SearchHit } from "./research-search.ts";
import { currentResearchRun, startResearchRun, type ResearchRun } from "./research-live.ts";
import { checkClaims, claimReport, PageMemory, untilAborted, webResearch } from "./web-research.ts";
import type { MeaningRanker } from "./research-rank.ts";
import { ParallelSearch } from "./research-parallel.ts";
import { lanes } from "./lanes.ts";

interface Browser { request(path: string, method: string, body: unknown, signal: AbortSignal): Promise<any> }
// Reading never takes every tab: a page that hangs would keep the next search waiting until it timed out.
const USER = "hub-research", TABS = 7, READING_TABS = 4, KEEP_MS = 5 * 60_000;
const PAGE_SCRIPT = `(()=>{const pick=[...document.querySelectorAll('article,main')].map(e=>e.innerText||'').sort((a,b)=>b.length-a.length)[0]||'',all=(document.body&&document.body.innerText)||'';return {url:location.href,title:document.title,text:(pick.length>1200&&pick.length>all.length*.25?pick:all).slice(0,300000),head:[...document.querySelectorAll('meta,script[type="application/ld+json"]')].map(e=>e.outerHTML).join('').slice(0,60000)};})()`;

export class ResearchBrowser {
  /** Tabs being worked in, and tabs that are open and free for the next step. */
  private busy = 0; private free: string[] = []; private queue: (() => void)[] = [];
  private trim?: ReturnType<typeof setTimeout>; private idle?: ReturnType<typeof setTimeout>;
  private reading = 0; private readers: (() => void)[] = [];
  private visible = false; private closed = false; private strays = false;
  /** Tabs known to be open. The first one is opened alone: two at once would share the new browser's blank page. */
  private live = new Set<string>(); private first?: Promise<unknown>;
  constructor(private runtime: Browser, private allow: (url: string) => string, private watched: () => boolean = () => false) {}
  private async drop(tabId: string) { this.live.delete(tabId); await this.runtime.request(`/tabs/${encodeURIComponent(tabId)}`, "DELETE", { userId: USER }, AbortSignal.timeout(5000)).catch(() => {}); }
  private async release(keep = 0) { await Promise.all(this.free.splice(keep).map(tab => this.drop(tab))); }
  /** A visible window only while the user watches the PC screen; it can change only with no tab open. */
  private async display(signal: AbortSignal) {
    const want = this.watched(); if (want === this.visible || this.busy > 1) return;
    await this.release();
    try { await this.runtime.request(`/sessions/${USER}/toggle-display`, "POST", { headless: !want }, signal); this.visible = want; } catch { signal.throwIfAborted(); }
  }
  /** A page that fails to load leaves a tab nobody was told about; they would add up to the browser's limit. */
  private async sweep() {
    this.strays = false;
    const all = await this.runtime.request(`/tabs?userId=${USER}`, "GET", undefined, AbortSignal.timeout(5000)).catch(() => undefined);
    if (this.busy) { this.strays = true; return; }
    await Promise.all((Array.isArray(all?.tabs) ? all.tabs : []).map((t: any) => t?.tabId ?? t?.targetId).filter((id: unknown): id is string => typeof id === "string" && !this.free.includes(id)).map((id: string) => this.drop(id)));
  }
  private async open(url: string): Promise<string> {
    while (!this.live.size && this.first) await this.first;
    // Room for the new tab, but never by closing the last one: that would close the browser under the others.
    while (this.busy + this.free.length > TABS && this.live.size > 1) await this.drop(this.free.shift()!);
    const opening = this.openTab(url);
    if (!this.live.size) { const first = opening.catch(() => {}).finally(() => { if (this.first === first) this.first = undefined; }); this.first = first; }
    return opening;
  }
  private async openTab(url: string) {
    // Never cut short: a tab whose answer nobody waits for would stay open for good.
    const opened = await this.runtime.request("/tabs", "POST", { userId: USER, sessionKey: "research", url }, AbortSignal.timeout(45_000)).catch(error => { this.strays = true; throw error; });
    if (typeof opened?.tabId !== "string") throw Error("The browser did not open a tab");
    this.live.add(opened.tabId);
    return opened.tabId as string;
  }
  private evaluate(tab: string, expression: string, signal: AbortSignal) { return this.runtime.request(`/tabs/${encodeURIComponent(tab)}/evaluate`, "POST", { userId: USER, expression }, signal).then(value => value?.result); }
  /** One of a few tabs; it goes back to the free ones afterwards. Closing the very last tab would close the browser. */
  private async withTab<T>(signal: AbortSignal, get: (signal: AbortSignal) => Promise<string>, work: (tab: string, signal: AbortSignal) => Promise<T>, limitMs?: number): Promise<T> {
    while (this.busy >= TABS) await new Promise<void>(go => this.queue.push(go));
    this.busy++; clearTimeout(this.trim); clearTimeout(this.idle);
    // The time limit starts now, so waiting for a tab does not use it up.
    if (limitMs) signal = AbortSignal.any([signal, AbortSignal.timeout(limitMs)]);
    let tab: string | undefined;
    try {
      signal.throwIfAborted(); await this.display(signal);
      tab = await get(signal); signal.throwIfAborted();
      return await work(tab, signal);
    } finally {
      if (tab && !this.closed && this.free.length < TABS) this.free.push(tab); else if (tab) void this.drop(tab);
      this.busy--; this.queue.shift()?.();
      if (!this.busy) {
        if (this.strays) void this.sweep();
        this.trim = setTimeout(() => void this.release(2), 5000); this.trim.unref?.();
        this.idle = setTimeout(() => void this.release(), KEEP_MS); this.idle.unref?.();
      }
    }
  }
  async google(query: string, freshness: Freshness, outer: AbortSignal): Promise<SearchHit[]> {
    if (isResting("Google")) throw Error("Google asked for a human check earlier");
    return this.withTab(outer, () => this.open(googleAddress(query, freshness)), async (tab, signal) => {
      for (let i = 0; i < 24; i++) {
        const page = await this.evaluate(tab, GOOGLE_RESULTS_SCRIPT, signal);
        if (page?.results?.length && (page.ready !== "loading" || i > 4)) return parseGoogleResults(page.results);
        // Seen once is enough: no second try and no attempt to answer the check.
        if (ROBOT_CHECK.test(String(page?.page ?? ""))) { restSite("Google", 30); throw Error("Google asked for a human check"); }
        if (/did not match any documents|no results found/i.test(String(page?.page ?? ""))) return [];
        await new Promise(r => setTimeout(r, 250)); signal.throwIfAborted();
      }
      return [];
    }, 13_000);
  }
  /** The real address behind a result link. Google's links lead through its own
   * redirect, which is for the browser that showed them. The page itself is not
   * waited for: as soon as its address is known a plain request reads it. */
  async address(url: string, signal: AbortSignal): Promise<string> {
    if (!isGoogleRedirect(url)) return url;
    if (isResting("Google")) throw Error("Google asked for a human check earlier");
    return this.withTab(signal, () => this.reuse(signal), async tab => {
      const before = await this.evaluate(tab, `(()=>{const at=location.href;location.assign(${JSON.stringify(url)});return at;})()`, signal);
      const until = Date.now() + 8000;
      while (Date.now() < until) {
        await new Promise(r => setTimeout(r, 150)); signal.throwIfAborted();
        const page = await this.evaluate(tab, "({url:location.href,text:/^https:..www.google.com.(goto|sorry)/.test(location.href)&&document.body?document.body.innerText.slice(0,1500):''})", signal).catch(() => undefined);
        const now = String(page?.url ?? "");
        if (/^https?:/.test(now) && now !== before && !/^https:\/\/www\.google\.com\//.test(now)) { await this.evaluate(tab, "window.stop()", AbortSignal.timeout(1500)).catch(() => {}); return this.allow(now); }
        if (page?.text && ROBOT_CHECK.test(String(page.text))) { restSite("Google", 30); throw Error("Google asked for a human check"); }
      }
      throw Error("the result link did not open");
    });
  }
  /** A free tab that still answers, otherwise a new one with a very small page. */
  private async reuse(signal: AbortSignal) {
    for (let tab = this.free.pop(); tab; tab = this.free.pop()) { try { await this.evaluate(tab, "1", AbortSignal.any([signal, AbortSignal.timeout(3000)])); return tab; } catch { signal.throwIfAborted(); void this.drop(tab); } }
    return this.open("https://www.google.com/robots.txt");
  }
  /** Reads a page the way a person's browser shows it, for pages that need scripts. */
  async read(url: string, signal: AbortSignal): Promise<ReadPage> {
    while (this.reading >= READING_TABS) await new Promise<void>(go => this.readers.push(go));
    this.reading++;
    try { signal.throwIfAborted(); return await this.readIn(url, signal); }
    finally { this.reading--; this.readers.shift()?.(); }
  }
  private readIn(url: string, signal: AbortSignal): Promise<ReadPage> {
    return this.withTab(signal, () => this.open(this.allow(url)), async tab => {
      let page: any, last = -1;
      for (let i = 0; i < 24; i++) {
        page = await this.evaluate(tab, PAGE_SCRIPT, signal);
        const size = String(page?.text ?? "").length;
        if (/^https?:/.test(page?.url ?? "") && size > 1200 && size === last) break;
        last = size; await new Promise(r => setTimeout(r, 350)); signal.throwIfAborted();
      }
      const text = String(page?.text ?? "").split("\n").map((line: string) => line.replace(/\s+/g, " ").trim()).filter((line: string) => line.length > 1).join("\n"), title = String(page?.title ?? "");
      if (!/^https?:/.test(page?.url ?? "")) throw Error("page did not open");
      if (isRobotCheck(title + "\n" + text)) throw new PageError("refused", "asks for a human check");
      return { url: this.allow(page.url), title, text, ...pageDates(String(page.head ?? ""), page.url, text) };
    });
  }
  async dispose() { this.closed = true; clearTimeout(this.trim); clearTimeout(this.idle); await this.release(); }
}
export interface ResearchToolOptions { meaning?: MeaningRanker; warm?: () => unknown }
/** The searches behind hub_web_search and hub_web_research. */
export function createResearchTools(runtime: Browser, fetcher: typeof fetch, allow: (url: string) => string, watched: () => boolean, options: ResearchToolOptions = {}) {
  const browser = new ResearchBrowser(runtime, allow, watched), memories = new Map<string, PageMemory>();
  const memory = (chat: string) => { const known = memories.get(chat) ?? new PageMemory(); memories.delete(chat); memories.set(chat, known); while (memories.size > 6) memories.delete(memories.keys().next().value!); return known; };
  // The same words again within ten minutes need no second search.
  const recent = new Map<string, { at: number; answer: SearchAnswer }>();
  const search = async (query: string, freshness: Freshness, signal: AbortSignal): Promise<SearchAnswer> => {
    const key = freshness + " " + query.trim().toLowerCase(), known = recent.get(key);
    if (known && Date.now() - known.at < 600_000) return known.answer;
    const answer = await searchNow(query, freshness, signal);
    recent.delete(key); recent.set(key, { at: Date.now(), answer }); if (recent.size > 60) recent.delete(recent.keys().next().value!);
    return answer;
  };
  const parallel = new ParallelSearch(fetcher);
  /** The quick search first. Google and the others start when it fails, finds
   * too little, or has not answered after two and a half seconds. */
  const searchNow = async (query: string, freshness: Freshness, signal: AbortSignal): Promise<SearchAnswer> => {
    const quick = parallel.search(query, freshness, signal).then(a => a.results.length >= 3 ? a : undefined, () => undefined);
    const first = await untilAborted(Promise.race([quick, new Promise<"late">(go => { setTimeout(() => go("late"), 2500).unref?.(); })]), signal);
    if (first && first !== "late") return first;
    if (!first) return searchOlder(query, freshness, signal);
    const older = new AbortController(), both = AbortSignal.any([signal, older.signal]);
    const one = (answer: Promise<SearchAnswer | undefined>) => answer.then(a => a ?? Promise.reject(Error("nothing found")));
    try { return await Promise.any([one(quick), one(searchOlder(query, freshness, both))]); }
    catch (error: any) { signal.throwIfAborted(); throw error?.errors?.at(-1) ?? error; }
    finally { older.abort(); }
  };
  const searchOlder = async (query: string, freshness: Freshness, signal: AbortSignal): Promise<SearchAnswer> => {
    let why = "";
    const google = browser.google(query, freshness, signal).catch(error => { why = String(error?.message ?? error).slice(0, 80); return [] as SearchHit[]; });
    const other = plainSearch(query, signal, fetcher).catch(() => undefined);
    const found = relevantHits(query, await untilAborted(google, signal)); if (found.length) return { engine: "Google", results: found.slice(0, 10) };
    const plain = await other; if (plain) return plain;
    const news = await newsSearch(query, signal, fetcher); if (news.results.length) return news;
    throw Error("No search engine answered" + (why ? ` (${why})` : ""));
  };
  // Research calls of one answer run side by side and show as one on the phone;
  // the last one to finish says that the answer is being written.
  const together = new Map<ResearchRun, { going: number; found: boolean; searches: boolean }>(), oneOfFour = lanes(4);
  const join = (chat: string, start: () => ResearchRun, searches = false) => {
    const known = chat ? currentResearchRun(chat) : undefined, run = known && together.get(known)?.going ? known : start();
    const group = together.get(run) ?? { going: 0, found: false, searches }; group.going++; together.set(run, group);
    const leave = (ok: boolean) => { group.found ||= ok; if (--group.going) return; together.delete(run); run.phase(group.found ? "writing" : "stopped"); };
    const shown: Pick<ResearchRun, "phase" | "search" | "page"> = {
      phase: phase => { if (phase !== "writing" && (group.going < 2 || phase === "reading")) run.phase(phase); },
      search: (query, state, results) => run.search(query, state, results), page: (url, state, detail) => run.page(url, state, detail),
    };
    return { shown, leave };
  };
  return {
    /** One search with direct links, about two or three seconds when the browser is open. */
    async search(query: string, freshness: Freshness, signal: AbortSignal, exec?: { agent?: any; callId?: string }) {
      const chat = String(exec?.agent?.id ?? ""), header = exec?.agent?.session?.header, parent = header?.origin === "subagent" && typeof header.parentSession === "string" ? header.parentSession : undefined;
      // Research already going on keeps its place on the phone; searches of one answer share one view.
      const known = chat ? currentResearchRun(parent ?? chat) : undefined, busy = !!known && ["searching", "reading", "checking"].includes(known.view.phase) && !together.get(known)?.searches;
      const joined = chat && !busy ? join(parent ?? chat, () => startResearchRun({ id: exec?.callId ?? "search-" + Date.now(), sessionId: parent ?? chat, also: [chat], kind: "quick", question: query }), true) : undefined, run = joined?.shown;
      run?.search(query, "searching");
      try {
        // Four at a time, so that search sites are not flooded; waiting does not use up the time a search has.
        const answer = await oneOfFour(signal, () => this.links(query, freshness, signal));
        for (const r of answer.results.slice().reverse()) run?.page(r.url, "searching", { title: r.title });
        run?.search(query, "done", answer.results.length); joined?.leave(true);
        return answer;
      } catch (error) { run?.search(query, "failed"); joined?.leave(false); throw error; }
    },
    async links(query: string, freshness: Freshness, signal: AbortSignal) {
      const limit = AbortSignal.any([signal, AbortSignal.timeout(20_000)]), found = await untilAborted(search(query, freshness, limit), limit);
      // Some result links never open. Once four work (or most of a short list), the others get one more second.
      const wanted = found.results.slice(0, 7), need = Math.min(4, Math.ceil(wanted.length * 0.6)), late = new AbortController(), each = AbortSignal.any([limit, late.signal]);
      let opened = 0, soon: ReturnType<typeof setTimeout> | undefined;
      const links = await Promise.all(wanted.map(r => untilAborted(browser.address(r.url, each), each).then(url => { if (++opened >= need) soon ??= setTimeout(() => late.abort(Error("enough links")), 1000); return url; }).catch(() => undefined)));
      clearTimeout(soon);
      const results = wanted.flatMap((r, i) => links[i] ? [{ title: r.title, url: links[i]!, snippet: r.snippet, ...(r.published ? { published: r.published } : {}) }] : []);
      if (!results.length) throw Error("The result links could not be opened");
      return { engine: found.engine, results };
    },
    async research(a: any, exec: { agent?: any; callId?: string; signal: AbortSignal }) {
      const chat = String(exec.agent?.id ?? ""), header = exec.agent?.session?.header, parent = header?.origin === "subagent" && typeof header.parentSession === "string" ? header.parentSession : undefined;
      const deep = a.depth === "deep", signal = exec.signal, freshness: Freshness = ["day", "week", "month", "year"].includes(a.freshness) ? a.freshness : "any", pages = memory(parent ?? chat);
      options.warm?.();
      if (Array.isArray(a.claims) && a.claims.length) {
        const claims = a.claims.filter((c: any) => typeof c?.text === "string" && c.text.trim()).slice(0, 12), run = currentResearchRun(parent ?? chat);
        run?.phase("checking");
        const limit = AbortSignal.any([signal, AbortSignal.timeout(20_000)]);
        const missing = [...new Set<string>(claims.flatMap((c: any) => Array.isArray(c.urls) ? c.urls.filter((u: unknown) => typeof u === "string") : []))].filter(u => { try { return !pages.get(u); } catch { return false; } }).slice(0, 10);
        await Promise.all(missing.map(async url => { try { pages.add(await untilAborted(readPage(url, limit, fetcher, allow), limit), url); } catch { signal.throwIfAborted(); } }));
        const checks = await checkClaims(claims, pages.all(), options.meaning); signal.throwIfAborted();
        run?.checked(claims.length); run?.phase("writing");
        return { claims: checks, report: claimReport(checks) };
      }
      const { shown: run, leave } = join(parent ?? chat, () => startResearchRun({ id: exec.callId ?? "research-" + Date.now(), sessionId: parent ?? chat, also: [chat], kind: deep ? "deep" : "quick", question: String(a.question ?? "") }));
      try {
        const result = await webResearch({ question: a.question, queries: deep ? a.queries : a.queries?.slice(0, 3), urls: a.urls, maxPages: a.maxPages ?? (deep ? 24 : 8), readMs: deep ? 30_000 : 15_000, deep, freshness, pictures: a.pictures === true }, signal, fetcher,
          (query, limit) => search(query, freshness, limit), (url, limit) => browser.read(url, limit), {
            resolve: (url, limit) => browser.address(url, limit),
            also: [...(freshness === "any" ? [(q: string, s: AbortSignal) => encyclopediaSearch(q, s, fetcher)] : [(q: string, s: AbortSignal) => newsSearch(q, s, fetcher)]), ...(deep ? [(q: string, s: AbortSignal) => paperSearch(q, s, fetcher)] : [])],
            meaning: options.meaning, run, pages,
          });
        leave(true); return result;
      } catch (error) { leave(false); throw error; }
    },
    dispose() { memories.clear(); void browser.dispose(); },
  };
}
