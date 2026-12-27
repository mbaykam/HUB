// The Files page of the iPhone app: everything HUB keeps, sent in a chat, made
// by the assistant or added by hand. It says when a file came and from which
// chat, finds words inside files, and gives names and deletes with a way back.

import type { IncomingMessage, ServerResponse } from "node:http";
import { mkdir, readdir, readFile, rm, stat } from "node:fs/promises";
import { extname, join } from "node:path";
import type { KnowledgeAsset } from "../knowledge-contract.ts";
import { FILE_PART_BYTES, FileRefusal, readCommand, readStretch, safeFileName, sendPicture, sendStretch } from "./file-answers.ts";
import { KEPT_FILE_MAX, type KnowledgeAssets } from "./knowledge-assets.ts";
import { knowledgeTextForms } from "./knowledge-recall.ts";
import { terms } from "./knowledge-retrieval.ts";
import { PCFiles } from "./pc-files.ts";
import { SmallPictures } from "./small-pictures.ts";

export const FILES_KEPT_DAYS = 30;
const DAY = 24 * 3600_000;
export type FileKind = "picture" | "document" | "sound" | "video" | "code" | "app" | "other";
interface Origin { at: number; by: "user" | "assistant"; chat?: { id: string; title: string } }
export interface SavedFile extends Partial<Omit<Origin, "at">> { id: string; name: string; mediaType: string; bytes: number; kind: FileKind; added: number; removed?: number }

/** What a file is to a person. Programs the assistant wrote are not documents. */
export function fileKind(asset: { name: string; mediaType: string }): FileKind {
  const name = asset.name.toLowerCase(), type = asset.mediaType;
  if (/\.html?$/.test(name) || type === "text/html") return "app";
  if (/\.(py|m?[jt]sx?|cjs|ps1|psm1|bat|cmd|sh|swift|java|kt|c|h|cpp|cs|go|rs|rb|php|css|sql|ya?ml|toml|ini|json|xml|ipynb|scad|gcode)$/.test(name)) return "code";
  if (type.startsWith("image/") || /\.(heic|heif|avif|tiff?|bmp|psd)$/.test(name)) return "picture";
  if (type.startsWith("audio/") || /\.(amr|aiff?|opus)$/.test(name)) return "sound";
  if (type.startsWith("video/") || /\.(avi|mkv)$/.test(name)) return "video";
  if (type.startsWith("text/") || /\.(pdf|docx?|docm|dotx|xlsx?|xlsm|pptx?|pptm|ppsx|od[tsp]|rtf|epub|eml|txt|md|csv|tsv|log|tex|pages|numbers|key|ics|vcf)$/.test(name)) return "document";
  return "other";
}

export class SavedFiles {
  #origins = new Map<string, { version: number; found: [string, Origin][] }>();
  #swept = 0;
  #arriving?: PCFiles;
  constructor(readonly assets: KnowledgeAssets, readonly notes: () => Promise<string[]> = async () => [], readonly pictures = new SmallPictures()) {}

