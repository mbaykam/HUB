// What a research run is doing right now, for the phone. Kept in memory only,
// small and bounded; the finished result lives in the chat or the job.

export type ResearchPhase = "searching" | "reading" | "checking" | "writing" | "done" | "stopped";
export type ResearchPageState = "searching" | "reading" | "used" | "skipped";
export interface ResearchLivePage { title: string; site: string; url: string; state: ResearchPageState; reason?: string }
export interface ResearchLiveSearch { query: string; state: "searching" | "done" | "failed"; results: number }
export interface ResearchLiveView {
  version: 1; id: string; sessionId: string; kind: "quick" | "deep" | "background"; question: string;
  phase: ResearchPhase; text: string; startedAt: number; updatedAt: number; endedAt?: number; seq: number;
  searches: ResearchLiveSearch[]; pages: ResearchLivePage[];
  counts: { found: number; read: number; used: number; skipped: number; claimsChecked: number };
}

export const RESEARCH_LIVE_LIMITS = { runs: 12, pages: 40, searches: 12, keepMs: 120_000, staleMs: 40 * 60_000, waitMs: 20_000 };
const clip = (value: unknown, size: number) => String(value ?? "").replace(/[\u0000-\u001f]+/g, " ").replace(/\s+/g, " ").trim().slice(0, size);
const siteOf = (url: string) => { try { return new URL(url).hostname.replace(/^www\./, ""); } catch { return ""; } };
const plural = (n: number, word: string) => `${n} ${word}${n === 1 ? "" : "s"}`;

const runs = new Map<string, ResearchRun>();
const watchers = new Set<() => void>();
let sequence = 0;

export class ResearchRun {
  readonly view: ResearchLiveView;
  readonly also: string[];
  private pages = new Map<string, ResearchLivePage>();
  private readCount = 0; private foundCount = 0;
  constructor(input: { id: string; sessionId: string; also?: string[]; kind: ResearchLiveView["kind"]; question: string }) {
    const now = Date.now();
    this.also = (input.also ?? []).filter(Boolean);
    this.view = { version: 1, id: clip(input.id, 200), sessionId: input.sessionId, kind: input.kind, question: clip(input.question, 200), phase: "searching", text: "Starting", startedAt: now, updatedAt: now, seq: ++sequence, searches: [], pages: [], counts: { found: 0, read: 0, used: 0, skipped: 0, claimsChecked: 0 } };
  }
  private changed() {
    const v = this.view, c = v.counts;
    v.pages = [...this.pages.values()].slice(-RESEARCH_LIVE_LIMITS.pages);
    c.found = this.foundCount; c.read = this.readCount;
    c.used = 0; c.skipped = 0;
    for (const p of this.pages.values()) { if (p.state === "used") c.used++; else if (p.state === "skipped") c.skipped++; }
    v.text = v.phase === "searching" ? (v.searches.length > 1 ? `Searching the web, ${plural(v.searches.length, "search").replace("searchs", "searches")}` : "Searching the web")
      : v.phase === "reading" ? (c.read ? `Reading, ${plural(c.read, "page")} so far` : "Opening the best pages")
      : v.phase === "checking" ? (c.claimsChecked ? `Checking claims, ${c.claimsChecked} so far` : "Choosing the passages that matter")
      : v.phase === "writing" ? (c.used ? `Writing the answer from ${plural(c.used, "page")}` : "Choosing what to read")
      : v.phase === "done" ? (c.used || !c.found ? `Done, ${plural(c.used, "page")} used` : `Done, ${plural(c.found, "page")} found`)
      : "Stopped";
    v.updatedAt = Date.now(); v.seq = ++sequence;
    for (const wake of [...watchers]) wake();
  }
  phase(phase: ResearchPhase) {
    if (this.view.endedAt !== undefined) return;
    this.view.phase = phase;
    if (phase === "done" || phase === "stopped") {
      this.view.endedAt = Date.now();
      for (const p of this.pages.values()) if (p.state === "reading" || p.state === "searching" && this.readCount) { p.state = "skipped"; p.reason = "not needed"; }
      for (const s of this.view.searches) if (s.state === "searching") s.state = "failed";
    }
    this.changed();
  }
  search(query: string, state: ResearchLiveSearch["state"], results = 0) {
    const q = clip(query, 160), known = this.view.searches.find(s => s.query === q);
    if (known) { known.state = state; known.results = results; }
    else { this.view.searches.push({ query: q, state, results }); if (this.view.searches.length > RESEARCH_LIVE_LIMITS.searches) this.view.searches.shift(); }
    this.foundCount += results;
    this.changed();
  }
  /** `url` names the page; pass `finalUrl` once a redirect has been followed. */
  page(url: string, state: ResearchPageState, detail: { title?: string; site?: string; finalUrl?: string; reason?: string; read?: boolean } = {}) {
    let page = this.pages.get(url);
    if (!page) {
      if (this.pages.size >= RESEARCH_LIVE_LIMITS.pages) { const old = [...this.pages].find(([, p]) => p.state === "skipped") ?? [...this.pages][0]!; this.pages.delete(old[0]); }
      page = { title: "", site: "", url: "", state }; this.pages.set(url, page);
    }
    const address = detail.finalUrl ?? url;
    page.state = state;
    page.url = /^https?:\/\//.test(address) ? address.slice(0, 600) : "";
    page.site = clip(detail.site ?? (siteOf(address) || page.site), 80);
    page.title = clip(detail.title, 160) || page.title || page.site;
    if (state === "skipped") page.reason = clip(detail.reason ?? "not used", 100); else delete page.reason;
    if (detail.read) this.readCount++;
    this.changed();
  }
  checked(claims: number) { this.view.counts.claimsChecked += claims; this.changed(); }
}

