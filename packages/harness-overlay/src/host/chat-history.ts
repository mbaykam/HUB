// Compact older-history pages for the iPhone chat. The generic session page
// counts every internal message and carries streaming deltas, full system
// prompts and tool outputs, so one page was 2.7-5.7 MB yet held only 1-9 of
// the user's prompts. This page is cut by the user's own prompts and keeps only
// what the phone shows: message text, photo references, activity titles,
// usage receipts and file cards. Event sequence numbers are unchanged, so the
// phone merges these pages exactly like session pages.

// The event types the phone reads from older history. Streaming rows, step
// markers and internal bookkeeping are left out.
const SHOWN = new Set(["user/message", "assistant/message", "tool/call", "tool/result", "request/header", "request/context", "llm/retry", "llm/retry-started", "command/run", "command/done", "turn/start", "turn/end", "session/title", "model/selection"]);
export const CHAT_HISTORY_LIMITS = { turns: 12, maxTurns: 40, maxBytes: 1_200_000, text: 2000 };

const clip = (value: unknown, size = CHAT_HISTORY_LIMITS.text) => typeof value === "string" && value.length > size ? value.slice(0, size) + "…" : value;
const genuineUser = (event: any) => event?.type === "user/message" && event?.data?.source?.kind === "user";

/** Pictures of a tool's result, such as the PC screen after a step: only which file it is, never the picture itself. */
function pictures(content: unknown) {
  const shown = Array.isArray(content) ? content.filter((block: any) => block?.type === "image" && typeof block.attachment?.attachmentId === "string").slice(0, 4)
    .map(({ attachment }: any) => ({ type: "image", attachment: Object.fromEntries(Object.entries(attachment).filter(([, value]) => typeof value === "number" || typeof value === "string" && value.length <= 300)) })) : [];
  return shown.length ? { content: shown } : {};
}
/** Sources, result cards and the skills that were used stay with their reply in older messages too. */
function shownMeta(meta: any) {
  if (meta.kind === "hub-research" || meta.kind === "hub-results" || meta.kind === "hub-visual" || meta.kind === "hub-thread" || meta.kind === "hub-skill") return JSON.stringify(meta).length <= 24_000 ? meta : { kind: meta.kind };
  return { kind: meta.kind, name: meta.name, bytes: meta.bytes, sha256: meta.sha256 };
}
function messageContent(content: unknown) {
  if (!Array.isArray(content)) return undefined;
  return content.flatMap((block: any): Record<string, unknown>[] => {
    if (block?.type === "text" && typeof block.text === "string") return [{ type: "text", text: block.text }];
    if (block?.type === "image" && block.attachment) return [{ type: "image", attachment: block.attachment }];
    if (block?.type === "tool-result") return [{ type: "tool-result", toolCallId: block.toolCallId, isError: block.isError === true, ...pictures(block.content) }];
    return [];
  });
}

