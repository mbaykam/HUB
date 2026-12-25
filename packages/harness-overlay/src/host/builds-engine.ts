import { execFile, spawn, type ChildProcess } from "node:child_process";
import { createHash, randomUUID } from "node:crypto";
import { existsSync } from "node:fs";
import { mkdir, readdir, rename, rm, stat, writeFile } from "node:fs/promises";
import { homedir } from "node:os";
import { dirname, join } from "node:path";
import { createInterface } from "node:readline";
import { BUILD_WORKER } from "./builds-worker.ts";

/** Runs model scripts for 3D builds in limited Python processes. */
export interface BuildSize { name: string; value: number; default: number; min: number; max: number; step: number; note: string }
export interface BuildPart {
  name: string; color: string; made: "print" | "cut" | "buy"; material: string; explode: number[]; size: number[]; low: number[];
  volume: number; pieces: number; overhang?: number; bed?: number; wall?: number | null;
}
export interface BuildReport {
  parts: BuildPart[]; size: number[]; sizes: BuildSize[]; measures: { label: string; value: number; wanted: number; ok: boolean }[];
  problems: string[]; warnings: string[]; pairs: number; steps: string[]; buy: { name: string; count: number; note: string }[]; guesses: string[];
  cut: { names: string[]; count: number; size: number[]; material: string }[];
  files: string[]; triangles: number; printed: string; buildSeconds: number; seconds: number;
}
export type BuildFormat = "stl" | "3mf" | "step";
export interface BuildJob { code: string; values?: Record<string, number>; full?: boolean; exports?: BuildFormat[] }

/** A mistake in the model script: its text goes back to the assistant to fix. */
export class BuildScriptError extends Error { /** The build it was meant for, when there is one. */ buildId?: string }
/** The PC side is missing or broken; nothing the script can change. */
export class BuildEngineError extends Error {}

interface Worker {
  child: ChildProcess; folder: string; ready: Promise<void>; code?: string; busy: boolean; usedAt: number; dead: boolean;
  answer?: { resolve(value: any): void; reject(error: Error): void }; tail: string;
}

export const enginePython = () => join(homedir(), ".dsh", "hub-3d", "venv", process.platform === "win32" ? "Scripts\\python.exe" : "bin/python");
const MAX_FILES = 200, MAX_BYTES = 300_000_000;

export class BuildEngine {
  #workers = new Set<Worker>(); #sweeper?: NodeJS.Timeout; #queue: Promise<unknown> = Promise.resolve(); #script?: Promise<string>; #disposed = false;
  constructor(readonly root: string, readonly options: { python?: string; memoryMb?: number; startMs?: number; quickMs?: number; fullMs?: number; idleMs?: number } = {}) {}

  get python() { return this.options.python ?? enginePython(); }
  installed() { return existsSync(this.python); }

