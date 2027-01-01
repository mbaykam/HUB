/**
 * Channels: HUB projects shown as channels, each with one ongoing thread.
 *
 * Main is the channel for everything outside a project. Every channel's
 * thread is an ordinary session that HUB opens the first time the phone asks
 * for it. Older chats stay where they are, readable from the channel's info.
 * Long work started from a thread runs in its own chat out of sight, and its
 * result comes back into the thread that asked for it. Each channel keeps a
 * short "thread state" note (focus, open items, recent decisions) that the
 * thread always sees, and its files live in the channel's folder; a
 * sub-channel's folder sits inside its parent's, so the parent sees them too.
 */
import {readFile, writeFile, mkdir, rename, readdir, lstat, realpath} from "node:fs/promises";
import {readFileSync} from "node:fs";
import {join, dirname, relative, resolve, sep, extname, basename} from "node:path";
import {randomUUID, createHash} from "node:crypto";
import type {IncomingMessage, ServerResponse} from "node:http";
import {operationFailure} from "./operation-failure.ts";
import {plainFailure} from "./helper-work.ts";
import {MAIN_CHANNEL, NOTE_FILE, type ProjectsStore} from "./projects.ts";

export const THREAD_STATE_FILE = "Thread state.md";
export const MAX_THREAD_STATE = 4_000;
export const BACKGROUND_RESULT_PLUGIN = "hub-background-result";
const FILE_LIMIT = 500, DEPTH_LIMIT = 6, SEND_LIMIT = 20 * 1024 * 1024;

/** The local calendar day of a time, as YYYY-MM-DD. */
export function dayKey(at: number): string {
  const d = new Date(at);
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
}
const hash = (text: string) => createHash("sha256").update(text).digest("hex");
/** A chat's archive record id (unchanged from before channels). */
export const chatArchiveId = (sessionId: string) => "conversation-" + hash("hub:" + sessionId).slice(0, 32);
/** One archive record per thread per day. */
export const threadDayArchiveId = (sessionId: string, day: string) => "conversation-" + hash("hub:" + sessionId + "@" + day).slice(0, 32);

/** Every archive record id that belongs to a channel and its sub-channels. */
export function channelArchiveIds(store: ProjectsStore, channelId: string, now = Date.now()): Set<string> {
  const ids = new Set<string>();
  const thread = (sessionId: string | undefined, since: number | undefined) => {
    if (!sessionId) return;
    ids.add(chatArchiveId(sessionId));
    if (since === Infinity) return; // never an ongoing thread: one record
    // Day records from the thread's first day to today (a few hundred a year at most).
    for (let at = Math.min(since ?? now, now), n = 0; n < 4000; at += 86_400_000, n++) {
      ids.add(threadDayArchiveId(sessionId, dayKey(at)));
      if (dayKey(at) === dayKey(now)) break;
    }
  };
  if (channelId === MAIN_CHANNEL) {
    const main = store.snapshot().main;
    thread(main?.threadSessionId, main?.threadStartedAt);
    return ids;
  }
  for (const p of store.subtree(channelId)) {
    for (const sessionId of p.sessionIds) thread(sessionId, store.dayThread(sessionId)?.startedAt ?? Infinity);
    thread(p.threadSessionId, p.threadStartedAt);
  }
  return ids;
}

/**
 * Which archive records count as "this channel" for recall. Main also owns
 * every chat that is in no project.
 */
export function channelScope(store: ProjectsStore, sessionId: string): {channelId: string; name: string; has(conversationId: string): boolean} | undefined {
  if (!sessionId) return undefined;
  const channelId = store.channelOf(sessionId), own = channelArchiveIds(store, channelId);
  if (channelId !== MAIN_CHANNEL) return {channelId, name: store.channelName(channelId), has: id => own.has(id)};
  const elsewhere = new Set<string>();
  for (const p of store.snapshot().projects) if (!p.parentId) for (const id of channelArchiveIds(store, p.id)) elsewhere.add(id);
  return {channelId, name: "Main", has: id => own.has(id) || !elsewhere.has(id)};
}

