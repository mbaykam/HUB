import type {IncomingMessage, ServerResponse} from "node:http";

const ID = /^[A-Za-z0-9][A-Za-z0-9._-]{0,199}$/;
const sentence = (value: unknown) => String((value as Error)?.message ?? value).replace(/\s+/g, " ").slice(0, 300);

/** "Try again" on a helper that failed or was stopped: the same helper goes on
 * from its own history, and reports to the chat that started it. */
export async function retryHelper(ctx: any, sessionId: string, signal: AbortSignal) {
  const resolve = async (id: string) => {
    const found = await ctx.sessionController.resolveAgent(id);
    if ("error" in found) throw Error("This helper can no longer be started. Ask for the task again in the chat.");
    return found.agent;
  };
  const query = ctx.get?.("sessionQuery") ?? ctx.sessionQuery;
  const observation = await query.observeSession(sessionId, {signal, projectionMode: "none"});
  let header: any, end: any;
  try { header = observation.header ?? observation.session?.header; end = [...observation.events].reverse().find((e: any) => e.type === "turn/end" || e.type === "turn/start"); }
  finally { observation[Symbol.dispose](); }
  header ??= (await query.listSessions(signal)).find((s: any) => s.header.id === sessionId)?.header;
  if (header?.origin !== "subagent" || !ID.test(header.parentSession ?? "")) throw Error("Only a helper can be tried again.");
  const live = ctx.agents.get(sessionId);
  if (live && live.status !== "idle") throw Error("This helper is already working.");
  if (end?.type === "turn/end" && end.data?.reason?.kind === "completed") throw Error("This helper already finished. Ask in the chat for more.");
  const parent = await resolve(header.parentSession);
  await ctx.subagents.sendMessage(parent, sessionId, [{type: "text", text: "The user pressed Try again for this task, because it stopped before it was finished. Go on from what you already have above. Do not repeat anything that already took effect outside HUB; check first when you are not sure. Finish the task and report the result."}], {signal});
}

export function installHelperRetry(ctx: any) {
  return ctx.webServer.register({kind: "exact", path: "/api/hub/helper/retry", async handler(req: IncomingMessage, res: ServerResponse) {
    const send = (code: number, value: unknown) => { res.writeHead(code, {"content-type": "application/json", "cache-control": "no-store", "x-content-type-options": "nosniff"}); res.end(JSON.stringify(value)); };
    const reject = ctx.connection.requestRejection(req);
    if (reject || req.headers["sec-fetch-site"] === "cross-site" || req.headers["x-hub-daily-use"] !== "1") { send(reject ?? 403, {error: "unauthorized"}); return; }
    if (req.method !== "POST") { send(405, {error: "method-not-allowed"}); return; }
    const session = req.headers["x-hub-session"];
    if (typeof session !== "string" || !ID.test(session)) { send(400, {error: "invalid-session"}); return; }
    try { await retryHelper(ctx, session, AbortSignal.timeout(20_000)); send(200, {ok: true}); }
    catch (error) { send(409, {error: "retry-failed", detail: sentence(error)}); }
  }});
}
