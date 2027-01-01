import {randomUUID} from "node:crypto";
import {mkdir, readFile, rename, rm, writeFile} from "node:fs/promises";
import {homedir} from "node:os";
import {dirname, join} from "node:path";
import {createUserMessage} from "@deepseek-ai/dsh-llm";
import {isKnowledgeEvaluation} from "./knowledge-evidence.ts";

/** A power cut, a crash or an update can end HUB in the middle of an answer.
 * HUB keeps a short list of the chats it is working in. After the next start
 * it goes on with them, once, and says how long it was away. */
export const RESTART_PLUGIN = "hub-after-restart";
const DAY = 86_400_000, MOST = 5;
/** Work that has its own way of going on: memory, schedule, goals, calls, tests. */
const OWN_WAY = /^(hub-(goal|memory|automation|voice|knowledge)-|hub-eval)/;

interface Open { id: string; at: number; again?: true }
interface Saved { version: 1; aliveAt: number; open: Open[] }
export interface LeftWork { aliveAt: number; open: Open[] }

export class UnfinishedWork {
  #open = new Map<string, Open>();
  #writing: Promise<unknown> = Promise.resolve();
  constructor(readonly file: string, readonly now = () => Date.now()) {}

  /** What the HUB before this one left; read once, before anything is noted. */
  async left(): Promise<LeftWork | undefined> {
    let saved: Saved;
    try { saved = JSON.parse(await readFile(this.file, "utf8")); } catch { return; }
    if (saved?.version !== 1 || !Number.isFinite(saved.aliveAt) || !Array.isArray(saved.open)) return;
    return {aliveAt: saved.aliveAt, open: saved.open.filter(o => typeof o?.id === "string" && Number.isFinite(o.at)).slice(0, 100)};
  }
  started(id: string, again = false) { this.#open.set(id, {id, at: this.now(), ...(again ? {again: true as const} : {})}); return this.save(); }
  ended(id: string) { return this.#open.delete(id) ? this.save() : this.#writing; }
  /** Also called every minute: how long HUB was away is known from it. */
  save() {
    const text = JSON.stringify({version: 1, aliveAt: this.now(), open: [...this.#open.values()]} satisfies Saved);
    return this.#writing = this.#writing.then(async () => {
      const temporary = this.file + "." + randomUUID() + ".tmp";
      try { await mkdir(dirname(this.file), {recursive: true}); await writeFile(temporary, text, {mode: 0o600}); await rename(temporary, this.file); }
      catch { await rm(temporary, {force: true}).catch(() => {}); }
    });
  }
}

/** The answer was broken off, not finished and not stopped by the user. */
export function brokenOff(events: readonly any[]) {
  const last = [...events].reverse().find(e => e?.type === "turn/start" || e?.type === "turn/end"), reason = last?.data?.reason;
  return last?.type === "turn/start" || reason?.kind === "aborted" && reason.reason?.kind === "disposed";
}

export const RESTART_NOTE = [
  "HUB_AFTER_RESTART",
  "HUB stopped in the middle of your last answer in this chat (a power cut, a crash or an update) and has started again. This is a notice, not a new request from the user.",
  "Go on with what the user asked for last and finish it. First look at what is already done in this conversation and do not repeat it. The result of the last tool call may be missing although it did its work.",
  "If a step that sends, buys, publishes or deletes something, or writes to another program, may already have happened, check that first; if you cannot, ask the user instead of doing it again.",
  "Do not talk about this notice. One short sentence that you go on after an interruption is enough.",
].join("\n");

export interface RestartPorts {
  /** The chat's events, and a way to go on; nothing when it is gone, archived or already busy. */
  chat(id: string): Promise<{title: string; events: readonly any[]; goOn(text: string): void} | undefined>;
  /** Saved tasks whose time came while HUB was away. */
  due(from: number, to: number): Promise<{title: string; skipped: boolean}[]>;
  tell(note: {title: string; body: string}): void;
  clock(at: number): string;
}

const names = (titles: string[]) => titles.slice(0, 3).map(t => `“${t.slice(0, 60)}”`).join(", ") + (titles.length > 3 ? ` and ${titles.length - 3} more` : "");

/** Goes on with what was left and says what happened, when there is something to say. */
export async function recoverWork(left: LeftWork, work: UnfinishedWork, ports: RestartPorts, continuing: Set<string>, now = Date.now()) {
  const on: string[] = [], stopped: string[] = [], away = now - left.aliveAt;
  for (const open of left.open.sort((a, b) => b.at - a.at)) {
    const chat = await ports.chat(open.id).catch(() => undefined);
    if (!chat || !brokenOff(chat.events)) continue;
    // Once: an answer that brings HUB down must not do it again and again.
    if (open.again || away > DAY || on.length >= MOST) { stopped.push(chat.title); continue; }
    continuing.add(open.id);
    // Noted before it goes on, so that a second fall is known as one.
    await work.started(open.id, true);
    try { chat.goOn(RESTART_NOTE); on.push(chat.title); }
    catch { continuing.delete(open.id); await work.ended(open.id); stopped.push(chat.title); }
  }
  const due = away > 120_000 ? await ports.due(left.aliveAt, now).catch(() => []) : [];
  const late = due.filter(d => !d.skipped).map(d => d.title), skipped = due.filter(d => d.skipped).map(d => d.title);
  // An update takes a minute or two; only a longer absence, or lost work, is worth a message.
  if (away >= 600_000 || stopped.length) ports.tell({
    title: away >= 600_000 ? "HUB is back" : "Something was not finished",
    body: [
      away >= 600_000 ? `It was off from ${ports.clock(left.aliveAt)} to ${ports.clock(now)}.` : "",
      on.length ? `It goes on with ${names(on)}.` : "",
      stopped.length ? `Not finished: ${names(stopped)}. Write there to go on.` : "",
      late.length ? `Running late now: ${names(late)}.` : "",
      skipped.length ? `Left out: ${names(skipped)}.` : "",
    ].filter(Boolean).join(" ").slice(0, 600),
  });
  return {on, stopped, late, skipped};
}

export function installAfterRestart(ctx: any, characters: any, options: {file?: string; wait?: number} = {}) {
  const home = process.env.DSH_HOME ?? join(homedir(), ".dsh");
  const work = new UnfinishedWork(options.file ?? join(home, "hub-after-restart", "open.json")), continuing = new Set<string>();
  const schedule = () => readFile(join(home, "hub-automations", "automations.json"), "utf8").then(text => JSON.parse(text).automations as any[], () => []);
  // Both are read at once: what runs now changes them within seconds.
  const before = Promise.all([work.left(), schedule()]);
  let ready = false, closed = false;
  const early: (() => void)[] = [];
  const note = (step: () => void) => { if (ready) step(); else early.push(step); };
  void before.finally(() => { ready = true; for (const step of early.splice(0)) step(); if (!closed) void work.save(); });
  const mine = (header: any) => typeof header?.id === "string" && header.origin !== "subagent" && !OWN_WAY.test(header.id) && !isKnowledgeEvaluation(header.id);
  const off = ctx.on("session/event", (session: any, event: any) => {
    const header = session?.header;
    if (closed || !["turn/start", "turn/end"].includes(event?.type) || !mine(header)) return;
    if (event.type === "turn/start") note(() => void work.started(header.id, continuing.has(header.id)));
    // Ended by HUB closing: that is what this list is for.
    else if (!(event.data?.reason?.kind === "aborted" && event.data.reason.reason?.kind === "disposed")) { continuing.delete(header.id); note(() => void work.ended(header.id)); }
  }, {global: true});
  const beat = setInterval(() => { if (ready && !closed) void work.save(); }, 60_000); beat.unref?.();
  const ports: RestartPorts = {
    async chat(id) {
      await characters.ready;
      const controller = characters.host?.sessionController ?? ctx.sessionController, found = await controller?.resolveAgent?.(id), agent = found?.agent;
      if (!agent?.followup || agent.status !== "idle") return;
      const registry = ctx.get?.("workspaceRegistry") ?? ctx.workspaceRegistry;
      if (registry?.archivedSessionIds && [...registry.archivedSessionIds].includes(id)) return;
      const events = agent.session.snapshotEvents();
      const title = [...events].reverse().find((e: any) => e.type === "session/title" && typeof e.data?.title === "string")?.data.title
        ?? String([...events].reverse().find((e: any) => e.type === "user/message" && e.data?.source?.kind === "user")?.data?.content?.find?.((b: any) => b.type === "text")?.text ?? "A chat").replace(/\s+/g, " ").slice(0, 60);
      return {title, events, goOn: text => agent.followup(createUserMessage({source: {kind: "plugin", plugin: RESTART_PLUGIN}, content: [{type: "text", text}]}))};
    },
    async due(from, to) {
      const [, jobs] = await before;
      return jobs.filter(j => j?.state === "active" && Number.isFinite(j.nextAt) && j.nextAt > from && j.nextAt <= to).map(j => ({title: String(j.title), skipped: j.missed === "skip"}));
    },
    tell: text => characters.nativePush?.publish({id: "after-restart:" + Date.now(), sessionId: "hub-notification-restart", kind: "assistant", status: "info", ...text, category: "open", level: "active"}),
    clock: at => new Intl.DateTimeFormat("en-GB", {timeZone: characters.nativePush?.preferences?.().timeZone, day: "numeric", month: "short", hour: "2-digit", minute: "2-digit"}).format(at),
  };
  // After the phone had a moment to send what the user wrote meanwhile, and
  // before background threads are reported as broken off.
  const timer = setTimeout(() => void before.then(async ([left]) => { if (left && !closed) await recoverWork(left, work, ports, continuing); }).catch(error => console.error("[hub-after-restart]", error?.message)), options.wait ?? 12_000); timer.unref?.();
  return () => { closed = true; clearTimeout(timer); clearInterval(beat); off?.(); };
}
