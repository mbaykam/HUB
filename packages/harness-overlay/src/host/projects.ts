/**
 * Projects: named groups of chats with shared instructions and a shared note.
 *
 * A project is HUB's own grouping, not a harness workspace, so any existing
 * chat can join one. Creating a project quietly makes a folder on this PC
 * (Documents/HUB Projects/<name>) for its files and keeps the project note
 * there as Markdown. Every chat in the project sees the instructions and the
 * note in its system prompt and can update the note with hub_project_note.
 * Removing a project only removes the grouping: chats and the folder stay.
 * A project holds any number of threads; see threads.ts for their list.
 */
import {readFile,mkdir,writeFile,rename,stat} from "node:fs/promises";
import {readFileSync} from "node:fs";
import {homedir} from "node:os";
import {join} from "node:path";
import {randomUUID,createHash} from "node:crypto";
import type {IncomingMessage,ServerResponse} from "node:http";
import {createUserMessage} from "@deepseek-ai/dsh-llm";
import {installThreads,type Threads} from "./threads.ts";
import {installProjectWork} from "./project-work.ts";
import {RESULTS_TOOL} from "./result-cards.ts";
import {VISUAL_TOOL} from "./visuals.ts";
import {createBackgroundDelivery,createThreadOpener,channelFilesHandler,threadPrompt,readThreadState,writeThreadState,isBackgroundResultTurn,BACKGROUND_RESULT_PLUGIN,MAX_THREAD_STATE} from "./channels.ts";

export interface HubProject {
  id: string;
  name: string;
  folder: string;
  instructions: string;
  sessionIds: string[];
  createdAt: number;
  updatedAt: number;
  /** A sub-channel's parent channel. Its folder sits inside the parent's. */
  parentId?: string;
  /** The channel's one ongoing thread (a normal session id). */
  threadSessionId?: string;
  threadStartedAt?: number;
  pinned?: boolean;
  archived?: boolean;
}
/** Main is the channel every chat without a project belongs to. */
export interface MainChannel { threadSessionId?: string; threadStartedAt?: number }
export interface ProjectsFile {
  revision: number;
  projects: HubProject[];
  main?: MainChannel;
  /** Former ongoing threads: their archive stays one record per day. */
  dayThreads?: {sessionId: string; startedAt: number}[];
  /** Taken out by the user: a copy does not follow its original into a project. */
  loose?: string[];
}
export const MAIN_CHANNEL = "main";
export const MAX_CHANNEL_DEPTH = 3;
export type ProjectCommand =
  | {action: "create"; name: string; instructions?: string; parentId?: string}
  | {action: "thread"; id: string; sessionId: string}
  | {action: "rename"; id: string; name: string}
  | {action: "instructions"; id: string; instructions: string}
  | {action: "note"; id: string; content: string}
  | {action: "remove"; id: string}
  | {action: "add"; id: string; sessionId: string}
  | {action: "detach"; sessionId: string}
  | {action: "forget"; sessionId: string}
  | {action: "pin"; id: string; pinned: boolean}
  | {action: "archive"; id: string; archived: boolean}
  | {action: "order"; ids: string[]};

