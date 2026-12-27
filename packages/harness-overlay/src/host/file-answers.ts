// What the two kinds of files on the phone share: those HUB keeps and those in
// the owner's folders on the PC.

import type { IncomingMessage, ServerResponse } from "node:http";
import { open, stat } from "node:fs/promises";
import { extname } from "node:path";

/** Files travel in parts, so a lost connection costs little. */
export const FILE_PART_BYTES = 8 * 1024 * 1024;
const RESERVED = /^(con|prn|aux|nul|com\d|lpt\d)(\.|$)/i;
/** Names that stay out of sight: keys, app data, what Windows keeps for itself. */
export const HIDDEN = /^(\.|\$|~\$|ntuser|desktop\.ini$|thumbs\.db$|appdata$)/i;

/** A no in words the user can act on. */
export class FileRefusal extends Error { constructor(readonly status: number, message: string) { super(message); } }

/** `ending` is what the file is; a new name without it gets it back. */
export function safeFileName(value: unknown, ending = ""): string {
  let name = typeof value === "string" ? value.normalize("NFC").trim() : "";
  if (name && ending && extname(name).toLowerCase() !== ending.toLowerCase()) name += ending;
  if (!name || name.length > 200 || /[\u0000-\u001f<>:"/\\|?*]/.test(name) || /[. ]$/.test(name) || RESERVED.test(name) || HIDDEN.test(name)) throw new FileRefusal(400, "Windows does not accept this file name.");
  return name;
}

/** One stretch of a file the caller already allowed. `modified` is what the phone saw when it began. */
export async function readStretch(path: string, offset: number, modified?: number) {
  const info = await stat(path), changed = () => new FileRefusal(409, "This file changed on the PC. Open it again.");
  if (!info.isFile()) throw new FileRefusal(400, "This is a folder.");
  if (modified !== undefined && Math.round(info.mtimeMs) !== modified) throw changed();
  if (!Number.isSafeInteger(offset) || offset < 0 || offset > info.size) throw new FileRefusal(400, "This part of the file does not exist.");
  const length = Math.min(FILE_PART_BYTES, info.size - offset), data = Buffer.alloc(length), file = await open(path, "r");
  try {
    let read = 0;
    while (read < length) { const { bytesRead } = await file.read(data, read, length - read, offset + read); if (!bytesRead) throw changed(); read += bytesRead; }
  } catch (error) { throw error instanceof FileRefusal ? error : new FileRefusal(423, "Another program on the PC is using this file."); }
  finally { await file.close(); }
  return { data, bytes: info.size, modified: Math.round(info.mtimeMs) };
}

/** A small picture, or "none" for a file that has no picture to show. */
export function sendPicture(res: ServerResponse, data: Buffer | undefined) {
  if (!data) { res.writeHead(404, { "content-type": "application/json", "cache-control": "no-store" }); res.end('{"error":"none"}'); return; }
  res.writeHead(200, { "content-type": "image/jpeg", "content-length": data.length, "cache-control": "no-store, private", "x-content-type-options": "nosniff" }); res.end(data);
}
export function sendStretch(res: ServerResponse, data: Buffer) {
  res.writeHead(200, { "content-type": "application/octet-stream", "content-length": data.length, "cache-control": "no-store, private", "x-content-type-options": "nosniff", "content-security-policy": "sandbox; default-src 'none'" }); res.end(data);
}
export async function readCommand(req: IncomingMessage): Promise<Record<string, unknown>> {
  const chunks: Buffer[] = []; let size = 0;
  for await (const chunk of req) { size += chunk.length; if (size > 200_000) throw new FileRefusal(413, "This is too much at once."); chunks.push(Buffer.from(chunk)); }
  try { const value = JSON.parse(Buffer.concat(chunks).toString("utf8")); if (value && typeof value === "object") return value; } catch { /* below */ }
  throw new FileRefusal(400, "Not available");
}
