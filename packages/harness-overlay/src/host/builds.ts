import { readFile, rename, rm } from "node:fs/promises";
import type { IncomingMessage, ServerResponse } from "node:http";
import { homedir } from "node:os";
import { join } from "node:path";
import { randomUUID } from "node:crypto";
import { BuildEngine, BuildEngineError, BuildScriptError, type BuildFormat, type BuildReport } from "./builds-engine.ts";
import { BuildsStore, buildFile, cleanLine, type Build } from "./builds-store.ts";
import { assistantExcerpt } from "./notification-sources.ts";

/**
 * 3D builds: the assistant writes a parametric script, this PC builds the real
 * solid, checks it and shows the assistant pictures of it; only a build that
 * passes reaches the phone. Every change is a version, so any can be undone.
 */
export const BUILD_TOOLS = ["hub_build_save", "hub_builds"] as const;
/** Only for a chat that belongs to a build. It never changes, so the model does not reread the chat. */
export const buildChatPrompt = (id: string) => `This chat belongs to the 3D build ${id}, which the user watches on its own page (Apps, Builds). Read hub_builds with action guide first, then use hub_build_save and hub_builds with this id; read the build before you change it. Keep replies short; ask a question as a plain sentence at the end of your reply, not with hub_ask_choice, because that page shows your reply.`;

export const BUILDS_GUIDE = `# Writing a 3D build
You write one build123d script; hub_build_save runs it on this PC, checks the solids and returns a sheet of pictures. Look at every picture before you answer.

## Before you write
- Say in one line what the object is. Take every size the user gave exactly. If one size decides whether it fits (what it must hold, a screw, a board) and you cannot know it, ask one short question; otherwise choose a sensible size and record it with guess("...").
- From a photo or sketch you need one known size. Read proportions from the picture, scale them by that size, and guess("...") each size you estimated. Hidden sides are guesses too.
- A living thing, a face or a figure is not a job for this tool: say so and offer a simple stylised version.
- Never make weapons, weapon parts, accessories or replicas of them, or anything explosive, whatever it is called. Say so and stop.

## The script
Units are millimetres, Z is up, the front faces -Y. build123d and math are already loaded: no imports, files, classes or names starting with an underscore. Prefer the algebra style (Box, Cylinder, Pos, Rot, +, -, &).
- size(name, value, min, max, note="") returns the number to use. Make the 3 to 8 sizes the user would change; the phone shows them as sliders. Derive everything else from them, so that every value from min to max still gives a sound part.
- part(name, shape, color="#8FB3FF", made="print", explode=(0,0,30), print_turn=(0,0,0), material="") once for each separate piece, placed where it sits when assembled. explode is how far it moves in the taken-apart view. print_turn turns it so its flat side lies on the print bed (a lid is often (180,0,0)). made is "print", "cut" (boards, for the cut list) or "buy".
- measure(label, value, wanted, tolerance=0.1) for every size the user gave. Measure the finished shape (shape.bounding_box().size.X, distances between faces), not the number you typed.
- step("...") for each build step in order, buy(name, count, note) for screws and other bought things, guess("...") for each assumption.
- screw(diameter, pitch, length) is a threaded rod from z=0 up. Hole: body - screw(d, pitch, length, clearance=0.3). gear(teeth, module, thickness, bore=0): centre distance is module*(z1+z2)/2; turn the second gear by 180 + 180/z2 degrees so the teeth interleave.

## Making it work
- Wall at least 1.6 mm, thin details at least 0.8 mm. Gap between parts: 0.2 mm snug, 0.3 mm sliding, 0.4 mm loose, on each side.
- Avoid faces steeper than 45 degrees over empty space as printed; use chamfers or 45 degree supports in the shape itself.
- Shapes that only touch do not join: overlap them by 0.01 mm or more. When cutting, let the cutter stick out past the surface. Round edges last, few at a time, with a radius below half the thinnest wall next to it; a failed fillet means the radius is too large.
- Raised text: join it to its part, sunk in by 0.2 mm.
- Holes: 0.2 to 0.3 mm wider than the screw. M3 clearance 3.4, M4 4.5, M5 5.5; screwing straight into plastic: M3 2.6, M4 3.5.

## Example
w = size("Inside width", 60, 20, 200, "What it must hold")
h = size("Height", 30, 10, 120)
wall, gap = 2, 0.25
box = Pos(0, 0, h/2) * Box(w + 2*wall, 44, h)
box = fillet(box.edges().filter_by(Axis.Z), 3)
box -= Pos(0, 0, wall + h/2) * Box(w, 40, h)
lid = Pos(0, 0, h + wall/2) * Box(w + 2*wall, 44, wall)
lid = fillet(lid.edges().filter_by(Axis.Z), 3)
lid += Pos(0, 0, h - 1.5) * Box(w - 2*gap, 40 - 2*gap, 3.02)
part("Box", box)
part("Lid", lid, explode=(0, 0, 30), print_turn=(180, 0, 0))
measure("Outside width", box.bounding_box().size.X, w + 4)
step("Print the box and the lid, then press the lid in.")

## Then
- Problems must be fixed; warnings are for your judgement. Compare the pictures with the request, feature by feature: right side, right direction, holes through, nothing floating. Fix what is wrong and save again, before you tell the user it is ready.
- To change a build, read its script first, change only what was asked, keep names of sizes and parts, and save with its id.
- Tell the user what you made in two or three plain sentences, with the sizes you guessed. HUB checks shape, size, thin walls, overhangs and collisions. It does not calculate strength: never say that something holds a load or is safe. Say that it was not calculated.`;