export const NOTE_FILE = "Project note.md";
export const MAX_NOTE = 20_000;
const MAX_INSTRUCTIONS = 8_000;
const PROMPT_NOTE = 6_000;
const validSession = (v: unknown): v is string => typeof v === "string" && v.length > 0 && v.length <= 200 && !/[\s\u0000-\u001f]/.test(v);
const cleanText = (v: unknown, max: number, what: string) => {
  if (typeof v !== "string" || v.length > max || /[\u0000-\u0008\u000b\u000c\u000e-\u001f]/.test(v)) throw Error(`${what} is too long or contains invalid characters`);
  return v;
};
const cleanName = (v: unknown) => {
  const name = cleanText(v, 120, "The project name").replace(/\s+/g, " ").trim();
  if (!name) throw Error("Give the project a name");
  return name;
};
/** A Windows-safe folder name for a project title. */
export function folderName(name: string): string {
  const safe = name.replace(/[<>:"/\\|?*\u0000-\u001f]/g, " ").replace(/\s+/g, " ").trim().replace(/[. ]+$/, "").slice(0, 80);
  return /^(con|prn|aux|nul|com\d|lpt\d)$/i.test(safe) || !safe ? `Project ${safe}`.trim() : safe;
}

export class ProjectsStore {
  private state: ProjectsFile = {revision: 0, projects: []};
  private chain: Promise<unknown> = Promise.resolve();
  /** New chats without a message yet, by project. Saved with the first message. */
  private drafts = new Map<string, string>();
  constructor(readonly file: string, readonly root: string) {}

  async load(): Promise<void> {
    try {
      const raw = JSON.parse(await readFile(this.file, "utf8"));
      if (raw && Array.isArray(raw.projects) && Number.isSafeInteger(raw.revision)) this.state = raw;
    } catch (error: any) { if (error?.code !== "ENOENT") throw error; }
  }
  snapshot(): ProjectsFile { return structuredClone(this.state); }
  projectFor(sessionId: string): HubProject | undefined {
    const draft = this.drafts.get(sessionId);
    return this.state.projects.find(p => p.threadSessionId === sessionId || p.sessionIds.includes(sessionId)) ?? (draft ? this.state.projects.find(p => p.id === draft) : undefined);
  }
  /** Sub-agents and copies belong to their parent chat's project, until the user moves a copy. */
  placeOf(header: {id?: string; parentSession?: string} | undefined): HubProject | undefined {
    if (!header?.id) return undefined;
    return this.projectFor(header.id) ?? (header.parentSession && !this.state.loose?.includes(header.id) ? this.projectFor(header.parentSession) : undefined);
  }
  /** The chat whose channel recall looks in first: a helper's or unmoved copy's is its parent's. */
  scopeSession(header: {id?: string; parentSession?: string; origin?: string} | undefined): string | undefined {
    const own = header?.id && header.origin !== "subagent" && (this.projectFor(header.id) || this.state.loose?.includes(header.id));
    return own ? header!.id : header?.parentSession ?? header?.id;
  }
  draft(sessionId: string, projectId: string) {
    if (!validSession(sessionId)) throw Error("Choose a conversation");
    if (!this.state.projects.some(p => p.id === projectId)) throw Error("That project no longer exists; refresh and try again");
    this.drafts.set(sessionId, projectId);
  }
  isDraft(sessionId: string) { return this.drafts.has(sessionId); }
  dropDraft(sessionId: string) { this.drafts.delete(sessionId); }
  async keepDraft(sessionId: string) {
    const projectId = this.drafts.get(sessionId);
    if (projectId) await this.change({action: "add", id: projectId, sessionId});
    this.drafts.delete(sessionId);
  }
  /** The channel of a chat whose archive is one record per day: an ongoing thread, now or before. */
  dayThreadOf(sessionId: string): string | undefined { return this.threadOf(sessionId) ?? (this.dayThread(sessionId) ? this.channelOf(sessionId) : undefined); }
  dayThread(sessionId: string) { return this.state.dayThreads?.find(d => d.sessionId === sessionId); }
  /** The channel whose thread this session is ("main" for Main's), if any. */
  threadOf(sessionId: string): string | undefined {
    if (!sessionId) return undefined;
    if (this.state.main?.threadSessionId === sessionId) return MAIN_CHANNEL;
    return this.state.projects.find(p => p.threadSessionId === sessionId)?.id;
  }
  /** The channel a session belongs to: its project's channel, or Main. */
  channelOf(sessionId: string): string { return this.projectFor(sessionId)?.id ?? MAIN_CHANNEL; }
  /** A channel and its parents, nearest first. */
  lineage(channelId: string): string[] {
    const out: string[] = [];
    for (let id: string | undefined = channelId; id && id !== MAIN_CHANNEL && !out.includes(id) && out.length < 8;) {
      out.push(id);
      id = this.state.projects.find(p => p.id === id)?.parentId;
    }
    return out.length ? out : [MAIN_CHANNEL];
  }
  /** Main's files live beside the other channels, in "<root>/Main". */
  mainFolder(): string { return join(this.root, "Main"); }
  folderOf(channelId: string): string | undefined { return channelId === MAIN_CHANNEL ? this.mainFolder() : this.state.projects.find(p => p.id === channelId)?.folder; }
  /** A channel and every sub-channel under it. */
  subtree(channelId: string): HubProject[] {
    const out: HubProject[] = [], visit = (id: string) => { for (const p of this.state.projects) if (p.parentId === id && !out.includes(p)) { out.push(p); visit(p.id); } };
    const self = this.state.projects.find(p => p.id === channelId);
    if (self) { out.push(self); visit(self.id); }
    return out;
  }
  channelName(channelId: string): string { return channelId === MAIN_CHANNEL ? "Main" : this.state.projects.find(p => p.id === channelId)?.name ?? "Main"; }

  async readNote(project: HubProject): Promise<string> {
    try { return (await readFile(join(project.folder, NOTE_FILE), "utf8")).slice(0, MAX_NOTE); }
    catch (error: any) { if (error?.code === "ENOENT") return ""; throw error; }
  }
  readNoteNow(project: HubProject): string {
    try { return readFileSync(join(project.folder, NOTE_FILE), "utf8").slice(0, MAX_NOTE); } catch { return ""; }
  }
  async writeNote(project: HubProject, content: string): Promise<void> {
    const text = cleanText(content, MAX_NOTE, "The project note");
    await mkdir(project.folder, {recursive: true});
    const target = join(project.folder, NOTE_FILE), temp = `${target}.${randomUUID()}.tmp`;
    await writeFile(temp, text, "utf8");
    await rename(temp, target);
  }

  change(command: ProjectCommand, now = Date.now()): Promise<ProjectsFile> {
    const next = this.chain.then(() => this.apply(command, now));
    this.chain = next.catch(() => {});
    return next;
  }

  private async apply(command: ProjectCommand, now: number): Promise<ProjectsFile> {
    const state = structuredClone(this.state);
    const find = (id: unknown) => {
      const project = state.projects.find(p => p.id === id);
      if (!project) throw Error("That project no longer exists; refresh and try again");
      return project;
    };
    // A project's thread that leaves its place becomes an ordinary chat.
    const release = (p: HubProject) => {
      if (!p.threadSessionId) return;
      state.dayThreads = [...(state.dayThreads ?? []).filter(d => d.sessionId !== p.threadSessionId), {sessionId: p.threadSessionId, startedAt: p.threadStartedAt ?? p.createdAt}];
      delete p.threadSessionId;
      delete p.threadStartedAt;
    };
    const takeOut = (sessionId: string) => {
      if (state.main?.threadSessionId === sessionId) throw Error("The main thread stays in its channel");
      for (const p of state.projects) {
        if (p.threadSessionId === sessionId) { release(p); p.updatedAt = now; }
        else if (p.sessionIds.includes(sessionId)) { p.sessionIds = p.sessionIds.filter(s => s !== sessionId); p.updatedAt = now; }
      }
      state.loose = state.loose?.filter(s => s !== sessionId);
    };
    switch (command?.action) {
      case "create": {
        if (state.projects.length >= 200) throw Error("You already have 200 projects; remove one first");
        const parent = command.parentId ? find(command.parentId) : undefined;
        if (parent) {
          let depth = 1;
          for (let up = parent.parentId; up && depth < 10; up = state.projects.find(p => p.id === up)?.parentId) depth++;
          if (depth >= MAX_CHANNEL_DEPTH) throw Error(`Sub-channels go at most ${MAX_CHANNEL_DEPTH} levels deep`);
        }
        const name = cleanName(command.name), base = folderName(name), home = parent?.folder ?? this.root;
        let folder = join(home, base);
        const taken = async (path: string) => path === this.mainFolder() || await exists(path);
        for (let n = 2; await taken(folder) && n < 1000; n++) folder = join(home, `${base} (${n})`);
        await mkdir(folder, {recursive: true});
        const project: HubProject = {id: randomUUID(), name, folder, instructions: cleanText(command.instructions ?? "", MAX_INSTRUCTIONS, "The instructions").trim(), sessionIds: [], createdAt: now, updatedAt: now};
        if (parent) project.parentId = parent.id;
        await this.writeNote(project, `# ${name}\n\n`);
        state.projects.unshift(project);
        break;
      }
      case "rename": { const p = find(command.id); p.name = cleanName(command.name); p.updatedAt = now; break; }
      case "instructions": { const p = find(command.id); p.instructions = cleanText(command.instructions, MAX_INSTRUCTIONS, "The instructions").trim(); p.updatedAt = now; break; }
      case "note": { const p = find(command.id); await this.writeNote(p, command.content); p.updatedAt = now; break; }
      case "remove": {
        // Sub-channels move up to the removed channel's parent; nothing is deleted.
        const p = find(command.id);
        release(p);
        state.projects = state.projects.filter(x => x !== p);
        for (const child of state.projects) if (child.parentId === p.id) { if (p.parentId) child.parentId = p.parentId; else delete child.parentId; }
        break;
      }
      case "thread": {
        if (!validSession(command.sessionId)) throw Error("Choose a conversation");
        if (command.id === MAIN_CHANNEL) {
          state.main = {...state.main, threadSessionId: command.sessionId, threadStartedAt: now};
        } else {
          const p = find(command.id);
          p.threadSessionId = command.sessionId;
          p.threadStartedAt = now;
          p.sessionIds = p.sessionIds.filter(s => s !== command.sessionId);
          p.updatedAt = now;
        }
        break;
      }
      case "add": {
        const p = find(command.id);
        if (!validSession(command.sessionId)) throw Error("Choose a conversation");
        if (p.threadSessionId === command.sessionId) break;
        takeOut(command.sessionId);
        p.sessionIds.unshift(command.sessionId);
        if (p.sessionIds.length > 5000) p.sessionIds.length = 5000;
        p.updatedAt = now;
        break;
      }
      case "detach": {
        if (!validSession(command.sessionId)) throw Error("Choose a conversation");
        takeOut(command.sessionId);
        state.loose = [command.sessionId, ...(state.loose ?? [])].slice(0, 5000);
        this.drafts.delete(command.sessionId);
        break;
      }
      case "forget": {
        if (!validSession(command.sessionId)) throw Error("Choose a conversation");
        takeOut(command.sessionId);
        break;
      }
      case "pin": { const p = find(command.id); if (command.pinned) p.pinned = true; else delete p.pinned; break; }
      case "archive": { const p = find(command.id); if (command.archived) p.archived = true; else delete p.archived; break; }
      case "order": {
        if (!Array.isArray(command.ids) || command.ids.length > 200) throw Error("Give the projects in their new order");
        const place = new Map(command.ids.map((id, n): [string, number] => [id, n]));
        state.projects.sort((a, b) => (place.get(a.id) ?? 1000) - (place.get(b.id) ?? 1000));
        break;
      }
      default: throw Error("Unknown project action");
    }
    state.revision += 1;
    await mkdir(join(this.file, ".."), {recursive: true});
    const temp = `${this.file}.${randomUUID()}.tmp`;
    await writeFile(temp, JSON.stringify(state, null, 2), "utf8");
    await rename(temp, this.file);
    this.state = state;
    return this.snapshot();
  }
}

async function exists(path: string) { try { await stat(path); return true; } catch { return false; } }

/** One place in the note changed; the rest stays as it is. */
export function editedNote(note: string, find: unknown, content: unknown): string {
  if (typeof find !== "string" || !find.trim() || typeof content !== "string") throw Error("Give find, the exact text in the note, and content, what it says now");
  const text = note.replace(/\r\n/g, "\n"), at = text.indexOf(find);
  if (at < 0) throw Error("That text is not in the note. Read the note and copy the line exactly.");
  if (text.indexOf(find, at + 1) >= 0) throw Error("That text is in the note more than once. Give more of the line.");
  // A whole line that goes away takes its line break with it.
  const whole = !content.trim() && (at === 0 || text[at - 1] === "\n") && text[at + find.length] === "\n";
  return text.slice(0, at) + (content.trim() ? content : "") + text.slice(at + find.length + (whole ? 1 : 0));
}

/** Lines of the note that share several rare words with a new entry. */
export function relatedLines(note: string, entry: string): string[] {
  const words = (text: string) => new Set(text.toLocaleLowerCase().split(/[^\p{L}\p{N}]+/u).filter(w => w.length > 3));
  const lines = note.split(/\r?\n/).map(line => line.trim()).filter(line => line.length > 12 && !line.startsWith("#")), fresh = words(entry), common = new Map<string, number>();
  const sets = lines.map(words);
  for (const set of sets) for (const word of set) common.set(word, (common.get(word) ?? 0) + 1);
  const most = Math.max(2, lines.length / 4);
  return lines.map((line, n) => ({line, score: [...sets[n]].filter(w => fresh.has(w) && common.get(w)! <= most).length}))
    .filter(x => x.score >= 2).sort((a, b) => b.score - a.score).slice(0, 4).map(x => x.line.slice(0, 300));
}

/** What a chat in a project is told about it. */
export function projectPrompt(project: HubProject, note: string): string {
  const shown = note.length > PROMPT_NOTE ? note.slice(0, PROMPT_NOTE) + "\n…(note continues; read it with hub_project_note)" : note;
  return [
    `This conversation is part of the user's project "${project.name}". Other chats in the project share its instructions and note.`,
    `Project folder on the PC: ${project.folder}. Save files you make for this project there.`,
    project.instructions ? `Project instructions from the user:\n${project.instructions}` : "",
    `Project note (shared memory for this project):\n${shown.trim() || "(empty)"}`,
    "Keep the project note current with hub_project_note when something durable changes: goals, decisions, status, open questions, next steps, key facts. The note says how things are now: when something in it is no longer true, correct that line (action edit, find and replace) or take it out, in the same step; never add a newer line beside an outdated one. Keep it organised and short. Do not record chit-chat.",
  ].filter(Boolean).join("\n\n");
}

export function installProjects(ctx: any, characters: any, root = join(homedir(), "Documents", "HUB Projects")) {
  const store = new ProjectsStore(join(characters.store.root, "..", "hub-projects", "projects.json"), root), ready = store.load();
  void ready.catch(() => {});
  characters.projects = store;
  const projectOf = (header: any): HubProject | undefined => store.placeOf(header);
  const output = {schema: {type: "object"}, render: (_a: any, v: any) => [{type: "text", text: JSON.stringify(v)}]};
  // Prompt sections are synchronous; the note is a small local file the user
  // may also edit on the PC, so it is read fresh each time.
  const offPrompt = ctx.systemPrompt.section({name: "hub:project", order: 89, text: (context: any) => {
    const scope = context.scope, id = scope?.id;
    if (typeof id !== "string" || id.startsWith("hub-")) return "";
    const project = projectOf(scope?.session?.header ?? {id});
    const thread = store.threadOf(id), parts = [project ? projectPrompt(project, store.readNoteNow(project)) : ""];
    if (thread) parts.push(threadPrompt(store.channelName(thread), store.folderOf(thread) ?? "", readThreadState(store, thread), Date.now(), thread !== MAIN_CHANNEL));
    return parts.filter(Boolean).join("\n\n");
  }});
  const offThreadState = ctx.tools.register({
    name: "hub_thread_state",
    description: `Read or replace this channel thread's state note: a few short lines on the current focus, open items and recent decisions, always shown to the thread. Replace it with the complete, current note (under ${MAX_THREAD_STATE} characters) when the focus changes, an item opens or closes, or something is decided. Only works in a channel's thread.`,
    parameters: {type: "object", properties: {action: {enum: ["read", "replace"]}, content: {type: "string"}}, required: ["action"], additionalProperties: false},
    output,
    async execute(args: any, exec: any) {
      if (!exec.agent) throw Error("This tool needs an active conversation");
      await ready;
      const header = exec.agent.session.header, thread = store.threadOf(header.id) ?? (header.origin === "subagent" && header.parentSession ? store.threadOf(header.parentSession) : undefined);
      if (!thread) throw Error("This conversation is not a channel's thread.");
      if (args.action === "read") return {channel: store.channelName(thread), state: readThreadState(store, thread)};
      if (typeof args.content !== "string") throw Error("Give the new thread state");
      await writeThreadState(store, thread, args.content.trim() + "\n");
      return {saved: true, channel: store.channelName(thread), characters: args.content.trim().length};
    },
  });
  const controller = () => characters.host?.sessionController ?? ctx.sessionController;
  const openThread = createThreadOpener(store, controller);
  characters.openThread = openThread;
  const delivery = createBackgroundDelivery(store, {
    async agent(sessionId) { const found = await controller()?.resolveAgent?.(sessionId); return found?.agent ?? ctx.agents?.get?.(sessionId); },
    message: text => createUserMessage({source: {kind: "plugin", plugin: BACKGROUND_RESULT_PLUGIN}, content: [{type: "text", text}]}),
    async past(sessionId) {
      const query = ctx.get?.("sessionQuery") ?? ctx.sessionQuery; if (!query?.observeSession) return;
      const observation = await query.observeSession(sessionId, {signal: AbortSignal.timeout(15_000), projectionMode: "none"});
      try { const live = ctx.agents?.get?.(sessionId); return {events: [...observation.events], running: !!live && live.status !== "idle"}; } finally { observation[Symbol.dispose](); }
    },
  });
  const startThread = createThreadStarter(store, {controller, openThread, track: (id, thread, brief) => delivery.track(id, thread, brief, false, true), pending: id => delivery.pending(id)});
  const recovery = setTimeout(() => { void ready.then(() => delivery.recover()).catch(() => {}); }, 20_000); recovery.unref?.();
  // A thread answering a background result explains it; it starts no tools.
  const offGuard = ctx.tools.guard?.((exec: any) => exec.name !== RESULTS_TOOL && exec.name !== VISUAL_TOOL && isBackgroundResultTurn(exec.agent) ? "This is a background result. Explain it to the user; do not start tools or new work." : undefined) ?? (() => {});
  const offFinished = ctx.on?.("session/event", (session: any, event: any) => {
    if (event?.type === "turn/end" && delivery.pending(session?.header?.id)) void delivery.finished(session.header.id, session.snapshotEvents()).catch(() => {});
  }, {global: true}) ?? (() => {});
  const offTool = ctx.tools.register({
    name: "hub_project_note",
    description: "Read or update the shared note of the project this conversation belongs to. Use edit to correct a line that is no longer true: find is its exact text in the note, content what it says now (empty takes it out). Use append only for something the note does not mention yet, as a short dated entry; the answer names lines about the same thing, which you then correct. Use replace with the complete, reorganised note (Markdown, under 20000 characters). Only works in a chat that is part of a project.",
    parameters: {type: "object", properties: {action: {enum: ["read", "edit", "append", "replace"]}, find: {type: "string"}, content: {type: "string"}}, required: ["action"], additionalProperties: false},
    output,
    async execute(args: any, exec: any) {
      if (!exec.agent) throw Error("This tool needs an active conversation");
      await ready;
      const project = projectOf(exec.agent.session.header);
      if (!project) throw Error("This conversation is not part of a project. The user can add it to one from the chat list.");
      const note = await store.readNote(project);
      if (args.action === "read") return {project: project.name, folder: project.folder, note};
      if (args.action === "edit") {
        const next = editedNote(note, args.find, args.content);
        if (next.length > MAX_NOTE) throw Error(`The note would be ${next.length} characters; rewrite it shorter (limit ${MAX_NOTE}) with replace`);
        await store.change({action: "note", id: project.id, content: next});
        return {saved: true, project: project.name, characters: next.length};
      }
      if (typeof args.content !== "string" || !args.content.trim()) throw Error("Give the note content");
      const related = args.action === "append" ? relatedLines(note, args.content) : [];
      const next = args.action === "replace" ? args.content : `${note.replace(/\s+$/, "")}\n\n- ${new Date().toISOString().slice(0, 10)}: ${args.content.trim()}\n`;
      if (next.length > MAX_NOTE) throw Error(`The note would be ${next.length} characters; rewrite it shorter (limit ${MAX_NOTE}) with replace`);
      await store.change({action: "note", id: project.id, content: next});
      return {saved: true, project: project.name, characters: next.length, ...(related.length ? {check: related, notice: "These lines are about the same thing. Correct or take out any that is no longer true, with edit."} : {})};
    },
  });
  const threads = installThreads(ctx, characters, store, ready, id => delivery.pending(id)?.mine === true);
  characters.threadList = () => threads.list();
  const chatTools = installChatTools(ctx, characters, store, ready, projectOf, output, threads, delivery);
  const offWork = installProjectWork(ctx, characters, store, threads, ready);
  const offFiles = ctx.webServer.register({kind: "exact", path: "/api/hub/channel-files", handler: channelFilesHandler(ctx, store, ready)});
  const offRoute = ctx.webServer.register({kind: "exact", path: "/api/hub/projects", async handler(req: IncomingMessage, res: ServerResponse) {
    const send = (code: number, data: unknown) => { res.writeHead(code, {"content-type": "application/json", "cache-control": "no-store", "x-content-type-options": "nosniff"}); res.end(JSON.stringify(data)); };
    const rejected = ctx.connection.requestRejection(req);
    if (rejected || req.headers["sec-fetch-site"] === "cross-site" || req.headers["x-hub-projects"] !== "1") { send(rejected ?? 403, {error: "unauthorized"}); return; }
    try {
      await ready;
      if (req.method === "POST") {
        if (!req.headers["content-type"]?.startsWith("application/json")) { send(415, {error: "json-required"}); return; }
        const chunks: Buffer[] = []; let size = 0;
        for await (const chunk of req) { size += chunk.length; if (size > 64_000) throw Error("Project edit is too large"); chunks.push(chunk); }
        const command = JSON.parse(Buffer.concat(chunks).toString("utf8"));
        // Threads are opened by HUB itself; the phone only asks for one.
        if (command?.action === "thread" || command?.action === "forget") throw Error("Unknown project action");
        if (command?.action === "startThread") {
          const threadSessionId = await startThread(command), snapshot = store.snapshot();
          send(200, {revision: snapshot.revision, main: snapshot.main ?? {}, threadSessionId, projects: await Promise.all(snapshot.projects.map(async p => ({...p, note: await store.readNote(p).catch(() => "")})))});
          return;
        }
        if (command?.action === "openThread") {
          const threadSessionId = await openThread(String(command.id ?? ""));
          const snapshot = store.snapshot();
          send(200, {revision: snapshot.revision, main: snapshot.main ?? {}, threadSessionId, projects: await Promise.all(snapshot.projects.map(async p => ({...p, note: await store.readNote(p).catch(() => "")})))});
          return;
        }
        // An unused new thread leaves nothing in the project.
        if (command?.action === "add" && threads.isBlank(command.sessionId)) store.draft(command.sessionId, command.id);
        else await store.change(command);
      } else if (req.method !== "GET") { send(405, {error: "method-not-allowed"}); return; }
      const snapshot = store.snapshot();
      send(200, {revision: snapshot.revision, main: snapshot.main ?? {}, projects: await Promise.all(snapshot.projects.map(async p => ({...p, note: await store.readNote(p).catch(() => "")})))});
    } catch (error) { send(409, {error: "project-operation-failed", detail: (error as Error).message.slice(0, 300)}); }
  }});
  return async () => { clearTimeout(recovery); offRoute(); offFiles(); offWork(); offTool(); offThreadState(); offGuard(); offFinished(); chatTools(); threads.dispose(); offPrompt(); await ready.catch(() => {}); await threads.marks.settled(); };
}

/** True when this turn answers the user, not a tool or automation. Notes that
 * HUB adds to the user's message, such as recalled memory, do not change that. */
export function userAskedNow(agent: any): boolean {
  const events = agent?.session?.snapshotEvents?.() ?? [];
  for (let i = events.length - 1; i >= 0; i--) {
    const event = events[i];
    if (event.type === "turn/end") return false;
    if (event.type === "user/message" && event.data?.source?.kind === "user") return !event.data?.source?.rpcId?.startsWith("hub-quota-resume-");
  }
  return false;
}

const WORK_NOTE = "(Work handed out by the main chat of this project. Do it completely and end with a short report of the result: what you made or found and anything still open. The report is passed back to that chat.)";

/** A thread the user starts on a project's page. It works like one the main
 * chat hands out: it starts at once and its result comes back there. The phone
 * names the session, so asking twice after a lost answer starts one thread. */
export function createThreadStarter(store: ProjectsStore, ports: {controller(): any; openThread(id: string): Promise<string>; track(sessionId: string, thread: string, brief: string): void; pending?(sessionId: string): unknown}) {
  const starting = new Map<string, Promise<void>>();
  return async (command: any): Promise<string> => {
    const sessionId = String(command?.sessionId ?? ""), projectId = String(command?.id ?? "");
    if (!/^session-[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(sessionId)) throw Error("Invalid thread");
    if (!store.snapshot().projects.some(p => p.id === projectId)) throw Error("That project no longer exists; refresh and try again");
    const brief = cleanText(command.message, 12_000, "The task").trim();
    if (!brief) throw Error("Say what the thread should do");
    let work = starting.get(sessionId);
    if (!work && store.projectFor(sessionId)) return sessionId;
    if (!work) {
      work = (async () => {
        const sessions = ports.controller();
        if (!sessions?.create || !sessions?.prompt) throw Error("This HUB cannot start threads");
        const lead = await ports.openThread(projectId), created = await sessions.create({sessionId});
        if (created?.sessionId !== sessionId) throw Error("HUB could not open the thread");
        await store.change({action: "add", id: projectId, sessionId});
        if (!ports.pending?.(sessionId)) ports.track(sessionId, lead, brief);
        try { await sessions.prompt({requestId: sessionId.slice(8), sessionId, mode: "queue", content: [{type: "text", text: `${WORK_NOTE}\n\n${brief}`}]}, AbortSignal.timeout(30_000)); }
        // Not started: asking again with the same id tries again.
        catch (error) { await store.change({action: "detach", sessionId}).catch(() => {}); throw error; }
      })();
      starting.set(sessionId, work);
      void work.finally(() => starting.delete(sessionId)).catch(() => {});
    }
    await work;
    return sessionId;
  };
}

/** Find a project by id or (case-insensitive) name. */
export function findProject(projects: HubProject[], ref: unknown): HubProject | undefined {
  if (typeof ref !== "string" || !ref.trim()) return undefined;
  const key = ref.trim().toLocaleLowerCase();
  return projects.find(p => p.id === ref) ?? projects.find(p => p.name.toLocaleLowerCase() === key);
}

/**
 * Lets a chat open new chats and organise projects for the user. These act
 * only on the user's own request in the current turn, from a top-level chat.
 */
function installChatTools(ctx: any, characters: any, store: ProjectsStore, ready: Promise<void>, projectOf: (header: any) => HubProject | undefined, output: any, threads: Threads, delivery?: {track(sessionId: string, thread: string, brief: string, busy?: boolean): void; pending(sessionId: string): unknown}) {
  const controller = () => characters.host?.sessionController ?? ctx.sessionController;
  const topLevel = (exec: any) => {
    const header = exec.agent?.session?.header;
    if (!header || header.origin === "subagent" || typeof header.id !== "string" || header.id.startsWith("hub-")) throw Error("Only a chat with the user can do this.");
    if (!userAskedNow(exec.agent)) throw Error("Do this only when the user asks for it in this conversation.");
    return header;
  };
  const opened = new Map<string, number>();
  const offNew = ctx.tools.register({
    name: "hub_new_chat",
    description: "From the main chat or a project's main chat: start a piece of work in its own thread; its result comes back here. From any other chat: open a new, separate chat, only when the user asks for one. message is the whole brief, because the new thread cannot see this chat. title: 2 to 6 words in the user's language, what it is about. thread: the sessionId of an earlier thread of this project, to change or continue that work instead of starting anew. project: a name or id to put it in, \"same\" (default) or \"none\". It starts at once; do not do its work here too.",
    parameters: {type: "object", properties: {message: {type: "string"}, title: {type: "string"}, thread: {type: "string"}, project: {type: "string"}}, required: ["message"], additionalProperties: false},
    // The phone shows work that was handed out as a card with its state.
    output: {...output, presentationMeta: (_a: any, v: any) => v?.background ? {kind: "hub-thread", sessionId: v.sessionId, ...(v.title ? {title: v.title} : {})} : undefined},
    async execute(args: any, exec: any) {
      const header = topLevel(exec);
      const brief = cleanText(args.message, 12_000, "The message").trim();
      if (!brief) throw Error("Write the first message for the new chat");
      const turnKey = `${header.id}:${(exec.agent.session.snapshotEvents?.() ?? []).filter((e: any) => e.type === "user/message").length}`;
      const count = (opened.get(turnKey) ?? 0) + 1;
      if (count > 3) throw Error("At most three new chats per request");
      await ready;
      // Work that was handed out is done where it is, never handed on.
      if (delivery?.pending(header.id)) throw Error("This thread is the work itself. Do it here and end with your result.");
      const title = typeof args.title === "string" ? args.title.replace(/[\u0000-\u001f\s]+/g, " ").trim().slice(0, 80) : "";
      const lead = store.threadOf(header.id) !== undefined, workNote = WORK_NOTE;
      const earlier = typeof args.thread === "string" ? args.thread.trim() : "";
      if (earlier) {
        if (!lead) throw Error("Only a project's main chat can continue its threads.");
        const known = (await threads.list()).threads.find(t => t.sessionId === earlier);
        if (!known || earlier === header.id || store.threadOf(earlier) !== undefined || store.channelOf(earlier) !== store.threadOf(header.id)) throw Error("No such thread in this project. Leave thread out to start a new one.");
        const sessions = controller();
        if (!sessions?.prompt) throw Error("This HUB cannot continue threads from a conversation.");
        opened.set(turnKey, count);
        delivery?.track(earlier, header.id, brief, known.state === "working");
        await sessions.prompt({requestId: randomUUID(), sessionId: earlier, mode: "queue", content: [{type: "text", text: `${workNote}\n\n${brief}`}]}, AbortSignal.timeout(30_000));
        return {started: true, background: true, continued: true, sessionId: earlier, title: known.title, notice: "It goes on in its thread; its result comes back here."};
      }
      const ref = typeof args.project === "string" ? args.project.trim() : "same";
      const target = ref.toLowerCase() === "none" ? undefined : ref.toLowerCase() === "same" || !ref ? projectOf(header) : findProject(store.snapshot().projects, ref);
      if (ref && !["same", "none"].includes(ref.toLowerCase()) && !target) throw Error(`No project called "${ref}". Use hub_projects list, or create it first.`);
      const sessions = controller();
      if (!sessions?.create || !sessions?.prompt) throw Error("This HUB cannot open chats from a conversation.");
      const sessionId = "session-" + randomUUID();
      const created = await sessions.create({sessionId});
      if (created?.sessionId !== sessionId) throw Error("HUB could not open the chat");
      opened.set(turnKey, count);
      if (target) await store.change({action: "add", id: target.id, sessionId});
      // From a channel's thread this is background work: its result comes back here.
      const fromThread = store.threadOf(header.id) !== undefined;
      if (fromThread) delivery?.track(sessionId, header.id, brief);
      // A name from the start: the list and the chat show what is being worked on.
      if (title) await sessions.rename?.({sessionId, title})?.catch?.(() => {});
      await sessions.prompt({requestId: randomUUID(), sessionId, mode: "queue", content: [{type: "text", text: fromThread ? `${workNote}\n\n${brief}` : `(Opened by HUB from another chat at your request.)\n\n${brief}`}]}, AbortSignal.timeout(30_000));
      return fromThread ? {started: true, background: true, sessionId, ...(title ? {title} : {}), project: target?.name ?? null, notice: "Running in its own thread; its result comes back here."} : {opened: true, sessionId, ...(title ? {title} : {}), project: target?.name ?? null};
    },
  });
  // "We talked about this before": find that chat and send the user back to it
  // instead of starting over. Read-only; opening only shows a button in the chat.
  const offFind = ctx.tools.register({
    name: "hub_find_chat",
    description: "Find an earlier chat when the user refers to something you talked about before (\"we discussed X\", \"that chat about Y\", \"continue where we left off\"). query searches chat titles and the saved chat archive and returns up to 5 matches, newest first. When one clearly matches (or the user picks one), call again with open set to its sessionId and title set to its title: the chat then shows a button that takes the user back to that chat so the conversation continues there. You can also read it with hub_knowledge_read using its archiveId to pick up the details. Do not open a chat the user did not mean.",
    parameters: {type: "object", properties: {query: {type: "string"}, open: {type: "string"}, title: {type: "string"}}, additionalProperties: false},
    output,
    async execute(args: any, exec: any) {
      const header = exec.agent?.session?.header;
      if (!header || header.origin === "subagent" || typeof header.id !== "string" || header.id.startsWith("hub-")) throw Error("Only a chat with the user can do this.");
      const sessions = controller();
      if (!sessions?.list) throw Error("This HUB cannot list chats.");
      const {items} = await sessions.list({}, AbortSignal.timeout(15_000));
      const chats = items.filter((s: any) => !s.blank && s.origin !== "subagent" && typeof s.sessionId === "string" && !s.sessionId.startsWith("hub-") && s.sessionId !== header.id)
        .map((s: any) => ({sessionId: s.sessionId as string, title: typeof s.projections?.values?.title === "string" && s.projections.values.title.trim() ? String(s.projections.values.title).slice(0, 200) : "Untitled conversation", updatedAt: Number(s.updatedAt) || 0}));
      if (typeof args.open === "string" && args.open.trim()) {
        const chat = chats.find((c: any) => c.sessionId === args.open.trim());
        if (!chat) throw Error("No such chat; search first and use a returned sessionId.");
        return {open: true, sessionId: chat.sessionId, title: chat.title, notice: "The user now sees a button that opens this chat. Tell them in one line."};
      }
      const query: string = typeof args.query === "string" ? args.query.trim().slice(0, 300) : "";
      if (!query) throw Error("Say what the earlier chat was about.");
      const words = query.toLocaleLowerCase().split(/[^\p{L}\p{N}]+/u).filter(w => w.length > 2);
      const score = new Map<string, number>();
      for (const chat of chats) {
        const title = chat.title.toLocaleLowerCase(), hits = words.filter(w => title.includes(w)).length;
        if (hits) score.set(chat.sessionId, hits * 2);
      }
      // The archive knows what was said, not only the title.
      const archiveOf = new Map<string, string>(chats.map((c: any): [string, string] => ["conversation-" + createHash("sha256").update("hub:" + c.sessionId).digest("hex").slice(0, 32), c.sessionId]));
      try {
        const result = await exec.agent.ctx.tools.execute({agent: exec.agent, name: "hub_knowledge_search", arguments: {query}, callId: `${exec.callId ?? "find"}:archive`, signal: exec.signal ?? AbortSignal.timeout(15_000)});
        const text = (result.content ?? []).filter((b: any) => b.type === "text").map((b: any) => b.text).join("\n");
        const parsed = text ? JSON.parse(text) : [];
        const records: any[] = Array.isArray(parsed) ? parsed : parsed.records ?? [];
        records.forEach((r: any, i: number) => {
          const session = archiveOf.get(r?.id);
          if (session) score.set(session, (score.get(session) ?? 0) + Math.max(1, 5 - i));
        });
      } catch {}
      const matches = chats.filter((c: any) => score.has(c.sessionId))
        .sort((a: any, b: any) => score.get(b.sessionId)! - score.get(a.sessionId)! || b.updatedAt - a.updatedAt).slice(0, 5)
        .map((c: any) => ({sessionId: c.sessionId, title: c.title, updated: new Date(c.updatedAt).toISOString().slice(0, 10),
          archiveId: "conversation-" + createHash("sha256").update("hub:" + c.sessionId).digest("hex").slice(0, 32)}));
      return {matches, notice: matches.length ? "Open the one the user means with open and title." : "No earlier chat matched; ask the user for another detail."};
    },
  });
  const offManage = ctx.tools.register({
    name: "hub_chat_manage",
    description: "Manage a chat when the user asks: rename, archive (hides it, keeps everything), restore, pin, unpin, read, unread, copy (continue in a copy; the original stays), stop. sessionId comes from hub_find_chat; leave it out for this chat. HUB has no permanent delete: when the user says delete, ask once whether archiving is fine.",
    parameters: {type: "object", properties: {action: {enum: ["rename", "archive", "restore", "pin", "unpin", "read", "unread", "copy", "stop"]}, sessionId: {type: "string"}, title: {type: "string", description: "The new name, for rename or copy."}}, required: ["action"], additionalProperties: false},
    output,
    async execute(args: any, exec: any) {
      const header = topLevel(exec), id = typeof args.sessionId === "string" && args.sessionId.trim() ? args.sessionId.trim() : header.id;
      const before = (await threads.list()).threads.find(t => t.sessionId === id);
      if (!before) throw Error("No such chat; find it with hub_find_chat first.");
      if (args.action === "stop" && id === header.id) throw Error("This chat is answering now; the user can stop it with the stop button.");
      const {title} = before, act = (command: any) => threads.act({sessionId: id, ...command});
      switch (args.action) {
        case "rename": await act({action: "rename", title: args.title}); return {renamed: true, sessionId: id, from: title, to: args.title};
        case "archive": await act({action: "archive", archived: true}); return {archived: true, sessionId: id, title, notice: "Everything is kept; restore brings it back."};
        case "restore": await act({action: "archive", archived: false}); return {restored: true, sessionId: id, title};
        case "pin": case "unpin": await act({action: "pin", pinned: args.action === "pin"}); return {pinned: args.action === "pin", sessionId: id, title};
        case "read": case "unread": await act({action: "unread", unread: args.action === "unread"}); return {unread: args.action === "unread", sessionId: id, title};
        case "copy": { const made = await act({action: "copy", ...(args.title ? {title: args.title} : {})}); return {copied: true, sessionId: made.sessionId, from: id}; }
        case "stop": await act({action: "stop"}); return {stopped: true, sessionId: id, title};
        default: throw Error("Unknown action");
      }
    },
  });
  const offProjects = ctx.tools.register({
    name: "hub_projects",
    description: "Organise the user's projects (named groups of chats with shared instructions and a note), when the user asks. Actions: list; create (name, optional instructions; add_this_chat to put this chat in it); add (project, optional sessionId — default this chat — moves the chat into the project); detach (optional sessionId, default this chat — takes it out of its project); rename (project, name); instructions (project, instructions — replaces them); pin, unpin, archive, restore (project). A project can hold many chats. project is a name or id. Removing a whole project is left to the user in the app.",
    parameters: {type: "object", properties: {action: {enum: ["list", "create", "add", "detach", "rename", "instructions", "pin", "unpin", "archive", "restore"]}, project: {type: "string"}, name: {type: "string"}, instructions: {type: "string"}, sessionId: {type: "string"}, add_this_chat: {type: "boolean"}}, required: ["action"], additionalProperties: false},
    output,
    async execute(args: any, exec: any) {
      await ready;
      const summary = () => store.snapshot().projects.map(p => ({id: p.id, name: p.name, chats: p.sessionIds.length + (p.threadSessionId ? 1 : 0), ...(p.pinned ? {pinned: true} : {}), ...(p.archived ? {archived: true} : {}), instructions: p.instructions.slice(0, 300)}));
      if (args.action === "list") return {projects: summary(), thisChatProject: exec.agent ? projectOf(exec.agent.session.header)?.name ?? null : null};
      const header = topLevel(exec);
      const need = () => { const p = findProject(store.snapshot().projects, args.project); if (!p) throw Error(`No project called "${args.project ?? ""}". Use list to see them.`); return p; };
      const session = typeof args.sessionId === "string" && args.sessionId ? args.sessionId : header.id;
      switch (args.action) {
        case "create": {
          const after = await store.change({action: "create", name: args.name ?? args.project, instructions: args.instructions});
          const project = after.projects[0];
          if (args.add_this_chat) await store.change({action: "add", id: project.id, sessionId: header.id});
          return {created: true, project: project.name, folder: project.folder, thisChatAdded: !!args.add_this_chat};
        }
        case "add": { const p = need(); await store.change({action: "add", id: p.id, sessionId: session}); return {added: true, project: p.name, sessionId: session}; }
        case "detach": { const was = store.projectFor(session); await store.change({action: "detach", sessionId: session}); return {detached: !!was, project: was?.name ?? null}; }
        case "rename": { const p = need(); await store.change({action: "rename", id: p.id, name: args.name}); return {renamed: true, from: p.name, to: cleanName(args.name)}; }
        case "pin": case "unpin": { const p = need(); await store.change({action: "pin", id: p.id, pinned: args.action === "pin"}); return {saved: true, project: p.name, pinned: args.action === "pin"}; }
        case "archive": case "restore": { const p = need(); await store.change({action: "archive", id: p.id, archived: args.action === "archive"}); return {saved: true, project: p.name, archived: args.action === "archive"}; }
        case "instructions": { const p = need(); await store.change({action: "instructions", id: p.id, instructions: args.instructions ?? ""}); return {saved: true, project: p.name}; }
        default: throw Error("Unknown action");
      }
    },
  });
  return () => { offNew(); offFind(); offManage(); offProjects(); };
}
