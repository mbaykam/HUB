/**
 * Threads: every chat the user can open, in one quick list with its actions.
 *
 * The harness keeps the chats, their titles and the archive; HUB's project
 * file says which project a chat is in, and the bookmarks which are pinned.
 * This adds only what nobody keeps: when a chat was last read. The last line
 * and the state of each chat are a projection of its own log, so the harness
 * stores them with its other list facts and no conversation is read to answer
 * the phone.
 */
import {readFile, writeFile, mkdir, rename, rm, rmdir, stat} from "node:fs/promises";
import {basename, dirname, join, resolve} from "node:path";
import {randomUUID} from "node:crypto";
import type {IncomingMessage, ServerResponse} from "node:http";
import {z} from "zod";
import {unarchiveSession} from "./archive-web.ts";
import {sharedBookmarks, type BookmarkStore} from "./bookmarks.ts";
import {CHOICE_TOOL} from "./chat-choices.ts";
import {openTool} from "./health.ts";
import {isKnowledgeEvaluation} from "./knowledge-evidence.ts";
import {MAIN_CHANNEL, type ProjectsStore} from "./projects.ts";

export const THREAD_FACTS = "hubThread";
/** The facts the list reads, and no others. */
const FACTS = ["title", "sessionListMetadata", THREAD_FACTS];
const LINE = 160, SESSION = /^[A-Za-z0-9][A-Za-z0-9._-]{0,199}$/;

const factsSchema = z.object({
  /** The chat has had a message or a turn. */
  used: z.boolean(),
  line: z.string().nullable(), role: z.enum(["user", "assistant"]).nullable(), at: z.number(),
  /** A turn is open in the log; when nothing runs any more, it broke off. */
  open: z.boolean(),
  end: z.enum(["done", "failed", "stopped"]).nullable(), endedAt: z.number(),
  approvals: z.array(z.string()), choice: z.boolean(),
});
export type ThreadFacts = z.infer<typeof factsSchema>;
export const noThreadFacts = (): ThreadFacts => ({used: false, line: null, role: null, at: 0, open: false, end: null, endedAt: 0, approvals: [], choice: false});