const FORMATS = new Set(["stl", "3mf", "step"]);
const NAME: Record<BuildFormat, string> = { stl: "STL", "3mf": "3MF", step: "STEP" };

export const buildsRoot = () => join(process.env.DSH_HOME ?? join(homedir(), ".dsh"), "hub-builds");

/** What the assistant reads after a run. */
export function describeReport(report: BuildReport) {
  const lines = [`Size over all ${report.size.join(" x ")} mm. Built in ${report.buildSeconds} s.`];
  for (const p of report.parts) lines.push(`- ${p.name} (${p.made}): ${p.size.join(" x ")} mm, ${p.volume} cm3${typeof p.wall === "number" ? `, thinnest wall about ${p.wall} mm` : ""}`);
  if (report.measures.length) lines.push("Measured: " + report.measures.map(m => `${m.label} ${m.value} (wanted ${m.wanted}) ${m.ok ? "ok" : "WRONG"}`).join("; "));
  if (report.problems.length) lines.push("Problems to fix:", ...report.problems.map(p => "- " + p));
  if (report.warnings.length) lines.push("Warnings:", ...report.warnings.map(w => "- " + w));
  if (report.printed.trim()) lines.push("Printed by the script: " + report.printed.trim());
  return lines.join("\n");
}

interface Live { phase: "building" | "fixing"; tries: number; at: number }
interface Trial { build: string; folder: string; version: number; at: number }

export class Builds {
  readonly live = new Map<string, Live>();
  #trials = new Map<string, Trial>(); #exports = new Map<string, Promise<string[]>>();
  readonly ready: Promise<void>;
  constructor(readonly store: BuildsStore, readonly engine: Pick<BuildEngine, "run" | "prepare" | "installed" | "dispose" | "clean">) {
    this.ready = store.load().then(async () => { await store.clean(); await engine.clean(); });
    void this.ready.catch(() => {});
  }

