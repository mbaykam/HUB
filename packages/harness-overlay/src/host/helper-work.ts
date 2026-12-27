import {isOutOfCredit} from "./operation-failure.ts";
import {billingBasis, type BillingBasis, type HelperRouting} from "./helper-routing.ts";

/** Public text and recorded operations only. Reasoning blocks are never exposed. */
export interface HelperWork {
  brief: string;
  running: boolean;
  /** When the current (or last) piece of work began and ended, epoch ms. */
  startedAt?: number;
  endedAt?: number;
  /** The latest step in plain words. */
  doing?: string;
  /** Why it failed, in plain words. */
  reason?: string;
  outcome: "running" | "done" | "failed" | "stopped" | "waiting" | "retrying";
  currentOperation?: string;
  findings?: string;
  result?: string;
  blocker?: string;
  routing?: HelperRouting;
  actualRoute?: {provider: string; model: string; billingBasis: BillingBasis; evidence: "request" | "response"};
  routeChanges: {provider: string; model: string; billingBasis: BillingBasis; at: number}[];
  entries: ({kind: "step"; title: string; detail?: string; result?: string; status: "running" | "done" | "failed" | "stopped"; failed: boolean; at: number} | {kind: "text"; text: string; at: number} | {kind: "event"; title: string; detail?: string; at: number})[];
}

