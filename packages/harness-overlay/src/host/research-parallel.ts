// A search made for assistants: Parallel's free one, no account and no browser.
// It answers in about a second. Only the words of the search are sent, never
// anything from a chat, a note or about the user.
import {randomUUID} from "node:crypto";
import {FRESH_DAYS, isoDay, isResting, relevantHits, restSite, sourceKind, type Freshness, type SearchAnswer, type SearchHit} from "./research-search.ts";

const ADDRESS = "https://search.parallel.ai/mcp", NAME = "Parallel", LIMIT_MS = 8000;
const SPAN: Record<Exclude<Freshness, "any">, string> = {day: "the last day", week: "the last week", month: "the last month", year: "the last year"};

/** The answer, whether it comes as plain JSON or as one event. */
function message(text: string) {
  const line = text.split("\n").filter(l => l.startsWith("data:")).pop();
  return JSON.parse(line ? line.slice(5) : text);
}
const words = (text: string) => text.replace(/<[^>]+>/g, " ").replace(/!?\[([^\]]*)\]\([^)]*\)/g, "$1").replace(/[#*|`_]{1,}|\\n/g, " ").replace(/\s+/g, " ").trim();

export function parseParallel(text: string, now = Date.now()): SearchHit[] {
  const seen = new Set<string>();
  return (JSON.parse(text)?.results ?? []).flatMap((r: any) => {
    const url = String(r?.url ?? ""), title = words(String(r?.title ?? "")).slice(0, 200), published = isoDay(r?.publish_date, now);
    if (!/^https?:\/\//.test(url) || !title || seen.has(url) || sourceKind(url) === "social") return [];
    seen.add(url);
    const parts = (Array.isArray(r.excerpts) ? r.excerpts : []).filter((e: unknown): e is string => typeof e === "string").map(words).filter((e: string) => e.length > 30);
    return [{title, url, snippet: parts.join(" … ").slice(0, 400), ...(published ? {published} : {})}];
  }).slice(0, 10);
}

export class ParallelSearch {
  private session?: Promise<string | undefined>;
  /** Groups the searches of one run of HUB, as the service asks for; it says nothing about the user. */
  private readonly run = randomUUID();
  constructor(private readonly fetcher: typeof fetch) {}

  private async ask(method: string, params: unknown, signal: AbortSignal, session?: string, id?: number) {
    const r = await this.fetcher(ADDRESS, {method: "POST", signal, headers: {"content-type": "application/json", accept: "application/json, text/event-stream", ...(session ? {"mcp-session-id": session} : {})},
      body: JSON.stringify({jsonrpc: "2.0", method, params, ...(id === undefined ? {} : {id})})});
    const text = await r.text();
    if (!r.ok) throw Object.assign(Error("HTTP " + r.status), {status: r.status});
    return {session: r.headers.get("mcp-session-id") ?? undefined, text};
  }
  private open() {
    return this.session ??= (async () => {
      const signal = AbortSignal.timeout(LIMIT_MS);
      const {session} = await this.ask("initialize", {protocolVersion: "2025-06-18", capabilities: {}, clientInfo: {name: "assistant", version: "1"}}, signal, undefined, 1);
      await this.ask("notifications/initialized", {}, signal, session);
      return session;
    })().catch(error => { this.session = undefined; throw error; });
  }

  async search(query: string, freshness: Freshness, outer: AbortSignal): Promise<SearchAnswer> {
    if (isResting(NAME)) throw Error("Parallel is resting");
    const signal = AbortSignal.any([outer, AbortSignal.timeout(LIMIT_MS)]);
    try {
      const once = async () => this.ask("tools/call", {name: "web_search", arguments: {session_id: this.run, search_queries: [query],
        objective: query + (freshness === "any" ? "" : `. Only pages published in ${SPAN[freshness]}.`)}}, signal, await this.open(), 2);
      // A session that has ended is opened again, once.
      const answer = await once().catch(error => { if (error?.status !== 404 && error?.status !== 400) throw error; this.session = undefined; return once(); });
      const result = message(answer.text)?.result, text = result?.content?.find?.((c: any) => c?.type === "text")?.text;
      if (result?.isError || typeof text !== "string") throw Error("no answer");
      const found = relevantHits(query, parseParallel(text)), oldest = freshness === "any" ? 0 : Date.now() - FRESH_DAYS[freshness] * 86_400_000;
      return {engine: NAME, results: oldest ? found.filter(h => h.published && Date.parse(h.published) >= oldest) : found};
    } catch (error: any) {
      outer.throwIfAborted();
      restSite(NAME, [401, 402, 403, 429].includes(error?.status) ? 30 : 2);
      throw error;
    }
  }
}
