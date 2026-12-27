import {isKnowledgeEvaluation} from "./knowledge-evidence.ts";

/** Something the assistant is doing right now that is worth watching. */
export interface LiveWork {
  id: string;
  kind: "pc" | "browser";
  sessionId: string;
  /** The current step in plain words. */
  text: string;
  startedAt: number;
  updatedAt: number;
  endedAt?: number;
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
const QUICK: Record<string, string> = {
  open: "Opening", show: "Switching to", close: "Closing", minimize: "Minimizing", maximize: "Maximizing", restore: "Restoring", desktop: "Showing the desktop",
  play_pause: "Pressing play or pause", next_track: "Going to the next track", previous_track: "Going to the previous track", volume_up: "Turning the volume up", volume_down: "Turning the volume down", mute: "Switching the sound",
  scroll: "Scrolling", keys: "Pressing keys", type: "Typing",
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
  if (name === "hub_use_pc") return {kind: "pc", text: "Using the PC"};
  if (name === "hub_pc") {
    const word = QUICK[given.action], target = typeof given.target === "string" ? given.target.trim() : "";
    const what = /^https?:/i.test(target) ? site(target) : /[\\/]/.test(target) ? target.split(/[\\/]/).filter(Boolean).at(-1) ?? "" : target;
    return {kind: "pc", text: !word ? "Using the PC" : / /.test(word) && word !== "Switching to" || ["scroll", "keys", "type"].includes(given.action) ? word : `${word} ${what.slice(0, 60) || "the window"}`};
  }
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

/** Keeps the list of current work on the PC from session events. */
export class WorkFeed {
  readonly #work = new Map<string, LiveWork>();
  readonly #listeners = new Set<() => void>();
  readonly #now: () => number;
  #timer?: ReturnType<typeof setTimeout>;

  constructor(options: {now?: () => number} = {}) { this.#now = options.now ?? Date.now; }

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
    const all = [...this.#work.values()];
    return all.sort((a, b) => Number(a.endedAt !== undefined) - Number(b.endedAt !== undefined) || b.startedAt - a.startedAt).slice(0, MAX_WORK);
  }

  listen(listener: () => void): () => void {
    this.#listeners.add(listener);
    return () => { this.#listeners.delete(listener); if (!this.#listeners.size) clearTimeout(this.#timer); };
  }
  #changed() {
    for (const listener of this.#listeners) listener();
    clearTimeout(this.#timer);
    // Ending and disappearing happen without an event of their own.
    if (this.#listeners.size && this.list().length) { this.#timer = setTimeout(() => this.#changed(), 3_000); this.#timer.unref?.(); }
  }
}