/** Recall results of this channel first, keeping each group's ranking. */
export function channelFirst<T>(items: T[], inChannel: (item: T) => boolean): T[] {
  return [...items.filter(inChannel), ...items.filter(item => !inChannel(item))];
}

/**
 * Splits a thread's archive record into one record per day, so a long
 * thread's archive is rewritten only for the day that changed.
 */
export function threadDayRecords<R extends {id: string; title: string; messages: {at: number}[]; createdAt: number; updatedAt: number}>(record: R, sessionId: string, channelName: string): (R & {day: string})[] {
  const days = new Map<string, R["messages"][number][]>();
  for (const message of record.messages) {
    const day = dayKey(message.at), list = days.get(day) ?? [];
    list.push(message);
    days.set(day, list);
  }
  return [...days].map(([day, messages]) => ({
    ...record, id: threadDayArchiveId(sessionId, day), title: `${channelName} · ${day}`, day, messages: messages as R["messages"],
    createdAt: Math.min(...messages.map(m => m.at)), updatedAt: Math.max(...messages.map(m => m.at)),
  }));
}

export function readThreadState(store: ProjectsStore, channelId: string): string {
  const folder = store.folderOf(channelId);
  if (!folder) return "";
  try { return readFileSync(join(folder, THREAD_STATE_FILE), "utf8").slice(0, MAX_THREAD_STATE); } catch { return ""; }
}
export async function writeThreadState(store: ProjectsStore, channelId: string, content: string): Promise<void> {
  const folder = store.folderOf(channelId);
  if (!folder) throw Error("That channel no longer exists");
  if (typeof content !== "string" || content.length > MAX_THREAD_STATE || /[\u0000-\u0008\u000b\u000c\u000e-\u001f]/.test(content)) throw Error(`Keep the thread state under ${MAX_THREAD_STATE} characters`);
  await mkdir(folder, {recursive: true});
  const target = join(folder, THREAD_STATE_FILE), temp = `${target}.${randomUUID()}.tmp`;
  await writeFile(temp, content, "utf8");
  await rename(temp, target);
}

/** The main chat of a project hands work out and presents what comes back. */
const PROJECT_LEAD = "You lead this project from here; in this chat the following replaces the rule of doing long work yourself. Talk with the user, answer questions, look small things up and make small changes right here. When they ask for real work (research, a comparison, a design, something to build or write, anything of several steps), start it with hub_new_chat at once, without asking first: one thread for each separate task, with a short title and a complete brief. Then say in one short sentence what you started, and stop; do not do the same work here. The thread shows up in the project, and its result comes back here for you to present. To change or continue work from before, give its sessionId as thread, so it goes on with everything it knows.";

/** What a channel's thread is told in every turn. */
export function threadPrompt(name: string, folder: string, state: string, now = Date.now(), project = false): string {
  return [
    `This is the ongoing thread of the user's "${name}" channel. It continues across days instead of starting new chats; today is ${dayKey(now)}. Earlier days are kept in the chat archive, one record per day, and hub_knowledge_search finds them.`,
    `Channel files are in ${folder}. Save what you make for this channel there.`,
    project ? PROJECT_LEAD : "For long or multi-step work, start it in the background with hub_new_chat and tell the user it is running; its result comes back into this thread when it is done.",
    `Thread state (always shown here; keep it current with hub_thread_state when focus, open items or decisions change, in a few short lines):\n${state.trim() || "(empty)"}`,
  ].join("\n\n");
}

export interface ChannelFile { path: string; name: string; bytes: number; modifiedAt: number; channelId: string }

