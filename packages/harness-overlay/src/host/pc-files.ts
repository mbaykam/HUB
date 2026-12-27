// The PC page of the iPhone app: the owner's own files on this PC, to look
// through, take to the phone and put here, and the clipboard. Only the owner's
// user folder is reachable, and nothing hidden in it (keys, app data, HUB's own).

import type { IncomingMessage, ServerResponse } from "node:http";
import { spawn } from "node:child_process";
import { createHash } from "node:crypto";
import { constants, createReadStream } from "node:fs";
import { copyFile, link, mkdir, open, readdir, realpath, rename, rm, stat, statfs, utimes } from "node:fs/promises";
import { homedir, totalmem, freemem, uptime } from "node:os";
import { basename, dirname, extname, isAbsolute, join, relative, resolve, sep } from "node:path";
import { FILE_PART_BYTES, FileRefusal as PCFilesError, HIDDEN, readCommand, readStretch, safeFileName, sendPicture, sendStretch } from "./file-answers.ts";
import { foldKnowledgeText } from "./knowledge-words.ts";
import { SmallPictures } from "./small-pictures.ts";

export const PC_PART_BYTES = FILE_PART_BYTES, PC_FILE_MAX_BYTES = 4 * 1024 ** 3, PC_LIST_MAX = 1000, PC_CLIPBOARD_MAX = 200_000;
const PLACES = ["Desktop", "Documents", "Downloads", "Pictures", "Videos", "Music"], KEEP_FREE = 1024 ** 3, DAY = 24 * 3600_000;
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

export { PCFilesError, safeFileName };
export interface PCEntry { name: string; path: string; folder: boolean; bytes: number; modified: number }
/** Puts files where Windows can bring them back from. */
export type RecycleBin = (paths: string[]) => Promise<void>;
export interface PCClipboard { read(): Promise<string>; write(text: string): Promise<void> }

const code = (error: unknown) => (error as NodeJS.ErrnoException)?.code;
const inside = (root: string, path: string) => { const way = relative(root, path); return way === "" || !isAbsolute(way) && way !== ".." && !way.startsWith(".." + sep); };

export class PCFiles {
  #busy = new Map<string, Promise<unknown>>();
  #swept = 0;
  constructor(readonly home = homedir(), readonly parts = join(homedir(), ".dsh", "hub-pc-files"), readonly bin: RecycleBin = windowsRecycleBin, readonly pictures = new SmallPictures()) {}

  /** The real place of a path, or a refusal: links that lead out count as out. */
  async where(value: unknown): Promise<string> {
    if (typeof value !== "string" || !value || value.length > 1000 || /[\u0000-\u001f]/.test(value) || !isAbsolute(value)) throw new PCFilesError(400, "This is not a place on the PC.");
    const home = await realpath(this.home), asked = resolve(value);
    let real: string;
    try { real = await realpath(asked); } catch { throw new PCFilesError(404, "This is not on the PC any more."); }
    // The user folder can have two names (RUNNER~1, or a link to it); HUB gives out paths with the real one.
    const named = inside(home, asked) ? home : resolve(this.home);
    for (const [root, path] of [[named, asked], [home, real]] as const) {
      const steps = relative(root, path).split(sep).filter(Boolean);
      if (!inside(root, path) || steps.some(step => HIDDEN.test(step) || step.includes(":"))) throw new PCFilesError(423, "Only your own folders can be opened from the phone.");
    }
    return real;
  }

