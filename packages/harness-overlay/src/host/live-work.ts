import {isKnowledgeEvaluation} from "./knowledge-evidence.ts";
import {researchLive, waitForResearch, type ResearchLiveView} from "./research-live.ts";

/** Something the assistant is doing right now that is worth watching. */
export interface LiveWork {
  id: string;
  kind: "pc" | "browser" | "research";
  sessionId: string;
  /** The current step in plain words. */
  text: string;
  startedAt: number;
  updatedAt: number;
  endedAt?: number;
  /** The same view as the research route gives, with only the latest pages. */
  research?: ResearchLiveView;
}

/** How long finished work stays in the list, so a phone that was away for a moment still sees the end. */
const KEEP_MS = 8_000;
/** The assistant went on to something else in the same reply. */
const QUIET_MS = 45_000;
const MAX_WORK = 6;

const site = (value: unknown) => { try { return new URL(String(value)).hostname.replace(/^www\./, "").slice(0, 60); } catch { return ""; } };
const parsed = (value: unknown): Record<string, any> => {
  if (value && typeof value === "object") return value as Record<string, any>;
  try { const made = JSON.parse(String(value)); return made && typeof made === "object" ? made : {}; } catch { return {}; }
};

const HANDS: Record<string, string> = {
  click: "Clicking", double_click: "Double-clicking", right_click: "Right-clicking", move: "Moving the pointer", drag: "Dragging",
  scroll: "Scrolling", type: "Typing", keys: "Pressing keys", focus: "Switching window",
};
const PAGES: Record<string, string> = {
  snapshot: "Reading the page", find: "Looking for something on the page", locate: "Looking for something on the page", click: "Clicking on the page",
  fill: "Filling in a field", press: "Pressing keys", scroll: "Scrolling the page", wait: "Waiting for the page", screenshot: "Taking a picture of the page",
  close: "Closing the page", history: "Going back", search: "Searching the web",
};

/** What a tool call looks like to the owner. Never repeats typed text or anything the page says. */
export function describeWork(tool: unknown, input: unknown): {kind: "pc" | "browser"; text: string} | undefined {
  if (typeof tool !== "string") return;
  const name = tool.replace(/^mcp__.+?__/, ""), given = parsed(input);
  if (name === "hub_desktop_look") return {kind: "pc", text: "Looking at the PC screen"};
  if (name === "hub_capture_desktop") return {kind: "pc", text: "Taking a picture of the PC screen"};
  if (name === "hub_desktop_act") {
    const steps: any[] = Array.isArray(given.steps) ? given.steps : [given];
    const words = [...new Set(steps.map(step => HANDS[step?.action]).filter(Boolean))].slice(0, 3);
    return {kind: "pc", text: words.map((word, i) => i ? word!.toLowerCase() : word).join(", ") || "Using the PC"};
  }
  const step = /^(?:browser|camofox)_(\w+)$/.exec(name)?.[1];
  if (!step) return;
  if (step === "open" || step === "navigate") { const where = site(given.url); return {kind: "browser", text: where ? "Opening " + where : "Opening a page"}; }
  return {kind: "browser", text: PAGES[step] ?? "Using the browser"};
}

/** Keeps the list of current work from session events and the research runs. */
export class WorkFeed {
  readonly #work = new Map<string, LiveWork>();
  readonly #listeners = new Set<() => void>();
  readonly #now: () => number;
  readonly #research: typeof waitForResearch;
  readonly #latest: typeof researchLive;
  #timer?: ReturnType<typeof setTimeout>;
  #following?: AbortController;
  #run?: ResearchLiveView | null;

  constructor(options: {now?: () => number; wait?: typeof waitForResearch; latest?: typeof researchLive} = {}) {
    this.#now = options.now ?? Date.now; this.#research = options.wait ?? waitForResearch; this.#latest = options.latest ?? researchLive;
  }

  /** Session events from the whole host. */
  readonly event = (session: any, event: any): void => {
    const id = session?.header?.id;
    if (typeof id !== "string" || isKnowledgeEvaluation(id)) return;
    if (event?.type === "turn/end") {
      let ended = false;
      for (const work of this.#work.values()) if (work.sessionId === id && work.endedAt === undefined) { this.#end(work); ended = true; }
      if (ended) this.#changed();
      return;
    }
    if (event?.type !== "tool/call") return;
    const what = describeWork(event.data?.name, event.data?.arguments);
    if (!what) return;
    const now = this.#now(), known = [...this.#work.values()].find(work => work.sessionId === id && work.kind === what.kind && work.endedAt === undefined);
    if (known) { known.text = what.text; known.updatedAt = now; }
    else {
      const key = `${what.kind}:${id}:${event.seq ?? now}`;
      this.#work.set(key, {id: key, kind: what.kind, sessionId: id, text: what.text, startedAt: now, updatedAt: now});
    }
    this.#changed();
  };

  #end(work: LiveWork) { work.endedAt = work.updatedAt = this.#now(); work.text = "Done"; }

  /** Newest first. */
  list(): LiveWork[] {
    const now = this.#now();
    for (const [id, work] of this.#work) {
      if (work.endedAt === undefined && now - work.updatedAt > QUIET_MS) this.#end(work);
      if (work.endedAt !== undefined && now - work.endedAt > KEEP_MS) this.#work.delete(id);
    }
    const all = [...this.#work.values()], run = this.#run;
    if (run && (run.endedAt === undefined || now - run.endedAt <= KEEP_MS)) {
      all.push({id: "research:" + run.id, kind: "research", sessionId: run.sessionId, text: run.text, startedAt: run.startedAt, updatedAt: run.updatedAt,
        ...(run.endedAt === undefined ? {} : {endedAt: run.endedAt}), research: {...run, searches: run.searches.slice(-3), pages: run.pages.slice(-12)}});
    }
    return all.sort((a, b) => Number(a.endedAt !== undefined) - Number(b.endedAt !== undefined) || b.startedAt - a.startedAt).slice(0, MAX_WORK);
  }

  /** Research is only followed while a phone listens. */
  listen(listener: () => void): () => void {
    this.#listeners.add(listener);
    if (!this.#following) { this.#following = new AbortController(); void this.#follow(this.#following.signal); }
    return () => { this.#listeners.delete(listener); if (!this.#listeners.size) { this.#following?.abort(); this.#following = undefined; clearTimeout(this.#timer); } };
  }
  async #follow(signal: AbortSignal) {
    this.#run = this.#latest();
    this.#changed();
    while (!signal.aborted) {
      const before = this.#run?.seq ?? 0;
      let next: ResearchLiveView | null;
      try { next = await this.#research(undefined, before, signal); } catch { next = null; }
      if (signal.aborted) return;
      const news = next?.seq !== this.#run?.seq;
      this.#run = next;
      if (news) this.#changed();
      // Pages arrive in bursts; a few updates a second is plenty to read.
      await new Promise(resolve => { const timer = setTimeout(resolve, 200); timer.unref?.(); });
    }
  }
  #changed() {
    for (const listener of this.#listeners) listener();
    clearTimeout(this.#timer);
    // Ending and disappearing happen without an event of their own.
    if (this.#listeners.size && this.list().length) { this.#timer = setTimeout(() => this.#changed(), 3_000); this.#timer.unref?.(); }
  }
}