/** Files in a channel's folder, sub-channels' folders included. */
export async function listChannelFiles(store: ProjectsStore, channelId: string): Promise<ChannelFile[]> {
  const folder = store.folderOf(channelId);
  if (!folder) throw Error("That channel no longer exists");
  const owners = new Map<string, string>([[resolve(folder), channelId]]);
  if (channelId !== MAIN_CHANNEL) for (const p of store.subtree(channelId)) owners.set(resolve(p.folder), p.id);
  const files: ChannelFile[] = [];
  const visit = async (dir: string, owner: string, depth: number) => {
    let entries;
    try { entries = await readdir(dir, {withFileTypes: true}); } catch (error: any) { if (error?.code === "ENOENT") return; throw error; }
    for (const entry of entries) {
      if (files.length >= FILE_LIMIT) return;
      if (entry.name.startsWith(".") || entry.isSymbolicLink() || entry.name.endsWith(".tmp")) continue;
      const path = join(dir, entry.name);
      if (entry.isDirectory()) { if (depth < DEPTH_LIMIT) await visit(path, owners.get(resolve(path)) ?? owner, depth + 1); continue; }
      // Each channel's own note and thread state are shown elsewhere, not as files.
      if (!entry.isFile() || (owners.has(resolve(dir)) && (entry.name === NOTE_FILE || entry.name === THREAD_STATE_FILE))) continue;
      const info = await lstat(path);
      files.push({path: relative(folder, path).split(sep).join("/"), name: entry.name, bytes: info.size, modifiedAt: Math.round(info.mtimeMs), channelId: owner});
    }
  };
  await visit(resolve(folder), channelId, 0);
  return files.sort((a, b) => b.modifiedAt - a.modifiedAt);
}

/** One file from a channel's folder, refusing anything outside it. */
export async function readChannelFile(store: ProjectsStore, channelId: string, path: string) {
  const folder = store.folderOf(channelId);
  if (!folder || typeof path !== "string" || !path || path.length > 1024 || /[\u0000-\u001f]/.test(path) || path.split(/[\\/]/).some(part => part === ".." || part === "")) throw Error("Choose a file in this channel");
  const root = await realpath(folder), target = await realpath(resolve(folder, path));
  if (!target.startsWith(root + sep)) throw Error("Choose a file in this channel");
  const info = await lstat(target);
  if (!info.isFile() || info.size > SEND_LIMIT) throw Error("Files up to 20 MB can be opened on the phone");
  const data = await readFile(target);
  return {name: basename(target), bytes: data.length, sha256: createHash("sha256").update(data).digest("hex"), data: data.toString("base64")};
}