  async #entries(folder: string): Promise<PCEntry[]> {
    let found;
    try { found = await readdir(folder, { withFileTypes: true }); }
    catch (error) { throw code(error) === "ENOTDIR" ? new PCFilesError(400, "This is a file.") : new PCFilesError(423, "Windows does not let HUB open this folder."); }
    const names = found.filter(item => !HIDDEN.test(item.name) && (item.isDirectory() || item.isFile()));
    const entries: PCEntry[] = [];
    // A folder with thousands of files does not open thousands of files at once.
    for (let at = 0; at < names.length; at += 64) entries.push(...(await Promise.all(names.slice(at, at + 64).map(async item => {
      const path = join(folder, item.name), info = await stat(path).catch(() => undefined);
      return info ? [{ name: item.name, path, folder: item.isDirectory(), bytes: item.isDirectory() ? 0 : info.size, modified: Math.round(info.mtimeMs) }] : [];
    }))).flat());
    return entries;
  }

  async list(value: unknown) {
    const folder = await this.where(value), all = await this.#entries(folder);
    all.sort((a, b) => Number(b.folder) - Number(a.folder) || a.name.localeCompare(b.name, undefined, { numeric: true, sensitivity: "base" }));
    const home = await realpath(this.home);
    return { path: folder, name: folder === home ? "Home" : basename(folder), ...(folder === home ? {} : { parent: dirname(folder) }), entries: all.slice(0, PC_LIST_MAX), total: all.length };
  }

  /** The folders to start from, the newest files in them, and how the PC is doing. */
  async overview() {
    const home = await realpath(this.home), places: { name: string; path: string }[] = [], recent: PCEntry[] = [];
    for (const name of PLACES) for (const path of [join(home, "OneDrive", name), join(home, name)]) {
      if (places.some(place => place.name === name) || !(await stat(path).catch(() => undefined))?.isDirectory()) continue;
      places.push({ name, path });
      if (["Desktop", "Documents", "Downloads"].includes(name)) recent.push(...(await this.#entries(path).catch(() => [])).filter(entry => !entry.folder));
    }
    const disk = await statfs(home).catch(() => undefined);
    return { home, places, recent: recent.sort((a, b) => b.modified - a.modified).slice(0, 12),
      status: { memoryTotal: totalmem(), memoryFree: freemem(), ...(disk ? { diskTotal: disk.blocks * disk.bsize, diskFree: disk.bavail * disk.bsize } : {}), upSeconds: Math.round(uptime()) } };
  }

  /** One stretch of a file. `modified` is what the phone saw when it began. */
  async read(value: unknown, offset: number, modified?: number) {
    return readStretch(await this.where(value), offset, modified);
  }
  async picture(value: unknown) { return this.pictures.get(await this.where(value)); }

  /** Files and folders by name in the owner's own folders. It stops after a
   * while: a list that comes at once is worth more than every last file. */
  async search(value: unknown, patience = 2500) {
    const words = foldKnowledgeText(typeof value === "string" ? value : "").split(/\s+/).filter(Boolean).slice(0, 8);
    if (!words.length || words.join("").length > 200) throw new PCFilesError(400, "Type what you are looking for.");
    const { places } = await this.overview(), until = Date.now() + patience, found: { path: string; name: string; folder: boolean; rank: number }[] = [];
    let level = places.map(place => place.path), complete = true;
    for (let depth = 0; level.length && complete; depth++) {
      const next: string[] = [];
      for (let at = 0; at < level.length; at += 64) {
        if (Date.now() > until) { complete = false; break; }
        await Promise.all(level.slice(at, at + 64).map(async folder => {
          for (const item of await readdir(folder, { withFileTypes: true }).catch(() => [])) {
            if (HIDDEN.test(item.name) || !item.isDirectory() && !item.isFile()) continue;
            const path = join(folder, item.name), name = foldKnowledgeText(item.name);
            if (item.isDirectory() && item.name !== "node_modules") next.push(path);
            // What begins with the words comes first, then what lies nearest.
            if (words.every(word => name.includes(word))) found.push({ path, name: item.name, folder: item.isDirectory(), rank: depth + (name.startsWith(words[0]!) ? 0 : 1000) });
          }
        }));
      }
      level = next;
    }
    const best = found.sort((a, b) => a.rank - b.rank || a.path.length - b.path.length).slice(0, 60);
    const entries = await Promise.all(best.map(async ({ path, name, folder }): Promise<PCEntry | undefined> => {
      const info = await stat(path).catch(() => undefined);
      return info && { name, path, folder, bytes: folder ? 0 : info.size, modified: Math.round(info.mtimeMs) };
    }));
    return { entries: entries.filter(entry => entry !== undefined), complete };
  }

  /** What may be changed: not the user's folder itself nor its main folders. */
  async #own(value: unknown) {
    const path = await this.where(value), { home, places } = await this.overview();
    const fixed = await Promise.all([home, join(home, "OneDrive"), ...places.map(place => place.path)].map(place => realpath(place).catch(() => place)));
    if (fixed.includes(path)) throw new PCFilesError(423, "This folder belongs to Windows and stays as it is.");
    return path;
  }
  async rename(value: unknown, to: unknown) {
    const path = await this.#own(value), name = safeFileName(to, (await stat(path)).isFile() ? extname(path) : ""), target = join(dirname(path), name);
    if (target === path) return { path, name };
    // Only big and small letters changed: for Windows that is the same file.
    if (target.toLowerCase() !== path.toLowerCase() && await stat(target).catch(() => undefined)) throw new PCFilesError(409, "This name is already taken here.");
    try { await rename(path, target); } catch { throw new PCFilesError(423, "Another program on the PC is using this."); }
    return { path: target, name };
  }
  async create(folder: unknown, value: unknown) {
    const path = join(await this.where(folder), safeFileName(value));
    try { await mkdir(path); }
    catch (error) { throw code(error) === "EEXIST" ? new PCFilesError(409, "This name is already taken here.") : new PCFilesError(423, "Windows does not let HUB save in this folder."); }
    return { path, name: basename(path) };
  }
  async recycle(values: unknown) {
    if (!Array.isArray(values) || !values.length || values.length > 200) throw new PCFilesError(400, "Choose a file.");
    const paths: string[] = [], refused = () => new PCFilesError(423, "Windows could not put this in the Recycle Bin. Another program may be using it.");
    for (const value of values) paths.push(await this.#own(value));
    try { await this.bin(paths); } catch { throw refused(); }
    for (const path of paths) if (await stat(path).catch(() => undefined)) throw refused();
    return { count: paths.length };
  }

  /** Unfinished files from the phone are only useful for a while. */
  async #sweep() {
    if (Date.now() - this.#swept < DAY) return; this.#swept = Date.now();
    for (const name of await readdir(this.parts).catch(() => [] as string[])) {
      if (!/^[0-9a-f-]{36}\.part$/.test(name)) continue;
      const file = join(this.parts, name), info = await stat(file).catch(() => undefined);
      if (info && Date.now() - info.mtimeMs > 3 * DAY) await rm(file, { force: true }).catch(() => {});
    }
  }

  /** Takes the next stretch of a file from the phone and says how much is here.
   * With the last one the file appears in its folder, under a free name. */
  async receive(input: { id: unknown; folder: unknown; name: unknown; total: number; offset: number; hash: unknown; modified?: number }, body: AsyncIterable<Uint8Array>) {
    const id = String(input.id ?? "").toLowerCase(), name = safeFileName(input.name), { total, offset } = input;
    if (!uuid.test(id) || !Number.isSafeInteger(total) || total < 0 || !Number.isSafeInteger(offset) || offset < 0 || typeof input.hash !== "string" || !/^[a-f0-9]{64}$/.test(input.hash)) throw new PCFilesError(400, "Invalid file");
    if (total > PC_FILE_MAX_BYTES) throw new PCFilesError(413, "Files can be up to 4 GB.");
    const folder = await this.where(input.folder);
    if (!(await stat(folder)).isDirectory()) throw new PCFilesError(400, "Choose a folder.");
    // One request at a time for one file; the phone asks again after a lost connection.
    const before = this.#busy.get(id), work = (async () => { await before?.catch(() => {}); return this.#take({ id, folder, name, total, offset, hash: input.hash as string, modified: input.modified }, body); })();
    this.#busy.set(id, work);
    try { return await work; } finally { if (this.#busy.get(id) === work) this.#busy.delete(id); }
  }

  async #take(input: { id: string; folder: string; name: string; total: number; offset: number; hash: string; modified?: number }, body: AsyncIterable<Uint8Array>) {
    await mkdir(this.parts, { recursive: true, mode: 0o700 }); void this.#sweep();
    const part = join(this.parts, input.id + ".part"), here = async () => (await stat(part).catch(() => undefined))?.size ?? 0;
    let received = await here();
    if (received === 0) {
      const disk = await statfs(input.folder).catch(() => undefined);
      if (disk && disk.bavail * disk.bsize - input.total < KEEP_FREE) throw new PCFilesError(507, "There is not enough room on the PC.");
    }
    if (input.offset !== received) return { received, done: false };
    const target = await open(part, "a", 0o600); let size = 0;
    try { for await (const chunk of body) { size += chunk.length; if (size > PC_PART_BYTES || received + size > input.total) throw new PCFilesError(413, "This part is too large."); await target.write(chunk); } }
    finally { await target.close(); }
    received = await here();
    if (received < input.total) return { received, done: false };
    const check = createHash("sha256"); for await (const chunk of createReadStream(part)) check.update(chunk);
    if (check.digest("hex") !== input.hash) { await rm(part, { force: true }); throw new PCFilesError(422, "The file changed on the way. Send it again."); }
    if (input.modified && input.modified > 0 && input.modified < Date.now()) await utimes(part, new Date(), new Date(input.modified)).catch(() => {});
    const path = await this.#place(part, input.folder, input.name);
    return { received, done: true, path, name: basename(path) };
  }

  /** Never over another file: "Photo.jpg" becomes "Photo (2).jpg". */
  async #place(part: string, folder: string, name: string) {
    const kind = extname(name), stem = name.slice(0, name.length - kind.length);
    for (let number = 1; number < 1000; number++) {
      const path = join(folder, number === 1 ? name : `${stem} (${number})${kind}`);
      try { await link(part, path); }
      catch (error) {
        if (code(error) === "EEXIST") continue;
        // Another drive, or one without links.
        try { await copyFile(part, path, constants.COPYFILE_EXCL); }
        catch (second) { if (code(second) === "EEXIST") continue; throw new PCFilesError(423, "Windows does not let HUB save in this folder."); }
      }
      await rm(part, { force: true }); return path;
    }
    throw new PCFilesError(409, "This folder already has too many files with this name.");
  }
}

/** The names go in as text, never as part of the command. */
const windowsRecycleBin: RecycleBin = async paths => {
  await shell("$ErrorActionPreference='Stop';[Console]::InputEncoding=[Text.UTF8Encoding]::new($false);Add-Type -AssemblyName Microsoft.VisualBasic;while($null -ne ($p=[Console]::In.ReadLine())){if([IO.Directory]::Exists($p)){[Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($p,'OnlyErrorDialogs','SendToRecycleBin')}elseif([IO.File]::Exists($p)){[Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($p,'OnlyErrorDialogs','SendToRecycleBin')}}", paths.join("\n") + "\n", 60_000);
};

/** The clipboard of the signed-in Windows user. */
export const windowsClipboard: PCClipboard = {
  read: () => shell("[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false);$t=Get-Clipboard -Raw;if($t){[Console]::Out.Write($t)}"),
  write: async text => { await shell("[Console]::InputEncoding=[Text.UTF8Encoding]::new($false);Set-Clipboard -Value ([Console]::In.ReadToEnd())", text); },
};
function shell(script: string, input = "", patience = 10_000): Promise<string> {
  return new Promise((done, fail) => {
    const child = spawn("powershell.exe", ["-NoLogo", "-NoProfile", "-NonInteractive", "-Command", script], { windowsHide: true, stdio: ["pipe", "pipe", "ignore"] });
    const out: Buffer[] = [], timer = setTimeout(() => child.kill(), patience);
    child.stdout.on("data", chunk => out.push(chunk)); child.on("error", error => { clearTimeout(timer); fail(error); });
    child.on("close", result => { clearTimeout(timer); if (result === 0) done(Buffer.concat(out).toString("utf8")); else fail(new PCFilesError(503, "The PC did not answer. Try again.")); });
    child.stdin.on("error", () => {}); child.stdin.end(input, "utf8");
  });
}

export function createPCFilesHandler(files: PCFiles, clipboard: PCClipboard, reject: (request: IncomingMessage) => number | undefined) {
  const send = (res: ServerResponse, status: number, value: unknown) => { res.writeHead(status, { "content-type": "application/json; charset=utf-8", "cache-control": "no-store", "x-content-type-options": "nosniff" }); res.end(JSON.stringify(value)); };
  const whole = (value: string | null) => value !== null && /^\d{1,16}$/.test(value) ? Number(value) : NaN;
  return async (req: IncomingMessage, res: ServerResponse) => {
    const rejected = reject(req);
    if (rejected || req.headers["sec-fetch-site"] === "cross-site" || req.headers["x-hub-pc"] !== "1") { send(res, rejected ?? 403, { error: "unauthorized" }); return; }
    try {
      const url = new URL(req.url ?? "", "http://localhost"), step = url.pathname.slice("/api/hub/pc".length), ask = url.searchParams, modified = ask.has("modified") ? whole(ask.get("modified")) : undefined;
      if (step === "" && req.method === "GET") { send(res, 200, ask.has("path") ? await files.list(ask.get("path")) : await files.overview()); return; }
      if (step === "/file" && req.method === "GET") {
        const part = await files.read(ask.get("path"), whole(ask.get("offset") ?? "0"), modified);
        sendStretch(res, part.data); return;
      }
      if (step === "/file" && req.method === "POST") {
        if (Number(req.headers["content-length"]) > PC_PART_BYTES) throw new PCFilesError(413, "This part is too large.");
        send(res, 200, await files.receive({ id: ask.get("id"), folder: ask.get("folder"), name: ask.get("name"), total: whole(ask.get("total")), offset: whole(ask.get("offset")), hash: ask.get("hash"), modified }, req)); return;
      }
      if (step === "/search" && req.method === "GET") { send(res, 200, await files.search(ask.get("q"))); return; }
      if (step === "/picture" && req.method === "GET") { sendPicture(res, await files.picture(ask.get("path"))); return; }
      if (step === "/change" && req.method === "POST") {
        const command = await readCommand(req);
        if (command.action === "rename") { send(res, 200, await files.rename(command.path, command.name)); return; }
        if (command.action === "folder") { send(res, 200, await files.create(command.path, command.name)); return; }
        if (command.action === "recycle") { send(res, 200, await files.recycle(command.paths)); return; }
        throw new PCFilesError(400, "Not available");
      }
      if (step === "/clipboard" && req.method === "GET") {
        const text = await clipboard.read(); send(res, 200, { text: text.slice(0, PC_CLIPBOARD_MAX), cut: text.length > PC_CLIPBOARD_MAX }); return;
      }
      if (step === "/clipboard" && req.method === "POST") {
        const chunks: Buffer[] = []; let size = 0;
        for await (const chunk of req) { size += chunk.length; if (size > PC_CLIPBOARD_MAX * 4) throw new PCFilesError(413, "This is too long for the clipboard."); chunks.push(Buffer.from(chunk)); }
        let text: unknown; try { text = JSON.parse(Buffer.concat(chunks).toString("utf8"))?.text; } catch { /* below */ }
        if (typeof text !== "string" || !text || text.length > PC_CLIPBOARD_MAX) throw new PCFilesError(400, "There is no text to copy.");
        await clipboard.write(text); send(res, 200, { ok: true }); return;
      }
      throw new PCFilesError(["", "/file", "/clipboard", "/search", "/picture", "/change"].includes(step) ? 405 : 404, "Not available");
    } catch (error) {
      if (res.headersSent || res.destroyed) return;
      send(res, error instanceof PCFilesError ? error.status : 503, { error: error instanceof PCFilesError ? error.message : "The PC could not do this right now. Try again." });
    }
  };
}

export function installPCFiles(ctx: any, files = new PCFiles(), clipboard: PCClipboard = windowsClipboard) {
  return ctx.webServer.register({ kind: "prefix", path: "/api/hub/pc", handler: createPCFilesHandler(files, clipboard, req => ctx.connection.requestRejection(req)) });
}
