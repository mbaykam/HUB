import { randomUUID } from "node:crypto";
import type { IncomingMessage, ServerResponse } from "node:http";

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export const SCREEN_MAX_BYTES = 2_000_000, SCREEN_MAX_AGE_MS = 5000;
export interface ScreenOwner { callId: string; sessionId: string }
/** Normalized to the shared frame: 0,0 is the top left, 1,1 the bottom right. */
export interface ScreenRegion { x: number; y: number; width: number; height: number; label?: string }
/** A line or bent path across the screen, for aim lines and routes (fractions of the frame). */
export interface ScreenPath { points: [number, number][]; style: "arrow" | "line" | "dashed"; label?: string }
/** A ring around a spot, for a target such as where a cue ball should hit. */
export interface ScreenCircle { x: number; y: number; radius: number; label?: string }
export interface ScreenShapes { paths?: ScreenPath[]; circles?: ScreenCircle[] }
export interface ScreenHighlight { id: string; regions: ScreenRegion[]; paths?: ScreenPath[]; circles?: ScreenCircle[]; note: string; sequence: number; createdAt: number }
const fraction = (v: unknown) => typeof v === "number" && Number.isFinite(v) && v >= 0 && v <= 1;
const shortLabel = (v: unknown) => typeof v === "string" && v.trim() ? v.trim().slice(0, 40) : undefined;
export function parseScreenShapes(paths: unknown, circles: unknown): ScreenShapes {
  const out: ScreenShapes = {};
  if (paths !== undefined) {
    if (!Array.isArray(paths) || paths.length > 4) throw new Error("Give at most four paths.");
    out.paths = paths.map(p => {
      if (!p || typeof p !== "object" || !Array.isArray(p.points) || p.points.length < 2 || p.points.length > 6 ||
          p.points.some((q: unknown) => !Array.isArray(q) || q.length !== 2 || !fraction(q[0]) || !fraction(q[1])))
        throw new Error("Each path needs 2 to 6 points, each [x, y] between 0 and 1.");
      const style = p.style === undefined ? "arrow" : p.style;
      if (!["arrow", "line", "dashed"].includes(style)) throw new Error("A path style is arrow, line or dashed.");
      const label = shortLabel(p.label);
      return { points: p.points.map((q: number[]) => [q[0], q[1]] as [number, number]), style, ...(label ? { label } : {}) };
    });
  }
  if (circles !== undefined) {
    if (!Array.isArray(circles) || circles.length > 6) throw new Error("Give at most six circles.");
    out.circles = circles.map(c => {
      if (!c || typeof c !== "object" || !fraction(c.x) || !fraction(c.y) || typeof c.radius !== "number" || !(c.radius > 0 && c.radius <= 0.5))
        throw new Error("Each circle needs x and y between 0 and 1 and a radius above 0, up to 0.5 of the frame width.");
      const label = shortLabel(c.label);
      return { x: c.x, y: c.y, radius: c.radius, ...(label ? { label } : {}) };
    });
  }
  return out;
}
export function parseScreenRegions(value: unknown): ScreenRegion[] {
  if (!Array.isArray(value) || value.length < 1 || value.length > 6) throw new Error("Give one to six regions.");
  return value.map(r => {
    const ok = (v: unknown) => typeof v === "number" && Number.isFinite(v) && v >= 0 && v <= 1;
    if (!r || typeof r !== "object" || !ok(r.x) || !ok(r.y) || !ok(r.width) || !ok(r.height) || r.width <= 0 || r.height <= 0 || r.x + r.width > 1.0001 || r.y + r.height > 1.0001) throw new Error("Each region needs x, y, width and height between 0 and 1.");
    const label = typeof r.label === "string" && r.label.trim() ? r.label.trim().slice(0, 40) : undefined;
    return { x: r.x, y: r.y, width: r.width, height: r.height, ...(label ? { label } : {}) };
  });
}
/** A thing the phone recognised and numbered on the frame it sent. */
export interface SceneMark { id: number; label?: string; text?: string; x: number; y: number; width: number; height: number }
/** What the frame shows besides pixels: where it came from and its numbered marks. */
export interface VisionScene { source: "screen" | "camera"; marks: SceneMark[] }
/** One overlay the phone pins into the room: on a mark, or at a point/box of a sent frame. */
export interface OverlayItem { mark?: number; x?: number; y?: number; width?: number; height?: number; points?: [number, number][]; style: OverlayStyle; label?: string; step?: number; text?: string }
export const OVERLAY_STYLES = ["arrow", "circle", "box", "label", "step", "text", "path", "area", "cross"] as const;
export type OverlayStyle = typeof OVERLAY_STYLES[number];
export interface ScreenOverlay { id: string; items: OverlayItem[]; note: string; sequence: number; clear: boolean; createdAt: number }

