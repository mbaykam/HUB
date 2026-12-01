import { appendFile, mkdir, readFile, writeFile } from "node:fs/promises";
import { homedir } from "node:os";
import { join } from "node:path";

/**
 * Short step notes from the iPhone app (voice calls, screen and camera
 * sharing), so failures that happen only on the phone can be traced from the
 * PC. Notes carry no audio, images, transcripts or credentials: an area, a
 * fixed step name and a short status line. The newest 500 are kept.
 */
export const PHONE_DIAGNOSTICS_PATH = "/api/hub/phone/diagnostics";
const KEEP = 500;
const AREAS = new Set(["voice", "screen", "camera", "app"]);

export interface PhoneNote { at: number; area: string; step: string; detail?: string; build?: string }

export function parsePhoneNotes(body: unknown, now = Date.now()): PhoneNote[] {
  const items = Array.isArray((body as any)?.notes) ? (body as any).notes : undefined;
  if (!items || items.length < 1 || items.length > 50) throw new Error("bad-request");
  const line = (value: unknown, max: number) => typeof value === "string" ? value.replace(/[\u0000-\u001f\u007f]+/g, " ").trim().slice(0, max) : "";
  return items.map((item: any) => {
    const area = line(item?.area, 16), step = line(item?.step, 64);
    if (!AREAS.has(area) || !/^[a-z][a-z0-9-]{1,63}$/.test(step)) throw new Error("bad-request");
    const at = typeof item?.at === "number" && Number.isFinite(item.at) && Math.abs(item.at - now) < 7 * 86_400_000 ? Math.round(item.at) : now;
    const detail = line(item?.detail, 300), build = line(item?.build, 32);
    return { at, area, step, ...(detail ? { detail } : {}), ...(build ? { build } : {}) };
  });
}

const DEFAULT_FILE = () => join(process.env.DSH_HOME ?? join(homedir(), ".dsh"), "hub-phone", "diagnostics.jsonl");

/** A step note from HUB itself, next to the phone's (for example how long
 * each part of a call start took on the PC). Never throws. */
export function noteHostStep(area: "voice", step: string, detail?: string, file = DEFAULT_FILE()) {
  if (process.env.NODE_TEST_CONTEXT) return; // tests never write the real file
  const note: PhoneNote = { at: Date.now(), area, step, ...(detail ? { detail: detail.slice(0, 300) } : {}), build: "host" };
  void mkdir(join(file, ".."), { recursive: true })
    .then(() => appendFile(file, JSON.stringify(note) + "\n", { mode: 0o600 })).catch(() => {});
}

export function installPhoneDiagnostics(ctx: any, file = DEFAULT_FILE()) {
  let writing: Promise<unknown> = Promise.resolve();
  const send = (res: any, status: number, value: unknown) => { res.writeHead(status, { "content-type": "application/json", "cache-control": "no-store", "x-content-type-options": "nosniff" }); res.end(JSON.stringify(value)); };
  const store = (notes: PhoneNote[]) => writing = writing.catch(() => {}).then(async () => {
    await mkdir(join(file, ".."), { recursive: true });
    await appendFile(file, notes.map(note => JSON.stringify(note)).join("\n") + "\n", { mode: 0o600 });
    const lines = (await readFile(file, "utf8")).split("\n").filter(Boolean);
    if (lines.length > KEEP * 2) await writeFile(file, lines.slice(-KEEP).join("\n") + "\n", { mode: 0o600 });
  });
  return ctx.webServer.register({ kind: "exact", path: PHONE_DIAGNOSTICS_PATH, async handler(req: any, res: any) {
    const rejection = ctx.connection.requestRejection(req);
    if (rejection || req.headers["sec-fetch-site"] === "cross-site" || req.headers["x-hub-diagnostics"] !== "1") { send(res, rejection ?? 403, { error: "unauthorized" }); return; }
    if (req.method !== "POST") { send(res, 405, { error: "method-not-allowed" }); return; }
    try {
      let body = "";
      for await (const chunk of req) { body += chunk; if (body.length > 32_768) { send(res, 413, { error: "too-large" }); return; } }
      const notes = parsePhoneNotes(JSON.parse(body || "{}"));
      await store(notes);
      send(res, 200, { stored: notes.length });
    } catch (error) { send(res, (error as Error).message === "bad-request" || error instanceof SyntaxError ? 400 : 500, { error: "rejected" }); }
  } });
}
