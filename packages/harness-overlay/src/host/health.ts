/**
 * HUB watches itself.
 *
 * Everything that answers the phone runs in one process. When something keeps
 * that process busy, or the chats stop loading, nobody can tell afterwards what
 * it was. So HUB notices pauses as they happen, loads the chat list and one chat
 * every minute, and writes down how long that took and what was running. The
 * notes hold names of tools and jobs, never anything from a conversation.
 */
import {appendFile, mkdir, readFile, rm, writeFile} from "node:fs/promises";
import {homedir} from "node:os";
import {join} from "node:path";
import {performance} from "node:perf_hooks";

export const PAUSE_MS = 1500, SLOW_MS = 3000, LIMIT_MS = 15_000, STUCK_AFTER = 5;
const KEEP = 400;
export interface HealthNote {at: number; kind: "pause" | "slow" | "failed" | "stuck" | "well"; ms?: number; what?: string; running?: string[]}
export interface HealthPorts {
  /** Loads the chat list and one chat, as the phone does. */
  load(signal: AbortSignal): Promise<unknown>;
  running(): string[];
  note(note: HealthNote): void;
  /** Asks the keep-alive outside this process for a fresh start, or takes that back. */
  stuck(value: boolean): void;
  now?(): number;
}

export class Health {
  private failures = 0;
  private checking = false;
  private readonly ports: HealthPorts;
  constructor(ports: HealthPorts) { this.ports = ports; }
  private now() { return this.ports.now?.() ?? Date.now(); }

  /** A timer that should have fired `expected` ms after the last one. */
  tick(elapsed: number, expected: number) {
    const late = Math.round(elapsed - expected);
    // Hours are the PC asleep, not a pause.
    if (late >= PAUSE_MS && late < 10 * 60_000) this.ports.note({at: this.now(), kind: "pause", ms: late, running: this.ports.running()});
  }

  async check(limit = LIMIT_MS) {
    if (this.checking) return;
    this.checking = true;
    const began = performance.now(), signal = AbortSignal.timeout(limit);
    try {
      await Promise.race([this.ports.load(signal), new Promise((_, no) => signal.addEventListener("abort", () => no(new Error("no answer")), {once: true}))]);
      const ms = Math.round(performance.now() - began);
      if (this.failures) { this.ports.note({at: this.now(), kind: "well", ms}); if (this.failures >= STUCK_AFTER) this.ports.stuck(false); }
      else if (ms >= SLOW_MS) this.ports.note({at: this.now(), kind: "slow", ms, running: this.ports.running()});
      this.failures = 0;
    } catch (error: any) {
      this.failures++;
      this.ports.note({at: this.now(), kind: this.failures === STUCK_AFTER ? "stuck" : "failed", ms: Math.round(performance.now() - began), what: String(error?.code ?? error?.name ?? "error").slice(0, 80), running: this.ports.running()});
      // Again at every further failure, so that the request stays fresh.
      if (this.failures >= STUCK_AFTER) this.ports.stuck(true);
    } finally { this.checking = false; }
  }
}

const FOLDER = () => join(process.env.DSH_HOME ?? join(homedir(), ".dsh"), "hub-health");

/** The tool a running turn waits for, by name. */
export function openTool(events: readonly any[]): string | undefined {
  const done = new Set<string>();
  for (let n = events.length - 1, seen = 0; n >= 0 && seen < 60; n--, seen++) {
    const e = events[n];
    if (e.type === "tool/result") { const c = e.data?.message?.source?.callId ?? e.data?.callId; if (c) done.add(c); }
    if (e.type === "tool/call" && !done.has(e.data?.callId)) return String(e.data?.name ?? "").slice(0, 60) || undefined;
    if (e.type === "turn/start") return undefined;
  }
  return undefined;
}

/** What every busy agent is doing right now: the kind of chat and its open tool. */
export function runningWork(agents: readonly any[]): string[] {
  const names: string[] = [];
  for (const agent of agents) {
    if (agent?.status !== "running") continue;
    const id = String(agent.session?.header?.id ?? agent.id ?? ""), kind = id.startsWith("hub-") ? id.replace(/-[0-9a-f]{8}-[0-9a-f-]{27}.*$/i, "") : agent.session?.header?.origin === "subagent" ? "helper" : "chat";
    const tool = openTool(agent.session?.snapshotEvents?.() ?? []);
    names.push(tool ? `${kind}: ${tool}` : kind);
  }
  return names.slice(0, 20);
}

export function installHealth(ctx: any, folder = FOLDER()) {
  if (process.env.NODE_TEST_CONTEXT) return () => {};
  const service = (name: string) => ctx.get?.(name) ?? ctx[name], file = join(folder, "health.jsonl"), flag = join(folder, "stuck");
  let writing: Promise<unknown> = Promise.resolve(), written = 0;
  const later = (work: () => Promise<unknown>) => { writing = writing.then(work).catch(() => {}); };
  const health = new Health({
    async load(signal) {
      const {items} = await service("sessionController").list({}, signal);
      const query = service("sessionQuery"), chat = items.find((i: any) => !i.blank && i.origin !== "subagent" && !String(i.sessionId).startsWith("hub-"));
      if (chat && query?.observeSession) (await query.observeSession(chat.sessionId, {signal, projectionMode: "none"}))[Symbol.dispose]?.();
    },
    running: () => { try { return runningWork(service("agents")?.list?.() ?? []); } catch { return []; } },
    note: note => later(async () => {
      await mkdir(folder, {recursive: true});
      await appendFile(file, JSON.stringify(note) + "\n", {mode: 0o600});
      if (++written % 50) return;
      const lines = (await readFile(file, "utf8")).split("\n").filter(Boolean);
      if (lines.length > KEEP * 2) await writeFile(file, lines.slice(-KEEP).join("\n") + "\n", {mode: 0o600});
    }),
    stuck: value => later(async () => { await mkdir(folder, {recursive: true}); if (value) await writeFile(flag, String(Date.now())); else await rm(flag, {force: true}); }),
  });
  later(() => rm(flag, {force: true}));
  let last = performance.now();
  const beat = setInterval(() => { const now = performance.now(); health.tick(now - last, 1000); last = now; }, 1000);
  const minute = setInterval(() => { void health.check(); }, 60_000);
  beat.unref?.(); minute.unref?.();
  return () => { clearInterval(beat); clearInterval(minute); };
}