const text = (value: unknown, max: number) => typeof value === "string" && value.trim() ? value.replace(/\s+/g, " ").trim().slice(0, max) : undefined;
const unit = (value: unknown) => typeof value === "number" && Number.isFinite(value) && value >= 0 && value <= 1;
/** The phone's scene arrives as base64url JSON in a header; anything odd is dropped, never trusted as instructions. */
export function parseScene(header: unknown, source: unknown): VisionScene {
  const kind = source === "camera" ? "camera" : "screen";
  if (typeof header !== "string" || !header || header.length > 12_000 || !/^[A-Za-z0-9_-]+$/.test(header)) return { source: kind, marks: [] };
  let input: any;
  try { input = JSON.parse(Buffer.from(header, "base64url").toString("utf8")); } catch { return { source: kind, marks: [] }; }
  const marks: SceneMark[] = [], seen = new Set<number>();
  for (const m of Array.isArray(input?.marks) ? input.marks.slice(0, 24) : []) {
    if (!m || !Number.isSafeInteger(m.id) || m.id < 1 || m.id > 99 || seen.has(m.id) || !unit(m.x) || !unit(m.y) || !unit(m.width) || !unit(m.height)) continue;
    seen.add(m.id);
    const label = text(m.label, 40), words = text(m.text, 80);
    marks.push({ id: m.id, x: m.x, y: m.y, width: Math.min(m.width, 1 - m.x), height: Math.min(m.height, 1 - m.y), ...(label ? { label } : {}), ...(words ? { text: words } : {}) });
  }
  return { source: kind, marks };
}
/** Crops a region (fractions of the frame) and fits the longest side into
 * maxSide, using the image library HUB already ships for attachments. */
export async function cropScreenFrame(bytes: Buffer, region: { x: number; y: number; width: number; height: number } | undefined, maxSide: number): Promise<Buffer> {
  const name = "sharp";
  const sharp = ((await import(name)) as any).default;
  let image = sharp(bytes, { failOn: "error" });
  const { width = 0, height = 0 } = await image.metadata();
  if (!width || !height) throw new Error("unreadable-screen-frame");
  if (region) {
    const left = Math.max(0, Math.min(width - 1, Math.round(region.x * width))), top = Math.max(0, Math.min(height - 1, Math.round(region.y * height)));
    image = image.extract({ left, top, width: Math.max(1, Math.min(width - left, Math.round(region.width * width))), height: Math.max(1, Math.min(height - top, Math.round(region.height * height))) });
  }
  return await image.resize(maxSide, maxSide, { fit: "inside", withoutEnlargement: true }).jpeg({ quality: 82 }).toBuffer();
}
type Lease = ScreenOwner & { shareId: string; sequence: number; attemptedAt: number; activeAt: number; frame?: { bytes: Buffer; expiresAt: number; scene: VisionScene } };
export class ScreenError extends Error {
  constructor(readonly status: number, message: string) { super(message); }
}
function requireId(id: unknown): asserts id is string {
  if (typeof id !== "string" || !uuid.test(id)) throw new ScreenError(400, "invalid-screen-share");
}
/** Header bounds precede the existing full image decoder. This is not a decoder. */
function checkJpeg(bytes: Buffer) {
  if (bytes.length < 12 || bytes.length > SCREEN_MAX_BYTES || bytes.readUInt16BE(0) !== 0xffd8 || bytes.readUInt16BE(bytes.length - 2) !== 0xffd9) throw new ScreenError(400, "invalid-screen-image");
  let p = 2;
  while (p < bytes.length - 2) {
    if (bytes[p++] !== 0xff) break;
    while (bytes[p] === 0xff) p++;
    const marker = bytes[p++];
    if (marker === undefined || marker === 0xda || marker === 0xd9 || p + 2 > bytes.length) break;
    const length = bytes.readUInt16BE(p);
    if (length < 2 || p + length > bytes.length - 2) break;
    if ([0xc0,0xc1,0xc2,0xc3,0xc5,0xc6,0xc7,0xc9,0xca,0xcb,0xcd,0xce,0xcf].includes(marker)) {
      if (length < 8) break;
      const height = bytes.readUInt16BE(p + 3), width = bytes.readUInt16BE(p + 5);
      if (!width || !height || width > 1920 || height > 1920 || width * height > 3_000_000) break;
      return;
    }
    p += length;
  }
  throw new ScreenError(400, "invalid-screen-image");
}

