import type { IncomingMessage, ServerResponse } from "node:http";
import { createHash } from "node:crypto";
import { createReadStream } from "node:fs";
import { mkdir, open, readdir, readFile, rename, rm, stat, writeFile } from "node:fs/promises";
import { join } from "node:path";
import type { KnowledgeAsset } from "../knowledge-contract.ts";
import { attachedFileText, KnowledgeAssets } from "./knowledge-assets.ts";
import { UPLOAD_MAX_BYTES, UPLOAD_MAX_FILES, UPLOAD_PART_BYTES, UPLOAD_TOTAL_BYTES, uploadId, uploadSession, uploadMarker, type UploadReceipt } from "../upload-contract.ts";

export class UploadError extends Error {
  constructor(readonly status: number, message: string) { super(message); }
}
export type PromptPart = { type: "text"; text: string } | { type: "image"; mediaType: string; name: string; data: string };
export interface PromptRequest {
  requestId: string; sessionId: string; mode: "queue" | "steer"; content: PromptPart[]; clientTimeZone?: string;
}
export interface UploadPorts {
  assets: KnowledgeAssets;
  reject(request: IncomingMessage): 401 | 403 | undefined;
  session(id: string): Promise<boolean>;
  saveImages(inputs: { data: Uint8Array; name: string; mediaType: string }[]): Promise<Record<string, unknown>[]>;
  /** Keeps a copy with the conversation's channel; never fails the upload. */
  kept?(sessionId: string, name: string, data: Uint8Array): Promise<unknown>;
  /** Hands a finished message to the conversation, for /send. */
  prompt?(request: PromptRequest): Promise<{ accepted: boolean }>;
}
const PICTURE = /^image\/(png|jpeg|webp|gif)$/, WEEK = 7 * 24 * 3600_000;
function send(res: ServerResponse, status: number, body: unknown) {
  res.writeHead(status, { "content-type": "application/json", "cache-control": "no-store", "x-content-type-options": "nosniff" });
  res.end(JSON.stringify(body));
}
export async function uploadText(assets: KnowledgeAssets, receipt: UploadReceipt, waitMs?: number, previewChars?: number) {
  const asset = await assets.get(receipt.assetId);

  return `User attachment: ${receipt.name}\n${uploadMarker(receipt.id)}\nOriginal: /api/hub/uploads/${receipt.id}\n${receipt.image ? "A photo was shared. Delegate it to HUB for visual analysis." : await attachedFileText(assets, asset, waitMs, previewChars)}`;
}
function identity(req: IncomingMessage) {
  const id = req.headers["x-hub-upload-id"], sessionId = req.headers["x-hub-session"];
  if (typeof id !== "string" || !uploadId.test(id) || typeof sessionId !== "string" || !uploadSession.test(sessionId)) throw new UploadError(400, "Invalid upload identity");
  return { id: id.toLowerCase(), sessionId };
}
function fileName(req: IncomingMessage) {
  let name: string;
  try { name = decodeURIComponent(String(req.headers["x-hub-file-name"] ?? "")); } catch { throw new UploadError(400, "Invalid file name"); }
  if (!name.trim() || name.length > 240 || /[\u0000-\u001f]/.test(name)) throw new UploadError(400, "Invalid file name");
  return name;
}
const whole = (value: unknown) => typeof value === "string" && /^\d{1,12}$/.test(value) ? Number(value) : NaN;
const shown = (receipt: UploadReceipt) => ({ id: receipt.id, name: receipt.name, bytes: receipt.bytes, mediaType: receipt.mediaType, image: !!receipt.image });