  /** Runs a script; a sound result becomes a version, anything else goes back to be fixed. */
  async save(input: { id?: string; name?: unknown; code: string; change?: unknown; reason?: unknown; values?: Record<string, number>; accept?: boolean; sessionId?: string; request?: string }, signal?: AbortSignal) {
    await this.ready;
    if (!input.code.trim() || input.code.length > 60_000) throw new BuildScriptError("Write the model script (at most 60,000 characters).");
    let build = input.id ? this.store.get(input.id) : await this.store.create({ title: input.name, request: input.request, sessionId: input.sessionId });
    if (input.sessionId && !build.sessionId) build = await this.store.bind(build.id, input.sessionId);
    const tries = (this.live.get(build.id)?.tries ?? 0) + 1;
    this.live.set(build.id, { phase: "building", tries, at: Date.now() });
    const files = await this.store.draft();
    try {
      const report = await this.engine.run({ code: input.code, values: input.values, full: true }, files, signal);
      const picture = await readFile(join(files, "views.png"));
      if (report.problems.length && !input.accept) {
        this.live.set(build.id, { phase: "fixing", tries, at: Date.now() });
        return { saved: false as const, build, report, picture };
      }
      build = await this.store.add(build.id, { title: input.change, reason: input.reason, name: input.name, code: input.code, values: input.values ?? {}, report, files });
      this.live.delete(build.id);
      return { saved: true as const, build, report, picture };
    } catch (error) {
      if (error instanceof BuildScriptError) this.live.set(build.id, { phase: "fixing", tries, at: Date.now() }); else this.live.delete(build.id);
      throw Object.assign(error as Error, { buildId: build.id });
    } finally { await rm(files, { recursive: true, force: true }).catch(() => {}); this.engine.prepare(); }
  }

