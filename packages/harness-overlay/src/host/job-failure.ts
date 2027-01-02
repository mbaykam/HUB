/** What the phone says about a job that failed. Words meant for programmers (a
 * tool list, a stack, a type error) tell the user nothing; the job's own record
 * keeps them for whoever repairs it. */
const INTERNAL = /\b(?:tools|agents|agentCtx|ctx)\.\w+\(|unknown global tool|is not a function|is not (?:defined|iterable)|Cannot (?:read|set) propert|Cannot destructure|ERR_[A-Z_]{4,}|^\s*at .+:\d+:\d+/m;
export const INTERNAL_FAILURE = "A fault in HUB itself stopped this job. Your settings for it are fine; it needs a repair in HUB.";

export function plainFailure(message: string): string;
export function plainFailure(message: string | undefined): string | undefined;
export function plainFailure(message: string | undefined): string | undefined {
  return message && INTERNAL.test(message) ? INTERNAL_FAILURE : message;
}