const MAX_ENTRIES = 200;
const text = (message: any) => (message?.content ?? []).filter((b: any) => b?.type === "text" && typeof b.text === "string").map((b: any) => b.text).join("\n").trim();
const brief = (value: unknown) => {
  if (value === undefined) return undefined;
  const raw = typeof value === "string" ? value : JSON.stringify(value);
  try {
    const args = typeof value === "string" ? JSON.parse(value) : value;
    for (const key of ["description", "query", "url", "command", "file_path", "path", "action", "prompt"]) if (typeof args?.[key] === "string" && args[key].trim()) return args[key].trim().slice(0, 160);
  } catch { /* plain text arguments */ }
  return raw?.slice(0, 160);
};
/** What a tool call means to someone who does not know the tools. */
export function plainStep(tool: string, detail?: string) {
  const about = detail && !/^[[{]/.test(detail) ? detail.replace(/\s+/g, " ").slice(0, 90) : "";
  const host = /^https?:\/\/(?:www\.)?([^/\s]+)/.exec(about)?.[1], file = about.split(/[\\/]/).at(-1);
  if (/search|research/.test(tool) && /web|camofox|research/.test(tool)) return about && !host ? `Searching the web for “${about}”` : "Researching on the web";
  if (tool === "web_fetch" || tool.startsWith("camofox_") || tool.startsWith("browser_")) return host ? `Reading ${host}` : "Reading a web page";
  if (["read", "read_image", "view_image"].includes(tool)) return file ? `Reading ${file}` : "Reading a file";
  if (["write", "edit"].includes(tool)) return file ? `Writing ${file}` : "Writing a file";
  if (["glob", "grep"].includes(tool)) return "Looking through files";
  if (tool === "pwsh" || tool.startsWith("job_")) return "Running a command on the PC";
  if (tool.startsWith("hub_desktop") || tool === "hub_pc" || tool === "hub_use_pc" || tool === "hub_capture_desktop") return "Using the PC screen";
  if (tool.startsWith("hub_knowledge") || tool.startsWith("hub_memory")) return "Checking your Knowledge";
  if (tool.startsWith("hub_note")) return "Working in your notes";
  if (tool.startsWith("hub_mail")) return "Reading mail";
  if (tool.startsWith("codex_image") || tool === "hub_image_search") return "Working on pictures";
  if (tool === "hub_present") return "Building a visual";
  if (tool === "send_message") return "Reporting back";
  return "Working";
}
export function plainFailure(code: string, message: string) {
  const all = code + " " + message;
  if (isOutOfCredit(code, message)) return "This model's account is out of credit. Add credit, or pick another model in Settings > Modes.";
  if (/subscription-limit|quota|usage limit|hit your .*limit|credits/i.test(all)) return "The plan of this model is used up for now. Try again after it resets.";
  if (/auth|sign(?:ed)? ?in|log ?in|401|403/i.test(all)) return "This model is not signed in on the PC.";
  if (/step limit|max.?turns|max.?steps/i.test(all)) return "It needed more steps than allowed.";
  if (/max.?tokens|context.*(?:long|length|window)/i.test(all)) return "The task grew too long for the model.";
  if (/time.?out|stall|stopped responding/i.test(all)) return "The model stopped answering.";
  if (/ECONN|ENOTFOUND|network|fetch failed|socket|overloaded|5\d\d\b/i.test(all)) return "The connection to the model failed.";
  if (/restart|interrupted|host stopped/i.test(all)) return "HUB restarted while it was working.";
  return message ? message.replace(/\s+/g, " ").slice(0, 200) : "It stopped before it was finished.";
}
const failureText = (reason: any) => typeof reason?.error?.message === "string" ? reason.error.message.slice(0, 1000) : typeof reason?.failure?.message === "string" ? reason.failure.message.slice(0, 1000) : typeof reason?.message === "string" ? reason.message.slice(0, 1000) : undefined;

export function helperWork(events: readonly any[], liveRunning?: boolean): HelperWork {
  let startedAt: number | undefined, endedAt: number | undefined, doing: string | undefined, reason: string | undefined;
  let first = "", running = false, end: string | undefined, lastText: string | undefined, blocker: string | undefined;
  let currentOperation: string | undefined, waiting = false, retrying = false, routing: HelperRouting | undefined, actualRoute: HelperWork["actualRoute"];
  const entries: HelperWork["entries"] = [], steps = new Map<string, number>(), pending = new Set<string>(), routeChanges: HelperWork["routeChanges"] = [];
  const observeRoute = (route: any, at: number, evidence: "request" | "response") => {
    if (typeof route?.provider !== "string" || typeof route?.model !== "string") return;
    const changed = actualRoute && (actualRoute.provider !== route.provider || actualRoute.model !== route.model);
    actualRoute = {provider: route.provider, model: route.model, billingBasis: billingBasis(route), evidence};
    if (changed) routeChanges.push({provider: route.provider, model: route.model, billingBasis: billingBasis(route), at});
  };
  for (const event of events) {
    const at = Number(event.time) || 0, data = event.data;
    if (event.type === "user/message" && !first) first = text(data?.message);
    else if (event.type === "hub/helper-route" && typeof data?.preset === "string" && typeof data?.provider === "string" && typeof data?.model === "string" && typeof data?.reason === "string") routing = {...data, billingBasis: billingBasis(data)};
    else if (event.type === "request/header") observeRoute(data?.header?.config, at, "request");
    else if (event.type === "turn/start") { running = true; startedAt = at || undefined; endedAt = undefined; doing = undefined; reason = undefined; end = undefined; waiting = false; retrying = false; blocker = undefined; currentOperation = undefined; pending.clear(); }
    else if (event.type === "turn/end") {
      running = false; endedAt = at || undefined; end = data?.reason?.kind;
      const failure = data?.reason?.error ?? data?.reason?.failure ?? data?.reason;
      reason = end === "error" ? plainFailure(String(failure?.code ?? ""), String(failure?.message ?? "")) : undefined; waiting = false; retrying = false; currentOperation = undefined;
      blocker = failureText(data?.reason);
      for (const id of pending) { const entry = entries[steps.get(id)!]; if (entry?.kind === "step") entry.status = "stopped"; }
      pending.clear();
    }
    else if (event.type === "llm/retry" || event.type === "llm/retry-started") {
      waiting = event.type === "llm/retry"; retrying = !waiting; currentOperation = waiting ? "Waiting to retry model request" : "Retrying model request";
      blocker = failureText(data) ?? data?.failure?.code;
      entries.push({kind: "event", title: currentOperation, detail: blocker, at});
    }
    else if (event.type === "assistant/message") {
      observeRoute(data?.message?.source, at, "response"); waiting = false; retrying = false; blocker = undefined;
      if (!pending.size) currentOperation = undefined;
      const value: string = text(data?.message).slice(0, 6000); if (value) {lastText = value; entries.push({kind: "text", text: value, at});}
    }
    else if (event.type === "tool/call" && typeof data?.name === "string") {
      waiting = false; retrying = false; steps.set(data.callId, entries.length); pending.add(data.callId);
      const detail = brief(data.arguments); currentOperation = data.name + (detail ? ": " + detail : ""); doing = plainStep(data.name, detail);
      entries.push({kind: "step", title: data.name, detail, status: "running", failed: false, at});
    } else if (event.type === "tool/result") {
      for (const result of data?.message?.content ?? []) {
        const index = steps.get(result?.toolCallId), entry = index === undefined ? undefined : entries[index];
        pending.delete(result?.toolCallId);
        if (entry?.kind === "step") { entry.failed = result?.isError === true; entry.status = entry.failed ? "failed" : "done"; entry.result = text(result).slice(0, 1000) || undefined; }
      }
      const last = [...pending].at(-1), entry = last ? entries[steps.get(last)!] : undefined;
      currentOperation = entry?.kind === "step" ? entry.title + (entry.detail ? ": " + entry.detail : "") : undefined;
    }
  }
  running = liveRunning ?? running;
  // The PC stopped in the middle: no end was ever written.
  const brokeOff = !running && endedAt === undefined && startedAt !== undefined;
  if (brokeOff) reason = plainFailure("", "restart");
  const outcome = brokeOff ? "failed" : running ? waiting ? "waiting" : retrying ? "retrying" : "running" : end === "error" ? "failed" : end && ["aborted", "interrupted"].includes(end) ? "stopped" : end === "completed" ? "done" : "waiting";
  if (!running) { currentOperation = undefined; doing = undefined; }
  else if (outcome !== "running") doing = "Waiting for the model to answer again";
  return {brief: first.slice(0, 4000), running, startedAt, endedAt, doing, reason, outcome, currentOperation, findings: outcome !== "done" ? lastText : undefined, result: outcome === "done" ? lastText : undefined, blocker, routing, actualRoute, routeChanges, entries: entries.slice(-MAX_ENTRIES)};
}
