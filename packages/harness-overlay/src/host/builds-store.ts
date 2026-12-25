import { randomUUID } from "node:crypto";
import { lstat, mkdir, readFile, readdir, rename, rm, stat, writeFile } from "node:fs/promises";
import { join } from "node:path";
import type { BuildReport } from "./builds-engine.ts";

/** One saved state of a build: its script, sizes, checks and pictures. */
export interface BuildVersion { n: number; title: string; reason: string; createdAt: number; values: Record<string, number>; report: BuildReport }
export interface Build {
  id: string; title: string; request: string; sessionId?: string; createdAt: number; updatedAt: number;
  /** The version in use; 0 until the first one is ready. */
  current: number; versions: BuildVersion[];
}

export const buildId = (v: unknown): v is string => typeof v === "string" && /^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(v);
export const cleanLine = (v: unknown, max: number) => typeof v === "string" ? v.replace(/[\u0000-\u001f]+/g, " ").replace(/\s+/g, " ").trim().slice(0, max) : "";
/** File names the engine makes; anything else is never served. */
export const buildFile = (v: unknown): v is string => typeof v === "string" && v.length <= 80 && /^[\p{L}\p{N}][\p{L}\p{N}-]*\.(glb|png|stl|3mf|step)$/u.test(v);
const MAX_BUILDS = 300, MAX_VERSIONS = 60;

/** Builds live in one folder each: build.json, and v<n>/ with the script and files. */
export class BuildsStore {
  #builds = new Map<string, Build>(); #writes: Promise<unknown> = Promise.resolve();
  constructor(readonly root: string, readonly now = () => Date.now()) {}

  async load() {
    await mkdir(this.root, { recursive: true, mode: 0o700 });
    if ((await lstat(this.root)).isSymbolicLink()) throw Error("Builds storage must be a regular folder");
    for (const name of await readdir(this.root)) {
      if (!buildId(name)) continue;
      try {
        const value = JSON.parse(await readFile(join(this.root, name, "build.json"), "utf8"));
        if (value?.id === name && typeof value.title === "string" && Array.isArray(value.versions)) this.#builds.set(name, value);
      } catch { /* A damaged build is left on disk and out of the list. */ }
    }
  }

  list() { return [...this.#builds.values()].map(b => structuredClone(b)).sort((a, b) => b.updatedAt - a.updatedAt); }
  get(id: unknown): Build {
    const build = buildId(id) ? this.#builds.get(id) : undefined;
    if (!build) throw Object.assign(Error("This build no longer exists."), { status: 404 });
    return structuredClone(build);
  }
  ofSession(sessionId: string) { const b = [...this.#builds.values()].find(b => b.sessionId === sessionId); return b && structuredClone(b); }
  version(build: Build, n?: unknown) {
    const found = build.versions.find(v => v.n === (n === undefined || n === null ? build.current : Number(n)));
    if (!found) throw Object.assign(Error(build.versions.length ? "That version no longer exists." : "This build has no finished version yet."), { status: 404 });
    return found;
  }
  folder(id: string, n: number) { if (!buildId(id) || !Number.isInteger(n) || n < 1) throw Error("Unknown version"); return join(this.root, id, "v" + n); }
  code(id: string, n: number) { return readFile(join(this.folder(id, n), "model.py"), "utf8"); }

  #change<T>(run: () => Promise<T>): Promise<T> { const work = this.#writes.then(run); this.#writes = work.catch(() => {}); return work; }
  async #save(build: Build) {
    const folder = join(this.root, build.id), file = join(folder, "build.json"), temp = file + "." + randomUUID() + ".tmp";
    await mkdir(folder, { recursive: true, mode: 0o700 });
    try { await writeFile(temp, JSON.stringify(build), { mode: 0o600, flag: "wx" }); await rename(temp, file); } finally { await rm(temp, { force: true }); }
    this.#builds.set(build.id, build);
    return structuredClone(build);
  }

  create(input: { title?: unknown; request?: unknown; sessionId?: string }) {
    return this.#change(async () => {
      if (this.#builds.size >= MAX_BUILDS) throw Error("There are too many builds. Delete some first.");
      const request = cleanLine(input.request, 2000), now = this.now();
      return this.#save({ id: randomUUID(), title: cleanLine(input.title, 60) || cleanLine(request, 40) || "New build", request, ...(input.sessionId ? { sessionId: input.sessionId } : {}), createdAt: now, updatedAt: now, current: 0, versions: [] });
    });
  }

  /** Adds a finished version from files the engine left in a folder of this store. */
  add(id: string, input: { title: unknown; reason?: unknown; name?: unknown; code: string; values: Record<string, number>; report: BuildReport; files: string }) {
    return this.#change(async () => {
      const build = this.get(id), n = Math.max(0, ...build.versions.map(v => v.n)) + 1, folder = this.folder(id, n);
      await writeFile(join(input.files, "model.py"), input.code, { mode: 0o600 });
      await rm(folder, { recursive: true, force: true });
      await rename(input.files, folder);
      build.versions.push({ n, title: cleanLine(input.title, 60) || (n === 1 ? "First version" : "Change"), reason: cleanLine(input.reason, 200), createdAt: this.now(), values: input.values, report: input.report });
      const name = cleanLine(input.name, 60);
      if (name && !build.versions.some(v => v.n < n)) build.title = name;
      build.current = n; build.updatedAt = this.now();
      const old = build.versions.length > MAX_VERSIONS ? build.versions.splice(1, build.versions.length - MAX_VERSIONS) : [];
      const saved = await this.#save(build);
      for (const v of old) await rm(this.folder(id, v.n), { recursive: true, force: true }).catch(() => {});
      return saved;
    });
  }

  /** Undo, redo and choosing from the history all move the version in use; nothing is deleted. */
  use(id: string, n: unknown) { return this.#change(async () => { const build = this.get(id); build.current = this.version(build, n).n; build.updatedAt = this.now(); return this.#save(build); }); }
  rename(id: string, title: unknown) { return this.#change(async () => { const build = this.get(id), name = cleanLine(title, 60); if (!name) throw Error("Give the build a name."); build.title = name; return this.#save(build); }); }
  bind(id: string, sessionId: string) { return this.#change(async () => { const build = this.get(id); build.sessionId = sessionId; return this.#save(build); }); }
  remove(id: string) { return this.#change(async () => { const build = this.get(id); await rm(join(this.root, id), { recursive: true, force: true, maxRetries: 3, retryDelay: 200 }); this.#builds.delete(id); return build; }); }

  /** Where the engine puts a run's files before they become a version or a trial. */
  async draft() { const folder = join(this.root, "draft-" + randomUUID()); await mkdir(folder, { recursive: true }); return folder; }
  async clean() { for (const name of await readdir(this.root).catch(() => [] as string[])) if (name.startsWith("draft-")) await rm(join(this.root, name), { recursive: true, force: true }).catch(() => {}); }
  async exists(path: string) { return !!(await stat(path).catch(() => undefined))?.isFile(); }
  async drain() { await this.#writes; }
}