/** The fields the phone reads from one event, with large bodies removed. */
export function compactEvent(event: any): any | undefined {
  if (!event || typeof event.type !== "string" || !Number.isSafeInteger(event.seq)) return undefined;
  const { type, seq, surfaceOp } = event, data = event.data ?? {};
  // A row that rewrites earlier rows is kept, without its body, whatever its type.
  // Work that came back from a thread: the phone needs only to know which thread.
  if (type === "user/message" && data.source?.kind === "plugin" && data.source.plugin === "hub-background-result")
    return { type, seq, data: { source: { kind: "plugin", plugin: data.source.plugin }, content: (messageContent(data.content ?? data.message?.content) ?? []).slice(0, 1).map((b: any) => ({ type: "text", text: String(b.text ?? "").split("\n")[0].slice(0, 240) })) }, ...(surfaceOp ? { surfaceOp } : {}) };
  if (!SHOWN.has(type) || type === "user/message" && data.source?.kind !== "user") return surfaceOp?.op === "replace" ? { type, seq, data: {}, surfaceOp } : undefined;
  let compact: any;
  switch (type) {
    case "user/message": case "assistant/message":
      compact = { ...(data.source ? { source: { kind: data.source.kind } } : {}), ...(data.turn !== undefined ? { turn: data.turn } : {}), ...(data.usage ? { usage: data.usage } : {}),
        ...(data.message ? { message: { content: messageContent(data.message.content) } } : {}), ...(data.content ? { content: messageContent(data.content) } : {}) };
      break;
    case "request/header":
      compact = { header: { system: clip(data.header?.system, 600), ...(data.header?.config ? { config: data.header.config } : {}) } };
      break;
    case "tool/call":
      compact = { ...(typeof data.callId === "string" ? { callId: data.callId } : {}), name: data.name, arguments: clip(data.arguments, 400), turn: data.turn };
      break;
    case "tool/result":
      compact = { turn: data.turn, name: data.name, ...(data.error ? { error: { name: data.error.name, code: data.error.code } } : {}), ...(data.meta ? { meta: shownMeta(data.meta) } : {}),
        ...(data.message ? { message: { content: messageContent(data.message.content) } } : {}) };
      break;
    default:
      compact = Object.fromEntries(Object.entries(data).map(([key, value]) => [key, clip(value)]).filter(([, value]) => typeof value !== "object" || value === null || JSON.stringify(value).length <= 4000));
  }
  // Messages carry their time so a channel's thread can show a divider for each day.
  const time = (type === "user/message" || type === "assistant/message") && Number.isSafeInteger(event.time) ? { time: event.time } : {};
  return { type, seq, ...time, data: compact, ...(surfaceOp ? { surfaceOp } : {}) };
}

/** Older events before `before` (and through `through`), cut at the start of the Nth earlier user prompt. */
export function chatHistoryPage(events: readonly any[], through: number, before: number, turns = CHAT_HISTORY_LIMITS.turns) {
  const end = Math.min(before, through + 1);
  let index = events.findIndex(event => event.seq >= end);
  if (index < 0) index = events.length;
  const records: any[] = [];
  let count = 0, bytes = 0, cut = index;
  for (let i = index - 1; i >= 0; i--) {
    const compact = compactEvent(events[i]);
    if (compact) { records.push({ event: compact }); bytes += JSON.stringify(compact).length; }
    cut = i;
    if (genuineUser(events[i]) && (++count >= turns || bytes > CHAT_HISTORY_LIMITS.maxBytes)) break;
  }
  records.reverse();
  return { records, hasMore: cut > 0 };
}

export function installChatHistory(ctx: any, resolveAgent: (id: string) => Promise<any>) {
  const send = (res: any, status: number, value: unknown) => { res.writeHead(status, { "content-type": "application/json", "cache-control": "no-store", "x-content-type-options": "nosniff" }); res.end(JSON.stringify(value)); };
  return ctx.webServer.register({ kind: "exact", path: "/api/hub/chat-history", async handler(req: any, res: any) {
    const rejection = ctx.connection.requestRejection(req);
    if (rejection || req.headers["sec-fetch-site"] === "cross-site" || req.headers["x-hub-history"] !== "1") { send(res, rejection ?? 403, { error: "unauthorized" }); return; }
    if (req.method !== "GET") { send(res, 405, { error: "method-not-allowed" }); return; }
    try {
      const p = new URL(req.url, "http://hub.invalid").searchParams, sessionId = p.get("session") ?? "";
      const through = Number(p.get("through")), before = Number(p.get("before")), turns = Number(p.get("turns") ?? CHAT_HISTORY_LIMITS.turns);
      if (!/^[a-zA-Z0-9][a-zA-Z0-9._-]{0,199}$/.test(sessionId) || !Number.isSafeInteger(through) || !Number.isSafeInteger(before) || before <= 0 || through < before - 1 || !Number.isSafeInteger(turns) || turns < 1 || turns > CHAT_HISTORY_LIMITS.maxTurns) { send(res, 400, { error: "bad-request" }); return; }
      const resolved = await resolveAgent(sessionId);
      if (!resolved || "error" in resolved) { send(res, 404, { error: "not-found" }); return; }
      const events = resolved.agent.session.snapshotEvents();
      if ((events.at(-1)?.seq ?? -1) < through) { send(res, 409, { error: "cursor-ahead" }); return; }
      send(res, 200, chatHistoryPage(events, through, before, turns));
    } catch { send(res, 500, { error: "unavailable" }); }
  } });
}