/** One consented call, one fresh JPEG in RAM. No file, transcript, Knowledge or
 * model writes. Closed share IDs cannot be resurrected by delayed requests. */
export class VoiceScreenFrames {
  private scope?: ScreenOwner;
  private lease?: Lease;
  private seen = new Set<string>();
  private decoding = false;
  private expiry?: ReturnType<typeof setTimeout>;
  private marked?: ScreenHighlight & { shareId: string };
  private overlaid?: ScreenOverlay & { shareId: string };
  constructor(private readonly validate: (bytes: Uint8Array) => Promise<void>, private readonly now = Date.now) {}
  private owns(owner: ScreenOwner) { return this.scope?.callId === owner.callId && this.scope.sessionId === owner.sessionId; }
  private forgetFrame() { if (this.expiry) clearTimeout(this.expiry); this.expiry = undefined; if (this.lease) this.lease.frame = undefined; }
  clear() { this.forgetFrame(); this.lease = undefined; this.scope = undefined; this.seen.clear(); this.marked = undefined; this.overlaid = undefined; }
  private expireIdle() { if (this.lease && this.now() - this.lease.activeAt >= 15_000) { this.forgetFrame(); this.lease = undefined; } }
  start(owner: ScreenOwner, shareId: unknown) {
    requireId(shareId);
    this.expireIdle();
    if (!this.owns(owner)) { this.clear(); this.scope = { ...owner }; }
    if (this.lease?.shareId === shareId) {
      // The phone says what it shares has not changed: the same picture is
      // still what the user sees, so it stays fresh without a new upload.
      this.lease.activeAt = this.now();
      if (this.frame(owner.sessionId)) this.keep(this.lease, this.now() + SCREEN_MAX_AGE_MS);
      return;
    }
    if (this.seen.has(shareId)) throw new ScreenError(410, "screen-share-ended");
    if (this.lease) throw new ScreenError(409, "screen-already-sharing");
    if (this.seen.size >= 64) throw new ScreenError(429, "too-many-screen-shares");
    this.seen.add(shareId);
    this.lease = { ...owner, shareId, sequence: -1, attemptedAt: -Infinity, activeAt: this.now() };
  }
  stop(owner: ScreenOwner, shareId: unknown) {
    requireId(shareId);
    if (!this.owns(owner)) { this.clear(); this.scope = { ...owner }; }
    if (!this.seen.has(shareId) && this.seen.size >= 64) throw new ScreenError(429, "too-many-screen-shares");
    this.seen.add(shareId);
    if (this.lease?.shareId === shareId) { this.forgetFrame(); this.lease = undefined; }
  }
  private keep(lease: Lease, expiresAt: number) {
    if (!lease.frame) return;
    if (this.expiry) clearTimeout(this.expiry);
    lease.frame.expiresAt = expiresAt;
    this.expiry = setTimeout(() => { if (this.lease === lease) this.forgetFrame(); }, expiresAt - this.now());
    this.expiry.unref();
  }
  private selected(owner: ScreenOwner, shareId: unknown) {
    requireId(shareId);
    this.expireIdle();
    if (!this.owns(owner) || this.lease?.shareId !== shareId) throw new ScreenError(410, "screen-share-ended");
    return this.lease;
  }
  async receive(owner: ScreenOwner, shareId: unknown, sequence: number, ageMs: number, read: () => Promise<Uint8Array>, stillOwned: () => boolean = () => true, scene: VisionScene = { source: "screen", marks: [] }) {
    const lease = this.selected(owner, shareId), started = this.now();
    if (!Number.isSafeInteger(sequence) || sequence < 0 || !Number.isSafeInteger(ageMs) || ageMs < 0 || ageMs >= SCREEN_MAX_AGE_MS) throw new ScreenError(400, "invalid-screen-frame");
    if (sequence <= lease.sequence) throw new ScreenError(409, "stale-screen-frame");
    if (this.decoding || started - lease.attemptedAt < 1000) throw new ScreenError(429, "screen-rate-limited");
    this.decoding = true; lease.attemptedAt = started; lease.activeAt = started;
    try {
      const bytes = Buffer.from(await read());
      if (this.lease !== lease || !stillOwned()) throw new ScreenError(410, "screen-share-ended");
      checkJpeg(bytes);
      try { await this.validate(bytes); } catch { throw new ScreenError(400, "invalid-screen-image"); }
      if (this.lease !== lease || !stillOwned()) throw new ScreenError(410, "screen-share-ended");
      const expiresAt = started + SCREEN_MAX_AGE_MS - ageMs;
      if (expiresAt <= this.now()) throw new ScreenError(409, "stale-screen-frame");
      this.forgetFrame(); lease.sequence = sequence; lease.frame = { bytes, expiresAt, scene };
      this.keep(lease, expiresAt);
    } finally { this.decoding = false; }
  }
  frame(sessionId: string) {
    const lease = this.lease;
    if (lease?.frame && lease.frame.expiresAt <= this.now()) this.forgetFrame();
    if (!lease?.frame || lease.sessionId !== sessionId) return;
    return { bytes: Buffer.from(lease.frame.bytes), shareId: lease.shareId, sequence: lease.sequence, remainingMs: lease.frame.expiresAt - this.now(), scene: lease.frame.scene };
  }
  /** An assistant pins overlays into the camera view; the phone anchors them in the room. */
  overlay(sessionId: string, items: OverlayItem[], note: string, sequence: number, clear: boolean) {
    const lease = this.lease;
    if (!lease || lease.sessionId !== sessionId) throw new Error("The camera is not shared.");
    this.overlaid = { id: randomUUID(), items, note, sequence, clear, createdAt: this.now(), shareId: lease.shareId };
    return this.overlaid.id;
  }
  /** An assistant marks regions of the shared screen; the phone shows them. */
  highlight(sessionId: string, regions: ScreenRegion[], note: string, shapes: ScreenShapes = {}) {
    const lease = this.lease;
    if (!lease || lease.sessionId !== sessionId) throw new Error("Screen sharing is not active.");
    this.marked = { id: randomUUID(), regions, ...shapes, note, sequence: lease.sequence, createdAt: this.now(), shareId: lease.shareId };
    return this.marked.id;
  }
  status(owner: ScreenOwner) {
    this.expireIdle();
    const owned = this.owns(owner), marked = owned && this.marked && this.marked.shareId === this.lease?.shareId && this.now() - this.marked.createdAt < 60_000 ? this.marked : undefined;
    const overlay = owned && this.overlaid && this.overlaid.shareId === this.lease?.shareId && this.now() - this.overlaid.createdAt < 600_000 ? this.overlaid : undefined;
    return { sharing: owned && Boolean(this.lease), hasFrame: owned && Boolean(this.frame(owner.sessionId)), maxAgeMs: SCREEN_MAX_AGE_MS,
      ...(marked ? { highlight: { id: marked.id, regions: marked.regions, ...(marked.paths ? { paths: marked.paths } : {}), ...(marked.circles ? { circles: marked.circles } : {}), note: marked.note, sequence: marked.sequence } } : {}),
      ...(overlay ? { overlay: { id: overlay.id, items: overlay.items, note: overlay.note, sequence: overlay.sequence, clear: overlay.clear } } : {}) };
  }
}