  /** The first message each file came with. Archives that did not change are not read again. */
  async #from() {
    const folder = join(this.assets.root, "conversations"), first = new Map<string, Origin>();
    const names = (await readdir(folder).catch(() => [] as string[])).filter(name => /^conversation-[a-f0-9]{32}\.json$/.test(name)), here = new Set(names);
    for (const old of this.#origins.keys()) if (!here.has(old)) this.#origins.delete(old);
    for (let at = 0; at < names.length; at += 16) await Promise.all(names.slice(at, at + 16).map(async name => {
      const file = join(folder, name), version = (await stat(file).catch(() => undefined))?.mtimeMs ?? 0;
      if (this.#origins.get(name)?.version === version) return;
      const found: [string, Origin][] = [];
      try {
        const record = JSON.parse(await readFile(file, "utf8"));
        const chat = typeof record.sessionId === "string" ? { id: record.sessionId, title: String(record.title ?? "").slice(0, 120) } : undefined;
        for (const message of record.messages ?? []) for (const asset of message.assets ?? []) found.push([asset.id, { at: message.at, by: message.role === "user" ? "user" : "assistant", ...(chat ? { chat } : {}) }]);
      } catch { /* an unreadable archive says nothing about its files */ }
      this.#origins.set(name, { version, found });
    }));
    for (const { found } of this.#origins.values()) for (const [id, origin] of found) if (!first.has(id) || origin.at < first.get(id)!.at) first.set(id, origin);
    return first;
  }

  async #shown(asset: KnowledgeAsset, from: Map<string, Origin>): Promise<SavedFile> {
    const origin = from.get(asset.id), kept = asset.added ?? Math.round((await stat(this.assets.record(asset.id)).catch(() => undefined))?.mtimeMs ?? 0);
    return { id: asset.id, name: asset.name, mediaType: asset.mediaType, bytes: asset.bytes, kind: fileKind(asset), added: origin ? Math.min(origin.at, kept || origin.at) : kept,
      ...(origin ? { by: origin.by, ...(origin.chat ? { chat: origin.chat } : {}) } : {}), ...(asset.removed ? { removed: asset.removed } : {}) };
  }

  async list() {
    await this.#sweep().catch(() => {});
    const from = await this.#from(), all = (await this.assets.all()).filter(asset => !asset.gone), files = await Promise.all(all.map(asset => this.#shown(asset, from)));
    return { files: files.filter(file => !file.removed).sort((a, b) => b.added - a.added || a.name.localeCompare(b.name)),
      removed: files.filter(file => file.removed).sort((a, b) => b.removed! - a.removed!), keptDays: FILES_KEPT_DAYS };
  }

  /** Files with these words in their name or text, the best first. */
  async search(value: unknown) {
    const words = typeof value === "string" ? value.trim() : "";
    if (!words || words.length > 200) throw new FileRefusal(400, "Type what you are looking for.");
    const tokens = terms(words), hits = await this.assets.searchFiles(tokens.length ? tokens : knowledgeTextForms(words).slice(0, 4), knowledgeTextForms, 40);
    return { found: hits.map(hit => ({ id: hit.id.replace(/^file:/, ""), text: hit.excerpt.replace(/\s+/g, " ").trim().slice(0, 200) })) };
  }

  async #asset(id: unknown) {
    const asset = typeof id === "string" && /^[a-f0-9]{64}$/.test(id) ? await this.assets.get(id).catch(() => undefined) : undefined;
    if (!asset || asset.gone) throw new FileRefusal(404, "This file is not here any more.");
    return asset;
  }
  async #path(id: unknown) {
    const asset = await this.#asset(id);
    try { return await this.assets.path(asset.path); } catch { throw new FileRefusal(404, "This file is not here any more."); }
  }
  async picture(id: unknown) { return this.pictures.get(await this.#path(id)); }
  async read(id: unknown, offset: number) { return readStretch(await this.#path(id), offset); }

  /** Takes the next stretch of a file from the phone; with the last one it is kept. */
  async receive(input: { id: unknown; name: unknown; total: number; offset: number; hash: unknown }, body: AsyncIterable<Uint8Array>) {
    if (input.total > KEPT_FILE_MAX) throw new FileRefusal(413, "Files here can be up to 200 MB. Send larger ones to a folder on your PC.");
    if (input.total === 0) throw new FileRefusal(400, "This file is empty.");
    const folder = join(this.assets.root, "arriving"); await mkdir(folder, { recursive: true, mode: 0o700 });
    this.#arriving ??= new PCFiles(folder, join(this.assets.root, "arriving-parts"));
    const answer = await this.#arriving.receive({ ...input, folder }, body);
    if (!answer.done || !("path" in answer) || !answer.path) return { received: answer.received, done: false };
    try { const asset = await this.assets.save(await readFile(answer.path), safeFileName(input.name), true); return { received: answer.received, done: true, name: asset.name, file: asset.id }; }
    finally { await rm(answer.path, { force: true }); }
  }

  async rename(id: unknown, value: unknown) {
    const asset = await this.#asset(id), name = safeFileName(value, extname(asset.name));
    await this.assets.change(asset.id, now => ({ ...now, name }));
    return { id: asset.id, name };
  }

  async remove(ids: unknown, back = false) {
    if (!Array.isArray(ids) || !ids.length || ids.length > 500) throw new FileRefusal(400, "Choose a file.");
    const chosen = await Promise.all(ids.map(id => this.#asset(id))), at = Date.now();
    for (const asset of chosen) await this.assets.change(asset.id, ({ removed, ...now }) => back ? now : { ...now, removed: removed ?? at });
    return { ids: chosen.map(asset => asset.id) };
  }

  /** What was deleted long enough ago goes for good, unless a note still shows it. */
  async #sweep() {
    if (Date.now() - this.#swept < DAY) return; this.#swept = Date.now();
    const old = (await this.assets.all()).filter(asset => asset.removed && !asset.gone && Date.now() - asset.removed > FILES_KEPT_DAYS * DAY);
    if (!old.length) return;
    const notes = await this.notes();
    for (const asset of old) if (!notes.some(note => note.includes(asset.id.slice(0, 12)))) await this.assets.erase(asset.id);
  }
}

export function createSavedFilesHandler(files: SavedFiles, reject: (request: IncomingMessage) => number | undefined, ready: Promise<unknown> = Promise.resolve()) {
  const send = (res: ServerResponse, status: number, value: unknown) => { res.writeHead(status, { "content-type": "application/json; charset=utf-8", "cache-control": "no-store", "x-content-type-options": "nosniff" }); res.end(JSON.stringify(value)); };
  return async (req: IncomingMessage, res: ServerResponse) => {
    const rejected = reject(req);
    if (rejected || req.headers["sec-fetch-site"] === "cross-site" || req.headers["x-hub-files"] !== "1") { send(res, rejected ?? 403, { error: "unauthorized" }); return; }
    try {
      await ready;
      const url = new URL(req.url ?? "", "http://localhost"), step = url.pathname.slice("/api/hub/files".length), ask = url.searchParams;
      if (step === "" && req.method === "GET") { send(res, 200, await files.list()); return; }
      if (step === "/search" && req.method === "GET") { send(res, 200, await files.search(ask.get("q"))); return; }
      if (step === "/picture" && req.method === "GET") { sendPicture(res, await files.picture(ask.get("id"))); return; }
      if (step === "/file" && req.method === "GET") { sendStretch(res, (await files.read(ask.get("id"), Number(ask.get("offset") ?? 0))).data); return; }
      if (step === "/file" && req.method === "POST") {
        if (Number(req.headers["content-length"]) > FILE_PART_BYTES) throw new FileRefusal(413, "This part is too large.");
        const whole = (name: string) => ask.has(name) ? Number(ask.get(name)) : NaN;
        send(res, 200, await files.receive({ id: ask.get("id"), name: ask.get("name"), total: whole("total"), offset: whole("offset"), hash: ask.get("hash") }, req)); return;
      }
      if (step === "/change" && req.method === "POST") {
        const command = await readCommand(req);
        if (command.action === "rename") { send(res, 200, await files.rename(command.id, command.name)); return; }
        if (command.action === "remove" || command.action === "restore") { send(res, 200, await files.remove(command.ids, command.action === "restore")); return; }
        throw new FileRefusal(400, "Not available");
      }
      throw new FileRefusal(["", "/search", "/picture", "/file", "/change"].includes(step) ? 405 : 404, "Not available");
    } catch (error) {
      if (res.headersSent || res.destroyed) return;
      send(res, error instanceof FileRefusal ? error.status : 503, { error: error instanceof FileRefusal ? error.message : "Your files could not be reached right now. Try again." });
    }
  };
}
