/**
 * Everything a project holds, for its page on the phone: what was made in it
 * (apps, 3D models, files) and what was found online. Nothing here is a second
 * record: it is read from the apps, models, folder and chats themselves.
 */
import type { IncomingMessage, ServerResponse } from "node:http";
import { listChannelFiles } from "./channels.ts";
import { listedBuilds } from "./builds.ts";
import type { ProjectsStore } from "./projects.ts";
import type { Threads } from "./threads.ts";

export interface ProjectMade { id: string; kind: "app" | "model" | "file"; title: string; at: number; sessionId?: string; path?: string; channelId?: string; bytes?: number; version?: number; icon?: string; color?: string }
export interface ProjectFind { title: string; url: string; site: string; at: number; sessionId: string; image?: string; price?: string }
export interface ProjectWork { made: ProjectMade[]; found: ProjectFind[]; files: number }

const CHATS = 40, MADE = 100, FOUND = 80, PER_CHAT = 60;
const text = (value: unknown, max: number) => typeof value === "string" ? value.replace(/\s+/g, " ").trim().slice(0, max) : "";
const web = (value: unknown) => typeof value === "string" && value.length <= 2000 && /^https?:\/\//i.test(value) ? value : undefined;

/** Pages a chat read and things it put on cards, newest first. Plain search
 * hits are left out: nobody opened those. */
export function foundOnline(events: readonly any[], sessionId: string): ProjectFind[] {
  const found = new Map<string, ProjectFind>();
  for (const event of events) {
    const meta = event?.type === "tool/result" && !event.data?.error ? event.data?.meta : undefined;
    const cards = meta?.kind === "hub-results" && Array.isArray(meta.items), pages = meta?.kind === "hub-research" && meta.search !== true && Array.isArray(meta.sources);
    if (!cards && !pages) continue;
    for (const item of cards ? meta.items : meta.sources) {
      const url = web(item?.url), title = text(cards ? item?.name : item?.title, 160);
      if (!url) continue;
      const before = found.get(url), image = cards ? web(item.image) : before?.image, price = cards ? text(item.price, 30) : before?.price;
      found.delete(url);
      found.set(url, { title: (cards ? title : before?.image ? before.title : title) || text(item.site, 80) || url, url, site: text(item.site, 80), at: Number(event.time) || 0, sessionId, ...(image ? { image } : {}), ...(price ? { price } : {}) });
    }
  }
  return [...found.values()].reverse().slice(0, PER_CHAT);
}

export interface ProjectWorkPorts {
  apps(): { id: string; title: string; updatedAt: number; sourceSessionId?: string; icon?: string; color?: string }[];
  builds(): { id: string; title: string; updatedAt: number; sessionId?: string; current?: number }[];
  events(sessionId: string): Promise<readonly any[] | undefined>;
}

export function createProjectWork(store: ProjectsStore, threads: Pick<Threads, "list">, ports: ProjectWorkPorts) {
  // A closed chat does not change: it is read once.
  const read = new Map<string, { at: number; found: ProjectFind[] }>();
  return async (projectId: string): Promise<ProjectWork> => {
    const family = new Set(store.subtree(projectId).map(p => p.id));
    if (!family.size) throw Error("That project no longer exists; refresh and try again");
    const chats = (await threads.list()).threads.filter(t => t.projectId && family.has(t.projectId)), ids = new Set(chats.map(t => t.sessionId));
    const found: ProjectFind[] = [];
    for (const chat of chats.slice(0, CHATS)) {
      let known = read.get(chat.sessionId);
      if (!known || known.at !== chat.updatedAt || chat.state === "working") {
        const events = await ports.events(chat.sessionId).catch(() => undefined);
        if (events) {
          read.delete(chat.sessionId);
          read.set(chat.sessionId, known = { at: chat.updatedAt, found: foundOnline(events, chat.sessionId) });
          if (read.size > 400) read.delete(read.keys().next().value!);
        }
      }
      if (known) found.push(...known.found);
    }
    const seen = new Set<string>(), files = await listChannelFiles(store, projectId);
    const made: ProjectMade[] = [
      ...ports.apps().filter(a => a.sourceSessionId && ids.has(a.sourceSessionId)).map(a => ({ id: a.id, kind: "app" as const, title: a.title, at: a.updatedAt, sessionId: a.sourceSessionId, icon: a.icon, color: a.color })),
      ...ports.builds().filter(b => b.sessionId && ids.has(b.sessionId)).map(b => ({ id: b.id, kind: "model" as const, title: b.title, at: b.updatedAt, sessionId: b.sessionId, version: b.current })),
      // What the user attached is a file of the project, but not made here.
      ...files.filter(f => !/(^|\/)Attachments\//.test(f.path)).map(f => ({ id: `${f.channelId}/${f.path}`, kind: "file" as const, title: f.name, at: f.modifiedAt, path: f.path, channelId: projectId, bytes: f.bytes })),
    ];
    return {
      made: made.sort((a, b) => b.at - a.at).slice(0, MADE),
      found: found.sort((a, b) => b.at - a.at).filter(f => !seen.has(f.url) && !!seen.add(f.url)).slice(0, FOUND),
      files: files.length,
    };
  };
}

/** Read-only, for the phone. */
export function installProjectWork(ctx: any, characters: any, store: ProjectsStore, threads: Threads, ready: Promise<void>): () => void {
  const work = createProjectWork(store, threads, {
    apps: () => characters.apps?.list?.() ?? [],
    builds: listedBuilds,
    async events(id) {
      const live = ctx.agents?.get?.(id)?.session?.snapshotEvents?.();
      if (live) return live;
      const query = ctx.get?.("sessionQuery") ?? ctx.sessionQuery;
      if (!query?.observeSession) return undefined;
      const seen = await query.observeSession(id, { signal: AbortSignal.timeout(15_000), projectionMode: "none" });
      try { return [...seen.events]; } finally { seen[Symbol.dispose]?.(); }
    },
  });
  return ctx.webServer.register({ kind: "exact", path: "/api/hub/project-work", async handler(req: IncomingMessage, res: ServerResponse) {
    const send = (code: number, data: unknown) => { res.writeHead(code, { "content-type": "application/json", "cache-control": "no-store", "x-content-type-options": "nosniff" }); res.end(JSON.stringify(data)); };
    const rejected = ctx.connection.requestRejection(req);
    if (rejected || req.headers["sec-fetch-site"] === "cross-site" || req.headers["x-hub-projects"] !== "1") { send(rejected ?? 403, { error: "unauthorized" }); return; }
    if (req.method !== "GET") { send(405, { error: "read-only" }); return; }
    try { await ready; send(200, await work(String(req.headers["x-hub-channel"] ?? ""))); }
    catch (error) { send(409, { error: "project-work-failed", detail: (error as Error).message.slice(0, 300) }); }
  } });
}