  /** Loads a spare process in advance, so the next build starts at once. */
  prepare() {
    if (this.#disposed || !this.installed() || [...this.#workers].some(w => !w.code && !w.dead)) return;
    if (this.#workers.size >= 2) return;
    void this.#spawn().then(w => w.ready).catch(() => {});
  }

  /** One job at a time: this PC also runs everything else. Files land in target. */
  run(job: BuildJob, target: string, signal?: AbortSignal): Promise<BuildReport> {
    const work = this.#queue.then(() => this.#run(job, target, signal));
    this.#queue = work.catch(() => {});
    return work;
  }

  async #run(job: BuildJob, target: string, signal?: AbortSignal): Promise<BuildReport> {
    signal?.throwIfAborted();
    if (!this.installed()) throw new BuildEngineError(`3D builds need their Python tools on this PC (${dirname(dirname(this.python))}). They are not installed.`);
    // A process that ran one script only ever runs that script again.
    const code = createHash("sha256").update(job.code).digest("hex");
    const free = [...this.#workers].filter(w => !w.busy && !w.dead);
    let worker = free.find(w => w.code === code) ?? free.find(w => !w.code);
    if (!worker) {
      for (const w of free) this.#stop(w);
      worker = await this.#spawn();
    }
    worker.busy = true; worker.code = code;
    const name = randomUUID(), folder = join(worker.folder, name);
    try {
      await race(worker.ready, this.options.startMs ?? 180_000, signal, "The 3D tools did not start in time. The PC may be very busy; try again.", () => this.#stop(worker!));
      await mkdir(folder);
      const limit = job.full || job.exports?.length ? this.options.fullMs ?? 240_000 : this.options.quickMs ?? 90_000;
      const current = worker;
      const reply = new Promise<any>((resolve, reject) => { current.answer = { resolve, reject }; });
      current.child.stdin!.write(JSON.stringify({ folder: name, code: job.code, values: job.values ?? {}, full: !!job.full, exports: job.exports ?? [] }) + "\n");
      const value = await race(reply, limit, signal, `The model took longer than ${Math.round(limit / 1000)} seconds and was stopped. Make it simpler: fewer cuts in loops, fewer rounded edges, shorter threads.`, () => this.#stop(current), BuildScriptError);
      if (value.ran === false) worker.code = undefined; // Refused before it ran: the process is still clean.
      if (!value.ok) throw new BuildScriptError(String(value.error || "The model could not be built.").slice(0, 700));
      await collect(folder, target);
      const { ok: _ok, ...report } = value;
      return report;
    } finally {
      worker.busy = false; worker.usedAt = Date.now(); worker.answer = undefined;
      await rm(folder, { recursive: true, force: true }).catch(() => {});
    }
  }

  async #spawn(): Promise<Worker> {
    if (this.#disposed) throw new BuildEngineError("HUB is closing.");
    const folder = join(this.root, "work-" + randomUUID());
    await mkdir(folder, { recursive: true });
    // The worker drops to low integrity; only this folder is open to it.
    if (process.platform === "win32") await new Promise<void>((resolve, reject) => execFile("icacls.exe", [folder, "/grant", "*S-1-5-12:(OI)(CI)M", "/setintegritylevel", "(OI)(CI)L"], { windowsHide: true }, error => error ? reject(new BuildEngineError("The work folder for 3D builds could not be prepared.")) : resolve()));
    this.#script ??= (async () => { const file = join(this.root, "worker.py"); await writeFile(file, BUILD_WORKER); return file; })();
    const script = await this.#script;
    // Nothing from HUB's own environment (keys, tokens) reaches a model script.
    const env: NodeJS.ProcessEnv = { SystemRoot: process.env.SystemRoot, SystemDrive: process.env.SystemDrive, PATH: process.platform === "win32" ? join(process.env.SystemRoot ?? "C:\\Windows", "System32") : "/usr/bin:/bin",
      TEMP: folder, TMP: folder, USERPROFILE: folder, HOME: folder, LOCALAPPDATA: folder, APPDATA: folder, OPENBLAS_NUM_THREADS: "2", OMP_NUM_THREADS: "2" };
    const child = spawn(this.python, ["-I", "-X", "utf8", "-B", script, folder, String(this.options.memoryMb ?? 3000)], { windowsHide: true, env, cwd: folder, stdio: ["pipe", "pipe", "pipe"] });
    let started!: () => void, refused!: (error: Error) => void;
    const worker: Worker = { child, folder, busy: false, usedAt: Date.now(), dead: false, tail: "", ready: new Promise<void>((resolve, reject) => { started = resolve; refused = reject; }) };
    worker.ready.catch(() => {});
    this.#workers.add(worker);
    createInterface({ input: child.stdout! }).on("line", line => {
      let value: any; try { value = JSON.parse(line); } catch { return; }
      if (typeof value?.ready === "boolean") { value.ready ? started() : refused(new BuildEngineError("The 3D tools could not start safely: " + value.error)); return; }
      worker.answer?.resolve(value);
    });
    child.stderr!.on("data", data => { worker.tail = (worker.tail + data).slice(-3000); });
    child.stdin!.on("error", () => {});
    const gone = () => {
      if (worker.dead) return;
      worker.dead = true; this.#workers.delete(worker);
      refused(new BuildEngineError("The 3D tools stopped while starting. " + (worker.tail.trim().split(/\r?\n/).at(-1) ?? "").slice(0, 300)));
      // The kernel can crash or run out of its memory limit on a bad shape.
      worker.answer?.reject(new BuildScriptError(/MemoryError|bad_alloc/i.test(worker.tail) ? "The model needed too much memory. Make it simpler." : "The model crashed the 3D kernel or passed its limits. Try a simpler way to make that shape."));
      void rm(folder, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 }).catch(() => {});
    };
    child.on("error", gone); child.on("close", gone);
    this.#sweeper ??= setInterval(() => {
      for (const w of [...this.#workers]) if (!w.busy && Date.now() - w.usedAt > (this.options.idleMs ?? 240_000)) this.#stop(w);
      if (!this.#workers.size) { clearInterval(this.#sweeper); this.#sweeper = undefined; }
    }, 15_000).unref();
    return worker;
  }

  #stop(worker: Worker) { this.#workers.delete(worker); try { worker.child.kill(); } catch { /* already gone */ } }

  async dispose() {
    this.#disposed = true; clearInterval(this.#sweeper);
    const gone = [...this.#workers].map(w => new Promise<void>(resolve => { if (w.dead) resolve(); else w.child.once("close", () => resolve()); }));
    for (const w of [...this.#workers]) this.#stop(w);
    await Promise.race([Promise.all(gone), new Promise(resolve => setTimeout(resolve, 3000).unref())]);
  }

  /** Work folders of a HUB that ended without cleaning up. */
  async clean() {
    for (const name of await readdir(this.root).catch(() => [] as string[])) if (name.startsWith("work-") && ![...this.#workers].some(w => w.folder.endsWith(name))) await rm(join(this.root, name), { recursive: true, force: true }).catch(() => {});
  }
}

/** Moves plain files with expected names out of the worker's folder. */
async function collect(from: string, to: string) {
  await mkdir(to, { recursive: true });
  const entries = await readdir(from, { withFileTypes: true });
  let bytes = 0, count = 0;
  for (const entry of entries) {
    if (!entry.isFile() || !/^[\p{L}\p{N}][\p{L}\p{N}-]*\.(glb|png|stl|3mf|step)$/u.test(entry.name) || ++count > MAX_FILES) continue;
    bytes += (await stat(join(from, entry.name))).size;
    if (bytes > MAX_BYTES) throw new BuildScriptError("The model's files are too large. Use fewer or simpler shapes.");
    await rm(join(to, entry.name), { force: true });
    await rename(join(from, entry.name), join(to, entry.name));
  }
}

function race<T>(work: Promise<T>, ms: number, signal: AbortSignal | undefined, late: string, stop: () => void, kind: new (message: string) => Error = BuildEngineError): Promise<T> {
  return new Promise<T>((resolve, reject) => {
    const end = (run: () => void) => { clearTimeout(timer); signal?.removeEventListener("abort", abort); run(); };
    const abort = () => end(() => { stop(); reject(new Error("Stopped.")); });
    const timer = setTimeout(() => end(() => { stop(); reject(new kind(late)); }), ms);
    if (signal?.aborted) { abort(); return; }
    signal?.addEventListener("abort", abort, { once: true });
    work.then(value => end(() => resolve(value)), error => end(() => reject(error)));
  });
}