async function body(request: IncomingMessage, limit: number) {
  const declared = request.headers["content-length"];
  if (declared && (!/^\d+$/.test(declared) || Number(declared) > limit)) throw new ScreenError(413, "screen-request-too-large");
  const chunks: Buffer[] = []; let size = 0;
  let timeout: ReturnType<typeof setTimeout> | undefined;
  try {
    return await Promise.race([
      (async () => { for await (const chunk of request) { const bytes = Buffer.from(chunk); size += bytes.length; if (size > limit) throw new ScreenError(413, "screen-request-too-large"); chunks.push(bytes); } return Buffer.concat(chunks); })(),
      new Promise<never>((_, reject) => { timeout = setTimeout(() => { reject(new ScreenError(408, "screen-request-timeout")); request.destroy(); }, 5000); timeout.unref(); }),
    ]);
  } finally { if (timeout) clearTimeout(timeout); }
}

/** Caller must authenticate before dispatch. Exact call + explicit screen marker
 * protect this route; binary bytes are never returned over its status endpoint. */
export async function handleVoiceScreen(request: IncomingMessage, response: ServerResponse, frames: VoiceScreenFrames, owner: () => ScreenOwner | undefined) {
  const send = (status: number, value: unknown) => { if (!response.destroyed && !response.writableEnded) { response.writeHead(status, { "content-type": "application/json", "cache-control": "no-store", "x-content-type-options": "nosniff" }); response.end(JSON.stringify(value)); } };
  try {
    if (request.headers["x-hub-voice-screen"] !== "1") throw new ScreenError(403, "unauthorized");
    const call = owner();
    const owned = () => { const active = owner(); return active?.callId === call?.callId && active?.sessionId === call?.sessionId; };
    if (!call || request.headers["x-hub-voice-call"] !== call.callId) throw new ScreenError(410, "voice-call-ended");
    if (request.method === "GET") { send(200, frames.status(call)); return; }
    const mediaType = request.headers["content-type"]?.split(";")[0]?.trim().toLowerCase();
    if (request.method === "PUT") {
      if (mediaType !== "image/jpeg") throw new ScreenError(415, "jpeg-required");
      const integer = (key: string) => { const text = request.headers[key]; return typeof text === "string" && /^\d{1,16}$/.test(text) ? Number(text) : NaN; };
      await frames.receive(call, request.headers["x-hub-screen-share"], integer("x-hub-screen-sequence"), integer("x-hub-screen-age-ms"), () => body(request, SCREEN_MAX_BYTES), owned,
        parseScene(request.headers["x-hub-screen-scene"], request.headers["x-hub-screen-source"]));
    } else if (request.method === "POST" || request.method === "DELETE") {
      if (mediaType !== "application/json") throw new ScreenError(415, "json-required");
      let input: unknown;
      try { input = JSON.parse((await body(request, 4096)).toString("utf8")); } catch (error) { if (error instanceof ScreenError) throw error; throw new ScreenError(400, "invalid-screen-share"); }
      if (!input || typeof input !== "object" || Array.isArray(input) || Object.keys(input).join() !== "shareId") throw new ScreenError(400, "invalid-screen-share");
      if (!owned()) throw new ScreenError(410, "voice-call-ended");
      if (request.method === "POST") frames.start(call, (input as { shareId: unknown }).shareId);
      else frames.stop(call, (input as { shareId: unknown }).shareId);
    } else throw new ScreenError(405, "method-not-allowed");
    send(200, frames.status(call));
  } catch (error) { send(error instanceof ScreenError ? error.status : 503, { error: error instanceof ScreenError ? error.message : "screen-unavailable" }); }
}