function plainLine(content: unknown): string {
  const text = Array.isArray(content) ? content.filter((b: any) => b?.type === "text" && typeof b.text === "string").map((b: any) => b.text).join(" ").slice(0, 4000) : "";
  const plain = text.replace(/^\((?:Background work HUB started|Opened by HUB|Work handed out by)[^)]*\)\s*/, "").replace(/```[\s\S]*?(```|$)/g, " ").replace(/!\[[^\]]*\]\([^)]*\)/g, " ")
    .replace(/\[([^\]]*)\]\([^)]*\)/g, "$1").replace(/[#*_`>|]+/g, " ").replace(/\s+/g, " ").trim();
  const points = [...plain];
  return points.length > LINE ? points.slice(0, LINE - 1).join("").trimEnd() + "…" : plain;
}
const hasImage = (content: unknown) => Array.isArray(content) && content.some((b: any) => b?.type === "image");

/** One log event further. Returns the same object when nothing here changed. */
export function applyThreadFacts(state: ThreadFacts, event: any): ThreadFacts {
  const data = event?.data ?? {}, time = Number(event?.time) || 0;
  switch (event?.type) {
    case "turn/start": return {...state, used: true, open: true};
    case "user/message": {
      if (data.source?.kind !== "user") return state;
      const content = data.content ?? data.message?.content;
      return {...state, used: true, choice: false, line: plainLine(content) || (hasImage(content) ? "Photo" : state.line), role: "user", at: time};
    }
    case "assistant/message": {
      const line = plainLine(data.message?.content ?? data.content);
      return line ? {...state, line, role: "assistant", at: time} : state;
    }
    case "tool/call": return data.name === CHOICE_TOOL && !state.choice ? {...state, choice: true} : state;
    case "approval/asked": return typeof data.id === "string" ? {...state, approvals: [...state.approvals, data.id]} : state;
    case "approval/decided": return state.approvals.includes(data.id) ? {...state, approvals: state.approvals.filter(id => id !== data.id)} : state;
    case "turn/end": {
      const reason = data.reason, kind = typeof reason === "string" ? reason : reason?.kind;
      const stopped = kind === "aborted" && (reason?.reason?.kind ?? "user") === "user";
      return {...state, open: false, approvals: [], end: stopped ? "stopped" : ["completed", "max-tokens"].includes(kind) ? "done" : "failed", endedAt: time};
    }
    default: return state;
  }
}
export const threadFactsProjection = {key: THREAD_FACTS, stateSchema: factsSchema, init: noThreadFacts, apply: applyThreadFacts, wire: {viewSchema: factsSchema, view: (state: ThreadFacts) => state}, stateVersion: 1};

export type ThreadState = "idle" | "working" | "waiting" | "failed";
export function threadState(facts: ThreadFacts | undefined, running: boolean): ThreadState {
  if (facts?.approvals.length && running) return "waiting";
  if (running) return "working";
  if (!facts) return "idle";
  if (facts.open || facts.end === "failed") return "failed";
  return facts.choice && facts.end === "done" ? "waiting" : "idle";
}

export interface ThreadRow {
  sessionId: string; title: string; updatedAt: number; projectId?: string; state: ThreadState;
  unread: boolean; pinned: boolean; archived: boolean; /** The user marked this work as done. */ resolved: boolean; /** The tool in use right now. */ doing?: string; /** The user started it on the project, and its result is still to come back. */ started?: true; line?: string; lineRole?: "user" | "assistant"; snippet?: string;
}
export interface ThreadList { revision: number; threads: ThreadRow[]; partial?: true; textSearch?: false; sessionId?: string }
export type ThreadCommand =
  | {action: "rename"; sessionId: string; title: string}
  | {action: "pin"; sessionId: string; pinned: boolean}
  | {action: "unread"; sessionId: string; unread: boolean}
  | {action: "archive"; sessionId: string; archived: boolean}
  | {action: "resolve"; sessionId: string; resolved: boolean}
  | {action: "move"; sessionId: string; projectId: string | null}
  | {action: "copy"; sessionId: string; title?: string}
  | {action: "stop"; sessionId: string}
  | {action: "discard"; sessionId: string};

/** When each chat was last read, and which new chats were never used. */
export class ThreadMarks {
  private state = {version: 1, since: 0, read: {} as Record<string, number>, unread: [] as string[], unused: [] as string[], /** 0: open again. */ resolved: {} as Record<string, number>, resolvedSince: 0};
  private writing: Promise<unknown> = Promise.resolve();
  readonly file: string;
  constructor(file: string) { this.file = file; }
  async load(now = Date.now()) {
    try {
      const raw = JSON.parse(await readFile(this.file, "utf8"));
      const ids = (v: unknown) => Array.isArray(v) ? v.filter((id): id is string => typeof id === "string") : [];
      if (Number.isSafeInteger(raw?.since)) {
        this.state = {version: 1, since: raw.since, read: Object.fromEntries(Object.entries(raw.read ?? {}).filter((e): e is [string, number] => typeof e[1] === "number")), unread: ids(raw.unread), unused: ids(raw.unused),
          resolved: Object.fromEntries(Object.entries(raw.resolved ?? {}).filter((e): e is [string, number] => typeof e[1] === "number")), resolvedSince: Number.isSafeInteger(raw.resolvedSince) ? raw.resolvedSince : now};
        if (!Number.isSafeInteger(raw.resolvedSince)) await this.save();
        return;
      }
    } catch { /* first start, or an unreadable file: only read marks are lost */ }
    // Everything finished before now counts as read.
    this.state.since = now; this.state.resolvedSince = now;
    await this.save();
  }
  get since() { return this.state.since; }
  get unused(): readonly string[] { return this.state.unused; }
  /** Only the user closes work. What had ended before there was a way to do
   * so counts as closed, or every old thread would wait for a tap. */
  isResolved(id: string, endedAt: number): boolean {
    const at = this.state.resolved[id];
    return at === undefined ? endedAt < this.state.resolvedSince : at > 0;
  }
  resolve(id: string, resolved: boolean, now = Date.now()) { this.state.resolved[id] = resolved ? now : 0; return this.save(); }
  /** New words in closed work open it again. */
  reopen(id: string) { return this.state.resolved[id] === 0 ? this.writing : this.resolve(id, false); }
  isUnread(id: string, facts: ThreadFacts | undefined): boolean {
    if (this.state.unread.includes(id)) return true;
    if (!facts?.endedAt || facts.end === "stopped" || facts.role === "user" && facts.at > facts.endedAt) return false;
    return facts.endedAt > (this.state.read[id] ?? this.state.since);
  }
  /** A turn that failed counts until the chat was opened, and for three days at most. */
  isFresh(id: string, facts: ThreadFacts | undefined, now = Date.now()): boolean {
    // A turn that broke off has no end; its last message is the nearest time.
    const at = facts ? facts.open ? Math.max(facts.at, facts.endedAt) : facts.endedAt : 0;
    return at > (this.state.read[id] ?? this.state.since) && now - at < 3 * 86_400_000;
  }
  mark(id: string, unread: boolean, now = Date.now()) {
    this.state.unread = this.state.unread.filter(x => x !== id);
    if (unread) this.state.unread.push(id);
    else {
      delete this.state.read[id];
      this.state.read[id] = now;
      const ids = Object.keys(this.state.read);
      if (ids.length > 10_000) for (const old of ids.slice(0, ids.length - 10_000)) delete this.state.read[old];
    }
    return this.save();
  }
  setUnused(id: string, unused: boolean) {
    if (this.state.unused.includes(id) === unused) return this.writing;
    this.state.unused = unused ? [...this.state.unused, id].slice(-500) : this.state.unused.filter(x => x !== id);
    return this.save();
  }
  private save() {
    const next = this.writing.catch(() => {}).then(async () => {
      await mkdir(dirname(this.file), {recursive: true});
      const temp = `${this.file}.${randomUUID()}.tmp`;
      await writeFile(temp, JSON.stringify(this.state), {encoding: "utf8", mode: 0o600});
      await rename(temp, this.file);
    });
    this.writing = next;
    void next.catch(() => {});
    return next;
  }
  settled() { return this.writing.catch(() => {}); }
}

interface Item { sessionId: string; parentSession?: string; origin?: string; running: boolean; blank: boolean; updatedAt: number; title?: string; facts?: ThreadFacts }
const used = (events: readonly any[]) => events.some(e => e.type === "turn/start" || e.type === "user/message");
const wait = (ms: number) => new Promise<void>(done => { setTimeout(done, ms).unref?.(); });

export interface Threads {
  list(query?: string): Promise<ThreadList>;
  act(command: ThreadCommand): Promise<ThreadList>;
  /** A chat that is open but has had no message. */
  isBlank(sessionId: string): boolean;
  sweep(): Promise<void>;
  marks: ThreadMarks;
  dispose(): void;
}

export function installThreads(ctx: any, characters: any, store: ProjectsStore, ready: Promise<void>, startedByUser: (id: string) => boolean = () => false): Threads {
  const service = (name: string) => ctx.get?.(name) ?? ctx[name];
  const controller = () => characters.host?.sessionController ?? ctx.sessionController;
  const bookmarks: BookmarkStore = sharedBookmarks(characters.bookmarkStorePath ?? resolve(process.cwd(), "hub-bookmarks.json"));
  const marks = new ThreadMarks(join(dirname(store.file), "threads.json")), loaded = ready.then(() => marks.load());
  void loaded.catch(() => {});
  const offFacts = ctx.sessionProjections?.register?.(threadFactsProjection);
  let closed = false;

  // --- the list: read once, then only the open chats can change ---
  let base: Map<string, Item> | undefined, basedAt = 0, reading: Promise<void> | undefined;
  const closedLately = new Map<string, {item: Item; at: number}>(), unreadable = new Set<string>();
  const itemOf = (values: any, rest: Omit<Item, "title" | "facts">): Item => {
    const facts = values?.[THREAD_FACTS] as ThreadFacts | undefined;
    return {...rest, blank: facts ? !facts.used : rest.blank, updatedAt: Math.max(rest.updatedAt, facts?.end === "stopped" ? 0 : facts?.endedAt ?? 0),
      ...(typeof values?.title === "string" && values.title.trim() ? {title: values.title} : {}), ...(facts ? {facts} : {})};
  };
  const liveItem = (session: any): Item => {
    const header = session.header, projections = ctx.sessionProjections;
    const values: any = {...projections?.cachedSnapshot?.(session, FACTS)?.values}, listed = values.sessionListMetadata;
    values[THREAD_FACTS] ??= projections?.stateOf?.(session, THREAD_FACTS);
    return itemOf(values, {sessionId: header.id, parentSession: header.parentSession, origin: header.origin, running: service("agents")?.get?.(header.id)?.status === "running",
      blank: listed?.blank ?? false, updatedAt: Math.max(Number(header.createdAt) || 0, listed?.lastPromptAt ?? 0)});
  };
  const openSessions = (): any[] | undefined => service("sessions")?.list?.();
  const read = () => reading ??= (async () => {
    const started = Date.now(), {items} = await controller().list({}, AbortSignal.timeout(30_000)), next = new Map<string, Item>();
    for (const s of items) {
      const item = itemOf(s.projections?.values, {sessionId: s.sessionId, parentSession: s.parentSessionId, origin: s.origin, running: s.running === true, blank: s.blank === true, updatedAt: Number(s.updatedAt) || 0});
      const before = base?.get(s.sessionId);
      // A copy's facts are not in the harness's list while it is closed.
      next.set(s.sessionId, !item.facts && before?.facts ? {...before, running: item.running} : item);
    }
    for (const [id, late] of closedLately) if (late.at >= started) next.set(id, late.item); else closedLately.delete(id);
    base = next; basedAt = Date.now();
  })().finally(() => { reading = undefined; });
  const collect = async (): Promise<Item[]> => {
    const open = openSessions();
    if (!base || !open) await read();
    else if (Date.now() - basedAt > 10 * 60_000) void read().catch(() => {});
    const all = new Map(base);
    for (const session of openSessions() ?? []) all.set(session.header.id, liveItem(session));
    return [...all.values()].filter(i => i.origin !== "subagent" && !i.blank && SESSION.test(i.sessionId) && !i.sessionId.startsWith("hub-") && !isKnowledgeEvaluation(i.sessionId));
  };

  // Chats from before this list existed get their facts once, one at a time;
  // the harness then keeps them with its own.
  let filling: Promise<void> | undefined;
  const lacks = (i: Item) => !i.facts && !unreadable.has(i.sessionId);
  const fill = (items: Item[]) => filling ??= (async () => {
    for (const {sessionId} of items.filter(lacks)) {
      if (closed) return;
      const query = service("sessionQuery");
      if (!query?.observeSession) return;
      try {
        const seen = await query.observeSession(sessionId, {signal: AbortSignal.timeout(30_000), projectionMode: "none"});
        try {
          const cache = service("sessionProjectionCache"), before = base?.get(sessionId);
          let values: any = cache?.coldSnapshot?.(seen.header, seen.inheritedEventCount, seen.events)?.values;
          if (!values?.[THREAD_FACTS]) values = {...values, title: values?.title ?? [...seen.events].reverse().find((e: any) => e.type === "session/title")?.data?.title, [THREAD_FACTS]: seen.events.reduce(applyThreadFacts, noThreadFacts())};
          if (before) base!.set(sessionId, itemOf({...(before.title ? {title: before.title} : {}), ...values}, {...before, updatedAt: Math.max(before.updatedAt, values.sessionListMetadata?.lastPromptAt ?? 0)}));
        } finally { seen[Symbol.dispose]?.(); }
      } catch { unreadable.add(sessionId); }
      await wait(20);
    }
  })().finally(() => { filling = undefined; });

  const rowsOf = async (items: Item[]): Promise<ThreadRow[]> => {
    const pinned = new Set((await bookmarks.read().catch(() => ({sessionIds: [] as string[]}))).sessionIds), archived = new Set<string>(service("workspaceRegistry")?.archivedSessionIds ?? []);
    return items.map(i => {
      const now = threadState(i.facts, i.running), state = now === "failed" && !marks.isFresh(i.sessionId, i.facts) ? "idle" : now;
      const projectId = store.placeOf({id: i.sessionId, parentSession: i.parentSession})?.id, lead = store.threadOf(i.sessionId) !== undefined;
      const doing = state === "working" ? openTool(session(i.sessionId)?.snapshotEvents?.() ?? []) : undefined;
      return {sessionId: i.sessionId, title: (i.title ?? "Untitled conversation").slice(0, 240), updatedAt: i.updatedAt, ...(projectId ? {projectId} : {}), state,
        unread: marks.isUnread(i.sessionId, i.facts), pinned: pinned.has(i.sessionId), archived: archived.has(i.sessionId),
        resolved: !lead && state === "idle" && marks.isResolved(i.sessionId, i.facts?.endedAt || i.updatedAt), ...(doing ? {doing} : {}), ...(startedByUser(i.sessionId) ? {started: true as const} : {}), ...(i.facts?.line ? {line: i.facts.line, lineRole: i.facts.role ?? undefined} : {})};
    }).sort((a, b) => b.updatedAt - a.updatedAt);
  };

  // HUB's own index (chat-search.ts) answers; without it, the harness's.
  const searches = new Map<string, Promise<Map<string, string>>>();
  const textSearch = (query: string) => {
    let running = searches.get(query);
    if (!running) {
      const own = characters.chatSearch;
      running = Promise.resolve(own ? own.search(query) : controller()?.search?.({query}, AbortSignal.timeout(300_000))).then((r: any) => {
        if (!r) throw Error("No text search");
        return new Map<string, string>(r.items.map((i: any) => [i.sessionId, String(i.snippet).replace(/\s+/g, " ").trim()]));
      });
      searches.set(query, running);
      void running.catch(() => {}).finally(() => searches.delete(query));
    }
    return running;
  };

  const list = async (query = ""): Promise<ThreadList> => {
    await loaded;
    const items = await collect(), partial = items.some(lacks) && !!service("sessionQuery")?.observeSession;
    if (partial) void fill(items);
    const result: ThreadList = {revision: store.snapshot().revision, threads: await rowsOf(items), ...(partial ? {partial: true as const} : {})};
    const key = query.trim().toLocaleLowerCase();
    if (!key) return result;
    const found = await Promise.race([textSearch(query.trim()), wait(8_000).then(() => undefined)]).catch(() => undefined);
    result.threads = result.threads.filter(t => t.title.toLocaleLowerCase().includes(key) || found?.has(t.sessionId)).map(t => found?.has(t.sessionId) ? {...t, snippet: found.get(t.sessionId)} : t);
    return found ? result : {...result, textSearch: false};
  };

  const session = (id: string) => service("sessions")?.get?.(id) ?? service("agents")?.get?.(id)?.session;
  const isBlank = (id: string) => { const open = session(id); return !!open && !used(open.snapshotEvents?.() ?? []); };

  /** The harness saves its list facts some seconds later; a restart before that would show the old title. */
  const renameTo = async (id: string, title: string) => {
    await controller().rename({sessionId: id, title});
    const open = session(id);
    if (open) await service("sessionProjectionCache")?.write?.(open)?.catch?.(() => {});
  };
  const act = async (command: ThreadCommand): Promise<ThreadList> => {
    await loaded;
    const id = command?.sessionId;
    if (typeof id !== "string" || !SESSION.test(id) || id.startsWith("hub-")) throw Error("Choose a chat");
    const flag = (value: unknown) => { if (typeof value !== "boolean") throw Error("Invalid thread action"); return value; };
    if (command.action === "discard") {
      const open = session(id);
      if (open ? !isBlank(id) : (await collect()).some(i => i.sessionId === id)) throw Error("This chat has messages. Archive it instead.");
      store.dropDraft(id);
      if (store.projectFor(id)) await store.change({action: "forget", sessionId: id});
      return list();
    }
    const item = (await collect()).find(i => i.sessionId === id);
    if (!item) throw Error("That chat no longer exists; refresh and try again");
    const isMain = store.threadOf(id) === MAIN_CHANNEL, title = (value: unknown) => {
      if (typeof value !== "string" || value.length > 400) throw Error("Give the chat a name of up to 200 characters");
      const clean = value.replace(/[\u0000-\u001f\s]+/g, " ").trim();
      if (!clean || clean.length > 200) throw Error("Give the chat a name of up to 200 characters");
      return clean;
    };
    switch (command.action) {
      case "rename": await renameTo(id, title(command.title)); break;
      case "pin": await bookmarks.update({importIds: [], changes: [{sessionId: id, pinned: flag(command.pinned)}]}); break;
      case "unread": await marks.mark(id, flag(command.unread)); break;
      case "archive": {
        const registry = service("workspaceRegistry");
        if (!flag(command.archived)) { await unarchiveSession(registry, id); break; }
        if (isMain) throw Error("The main chat cannot be archived.");
        if (!registry?.archiveSession) throw Error("This HUB cannot archive chats.");
        await registry.archiveSession(id);
        break;
      }
      case "resolve": {
        if (store.threadOf(id) !== undefined) throw Error("The main chat of a project stays open.");
        if (flag(command.resolved) && item.running) throw Error("It is still working. Stop it first, or wait for the result.");
        await marks.resolve(id, command.resolved);
        if (command.resolved) await marks.mark(id, false);
        break;
      }
      case "move": {
        if (isMain) throw Error("The main chat stays outside the projects. Continue it in a copy to use it in one.");
        if (command.projectId === null) await store.change({action: "detach", sessionId: id});
        else await store.change({action: "add", id: String(command.projectId ?? ""), sessionId: id});
        break;
      }
      case "copy": {
        const name = command.title === undefined ? `${(item.title ?? "Untitled conversation").slice(0, 190)} (copy)` : title(command.title);
        let copy: string;
        try { copy = (await controller().fork({sessionId: id})).sessionId; }
        catch (error: any) { throw /no completed turn|fork-unavailable/.test(`${error?.code} ${error?.message}`) ? Error("This chat has no finished reply to continue from yet.") : error; }
        const project = store.placeOf({id, parentSession: item.parentSession});
        await store.change(project ? {action: "add", id: project.id, sessionId: copy} : {action: "detach", sessionId: copy});
        await marks.mark(copy, false);
        await renameTo(copy, name);
        return {...await list(), sessionId: copy};
      }
      case "stop": {
        const running = () => service("agents")?.get?.(id)?.status === "running";
        if (!running()) break;
        await controller().cancel({sessionId: id});
        for (let n = 0; n < 30 && running(); n++) await wait(100);
        break;
      }
      default: throw Error("Unknown thread action");
    }
    return list();
  };

  // --- chats that were opened and never used ---
  const offCreated = ctx.on?.("session/created", (opened: any) => {
    const h = opened?.header;
    if (!h?.id?.startsWith?.("session-") || h.origin || h.parentSession) return;
    // Later in the same tick HUB and the harness may still set it up.
    void loaded.then(() => { if (h.createdAt >= marks.since && isBlank(h.id)) return marks.setUnused(h.id, true); }).catch(() => {});
  }, {global: true});
  const offUsed = ctx.on?.("session/event", (opened: any, event: any) => {
    if (event?.type !== "user/message" && event?.type !== "turn/start") return;
    const id = opened?.header?.id;
    if (typeof id !== "string") return;
    if (store.isDraft(id)) void store.keepDraft(id).catch(() => {});
    if (event.type === "user/message" && event.data?.source?.kind === "user" && store.projectFor(id)) void loaded.then(() => marks.reopen(id)).catch(() => {});
    if (marks.unused.includes(id)) void marks.setUnused(id, false).catch(() => {});
  }, {global: true});
  const offClosed = ctx.on?.("session/disposed", (gone: any) => {
    if (!gone?.header?.id) return;
    try {
      const item = {...liveItem(gone), running: false};
      closedLately.set(item.sessionId, {item, at: Date.now()});
      base?.set(item.sessionId, item);
    } catch { /* the next full reading has it */ }
  }, {global: true});
  /** Removes what a never used chat of an earlier run left on this PC. Only
   * chats noted as unused are looked at, and one with any message stays. */
  const sweep = async () => {
    await loaded;
    const query = service("sessionQuery"), files = service("sessionPersistence");
    if (!query?.observeSession || !files?.locate) return;
    for (const id of [...marks.unused]) {
      if (session(id)) continue;
      let header: any, blank = false;
      try {
        const seen = await query.observeSession(id, {signal: AbortSignal.timeout(15_000), projectionMode: "none"});
        try { header = seen.header; blank = !used(seen.events); } finally { seen[Symbol.dispose]?.(); }
      } catch (error: any) { if (error?.code !== "SESSION_QUERY_SESSION_NOT_FOUND") continue; }
      if (header && blank) {
        const path = files.locate(header)?.path;
        if (typeof path !== "string" || !/^session\.jsonl/.test(basename(path)) || (await stat(path).catch(() => undefined))?.size! > 262_144 || session(id)) continue;
        await rm(path, {force: true});
        await rmdir(dirname(path)).catch(() => {});
      }
      if (!header || blank) {
        await service("sessionProjectionCache")?.table?.delete?.(id)?.catch?.(() => {});
        base?.delete(id);
        if (store.projectFor(id)) await store.change({action: "forget", sessionId: id});
      }
      await marks.setUnused(id, false);
    }
  };
  // Have the list ready before the phone first asks for it.
  const warm = setTimeout(() => { void sweep().catch(() => {}).then(() => list()).catch(() => {}); }, 30_000);
  warm.unref?.();

  const offRoute = ctx.webServer.register({kind: "exact", path: "/api/hub/threads", async handler(req: IncomingMessage, res: ServerResponse) {
    const send = (code: number, data: unknown) => { res.writeHead(code, {"content-type": "application/json", "cache-control": "no-store", "x-content-type-options": "nosniff"}); res.end(JSON.stringify(data)); };
    const rejected = ctx.connection.requestRejection(req);
    if (rejected || req.headers["sec-fetch-site"] === "cross-site" || req.headers["x-hub-projects"] !== "1") { send(rejected ?? 403, {error: "unauthorized"}); return; }
    try {
      if (req.method === "GET") {
        const raw = req.headers["x-hub-thread-query"];
        let query = "";
        try { query = raw === undefined ? "" : decodeURIComponent(String(raw)); } catch { send(400, {error: "invalid-search"}); return; }
        if (query.length > 120 || query.includes("\0")) { send(400, {error: "invalid-search"}); return; }
        send(200, await list(query));
        return;
      }
      if (req.method !== "POST") { send(405, {error: "method-not-allowed"}); return; }
      if (!req.headers["content-type"]?.startsWith("application/json")) { send(415, {error: "json-required"}); return; }
      const chunks: Buffer[] = []; let size = 0;
      for await (const chunk of req) { size += chunk.length; if (size > 8_000) { send(413, {error: "too-large"}); return; } chunks.push(chunk); }
      send(200, await act(JSON.parse(Buffer.concat(chunks).toString("utf8"))));
    } catch (error) { send(409, {error: "thread-operation-failed", detail: String((error as Error).message).slice(0, 300)}); }
  }});
  return {list, act, isBlank, sweep, marks, dispose() { closed = true; clearTimeout(warm); offRoute(); offCreated?.(); offUsed?.(); offClosed?.(); offFacts?.(); }};
}