/** Why the conversation did not take the message, in words for the user. */
function refusal(error: any): UploadError {
  const code = String(error?.code ?? ""), reason = String(error?.data?.reason ?? error?.details?.reason ?? "");
  if (reason === "MODEL_DOES_NOT_SUPPORT_IMAGES" || /does not support image input/.test(String(error?.message))) return new UploadError(422, "The chosen model cannot see pictures. Choose another model and send again.");
  if (code === "session/attachment-invalid") return new UploadError(422, "One of the pictures cannot be used. Remove it and send again.");
  if (code === "session/model-unavailable") return new UploadError(422, "The chosen model is not available. Choose another model and send again.");
  if (code === "session/not-found") return new UploadError(404, "This conversation is unavailable");
  return new UploadError(503, "The message could not be delivered. Try again.");
}

/** Binary ingress, not an arbitrary URL fetcher or model proxy. The caller's
 * native session owns the receipt, while Knowledge retains the original.
 *
 * A phone sends a file in parts (POST part) while the user is still writing; a
 * dropped connection goes on where it stopped. The message itself (POST send)
 * then names the uploads and is small, so it arrives on a weak connection. */
export function createUploadsHandler(ports: UploadPorts) {
  const pending = new Map<string, Promise<UploadReceipt>>(), writing = new Map<string, { req: IncomingMessage; done: Promise<unknown> }>();
  const sending = new Map<string, { sessionId: string; work: Promise<unknown> }>(), copied = new Set<string>();
  const parts = join(ports.assets.root, "upload-parts"), sent = join(ports.assets.root, "upload-sent");
  let swept = 0;
  /** Unfinished uploads and send receipts are only useful for a while. */
  async function sweep() {
    if (Date.now() - swept < 3600_000) return; swept = Date.now();
    for (const folder of [parts, sent]) for (const name of await readdir(folder).catch(() => [] as string[])) {
      const file = join(folder, name), info = await stat(file).catch(() => undefined);
      if (info && Date.now() - info.mtimeMs > WEEK) await rm(file, { force: true }).catch(() => {});
    }
  }
  function finish(id: string, sessionId: string, name: string, hash: string, bytes: () => Promise<Buffer>) {
    let job = pending.get(id);
    if (!job) {
      if (pending.size >= UPLOAD_MAX_FILES) throw new UploadError(429, "Several uploads are in progress. Try again shortly");
      job = (async () => {
        const data = await bytes();
        const asset = await ports.assets.save(data, name, true);
        let image: Record<string, unknown> | undefined;
        if (PICTURE.test(asset.mediaType)) {
          [image] = await ports.saveImages([{ data, name: asset.name, mediaType: asset.mediaType }]);
          if (!image || typeof image.attachmentId !== "string") throw Error("Photo could not be prepared");
          await ports.assets.bindImage(image.attachmentId, asset);
        }
        const value: UploadReceipt = { id, sessionId, assetId: asset.id, name: asset.name, bytes: asset.bytes, mediaType: asset.mediaType, ...(image ? { image } : {}) };
        await ports.assets.bindUpload(value);
        // The same file sent twice in one conversation is one file there.
        const copy = sessionId + "\n" + hash;
        if (ports.kept && !copied.has(copy)) { copied.add(copy); if (copied.size > 2000) copied.delete(copied.values().next().value!); await ports.kept(sessionId, asset.name, data).catch(() => {}); }
        // Reading starts now, so the text is usually there when the message is sent.
        void ports.assets.fullText(asset, 1).catch(() => {});
        return value;
      })();
      pending.set(id, job); void job.finally(() => { if (pending.get(id) === job) pending.delete(id); }).catch(() => {});
    }
    return job;
  }
  const owned = (receipt: UploadReceipt, sessionId: string, hash: string) => { if (receipt.sessionId !== sessionId || receipt.assetId !== hash) throw new UploadError(409, "This upload identity belongs to another file"); return receipt; };

  async function part(req: IncomingMessage, res: ServerResponse) {
    const { id, sessionId } = identity(req), name = fileName(req), total = whole(req.headers["x-hub-upload-total"]), hash = String(req.headers["x-hub-upload-hash"] ?? "");
    if (!/^[a-f0-9]{64}$/.test(hash) || !(total > 0)) throw new UploadError(400, "Invalid upload");
    if (total > UPLOAD_TOTAL_BYTES) throw new UploadError(413, "Files must be 200 MB or smaller");
    const answer = (received: number, receipt?: UploadReceipt) => send(res, 200, { received, total, done: !!receipt, ...(receipt ? { receipt: shown(receipt) } : {}) });
    const known = await ports.assets.upload(id);
    if (known) { req.resume(); answer(total, owned(known, sessionId, hash)); return; }
    if (!await ports.session(sessionId)) throw new UploadError(404, "This conversation is unavailable");
    void sweep();
    const file = join(parts, id + ".part"), about = join(parts, id + ".json"), mine = JSON.stringify({ sessionId, hash, total });
    const saved = await readFile(about, "utf8").catch(() => undefined);
    if (saved !== undefined && saved !== mine) throw new UploadError(409, "This upload identity belongs to another file");
    // A phone that lost its connection asks again before this PC noticed: the newer request goes on.
    const before = writing.get(id); if (before) { before.req.destroy(); await before.done.catch(() => {}); }
    const length = async () => (await stat(file).catch(() => undefined))?.size ?? 0;
    const complete = async () => {
      const receipt = await finish(id, sessionId, name, hash, async () => {
        const check = createHash("sha256"); for await (const chunk of createReadStream(file)) check.update(chunk);
        if (check.digest("hex") !== hash) { await rm(file, { force: true }); await rm(about, { force: true }); throw new UploadError(422, "The file changed on the way. Send it again."); }
        return readFile(file);
      });
      await rm(file, { force: true }); await rm(about, { force: true }); return receipt;
    };
    let received = await length();
    if (received === 0) {
      // This PC already has exactly this file: nothing needs to travel.
      const asset = await ports.assets.get(hash).catch(() => undefined);
      const data = asset?.bytes === total ? await ports.assets.read(asset.path).catch(() => undefined) : undefined;
      if (data) { req.resume(); answer(total, await finish(id, sessionId, name, hash, async () => Buffer.from(data.bytes))); return; }
    }
    if (req.method === "GET") { answer(received, received === total ? await complete() : undefined); return; }
    const offset = whole(req.headers["x-hub-upload-offset"]);
    if (Number.isNaN(offset)) throw new UploadError(400, "Invalid upload");
    if (offset !== received) { req.resume(); answer(received, received === total ? await complete() : undefined); return; }
    if (Number(req.headers["content-length"]) > UPLOAD_PART_BYTES) throw new UploadError(413, "This part is too large");
    const work = (async () => {
      await mkdir(parts, { recursive: true, mode: 0o700 }); if (saved === undefined) await writeFile(about, mine, { mode: 0o600 });
      const target = await open(file, "a", 0o600); let size = 0;
      // Bytes are kept as they come, also when the connection drops in the middle.
      try { for await (const chunk of req) { size += chunk.length; if (size > UPLOAD_PART_BYTES || received + size > total) throw new UploadError(413, "This part is too large"); await target.write(chunk); } }
      finally { await target.close(); }
    })();
    const entry = { req, done: work }; writing.set(id, entry);
    try { await work; } catch (error) {
      if (error instanceof UploadError) { await rm(file, { force: true }); await rm(about, { force: true }); throw error; }
      if (!req.complete) return; // The phone is gone; it asks again.
      throw error;
    } finally { if (writing.get(id) === entry) writing.delete(id); }
    received = await length();
    answer(received, received === total ? await complete() : undefined);
  }

  /** How far reading is, for the chip in the message field. */
  async function state(req: IncomingMessage, res: ServerResponse) {
    const { id, sessionId } = identity(req), receipt = await ports.assets.upload(id);
    if (!receipt || receipt.sessionId !== sessionId) throw new UploadError(404, "Attachment unavailable in this conversation");
    const asset = await ports.assets.get(receipt.assetId);
    if (receipt.image) { send(res, 200, { state: "ready", characters: 0 }); return; }
    const text = await ports.assets.fullText(asset, Math.min(whole(req.headers["x-hub-upload-wait"]) || 0, 25) * 1000 + 50);
    send(res, 200, { state: text.state, characters: text.text.length, ...(text.reason ? { reason: text.reason } : {}) });
  }

  async function message(req: IncomingMessage, res: ServerResponse) {
    if (!ports.prompt) throw new UploadError(501, "Not available");
    const chunks: Buffer[] = []; let size = 0;
    for await (const chunk of req) { size += chunk.length; if (size > 200_000) throw new UploadError(413, "The message is too long"); chunks.push(Buffer.from(chunk)); }
    let input: any; try { input = JSON.parse(Buffer.concat(chunks).toString("utf8")); } catch { throw new UploadError(400, "Invalid message"); }
    const { requestId, sessionId, text = "", uploads = [], mode = "queue", clientTimeZone } = input ?? {};
    if (typeof requestId !== "string" || !uploadId.test(requestId) || typeof sessionId !== "string" || !uploadSession.test(sessionId) || typeof text !== "string"
      || !Array.isArray(uploads) || uploads.length > UPLOAD_MAX_FILES || !uploads.every(id => typeof id === "string" && uploadId.test(id)) || !["queue", "steer"].includes(mode)
      || clientTimeZone !== undefined && typeof clientTimeZone !== "string" || !text.trim() && !uploads.length) throw new UploadError(400, "Invalid message");
    const key = requestId.toLowerCase(), note = join(sent, key + ".json");
    // The answer to an earlier try may have been lost on the way: never deliver a message twice.
    const earlier = await readFile(note, "utf8").then(JSON.parse, () => undefined) ?? sending.get(key);
    if (earlier && earlier.sessionId !== sessionId) throw new UploadError(409, "This message belongs to another conversation");
    if (earlier && !earlier.work) { send(res, 200, { accepted: true }); return; }
    let work = sending.get(key)?.work;
    if (!work) {
      work = (async () => {
        const items: { receipt: UploadReceipt; asset: KnowledgeAsset }[] = [];
        for (const id of new Set<string>(uploads.map((value: string) => value.toLowerCase()))) {
          const receipt = await ports.assets.upload(id);
          if (!receipt || receipt.sessionId !== sessionId) throw new UploadError(404, "An attachment is missing. Remove it, add it again and send.");
          if (!items.some(item => item.receipt.assetId === receipt.assetId)) items.push({ receipt, asset: await ports.assets.get(receipt.assetId) });
        }
        const files = items.filter(item => !item.receipt.image), pictures = items.filter(item => item.receipt.image);
        // A short wait only: what is not read by then is read by the assistant when it needs it.
        const room = files.length ? Math.min(18_000, Math.floor(60_000 / files.length)) : 0;
        const texts = await Promise.all(files.map(({ receipt, asset }) => uploadText(ports.assets, receipt, KnowledgeAssets.spoken(asset) ? 1500 : 6000, room)));
        const words = [text.trim(), ...texts].filter(Boolean).join("\n\n"), content: PromptPart[] = words ? [{ type: "text", text: words }] : [];
        for (const { asset } of pictures) content.push({ type: "image", mediaType: asset.mediaType, name: asset.name, data: Buffer.from((await ports.assets.read(asset.path)).bytes).toString("base64") });
        const result = await ports.prompt!({ requestId: key, sessionId, mode, content, ...(clientTimeZone ? { clientTimeZone } : {}) }).catch(error => { throw refusal(error); });
        if (result?.accepted !== true) throw new UploadError(503, "The message could not be delivered. Try again.");
        await mkdir(sent, { recursive: true, mode: 0o700 }); await writeFile(note + ".tmp", JSON.stringify({ sessionId, at: Date.now() }), { mode: 0o600 }); await rename(note + ".tmp", note);
      })();
      sending.set(key, { sessionId, work }); void work.finally(() => sending.delete(key)).catch(() => {});
    }
    await work; send(res, 200, { accepted: true });
  }

  return async (req: IncomingMessage, res: ServerResponse) => {
    const rejected = ports.reject(req);
    if (rejected || req.headers["sec-fetch-site"] === "cross-site") { send(res, rejected ?? 403, { error: "unauthorized" }); return; }
    try {
      const path = new URL(req.url ?? "", "http://localhost").pathname, step = path.slice("/api/hub/uploads/".length);
      if (["draft", "part", "state", "send"].includes(step) && req.headers["x-hub-upload"] !== "1") throw new UploadError(403, "Upload authorization required");
      if (step === "part" && (req.method === "POST" || req.method === "GET")) { await part(req, res); return; }
      if (step === "state" && req.method === "GET") { await state(req, res); return; }
      if (step === "send" && req.method === "POST") { await message(req, res); return; }
      if (req.method === "GET" && step === "draft") {
        const { id, sessionId } = identity(req);
        const receipt=await ports.assets.upload(id);
        if(!receipt||receipt.sessionId!==sessionId)throw new UploadError(404,"Attachment unavailable in this conversation");
        send(res,200,{id:receipt.id,sessionId:receipt.sessionId,name:receipt.name,bytes:receipt.bytes,mediaType:receipt.mediaType,image:!!receipt.image});return;
      }
      if (req.method === "GET" && path.startsWith("/api/hub/uploads/")) {
        const id = step;
        if (!uploadId.test(id)) throw new UploadError(404, "Attachment not found");
        const receipt = await ports.assets.upload(id);
        if (!receipt) throw new UploadError(404, "Attachment not found");
        const asset = await ports.assets.get(receipt.assetId), data = await ports.assets.read(asset.path);
        res.writeHead(200, { "content-type": "application/octet-stream", "content-length": data.bytes.length,
          "content-disposition": `attachment; filename*=UTF-8''${encodeURIComponent(asset.name).replace(/['()]/g, c => "%" + c.charCodeAt(0).toString(16))}`,
          "cache-control": "no-store", "x-content-type-options": "nosniff", "content-security-policy": "sandbox; default-src 'none'" });
        res.end(data.bytes); return;
      }
      if (path !== "/api/hub/uploads" || req.method !== "POST") throw new UploadError(405, "Method not allowed");
      if (req.headers["x-hub-upload"] !== "1") throw new UploadError(403, "Upload authorization required");
      const { id, sessionId } = identity(req), name = fileName(req);
      if (Number(req.headers["content-length"]) > UPLOAD_MAX_BYTES) throw new UploadError(413, "Files must be 25 MB or smaller");
      if (!await ports.session(sessionId)) throw new UploadError(404, "This conversation is unavailable");
      const chunks: Buffer[] = []; let length = 0;
      for await (const chunk of req) { const bytes = Buffer.from(chunk); length += bytes.length; if (length > UPLOAD_MAX_BYTES) throw new UploadError(413, "Files must be 25 MB or smaller"); chunks.push(bytes); }
      if (!length) throw new UploadError(400, "The file is empty");
      const data = Buffer.concat(chunks), hash = createHash("sha256").update(data).digest("hex");
      const receipt = owned(await ports.assets.upload(id) ?? await finish(id, sessionId, name, hash, async () => data), sessionId, hash);
      send(res, 200, { ...shown(receipt), text: await uploadText(ports.assets, receipt) });
    } catch (error) {
      if (res.headersSent || res.destroyed) return;
      send(res, error instanceof UploadError ? error.status : 503, { error: error instanceof UploadError ? error.message : "Upload could not finish. Your file is still available to retry." });
    }
  };
}

type UploadsHandler = ReturnType<typeof createUploadsHandler>;
/** One route for sending files and everything below it. The web server matches
 * a prefix and the paths under it; written with a slash at the end it matches
 * none of them, which is how 1.10.61 refused every file. */
export function registerUploads(webServer: { register(route: { kind: "prefix"; path: string; handler: UploadsHandler }): () => void }, handler: UploadsHandler) {
  return webServer.register({ kind: "prefix", path: "/api/hub/uploads", handler });
}