  /** New sizes from the sliders: a quick look that is not saved yet. */
  async attempt(id: string, n: unknown, values: Record<string, number>, signal?: AbortSignal) {
    await this.ready;
    const build = this.store.get(id), version = this.store.version(build, n), files = await this.store.draft(), key = randomUUID();
    try {
      const report = await this.engine.run({ code: await this.store.code(id, version.n), values: { ...version.values, ...values } }, files, signal);
      this.#trials.set(key, { build: id, folder: files, version: version.n, at: Date.now() });
      for (const [old, trial] of [...this.#trials].slice(0, -4)) { this.#trials.delete(old); void rm(trial.folder, { recursive: true, force: true }).catch(() => {}); }
      return { trial: key, report };
    } catch (error) { await rm(files, { recursive: true, force: true }).catch(() => {}); throw error; }
  }

  /** Keeps slider sizes as a new version, after the full checks. */
  async keep(id: string, n: unknown, values: Record<string, number>, signal?: AbortSignal) {
    await this.ready;
    const version = this.store.version(this.store.get(id), n), merged = { ...version.values, ...values }, files = await this.store.draft();
    try {
      const code = await this.store.code(id, version.n), report = await this.engine.run({ code, values: merged, full: true }, files, signal);
      const before = new Map(version.report.sizes.map(s => [s.name, s.value])), changed = report.sizes.filter(s => before.get(s.name) !== s.value);
      const title = changed.length === 1 ? `${changed[0].name} ${changed[0].value} mm` : "New sizes";
      return await this.store.add(id, { title, reason: changed.length > 1 ? changed.map(s => `${s.name} ${s.value}`).join(", ") : "", code, values: merged, report, files });
    } finally { await rm(files, { recursive: true, force: true }).catch(() => {}); }
  }

  /** Files to print or open elsewhere, made once for each version. */
  async export(id: string, n: unknown, format: BuildFormat, signal?: AbortSignal): Promise<{ version: number; files: string[] }> {
    await this.ready;
    const build = this.store.get(id), version = this.store.version(build, n), folder = this.store.folder(id, version.n), key = `${id}/${version.n}/${format}`;
    if (format !== "step" && !version.report.parts.some(p => p.made === "print")) throw new BuildScriptError("This build has no part to print. Export STEP instead.");
    const known = version.report.files.filter(f => f.endsWith("." + format));
    if (known.length && (await Promise.all(known.map(f => this.store.exists(join(folder, f))))).every(Boolean)) return { version: version.n, files: known };
    let work = this.#exports.get(key);
    if (!work) {
      work = (async () => {
        const files = await this.store.draft();
        try {
          const report = await this.engine.run({ code: await this.store.code(id, version.n), values: version.values, exports: [format] }, files, signal);
          for (const name of report.files) { await rm(join(folder, name), { force: true }); await rename(join(files, name), join(folder, name)); }
          return report.files;
        } finally { await rm(files, { recursive: true, force: true }).catch(() => {}); }
      })().finally(() => this.#exports.delete(key));
      this.#exports.set(key, work);
    }
    return { version: version.n, files: await work };
  }

  /** The path of one file of a version or a trial, or a 404. */
  async file(id: string, name: unknown, n?: unknown, trial?: string | null) {
    await this.ready;
    const missing = () => Object.assign(Error("This file is no longer available."), { status: 404 });
    if (!buildFile(name)) throw missing();
    const found = trial ? this.#trials.get(trial) : undefined;
    if (trial && found?.build !== id) throw missing();
    const path = join(found ? found.folder : this.store.folder(id, this.store.version(this.store.get(id), n).n), name);
    if (!await this.store.exists(path)) throw missing();
    return path;
  }

  async dispose() { await this.engine.dispose(); await this.store.drain(); await this.store.clean(); }
}

/** What the phone shows while the chat behind a build works. */
export function buildStatus(build: Build, live: Live | undefined, agent: any): { state: "working" | "ready" | "waiting" | "empty"; text: string; tries: number } {
  const working = !!agent && agent.status !== undefined && agent.status !== "idle", tries = live?.tries ?? 0;
  if (working) {
    const text = live?.phase === "building" ? (tries > 1 ? `Building and checking, try ${tries}` : "Building the solid and checking it")
      : live?.phase === "fixing" ? "Fixing a mistake it found" : build.versions.length ? "Working on your change" : "Designing the parts";
    return { state: "working", text, tries };
  }
  let said = "";
  try { said = assistantExcerpt(agent?.session?.snapshotEvents?.() ?? [], 600).replace(/ ([?!.,])/g, "$1"); } catch { /* The chat may be closed. */ }
  if (build.versions.length) return { state: "ready", text: said, tries: 0 };
  return said ? { state: "waiting", text: said, tries } : { state: "empty", text: "", tries };
}

/** The builds of the running HUB, for a project's page. */
let shownBuilds: () => { id: string; title: string; updatedAt: number; sessionId?: string; current: number }[] = () => [];
export const listedBuilds = () => shownBuilds();

export function installBuilds(ctx: any, options: { root?: string; engine?: BuildEngine } = {}): () => Promise<void> {
  if (!ctx.webServer?.register) return async () => {};
  const root = options.root ?? buildsRoot();
  const builds = new Builds(new BuildsStore(root), options.engine ?? new BuildEngine(join(root, "engine")));
  const off: (() => void)[] = [], stop = new AbortController(), shown = () => builds.store.list();
  shownBuilds = shown;
  const agentOf = (id?: string) => { try { return id ? ctx.agents?.get?.(id) : undefined; } catch { return undefined; } };
  const sessionOf = (exec: any) => { const h = exec.agent?.session?.header; return (h?.origin === "subagent" && h.parentSession ? h.parentSession : h?.id) as string | undefined; };
  const reg = (spec: any) => { const remove = ctx.tools?.register?.(spec); if (typeof remove === "function") off.push(remove); };

  // The picture goes back inside the result, so the assistant always sees what it made.
  const pictures = new WeakMap<object, unknown[]>();
  const sees = async (exec: any) => {
    const route = exec.agent?.session?.requestHeader?.()?.config;
    if (!route?.provider || !route.model || !ctx.llm?.resolveModelInfo || !ctx.attachments?.saveImage) return false;
    return (await ctx.llm.resolveModelInfo(route.provider, route.model, exec.signal).catch(() => undefined))?.inputModalities?.includes("image") === true;
  };
  const output = { schema: { type: "string" }, render: (_a: any, v: any) => [{ type: "text", text: String(v) }] };

  reg({
    name: "hub_build_save",
    description: "Design or change a physical object for the user (3D printing, a box, bracket, holder, case or mechanism): builds a real solid from your build123d script, checks it and gives you pictures. A sound result is saved as a new version under Apps, Builds on their phone; problems come back to you to fix first. Call hub_builds with action guide before your first script.",
    parameters: { type: "object", properties: {
      id: { type: "string", description: "The build to change. Omit for a new one." },
      name: { type: "string", description: "Short name of the object, for a new build." },
      code: { type: "string", description: "The whole script." },
      change: { type: "string", description: "What changed, at most five words." },
      reason: { type: "string", description: "Why, in one short sentence, when the user gave a reason or you fixed a fault." },
      accept_problems: { type: "boolean", description: "Only when a reported problem is intended, for example a press fit; say so to the user." },
    }, required: ["code"], additionalProperties: false },
    output,
    async execute(args: any, exec: any) {
      const sessionId = sessionOf(exec), bound = sessionId ? builds.store.ofSession(sessionId) : undefined;
      // The first script in a chat opened from the Builds page fills that build.
      const id = typeof args.id === "string" && args.id ? args.id : bound && !bound.versions.length ? bound.id : undefined;
      let result;
      try {
        result = await builds.save({ id, name: args.name, code: String(args.code ?? ""), change: args.change, reason: args.reason, accept: args.accept_problems === true, sessionId, values: id && builds.store.get(id).versions.length ? kept(builds.store.get(id), String(args.code ?? "")) : undefined }, exec.signal);
      } catch (error: any) {
        if (error instanceof BuildScriptError) throw Error(`${error.message}\nNothing was saved${error.buildId ? ` (build ${error.buildId})` : ""}. Fix the script and call hub_build_save again${error.buildId ? " with this id" : ""}.`);
        throw error;
      }
      const head = result.saved ? `Saved "${result.build.title}" version ${result.build.current} (build ${result.build.id}). The user can open it under Apps, Builds.` : `Not saved: fix the problems below and call hub_build_save again with id ${result.build.id}.`;
      const seeing = await sees(exec);
      const text = `${head}\n${describeReport(result.report)}\n${seeing ? "Check the pictures below against the request before you answer." : "Your model cannot look at pictures; check the sizes above with extra care and tell the user you could not look at it."}`;
      if (seeing) {
        const attachment = await ctx.attachments.saveImage({ data: result.picture, mediaType: "image/png", name: "Build check.png" });
        pictures.set(exec, [{ type: "text", text }, { type: "image", attachment }]);
      }
      return text;
    },
    finalizeContent(exec: any, result: any) { const content = pictures.get(exec); pictures.delete(exec); return content && !result.isError ? content : undefined; },
  });

  reg({
    name: "hub_builds",
    description: "The user's 3D builds: guide (how to write a script; read once), list, read (script, sizes and checks of one build), export (stl, 3mf or step files on this PC, to send with hub_send_file).",
    parameters: { type: "object", properties: { action: { type: "string", enum: ["guide", "list", "read", "export"] }, id: { type: "string" }, version: { type: "integer" }, format: { type: "string", enum: ["stl", "3mf", "step"] } }, required: ["action"], additionalProperties: false },
    output,
    async execute(args: any, exec: any) {
      await builds.ready;
      if (args.action === "guide") { builds.engine.prepare(); return BUILDS_GUIDE; }
      if (args.action === "list") return JSON.stringify(builds.store.list().slice(0, 60).map(b => ({ id: b.id, name: b.title, version: b.current, updated: new Date(b.updatedAt).toISOString() })));
      const build = builds.store.get(args.id), version = builds.store.version(build, args.version);
      if (args.action === "read") {
        builds.engine.prepare();
        return `"${build.title}" version ${version.n}${version.title ? `: ${version.title}` : ""}\n${Object.keys(version.values).length ? `The user set: ${JSON.stringify(version.values)}. Keep these.\n` : ""}${describeReport(version.report)}\n\nScript:\n${await builds.store.code(build.id, version.n)}`;
      }
      const format = String(args.format ?? "3mf");
      if (!FORMATS.has(format)) throw Error("format is stl, 3mf or step.");
      const made = await builds.export(build.id, version.n, format as BuildFormat, exec.signal);
      return `${NAME[format as BuildFormat]} files: ${made.files.map(f => join(builds.store.folder(build.id, made.version), f)).join(", ")}`;
    },
  });

  const section = ctx.systemPrompt?.section?.({ name: "hub:build-chat", order: 94, text: (context: any) => {
    const build = builds.store.ofSession(String(context.scope?.id ?? ""));
    return build ? buildChatPrompt(build.id) : "";
  } });
  if (typeof section === "function") off.push(section);

  const send = (res: ServerResponse, code: number, value: unknown) => { res.writeHead(code, { "content-type": "application/json; charset=utf-8", "cache-control": "no-store", "x-content-type-options": "nosniff" }); res.end(JSON.stringify(value)); };
  const allowed = (req: IncomingMessage, res: ServerResponse) => {
    const reject = ctx.connection.requestRejection(req);
    if (reject || req.headers["sec-fetch-site"] === "cross-site" || req.headers["x-hub-builds"] !== "1") { send(res, reject ?? 403, { error: "unauthorized" }); return false; }
    return true;
  };
  const fail = (res: ServerResponse, error: any) => {
    // A script that no longer builds is not the phone's mistake; its text helps the assistant, not the user.
    const text = error instanceof BuildScriptError ? "These sizes do not give a sound shape. Try others, or ask for a change." : String(error?.message ?? error).slice(0, 300);
    send(res, error?.status ?? (error instanceof BuildScriptError ? 422 : error instanceof BuildEngineError ? 503 : 400), { error: text });
  };
  const summary = (b: Build) => {
    const v = b.versions.find(v => v.n === b.current);
    return { id: b.id, title: b.title, request: b.request, sessionId: b.sessionId ?? null, createdAt: b.createdAt, updatedAt: b.updatedAt, current: b.current, size: v?.report.size ?? [], parts: v?.report.parts.length ?? 0, status: buildStatus(b, builds.live.get(b.id), agentOf(b.sessionId)) };
  };
  const detail = (b: Build) => ({ ...summary(b), versions: b.versions.map(v => ({ n: v.n, title: v.title, reason: v.reason, createdAt: v.createdAt })), report: b.versions.find(v => v.n === b.current)?.report ?? null });
  const numbers = (value: any) => Object.fromEntries(Object.entries(value && typeof value === "object" ? value : {}).filter((e): e is [string, number] => typeof e[1] === "number" && Number.isFinite(e[1])).slice(0, 24));

  off.push(ctx.webServer.register({ kind: "exact", path: "/api/hub/builds", async handler(req: IncomingMessage, res: ServerResponse) {
    if (!allowed(req, res)) return;
    try {
      await builds.ready;
      if (req.method === "GET") {
        const id = new URL(req.url ?? "/", "http://hub.invalid").searchParams.get("id");
        if (id) { send(res, 200, { build: detail(builds.store.get(id)) }); return; }
        send(res, 200, { installed: builds.engine.installed(), builds: builds.store.list().map(summary) }); return;
      }
      if (req.method !== "POST") { send(res, 405, { error: "method-not-allowed" }); return; }
      const chunks: Buffer[] = []; let size = 0;
      for await (const chunk of req) { size += chunk.length; if (size > 32_768) throw Object.assign(Error("This is too long."), { status: 413 }); chunks.push(chunk as Buffer); }
      const input = JSON.parse(Buffer.concat(chunks).toString("utf8") || "{}"), id = String(input.id ?? "");
      switch (input.action) {
        case "create": {
          if (!builds.engine.installed()) throw new BuildEngineError("The 3D tools are not installed on your PC yet. Ask your assistant to set them up.");
          const sessionId = String(input.sessionId ?? "");
          if (!/^[A-Za-z0-9][A-Za-z0-9._-]{0,199}$/.test(sessionId) || sessionId.startsWith("hub-")) throw Error("Choose a conversation.");
          if (!cleanLine(input.request, 2000)) throw Error("Say what to build.");
          builds.engine.prepare();
          send(res, 200, { build: detail(builds.store.ofSession(sessionId) ?? await builds.store.create({ request: input.request, sessionId })) }); return;
        }
        // The chat of a build was deleted, or the assistant made it elsewhere.
        case "bind": send(res, 200, { build: detail(await builds.store.bind(id, String(input.sessionId ?? "").slice(0, 200))) }); return;
        case "prepare": builds.engine.prepare(); send(res, 200, { ok: true }); return;
        case "try": send(res, 200, await builds.attempt(id, input.version, numbers(input.values), stop.signal)); return;
        case "keep": send(res, 200, { build: detail(await builds.keep(id, input.version, numbers(input.values), stop.signal)) }); return;
        case "use": send(res, 200, { build: detail(await builds.store.use(id, input.version)) }); return;
        case "rename": send(res, 200, { build: detail(await builds.store.rename(id, input.title)) }); return;
        case "delete": await builds.store.remove(id); builds.live.delete(id); send(res, 200, { builds: builds.store.list().map(summary) }); return;
        case "export":
          if (!FORMATS.has(input.format)) throw Error("Choose STL, 3MF or STEP.");
          send(res, 200, await builds.export(id, input.version, input.format, stop.signal)); return;
        default: send(res, 400, { error: "unknown-action" });
      }
    } catch (error) { fail(res, error); }
  } }));
  off.push(ctx.webServer.register({ kind: "exact", path: "/api/hub/builds/file", async handler(req: IncomingMessage, res: ServerResponse) {
    if (!allowed(req, res)) return;
    try {
      if (req.method !== "GET") { send(res, 405, { error: "method-not-allowed" }); return; }
      const query = new URL(req.url ?? "/", "http://hub.invalid").searchParams;
      const data = await readFile(await builds.file(String(query.get("id") ?? ""), query.get("name"), query.get("version") ?? undefined, query.get("trial")));
      res.writeHead(200, { "content-type": String(query.get("name")).endsWith(".png") ? "image/png" : "application/octet-stream", "content-length": data.length, "cache-control": "private, no-store", "x-content-type-options": "nosniff" });
      res.end(data);
    } catch (error) { fail(res, error); }
  } }));

  // A turn that ended leaves no half-finished step behind.
  const offTurn = ctx.on?.("session/event", (session: any, event: any) => {
    if (event?.type !== "turn/end") return;
    const build = builds.store.ofSession(session?.header?.id); if (build) builds.live.delete(build.id);
  }, { global: true });
  if (typeof offTurn === "function") off.push(offTurn);
  return async () => { stop.abort(); if (shownBuilds === shown) shownBuilds = () => []; off.forEach(f => f()); await builds.dispose(); };
}

/** Sizes the user set with the sliders, for a new script that still has them. */
function kept(build: Build, code: string) {
  const values = build.versions.find(v => v.n === build.current)?.values ?? {};
  return Object.fromEntries(Object.entries(values).filter(([name]) => code.includes(JSON.stringify(name)) || code.includes(`'${name}'`)));
}
