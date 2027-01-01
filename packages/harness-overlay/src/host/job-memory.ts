/**
 * What a repeating job remembers between its runs, each of which starts in a
 * fresh session: what the user was already told, and what it had seen.
 */
import type {AutomationRun, HubAutomation} from "../automation-contract.ts";

const DAY = 86_400_000;
/** The same message again within this time tells the user nothing new. */
export const SAME_MESSAGE_MS = DAY;
export const SEEN_LIMIT = 4_000, PAGE_LIMIT = 20_000;
const told = (run: AutomationRun) => run.status === "completed" && !run.quiet && !!run.result;
const plain = (text: string) => text.toLowerCase().replace(/[^\p{L}\p{N}]+/gu, " ").trim();

/** Whether the user already got this message, in the same words, a short while ago. */
export function alreadyTold(job: Pick<HubAutomation, "runs">, answer: string, now: number): boolean {
  const words = plain(answer);
  return !!words && job.runs.some(r => told(r) && now - (r.finishedAt ?? r.at) < SAME_MESSAGE_MS && plain(r.result!) === words);
}

const SEEN = /<seen>([\s\S]*?)(?:<\/seen>|$)/gi;
/** Takes the note for the next run out of an answer. */
export function splitSeen(answer: string): {answer: string; seen?: string} {
  const notes = [...answer.matchAll(SEEN)].map(m => m[1]!.trim()).filter(Boolean);
  return {answer: answer.replace(SEEN, "").trim(), ...(notes.length ? {seen: notes.join("\n").slice(0, SEEN_LIMIT)} : {})};
}

/** What the next run is told about the ones before it. */
export function memoryOf(job: Pick<HubAutomation, "runs" | "seen">, when: (at: number) => string = at => new Date(at).toISOString()): string {
  const done = job.runs.filter(r => r.status === "completed"), last = done.at(-1), lines: string[] = [];
  if (last) lines.push(`The last finished look was ${when(last.finishedAt ?? last.at)}. Cover everything that is newer than that, not only the newest item; if several things are new, name each.`);
  const messages = done.filter(told).slice(-5);
  if (messages.length) lines.push("Already told to the user (do not repeat; only what changed since):", ...messages.map(r => `- ${when(r.finishedAt ?? r.at)}: ${r.result!.replace(/\s+/g, " ").slice(0, 300)}`));
  if (job.seen) lines.push("Your own note from the last look, of what you had already seen:", job.seen);
  return lines.join("\n");
}

/** The part of a page that changed, with a little before it; whole when it is all new. */
export function changedPart(before: string | undefined, now: string, limit = 8_000): string {
  if (!before || before === now) return now.slice(0, limit * 2);
  let start = 0; while (start < before.length && start < now.length && before[start] === now[start]) start++;
  let end = 0; while (end < before.length - start && end < now.length - start && before[before.length - 1 - end] === now[now.length - 1 - end]) end++;
  const from = Math.max(0, start - 200), cut = (text: string) => text.slice(from, Math.min(text.length, text.length - end + 200)).slice(0, limit);
  return `Only the part that changed.\nBefore: ${cut(before)}\nNow: ${cut(now)}`;
}

/** What a run did, for the history on the phone: each tool once, with a count. */
export function workDone(events: readonly any[]): string[] {
  const counts = new Map<string, number>();
  for (const e of events) if (e.type === "tool/call" && e.data?.name) counts.set(String(e.data.name).slice(0, 80), (counts.get(String(e.data.name).slice(0, 80)) ?? 0) + 1);
  return [...counts].slice(0, 12).map(([name, count]) => count > 1 ? `${name} ${count}` : name);
}

/** A run that could not do its work says so in one agreed way. */
export function cannotDo(answer: string): string | undefined {
  return /^CANNOT\s*:\s*([\s\S]+)$/.exec(answer.trim())?.[1]?.replace(/\s+/g, " ").trim().slice(0, 600);
}