/** Keeps a copy of a file the user attached in a channel with that channel. */
export async function keepAttachment(store: ProjectsStore, sessionId: string, name: string, data: Uint8Array): Promise<string | undefined> {
  const channelId = store.channelOf(sessionId), folder = store.folderOf(channelId);
  if (!folder || !name) return undefined;
  const dir = join(folder, "Attachments"), clean = name.replace(/[<>:"/\\|?*\u0000-\u001f]/g, " ").trim().slice(0, 120) || "Attachment";
  await mkdir(dir, {recursive: true});
  const ext = extname(clean), stem = clean.slice(0, clean.length - ext.length);
  for (let n = 1; n < 1000; n++) {
    const target = join(dir, n === 1 ? clean : `${stem} (${n})${ext}`);
    try { await writeFile(target, data, {flag: "wx"}); return target; } catch (error: any) { if (error?.code !== "EEXIST") throw error; }
    // Attached before: the same bytes under the same name are one file, not "name (2)".
    if ((await lstat(target).catch(() => undefined))?.size === data.byteLength && (await readFile(target).catch(() => undefined))?.equals(data)) return target;
  }
  return undefined;
}

/** The last thing the assistant said in a session's newest finished turn. */
export function finishedTurnText(events: readonly any[]): string | undefined {
  let end = -1;
  for (let i = events.length - 1; i >= 0; i--) if (events[i].type === "turn/end") { end = i; break; }
  if (end < 0) return undefined;
  for (let i = end - 1; i >= 0 && events[i].type !== "turn/start"; i--) {
    const e = events[i];
    if (e.type !== "assistant/message") continue;
    const text = (e.data?.message?.content ?? e.data?.content ?? []).filter((b: any) => b?.type === "text").map((b: any) => b.text).join("\n").trim();
    if (text) return text;
  }
  return undefined;
}

/** True while a thread is answering a background result, not the user. */
export function isBackgroundResultTurn(agent: any): boolean {
  const events = agent?.session?.snapshotEvents?.() ?? [];
  let result = false;
  for (let i = events.length - 1; i >= 0; i--) {
    const e = events[i];
    if (e.type === "turn/start" || e.type === "turn/end") break;
    if (e.type !== "user/message") continue;
    if (e.data?.source?.kind === "user") return false;
    if (e.data?.source?.kind === "plugin" && e.data.source.plugin === BACKGROUND_RESULT_PLUGIN) result = true;
  }
  return result;
}

export interface ChannelPorts {
  /** Opens (resumes) a session's agent, or undefined when it cannot. */
  agent(sessionId: string): Promise<any | undefined>;
  message(text: string): unknown;
  /** What a session recorded before now, and whether it is working. */
  past?(sessionId: string): Promise<{events: readonly any[]; running: boolean} | undefined>;
}

/**
 * Background chats started from a thread report back into it once, when
 * their first turn ends, also when it failed or HUB restarted meanwhile. The
 * note says it is a result, not a new request, and that turn runs without tools.
 */
export function createBackgroundDelivery(store: ProjectsStore, ports: ChannelPorts, file = store.file ? join(dirname(store.file), "background-work.json") : undefined) {
  const owners = new Map<string, {thread: string; brief: string; more?: number; /** The user started it, so no message of the main chat shows it. */ mine?: boolean}>(), delivering = new Set<string>();
  let writing: Promise<unknown> = Promise.resolve();
  const save = () => {
    if (!file) return;
    const text = JSON.stringify([...owners]);
    writing = writing.then(async () => { await mkdir(dirname(file), {recursive: true}); const temp = file + "." + randomUUID() + ".tmp"; await writeFile(temp, text, {mode: 0o600}); await rename(temp, file); }).catch(() => {});
  };
  // A thread that got more work while it was busy reports each piece.
  const settle = (sessionId: string) => { const owner = owners.get(sessionId); if (owner?.more) owner.more--; else owners.delete(sessionId); save(); };
  const finished = async (sessionId: string, events: readonly any[], restarted = false): Promise<boolean> => {
    const owner = owners.get(sessionId);
    if (!owner || delivering.has(sessionId)) return false;
    const end = [...events].reverse().find(e => e.type === "turn/end")?.data?.reason, failure = restarted ? undefined : operationFailure(end);
    // Stopped by the user: they know.
    if (failure && ["user", "aborted", "cancelled", "canceled"].includes(failure.kind)) { settle(sessionId); return false; }
    const text = finishedTurnText(events), problem = restarted ? "HUB restarted while it was working." : failure ? plainFailure(failure.code, failure.message) : undefined;
    if (!text && !problem) return false;
    delivering.add(sessionId);
    try {
      const agent = await ports.agent(owner.thread);
      if (!agent?.followup) return false;
      settle(sessionId);
      const channel = store.channelName(store.threadOf(owner.thread) ?? MAIN_CHANNEL);
      agent.followup(ports.message([
        `HUB_BACKGROUND_RESULT ${sessionId}`,
        problem ? `Background work started from this ${channel} thread stopped before it was finished: ${problem} This is a notice, not a new request from the user. Tell the user briefly that it is not done, what there is so far, and offer to try again. Do not start tools or new work for this notice.`
          : `Background work started from this ${channel} thread has finished. This is its result, not a new request from the user. Present it to the user: what it found or made and anything left open, short, without repeating all of it. The only tools you may use now are hub_show_results, for things to choose from, and hub_show_visual. Do not start new work for this notice.`,
        `It was asked: ${owner.brief}`,
        ...(text ? ["BEGIN BACKGROUND RESULT", text.slice(0, 12_000), "END BACKGROUND RESULT"] : []),
      ].join("\n")));
      return true;
    } finally { delivering.delete(sessionId); }
  };
  return {
    track(sessionId: string, thread: string, brief: string, busy = false, mine = false) { const before = owners.get(sessionId), more = before ? (before.more ?? 0) + 1 : busy ? 1 : 0; owners.set(sessionId, {thread, brief: brief.slice(0, 600), ...(more ? {more} : {}), ...(mine ? {mine} : {})}); if (owners.size > 200) owners.delete(owners.keys().next().value!); save(); },
    pending(sessionId: string) { return owners.get(sessionId); },
    finished,
    /** After a restart: reports what ended, or broke off, while HUB was down. */
    async recover() {
      if (!file || !ports.past) return;
      let saved: any; try { saved = JSON.parse(await readFile(file, "utf8")); } catch { return; }
      for (const [id, owner] of Array.isArray(saved) ? saved : []) if (typeof id === "string" && typeof owner?.thread === "string" && !owners.has(id)) owners.set(id, {thread: owner.thread, brief: String(owner.brief ?? ""), ...(owner.mine === true ? {mine: true} : {})});
      for (const id of [...owners.keys()]) {
        const past = await ports.past(id).catch(() => undefined);
        if (!past || past.running) continue;
        const last = [...past.events].reverse().find(e => e.type === "turn/end" || e.type === "turn/start");
        if (last) await finished(id, past.events, last.type === "turn/start").catch(() => {});
      }
    },
    settled: () => writing,
  };
}

/** Opens a channel's thread the first time, at most once at a time per channel. */
export function createThreadOpener(store: ProjectsStore, controller: () => any) {
  const opening = new Map<string, Promise<string>>();
  return (channelId: string): Promise<string> => {
    const existing = channelId === MAIN_CHANNEL ? store.snapshot().main?.threadSessionId : store.snapshot().projects.find(p => p.id === channelId)?.threadSessionId;
    if (existing) return Promise.resolve(existing);
    if (channelId !== MAIN_CHANNEL && !store.snapshot().projects.some(p => p.id === channelId)) return Promise.reject(Error("That channel no longer exists; refresh and try again"));
    const running = opening.get(channelId);
    if (running) return running;
    const task = (async () => {
      const sessions = controller();
      if (!sessions?.create) throw Error("This HUB cannot open threads");
      const sessionId = "session-" + randomUUID(), created = await sessions.create({sessionId});
      if (created?.sessionId !== sessionId) throw Error("HUB could not open the thread");
      await store.change({action: "thread", id: channelId, sessionId});
      const folder = store.folderOf(channelId);
      if (folder) await mkdir(folder, {recursive: true});
      return sessionId;
    })();
    opening.set(channelId, task);
    void task.finally(() => opening.delete(channelId)).catch(() => {});
    return task;
  };
}

/** Phone routes for channel files (read-only). */
export function channelFilesHandler(ctx: any, store: ProjectsStore, ready: Promise<void>) {
  return async (req: IncomingMessage, res: ServerResponse) => {
    const send = (code: number, data: unknown) => { res.writeHead(code, {"content-type": "application/json", "cache-control": "no-store", "x-content-type-options": "nosniff"}); res.end(JSON.stringify(data)); };
    const rejected = ctx.connection.requestRejection(req);
    if (rejected || req.headers["sec-fetch-site"] === "cross-site" || req.headers["x-hub-projects"] !== "1") { send(rejected ?? 403, {error: "unauthorized"}); return; }
    if (req.method !== "GET") { send(405, {error: "read-only"}); return; }
    try {
      await ready;
      const channel = String(req.headers["x-hub-channel"] ?? "");
      const raw = req.headers["x-hub-channel-file"];
      if (typeof raw === "string") { send(200, await readChannelFile(store, channel, decodeURIComponent(raw))); return; }
      send(200, {channelId: channel, files: await listChannelFiles(store, channel)});
    } catch (error) { send(409, {error: "channel-files-failed", detail: (error as Error).message.slice(0, 300)}); }
  };
}
