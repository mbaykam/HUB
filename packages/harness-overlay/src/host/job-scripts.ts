/**
 * Programs a scheduled job may run on this PC.
 *
 * A job gets no shell. It can run the scripts its text names by their full
 * path, each only after the user said yes to it once, without a shell in
 * between and with a time limit. Nobody but the user can give that yes: the
 * list comes from the text, never from the command that saves the job.
 */
import {spawn} from "node:child_process";
import {existsSync} from "node:fs";
import {dirname, extname, win32} from "node:path";

export const RUN_SCRIPT_TOOL = "hub_run_script";
/** Tools that would let a job run anything at all. */
export const SHELL_TOOLS: readonly string[] = ["pwsh", "powershell", "bash", "shell"];
export const MAX_SCRIPTS = 20;
/** One script may take this long; the whole run has its own, longer limit. */
export const SCRIPT_LIMIT_MS = 8 * 60_000;
const OUTPUT_LIMIT = 24_000;

export interface JobScript {
  path: string;
  /** When the user said yes, or no; neither while it waits for an answer. */
  approved?: number; denied?: number;
}

const KINDS = "ps1|cmd|bat|py";
const FULL = new RegExp(`"([A-Za-z]:\\\\[^"<>|*?\\r\\n]+?\\.(?:${KINDS}))"|'([A-Za-z]:\\\\[^'<>|*?\\r\\n]+?\\.(?:${KINDS}))'|([A-Za-z]:\\\\[^\\s"'\`<>|*?;,()]+?\\.(?:${KINDS}))(?![\\w.])`, "giu");
const BARE = new RegExp(`(?<![\\w\\\\/.:-])([\\w-]+\\.(?:${KINDS}))(?![\\w.])`, "giu");
const same = (a: string, b: string) => a.toLowerCase() === b.toLowerCase();

/** The scripts a job's text names: full paths, and bare names that stand in the
 * same folder as one of those. */
export function scriptsIn(text: string, exists: (path: string) => boolean = existsSync): string[] {
  const found: string[] = [], add = (path: string) => { const clean = win32.normalize(path); if (!found.some(f => same(f, clean))) found.push(clean); };
  for (const m of text.matchAll(FULL)) add((m[1] ?? m[2] ?? m[3])!);
  const folders = [...new Set(found.map(p => win32.dirname(p)))];
  if (folders.length) for (const m of text.replace(FULL, " ").matchAll(BARE)) {
    const path = folders.map(f => win32.join(f, m[1]!)).find(exists);
    if (path) add(path);
  }
  return found.slice(0, MAX_SCRIPTS);
}

/** The list for the text as it is now; an answer given before stays. */
export function scriptsFor(text: string, before: readonly JobScript[] = [], exists?: (path: string) => boolean): JobScript[] {
  return scriptsIn(text, exists).map(path => before.find(s => same(s.path, path)) ?? {path});
}
export const undecided = (scripts: readonly JobScript[] | undefined) => (scripts ?? []).filter(s => !s.approved && !s.denied);

/** The approved script a run asked for, by full path or by its name alone. */
export function approvedScript(scripts: readonly JobScript[] | undefined, asked: unknown): JobScript {
  const name = typeof asked === "string" ? win32.normalize(asked.trim()) : "", all = scripts ?? [];
  const hits = all.filter(s => same(s.path, name) || !name.includes("\\") && same(win32.basename(s.path), name));
  const script = hits.length === 1 ? hits[0] : undefined;
  if (!script) throw Error(`This task may only run: ${all.filter(s => s.approved).map(s => s.path).join(", ") || "no script"}.`);
  if (!script.approved) throw Error(script.denied ? "The user said no to this script." : "This script still waits for the user's yes.");
  return script;
}

const quote = (value: string) => `'${value.replace(/['\u2018\u2019\u201a\u201b]/g, "$&$&")}'`;
/** The program and its arguments; never a line that a shell could read differently. */
export function scriptCommand(path: string, args: readonly unknown[] = []): {file: string; args: string[]} {
  if (args.length > 20 || args.some(a => typeof a !== "string" || a.length > 2_000 || /[\u0000-\u001f]/.test(a))) throw Error("args is a list of at most 20 short texts");
  const list = args as string[], kind = extname(path).toLowerCase();
  if (kind === ".ps1") {
    // A parameter name stays bare, everything else is a quoted value.
    const call = ["&", quote(path), ...list.map(a => /^-[A-Za-z]\w*$/.test(a) ? a : quote(a))].join(" ");
    return {file: "powershell.exe", args: ["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-Command",
      `[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false); ${call}; if($null -ne $LASTEXITCODE){exit $LASTEXITCODE}`]};
  }
  if (kind === ".py") return {file: "python.exe", args: [path, ...list]};
  // cmd reads arguments in its own way, so a command file gets none.
  if (list.length) throw Error("A .cmd or .bat file runs without arguments");
  if (/[&^%!"]/.test(path)) throw Error("This file name cannot be run safely");
  return {file: "cmd.exe", args: ["/d", "/c", path]};
}

export interface ScriptResult {exitCode: number | null; seconds: number; output: string; stopped?: "time limit" | "cancelled"}
export function runScript(path: string, args: readonly unknown[] | undefined, signal?: AbortSignal, limitMs = SCRIPT_LIMIT_MS): Promise<ScriptResult> {
  const command = scriptCommand(path, args ?? []), started = Date.now();
  if (!existsSync(path)) throw Error("This script is no longer there: " + path);
  signal?.throwIfAborted();
  return new Promise((resolve, reject) => {
    const child = spawn(command.file, command.args, {cwd: dirname(path), windowsHide: true, stdio: ["ignore", "pipe", "pipe"], env: {...process.env, PYTHONIOENCODING: "utf-8"}});
    const chunks: Buffer[] = []; let size = 0, stopped: ScriptResult["stopped"], over = false;
    const keep = (chunk: Buffer) => { chunks.push(chunk); size += chunk.length; while (size > OUTPUT_LIMIT * 4 && chunks.length > 1) size -= chunks.shift()!.length; };
    child.stdout.on("data", keep); child.stderr.on("data", keep);
    const stop = (why: NonNullable<ScriptResult["stopped"]>) => {
      if (stopped || over) return; stopped = why;
      // The script and what it started, by the id of the process begun here.
      if (process.platform === "win32" && child.pid) spawn("taskkill.exe", ["/PID", String(child.pid), "/T", "/F"], {windowsHide: true, stdio: "ignore"}).on("error", () => child.kill());
      else child.kill("SIGKILL");
    };
    const cancel = () => stop("cancelled"), timer = setTimeout(() => stop("time limit"), limitMs);
    signal?.addEventListener("abort", cancel, {once: true});
    const end = (exitCode: number | null) => {
      if (over) return; over = true; clearTimeout(timer); signal?.removeEventListener("abort", cancel);
      child.stdout.destroy(); child.stderr.destroy();
      const text = Buffer.concat(chunks).toString("utf8").trim();
      resolve({exitCode, seconds: Math.round((Date.now() - started) / 100) / 10, output: text.length > OUTPUT_LIMIT ? "… " + text.slice(-OUTPUT_LIMIT) : text, ...(stopped ? {stopped} : {})});
    };
    child.on("error", error => { if (over) return; over = true; clearTimeout(timer); signal?.removeEventListener("abort", cancel); reject(error); });
    child.on("close", code => end(code));
    // A program it left running (a browser) keeps the output open; do not wait for that.
    child.on("exit", code => { setTimeout(() => end(code), 500); });
  });
}