function prune() {
  const now = Date.now();
  for (const [id, run] of runs) {
    const v = run.view;
    // The end of a reply is normally announced; this covers one that was not.
    if (v.phase === "writing" && v.kind !== "background" && now - v.updatedAt > 5 * 60_000) run.phase("done");
    if (v.endedAt !== undefined ? now - v.endedAt > RESEARCH_LIVE_LIMITS.keepMs : now - v.updatedAt > RESEARCH_LIVE_LIMITS.staleMs) runs.delete(id);
  }
  while (runs.size > RESEARCH_LIVE_LIMITS.runs) runs.delete(([...runs].find(([, r]) => r.view.endedAt !== undefined) ?? [...runs][0]!)[0]);
}

export function startResearchRun(input: ConstructorParameters<typeof ResearchRun>[0]) {
  // A second search in the same reply takes over from the first.
  if (input.kind !== "background") endResearchRuns(input.sessionId);
  const run = new ResearchRun(input);
  runs.delete(run.view.id); runs.set(run.view.id, run); prune();
  for (const wake of [...watchers]) wake();
  return run;
}
export const researchRun = (id: string) => runs.get(id);
const inChat = (run: ResearchRun, sessionId: string) => run.view.sessionId === sessionId || run.also.includes(sessionId);
/** The chat's newest run that has not ended. */
export const currentResearchRun = (sessionId: string) => [...runs.values()].reverse().find(r => r.view.endedAt === undefined && inChat(r, sessionId));
/** The reply is written, or the turn was stopped: in-chat runs end with it. */
export function endResearchRuns(sessionId: string, stopped = false) {
  for (const run of runs.values()) if (run.view.endedAt === undefined && run.view.kind !== "background" && inChat(run, sessionId)) run.phase(stopped || run.view.phase !== "writing" ? "stopped" : "done");
}

const fetches = new Map<string, { run: ResearchRun; url: string; alone: boolean }>();
/** Pages the assistant opens one by one belong to the search before them;
 * the end of the reply ends its runs. */
export function noteResearchEvent(session: any, event: any) {
  const chat = session?.header?.id, data = event?.data;
  if (typeof chat !== "string" || !chat) return;
  if (event.type === "turn/end") {
    endResearchRuns(chat, data?.reason?.kind !== "completed");
    for (const [id, open] of fetches) if (open.run.view.endedAt !== undefined) fetches.delete(id);
  } else if (event.type === "tool/call" && /(^|__)web_fetch$/.test(String(data?.name))) {
    const run = currentResearchRun(chat);
    if (!run) return;
    let url: unknown;
    try { url = (typeof data.arguments === "string" ? JSON.parse(data.arguments) : data.arguments)?.url; } catch { return; }
    if (typeof url !== "string" || !/^https?:\/\//.test(url)) return;
    // Research that is still going on says itself what it does.
    const alone = run.view.phase === "writing" || [...fetches.values()].some(open => open.run === run && open.alone);
    fetches.set(chat + ":" + data.callId, { run, url, alone });
    if (alone) run.phase("reading");
    run.page(url, "reading");
  } else if (event.type === "tool/result") {
    for (const part of Array.isArray(data?.message?.content) ? data.message.content : []) {
      const key = chat + ":" + part?.toolCallId, open = fetches.get(key);
      if (!open) continue;
      fetches.delete(key);
      if (part.isError || data.error) open.run.page(open.url, "skipped", { reason: "could not be opened" });
      else open.run.page(open.url, "used", { read: true });
      if (open.alone && ![...fetches.values()].some(other => other.run === open.run)) open.run.phase("writing");
    }
  }
}

/** The run to show: one still working before one that has ended, newest first.
 * Without a conversation, the newest anywhere. */
export function researchLive(sessionId?: string): ResearchLiveView | null {
  prune();
  const mine = [...runs.values()].filter(r => !sessionId || r.view.sessionId === sessionId || r.also.includes(sessionId));
  mine.sort((a, b) => Number(a.view.endedAt !== undefined) - Number(b.view.endedAt !== undefined) || b.view.startedAt - a.view.startedAt || b.view.seq - a.view.seq);
  return mine[0] ? structuredClone(mine[0].view) : null;
}

/** Answers at once when there is something newer than `since`, otherwise waits for the next change. */
export async function waitForResearch(sessionId: string | undefined, since: number, signal?: AbortSignal, waitMs = RESEARCH_LIVE_LIMITS.waitMs): Promise<ResearchLiveView | null> {
  const until = Date.now() + waitMs;
  for (;;) {
    const now = researchLive(sessionId);
    if (now && now.seq > since || Date.now() >= until || signal?.aborted) return now;
    await new Promise<void>(resolve => {
      const finish = () => { clearTimeout(timer); watchers.delete(finish); signal?.removeEventListener("abort", finish); resolve(); };
      const timer = setTimeout(finish, Math.max(1, until - Date.now()));
      watchers.add(finish); signal?.addEventListener("abort", finish, { once: true });
    });
  }
}
