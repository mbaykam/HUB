/**
 * Everything that waits for the user, from all projects, chats and jobs, in one
 * list for the phone. It keeps nothing of its own: an entry goes away when the
 * question is answered, the draft sent or put aside, or the job runs again.
 */
import type { IncomingMessage, ServerResponse } from "node:http";
import { plainFailure } from "./job-failure.ts";
import { undecided } from "./job-scripts.ts";
import type { ThreadRow } from "./threads.ts";

export interface NeedsYou {
  id: string;
  /** question: a chat asks something; approval: a goal wants a yes; mail: a
   * written email waits to be sent; job: a scheduled job keeps failing;
   * script: a job wants to run a program on the PC for the first time. */
  kind: "question" | "approval" | "mail" | "job" | "script";
  title: string; detail: string; at: number;
  project?: string; sessionId?: string; goalId?: string; approvalId?: string; revision?: number; jobId?: string; path?: string;
}

const DAY = 86_400_000, LIMIT = 40;
const line = (value: unknown, max: number) => typeof value === "string" ? value.replace(/\s+/g, " ").trim().slice(0, max) : "";

export interface NeedsYouSources {
  threads: readonly ThreadRow[];
  projects: readonly { id: string; name: string; archived?: boolean }[];
  goals: readonly any[];
  drafts: readonly { id: string; sessionId: string; to: string; subject: string; createdAt: number; dismissed: boolean }[];
  jobs: readonly any[];
}

export function needsYou(from: NeedsYouSources, now = Date.now()): NeedsYou[] {
  const project = new Map(from.projects.map(p => [p.id, p])), rows = new Map(from.threads.map(t => [t.sessionId, t])), out: NeedsYou[] = [];
  const place = (sessionId: string | undefined) => { const id = sessionId && rows.get(sessionId)?.projectId; const name = id && project.get(id)?.name; return name ? { project: name } : {}; };
  for (const t of from.threads) if (t.state === "waiting" && !t.archived && !(t.projectId && project.get(t.projectId)?.archived))
    out.push({ id: `chat:${t.sessionId}`, kind: "question", title: line(t.title, 160), detail: t.lineRole === "assistant" ? line(t.line, 240) : "", at: t.updatedAt, sessionId: t.sessionId, ...place(t.sessionId) });
  for (const g of from.goals) {
    const asked = g?.approvals?.find?.((a: any) => a.status === "pending" && a.revision === g.revision);
    if (!asked || g.state === "cancelled") continue;
    const sessionId = g.cycles?.at?.(-1)?.sessionId;
    out.push({ id: `goal:${g.id}:${asked.id}`, kind: "approval", title: line(g.title, 160), detail: line(asked.description, 300), at: Number(asked.at) || now, goalId: g.id, approvalId: asked.id, revision: g.revision, ...(sessionId ? { sessionId } : {}) });
  }
  // A draft nobody touched for two weeks is no longer waiting.
  for (const d of from.drafts) if (!d.dismissed && now - d.createdAt < 14 * DAY)
    out.push({ id: `mail:${d.id}`, kind: "mail", title: line(d.subject, 160) || "Email", detail: line(d.to, 200), at: d.createdAt, sessionId: d.sessionId, ...place(d.sessionId) });
  for (const j of from.jobs) {
    if (!j || j.goalId || j.kind === "reminder") continue;
    if (j.state === "active") for (const s of undecided(j.scripts))
      out.push({ id: `script:${j.id}:${s.path}`, kind: "script", title: line(j.title, 160), detail: line(s.path, 300), at: Number(j.updatedAt) || now, jobId: j.id, path: s.path, ...place(j.sourceSessionId) });
    // Paused by HUB after many failures, not by the user.
    const stopped = j.state === "paused" && j.failures > 0;
    if (j.state !== "active" && !stopped) continue;
    const ended = (j.runs ?? []).filter((r: any) => r.status !== "running"), last = ended.at(-1);
    // Once can be chance; a job that failed twice in a row, or only ran once and failed, needs a look.
    if (last?.status !== "failed" || !stopped && ended.length > 1 && ended.at(-2)?.status !== "failed") continue;
    out.push({ id: `job:${j.id}`, kind: "job", title: line(j.title, 160), detail: line(plainFailure(j.lastError ?? last.error), 240), at: Number(last.at) || now, jobId: j.id, ...place(j.sourceSessionId) });
  }
  return out.sort((a, b) => b.at - a.at).slice(0, LIMIT);
}

/** Read-only, for the phone. One source that cannot be read does not hide the others. */
export function installNeedsYou(ctx: any, characters: any): () => void {
  return ctx.webServer.register({ kind: "exact", path: "/api/hub/needs-you", async handler(req: IncomingMessage, res: ServerResponse) {
    const send = (code: number, data: unknown) => { res.writeHead(code, { "content-type": "application/json", "cache-control": "no-store", "x-content-type-options": "nosniff" }); res.end(JSON.stringify(data)); };
    const rejected = ctx.connection.requestRejection(req);
    if (rejected || req.headers["sec-fetch-site"] === "cross-site" || req.headers["x-hub-projects"] !== "1") { send(rejected ?? 403, { error: "unauthorized" }); return; }
    if (req.method !== "GET") { send(405, { error: "read-only" }); return; }
    const missing: string[] = [];
    const read = async <T>(name: string, get: () => T | Promise<T>, none: T): Promise<T> => { try { return await get() ?? none; } catch { missing.push(name); return none; } };
    const [threads, goals, drafts, jobs] = await Promise.all([
      read<ThreadRow[]>("chats", async () => (await characters.threadList?.())?.threads ?? [], []),
      read<any[]>("goals", () => characters.goals?.snapshot?.().goals ?? [], []),
      read<any[]>("mail", () => characters.mailDrafts?.() ?? [], []),
      read<any[]>("jobs", () => characters.automationJobs?.() ?? [], []),
    ]);
    send(200, { items: needsYou({ threads, goals, drafts, jobs, projects: characters.projects?.snapshot?.().projects ?? [] }), ...(missing.length ? { missing } : {}) });
  } });
}
