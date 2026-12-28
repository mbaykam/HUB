import {randomBytes} from "node:crypto";
import type {IncomingMessage} from "node:http";
import {homedir} from "node:os";
import {join} from "node:path";
import type {Duplex} from "node:stream";
import {WebSocketServer, type RawData, type WebSocket} from "ws";
import type {BrowserViewFrame, BrowserViewQuery, BrowserViewTab} from "../browser-view-contract.ts";
import {BrowserViewClient} from "./browser-view.ts";
import {markScreenWatched} from "./camofox.ts";
import {AdminHands, ownerHands} from "./admin-hands.ts";
import {desktopLock, parseKeyCombo, sharedDesktopInput, type DesktopHand} from "./desktop-control.ts";
import {DesktopBehind, DesktopUnavailable} from "./desktop-helper.ts";
import {PictureGuarded, PictureTrouble, WindowsPicture, type PicturePort} from "./live-picture.ts";
import {permissionKey, PermissionScreens, type PermissionLine, type PermissionScreensPort} from "./permission-screens.ts";
import {WorkFeed} from "./live-work.ts";

/**
 * The live screen: one signed-in connection from the iPhone app that tells it
 * what the assistant is doing, shows the PC or the assistant's browser while
 * it works, and lets the owner use the PC themselves.
 *
 * Control only starts with a message on that connection which repeats the key
 * from its own greeting. Nothing else in HUB can start it: there is no tool,
 * no page address and no other message for it.
 */
export const LIVE_SCREEN_ROUTE = "/api/hub/live-screen";
export const LIVE_SCREEN_LIMITS = {
  messageBytes: 16 * 1024, connections: 4,
  /** Pictures under way that the phone has not confirmed yet: several small ones or one large one. */
  underWay: 5, underWayBytes: 24_000,
  /** The small window is only a glance: at most one picture in this time. */
  smallEveryMs: 1_000,
  signInCheckMs: 10_000, silentMs: 35_000,
  /** In control: let go of held buttons, then end, when the phone goes quiet. */
  letGoMs: 6_000, lostMs: 10_000, idleMs: 3 * 60_000,
  /** Input this much later than usual is dropped: it was meant for an older picture. */
  lateMs: 1_500, lateTextMs: 5_000,
};

type Limits = typeof LIVE_SCREEN_LIMITS;
interface Lock {take(leaseMs?: number): void; giveBack(): void; readonly held: boolean; watch(listener: (held: boolean) => void): () => void}
interface Hands {handReady(signal: AbortSignal): Promise<void>; hand(event: DesktopHand): void; /** Shows the desktop when an administrator window is in the way. */ aside?(signal: AbortSignal): Promise<unknown>; /** The owner stopped using the PC. */ done?(): void}
interface BrowserPort {query(query: BrowserViewQuery, signal: AbortSignal): Promise<BrowserViewTab[] | BrowserViewFrame>}
export interface LiveScreenPorts {
  reject(request: IncomingMessage): 401 | 403 | undefined;
  picture: PicturePort;
  hands: Hands;
  lock: Lock;
  work: Pick<WorkFeed, "list" | "listen">;
  /** Windows' own screens, sealed between the phone and a program of their own. */
  permission?: PermissionScreensPort;
  browser?: BrowserPort;
  /** Closes the screen saver, when that is why there is no picture. */
  wake?(signal: AbortSignal): Promise<unknown>;
  /** Called while the owner really looks at the PC, not for the small window. */
  watched?(): void;
  limits?: Partial<Limits>;
  now?(): number;
}

const BUTTONS = {l: "left", r: "right", m: "middle"} as const;
/** Shift, Ctrl and Alt. */
const HOLDABLE = new Set([0x10, 0x11, 0x12]);
type Button = (typeof BUTTONS)[keyof typeof BUTTONS];
const whole = (value: unknown, low: number, high: number) => {
  if (typeof value !== "number" || !Number.isFinite(value)) throw new TypeError("Not a number");
  return Math.max(low, Math.min(high, Math.round(value)));
};

/** Reads one batch of input. Everything is checked before anything is done. */
export function readHands(value: unknown, screen: {width: number; height: number}): DesktopHand[] {
  if (!Array.isArray(value) || !value.length || value.length > 64) throw new TypeError("Invalid input");
  const events = value.map((one): DesktopHand => {
    if (!Array.isArray(one)) throw new TypeError("Invalid input");
    switch (one[0]) {
      case "m": return {kind: "move", x: whole(one[1], 0, screen.width - 1), y: whole(one[2], 0, screen.height - 1)};
      case "d": case "u": {
        const button = Object.hasOwn(BUTTONS, one[1]) ? BUTTONS[one[1] as keyof typeof BUTTONS] : undefined;
        if (!button) throw new TypeError("Invalid button");
        if (one[0] === "u") return {kind: "up", button};
        // ["d", "l", "ctrl+shift"]: a click with those keys held, let go with the button.
        const holding = one[2] === undefined ? [] : parseKeyCombo(one[2]).keys;
        if (holding.some(key => !HOLDABLE.has(key))) throw new TypeError("Only Ctrl, Shift and Alt can be held for a click");
        return {kind: "down", button, ...(holding.length ? {holding} : {})};
      }
      case "w": return {kind: "wheel", delta: whole(one[1], -2400, 2400), horizontal: one[2] === true};
      case "t":
        if (typeof one[1] !== "string" || !one[1].length || one[1].length > 2000) throw new TypeError("Invalid text");
        return {kind: "text", text: one[1]};
      case "k": return {kind: "keys", ...parseKeyCombo(one[1])};
      default: throw new TypeError("Unknown input");
    }
  });
  return events;
}

/** Chooses how good pictures are, from how long the phone takes to confirm them. */
export class LinkPace {
  #best = Infinity;
  #slow = 0;
  /** ms from sending a picture until the phone had drawn it. */
  confirmed(ms: number, bytes: number) {
    this.#best = Math.min(this.#best * 1.02, ms);
    // Small pictures say nothing about how wide the line is.
    if (bytes < 4_000) return;
    this.#slow = this.#slow * 0.7 + (ms - this.#best) * 0.3;
  }
  get quality() { return this.#slow > 700 ? 30 : this.#slow > 350 ? 42 : this.#slow > 160 ? 58 : 78; }
  get slow() { return this.#slow > 350; }
  /** How much more may be under way than on an unknown line: a good one is kept busy, so pictures do not wait for each other. */
  get room() { return this.#best === Infinity ? 1 : this.#slow > 160 ? 1 : this.#slow > 80 ? 2.5 : 5; }
}

type Watching = {source: "pc"; small: boolean} | {source: "browser"; small: boolean; sessionId?: string};

/** For phones that cannot show Windows' own screens; the others know better words. */
const GUARDED = {
  shown: "Windows is showing a permission or sign-in screen. HUB can't show it on this iPhone yet.",
  behind: "Windows is showing a permission or sign-in screen, so your taps do nothing right now.",
};

interface Control {id: string; last: number; usedAt: number; held: Set<Button>; letGo: boolean; checkedAt: number}

class Phone {
  readonly key = randomBytes(18).toString("base64url");
  readonly #socket: WebSocket;
  readonly #ports: LiveScreenPorts;
  readonly #limits: Limits;
  readonly #now: () => number;
  readonly #id: number;
  readonly #others: () => Iterable<Phone>;
  readonly #cleanup: (() => void)[] = [];
  readonly #sent = new Map<number, {at: number; bytes: number}>();
  readonly #pace = new LinkPace();
  readonly #gone = new AbortController();
  #sequence = 0;
  #watching?: Watching;
  #loop = 0;
  #wake?: () => void;
  #heard: number;
  #screen = {width: 0, height: 0};
  #trouble = "";
  /** The smallest delay seen between the phone's clock and this one. */
  #offset = Infinity;
  #control?: Control;
  #starting = false;
  /** Windows shows a screen of its own; and what the phone was last told about that. */
  #guarded = false;
  #toldGuard = "";
  #line?: {ready: Promise<PermissionLine | undefined>; ended: AbortController};

  constructor(socket: WebSocket, request: IncomingMessage, ports: LiveScreenPorts, limits: Limits, id: number, others: () => Iterable<Phone>) {
    this.#socket = socket; this.#ports = ports; this.#limits = limits; this.#id = id; this.#others = others;
    this.#now = ports.now ?? Date.now; this.#heard = this.#now();
    socket.on("message", (data, binary) => this.#message(data, binary));
    socket.on("error", () => socket.terminate());
    socket.once("close", () => this.#closed());
    const tell = () => this.#say({t: "work", items: ports.work.list(), owner: ports.lock.held});
    this.#cleanup.push(ports.work.listen(tell), ports.lock.watch(tell));
    let signInAt = this.#now();
    const check = setInterval(() => {
      const now = this.#now();
      if (now - signInAt >= limits.signInCheckMs) {
        signInAt = now;
        if (ports.reject(request)) { this.end("signed-out"); socket.close(4401, "Sign in again"); return; }
      }
      if (now - this.#heard > limits.silentMs) { socket.terminate(); return; }
      this.#checkControl(now);
      if (this.#watching?.source === "pc" && !this.#watching.small) void this.#tellGuard();
    }, Math.min(1_000, limits.letGoMs / 2));
    check.unref?.();
    this.#cleanup.push(() => clearInterval(check));
    this.#say({t: "hello", v: 1, key: this.key, control: true});
    tell();
  }

  get inControl() { return this.#control !== undefined; }
  close(code: number, reason: string) { this.#socket.close(code, reason); }
  #say(value: unknown) { if (this.#socket.readyState === 1) this.#socket.send(JSON.stringify(value)); }

  #message(data: RawData, binary: boolean) {
    const now = this.#now();
    this.#heard = now;
    let message: any;
    try { if (binary) throw new TypeError("Text only"); message = JSON.parse(String(data)); if (!message || typeof message !== "object") throw new TypeError("Invalid message"); }
    catch { this.#socket.close(1008, "Invalid message"); return; }
    if (typeof message.at === "number" && Number.isFinite(message.at)) this.#offset = Math.min(this.#offset, now - message.at);
    switch (message.t) {
      case "beat": this.#say({t: "beat", at: message.at}); return;
      case "ack": {
        const sent = this.#sent.get(message.n);
        if (!sent) return;
        for (const n of this.#sent.keys()) if (n <= message.n) this.#sent.delete(n);
        this.#pace.confirmed(now - sent.at, sent.bytes);
        this.#wake?.();
        return;
      }
      case "watch": this.#watch(message); return;
      case "unwatch": this.end("closed"); this.#stopWatching(); return;
      case "control": void this.#startControl(message.key); return;
      case "release": this.end("released"); return;
      case "aside": void this.#aside(); return;
      case "in": this.#input(message, now); return;
      case "seal": this.#sealed(message, now); return;
      case "unseal": this.#endLine(); return;
      case "pair": { const key = permissionKey(message.key); if (key && this.#watching?.source === "pc") void this.#ports.permission?.pair(key).catch(() => {}); return; }
      default: return; // A newer app may say more than this HUB knows.
    }
  }

  // ---- Pictures ----------------------------------------------------------
  #stopWatching() { this.#watching = undefined; this.#loop++; this.#sent.clear(); this.#wake?.(); this.#ports.picture.forget(this.#id); }
  #watch(message: any) {
    const small = message.size !== "full";
    const next: Watching = message.source === "browser"
      ? {source: "browser", small, ...(typeof message.sessionId === "string" && message.sessionId.length <= 200 ? {sessionId: message.sessionId} : {})}
      : {source: "pc", small};
    if (next.source !== "pc" || small) this.end("closed");
    this.#stopWatching();
    this.#watching = next; this.#trouble = ""; this.#guarded = false; this.#toldGuard = "";
    void this.#stream(next, this.#loop);
  }
  async #stream(what: Watching, loop: number) {
    const going = () => this.#loop === loop && this.#socket.readyState === 1;
    let first = true, last: string | undefined, wokenAt = 0;
    while (going()) {
      let bytes = 0;
      for (const sent of this.#sent.values()) bytes += sent.bytes;
      if (this.#sent.size >= (what.small ? 1 : this.#limits.underWay) || bytes >= this.#limits.underWayBytes * this.#pace.room) {
        await new Promise<void>(resolve => { const timer = setTimeout(resolve, 250); this.#wake = () => { clearTimeout(timer); resolve(); }; });
        this.#wake = undefined;
        continue;
      }
      const began = this.#now();
      let body: Buffer | undefined;
      // As fast as it goes while the owner works, calmer while they only watch.
      let rest = what.small ? this.#limits.smallEveryMs : this.#control && began - this.#control.usedAt < 3_000 ? 0 : 50;
      try {
        if (what.source === "pc") {
          if (!what.small) this.#ports.watched?.();
          body = await this.#ports.picture.next(this.#id, {width: what.small ? 640 : 0, quality: what.small ? Math.min(62, this.#pace.quality) : this.#pace.quality, waitMs: 1_000, whole: first});
          this.#screen = {width: body.readUInt16LE(1), height: body.readUInt16LE(3)};
        } else {
          rest = what.small ? this.#limits.smallEveryMs : 350;
          const frame = await this.#browserFrame(what.sessionId);
          if (frame) { const changed = frame.data !== last; last = frame.data; body = browserPicture(frame, changed || first); }
        }
        if (!going()) return;
        if (body) { this.#trouble = ""; first = false; this.#guard(false); this.#picture(body); }
      } catch (error) {
        if (!going()) return;
        if (what.source === "pc") this.#guard(error instanceof PictureGuarded);
        const text = error instanceof PictureGuarded ? GUARDED.shown : error instanceof PictureTrouble ? error.message : what.source === "browser" ? "The assistant's browser has no page to show right now." : "The PC screen cannot be shown right now.";
        if (text !== this.#trouble) { this.#trouble = text; this.#say({t: "screen", text}); }
        if (what.source === "pc" && this.#ports.wake && this.#now() - wokenAt > 8_000) { wokenAt = this.#now(); await this.#ports.wake(AbortSignal.any([this.#gone.signal, AbortSignal.timeout(15_000)])).catch(() => {}); }
        first = true; rest = error instanceof PictureGuarded ? 100 : 800;
      }
      const pause = rest - (this.#now() - began);
      if (pause > 0) await new Promise(resolve => setTimeout(resolve, pause));
    }
  }
  #picture(body: Buffer) {
    const n = ++this.#sequence, head = Buffer.alloc(5);
    head[0] = 1; head.writeUInt32LE(n, 1);
    this.#sent.set(n, {at: this.#now(), bytes: body.length});
    this.#socket.send(Buffer.concat([head, body]), {binary: true});
  }
  async #browserFrame(sessionId?: string): Promise<BrowserViewFrame | undefined> {
    const browser = this.#ports.browser;
    if (!browser) throw new PictureTrouble("The assistant's browser cannot be shown on this HUB.");
    const tabs = await browser.query({type: "list"}, this.#gone.signal) as BrowserViewTab[];
    const tab = sessionId ? tabs.find(one => one.ownerSessionId === sessionId) : tabs.at(-1);
    if (!tab || tab.status !== "ready") throw new PictureTrouble("Waiting for the page.");
    return await browser.query({type: "frame", ownerSessionId: tab.ownerSessionId, sessionId: tab.sessionId}, this.#gone.signal) as BrowserViewFrame;
  }

  // ---- Windows' own screens ----------------------------------------------
  // The phone and the program behind `permission` talk sealed: HUB hands their
  // bytes on, for the phone in control only, and can neither read nor make them.
  #guard(on: boolean) {
    if (this.#guarded === on) return;
    this.#guarded = on;
    void this.#tellGuard();
    if (!on && this.#control) this.#notice();
  }
  async #tellGuard() {
    const permission = this.#ports.permission, loop = this.#loop;
    const [ready, offer] = permission ? await Promise.all([permission.installed(), permission.offer()]) : [false, undefined];
    const told = {t: "guard", shown: this.#guarded, ready, ...(offer ? {offer} : {})}, text = JSON.stringify(told);
    if (this.#loop !== loop || text === this.#toldGuard) return;
    // A HUB without the program has nothing to say until such a screen comes up.
    if (this.#toldGuard || this.#guarded || ready || offer) { this.#toldGuard = text; this.#say(told); }
  }
  #sealed(message: any, now: number) {
    const control = this.#control, permission = this.#ports.permission;
    if (!control || !permission || message.id !== control.id) { this.#say({t: "sealed", on: false}); return; }
    if (message.hands === true) { control.usedAt = now; this.#ports.lock.take(); }
    const opening = permissionKey(message.open);
    if (opening) {
      this.#endLine();
      const ended = new AbortController(), gone = () => { if (this.#line === line) { this.#line = undefined; this.#say({t: "sealed", on: false}); } };
      const heard = (data: Buffer) => { if (this.#line === line && this.#socket.readyState === 1) this.#socket.send(Buffer.concat([SEALED, data]), {binary: true}); };
      const line = {ended, ready: permission.open(heard, gone, AbortSignal.any([this.#gone.signal, ended.signal])).catch(() => undefined)};
      this.#line = line;
      void line.ready.then(open => { if (!open) gone(); else if (this.#line === line) open.send(Buffer.from(opening, "base64")); else open.close(); });
      return;
    }
    if (typeof message.d === "string") void this.#line?.ready.then(open => open?.send(Buffer.from(message.d, "base64")));
  }
  #endLine() { const line = this.#line; this.#line = undefined; line?.ended.abort(); void line?.ready.then(open => open?.close()); }

  // ---- The owner's hands -------------------------------------------------
  async #startControl(key: unknown) {
    if (key !== this.key) { this.#say({t: "control", on: false, why: "refused", text: "Control could not be started. Open the screen again."}); return; }
    if (this.#watching?.source !== "pc" || this.#watching.small) { this.#say({t: "control", on: false, why: "not-watching", text: "Open the PC screen first."}); return; }
    if (this.#control || this.#starting) return;
    this.#starting = true;
    // The newest phone wins, so a connection that died does not lock the owner out.
    for (const other of this.#others()) if (other !== this) other.end("moved");
    this.#ports.lock.take();
    let behind: DesktopUnavailable | undefined;
    try { await this.#ports.hands.handReady(AbortSignal.any([this.#gone.signal, AbortSignal.timeout(20_000)])); }
    catch (error) {
      // Only the window in front is out of reach. Refusing here would lock the owner out of the whole PC.
      if (error instanceof DesktopBehind) behind = error;
      // The phone may be able to answer Windows' own screen, and has to be in control for that.
      else if (error instanceof DesktopUnavailable && this.#guarded && await this.#ports.permission?.installed()) behind = error;
      else {
        this.#starting = false; this.#ports.hands.done?.(); this.#ports.lock.giveBack();
        this.#say({t: "control", on: false, why: "unavailable", text: (error as Error)?.name === "TimeoutError" ? "The PC did not answer." : String((error as Error)?.message ?? "The PC cannot be controlled right now.").slice(0, 300)});
        return;
      }
    }
    this.#starting = false;
    const now = this.#now();
    if (this.#socket.readyState !== 1 || this.#watching?.source !== "pc" || this.#watching.small) { this.#ports.hands.done?.(); this.#ports.lock.giveBack(); return; }
    this.#control = {id: randomBytes(12).toString("base64url"), last: 0, usedAt: now, held: new Set(), letGo: false, checkedAt: now};
    this.#say({t: "control", on: true, id: this.#control.id});
    if (behind) this.#notice(behind);
  }

  #input(message: any, now: number) {
    const control = this.#control;
    // Input from before control ended, or from another connection.
    if (!control || message.id !== control.id) return;
    if (!Number.isSafeInteger(message.n) || message.n <= control.last) return;
    control.last = message.n;
    let events: DesktopHand[];
    try { events = readHands(message.e, this.#screen.width ? this.#screen : {width: 1, height: 1}); }
    catch (error) { this.#say({t: "dropped", n: message.n, why: "invalid", text: String((error as Error).message).slice(0, 160)}); return; }
    // Without the phone's time there is no telling how old it is.
    const late = typeof message.at === "number" && Number.isFinite(message.at) ? now - message.at - this.#offset : Infinity;
    let dropped = false;
    events.forEach((event, i) => {
      if (event.kind === "up") { if (control.held.delete(event.button)) this.#ports.hands.hand(event); return; }
      if (late > (event.kind === "text" ? this.#limits.lateTextMs : this.#limits.lateMs)) { dropped = true; return; }
      if (event.kind === "move" && !control.held.size && events[i + 1]?.kind === "move") return;
      if (event.kind === "down") control.held.add(event.button);
      this.#ports.hands.hand(event);
    });
    if (dropped) { this.#say({t: "dropped", n: message.n, why: "late"}); return; }
    control.usedAt = now; control.letGo = false;
    this.#ports.lock.take();
  }

  #letGo(control: Control) {
    for (const button of control.held) this.#ports.hands.hand({kind: "up", button});
    control.held.clear();
    this.#ports.hands.hand({kind: "release"});
  }
  #checkControl(now: number) {
    const control = this.#control;
    if (!control) return;
    const quiet = now - this.#heard;
    if (quiet > this.#limits.lostMs) { this.end("lost"); return; }
    if (quiet > this.#limits.letGoMs) { if (!control.letGo) { control.letGo = true; this.#letGo(control); } return; }
    if (now - control.usedAt > this.#limits.idleMs) { this.end("idle"); return; }
    this.#ports.lock.take();
    if (now - control.checkedAt < 3_000) return;
    control.checkedAt = now;
    // Says so when Windows stops taking input, for example in front of its permission screen.
    this.#look(control);
  }
  #look(control: Control) {
    this.#ports.hands.handReady(AbortSignal.any([this.#gone.signal, AbortSignal.timeout(5_000)])).then(
      () => { if (this.#control === control) this.#notice(); },
      error => { if (this.#control === control) this.#notice(error); });
  }
  #notice(error?: unknown) {
    if (error && this.#guarded) this.#say({t: "notice", text: this.#line ? "" : GUARDED.behind});
    else if (error instanceof DesktopBehind) this.#say({t: "notice", behind: true, text: "The window in front runs as administrator, so Windows ignores your taps. Show the desktop to use the rest of the PC."});
    else this.#say({t: "notice", text: error ? String((error as Error)?.message ?? "").slice(0, 300) : ""});
  }
  /** Gets past an administrator window, for the owner in control only. */
  async #aside() {
    const control = this.#control;
    if (!control || !this.#ports.hands.aside) return;
    control.usedAt = this.#now();
    try { await this.#ports.hands.aside(AbortSignal.any([this.#gone.signal, AbortSignal.timeout(8_000)])); }
    catch (error) { if (this.#control === control) this.#say({t: "notice", text: String((error as Error)?.message ?? "").slice(0, 300)}); return; }
    if (this.#control === control) this.#look(control);
  }
  /** Ends control, lets go of everything and lets the assistant carry on. */
  end(why: "released" | "closed" | "moved" | "lost" | "idle" | "signed-out") {
    const control = this.#control;
    if (!control) return;
    this.#control = undefined;
    this.#endLine();
    this.#letGo(control);
    this.#ports.hands.done?.();
    this.#ports.lock.giveBack();
    this.#say({t: "control", on: false, why});
  }
  #closed() {
    this.end("closed");
    this.#gone.abort();
    this.#stopWatching();
    for (const clean of this.#cleanup) clean();
  }
}

/** The first byte of a sealed picture; an ordinary one starts with 1. */
const SEALED = Buffer.from([2]);

/** A browser picture in the same form as one of the screen. */
export function browserPicture(frame: BrowserViewFrame, changed: boolean): Buffer {
  const head = Buffer.alloc(15);
  head[0] = 1;
  for (const [at, value] of [[1, frame.width], [3, frame.height], [5, frame.width], [7, frame.height]] as const) head.writeUInt16LE(value, at);
  if (!changed) { head[0] = 0; return head; }
  head[14] = 1;
  const data = Buffer.from(frame.data, "base64"), area = Buffer.alloc(12);
  area.writeUInt16LE(frame.width, 4); area.writeUInt16LE(frame.height, 6); area.writeUInt32LE(data.length, 8);
  return Buffer.concat([head, area, data]);
}

const foreign = (request: IncomingMessage) => {
  if (request.headers.origin === undefined) return false;
  try { return new URL(request.headers.origin).host !== request.headers.host; } catch { return true; }
};
export interface LiveScreenServer {upgrade(request: IncomingMessage, socket: Duplex, head: Buffer): void; dispose(): void}

export function createLiveScreen(ports: LiveScreenPorts): LiveScreenServer {
  const limits: Limits = {...LIVE_SCREEN_LIMITS, ...ports.limits};
  const server = new WebSocketServer({noServer: true, maxPayload: limits.messageBytes, perMessageDeflate: false});
  const phones = new Set<Phone>();
  let next = 1;
  const refuse = (socket: Duplex, status: number, text: string) => {
    socket.on("error", () => {});
    socket.end(`HTTP/1.1 ${status} ${text}\r\nConnection: close\r\nContent-Length: 0\r\n\r\n`);
  };
  return {
    upgrade(request, socket, head) {
      const rejection = ports.reject(request);
      if (rejection) { refuse(socket, rejection, rejection === 401 ? "Unauthorized" : "Forbidden"); return; }
      // A web page cannot add this header to an upgrade, so none can open this,
      // not even one of HUB's own. Another site's name is refused as well.
      if (request.headers["x-hub-live-screen"] !== "1" || request.headers["sec-fetch-site"] !== undefined || foreign(request)) { refuse(socket, 403, "Forbidden"); return; }
      if (phones.size >= limits.connections) { const oldest = [...phones].find(phone => !phone.inControl); if (!oldest) { refuse(socket, 503, "Busy"); return; } phones.delete(oldest); oldest.close(4409, "Replaced"); }
      server.handleUpgrade(request, socket, head, websocket => {
        const phone = new Phone(websocket, request, ports, limits, next++, () => phones);
        phones.add(phone);
        websocket.once("close", () => phones.delete(phone));
      });
    },
    dispose() {
      for (const phone of phones) phone.end("closed");
      for (const client of server.clients) client.terminate();
      server.close();
      ports.picture.dispose();
    },
  };
}

/** Puts the live screen on HUB's own web server, on the PC that has a screen. */
export function installLiveScreen(ctx: any): () => void {
  if (process.platform !== "win32" || !ctx.webServer?.registerUpgrade || !ctx.connection?.requestRejection) return () => {};
  const root = join(process.env.DSH_HOME ?? join(homedir(), ".dsh"), "hub-desktop");
  const work = new WorkFeed(), browser = process.connected ? new BrowserViewClient() : undefined;
  const live = createLiveScreen({
    reject: request => ctx.connection.requestRejection(request),
    picture: new WindowsPicture(root),
    // Asked for on use: the helper only starts when the owner takes control.
    hands: {...ownerHands({handReady: signal => sharedDesktopInput(root).handReady(signal), hand: event => sharedDesktopInput(root).hand(event)}, new AdminHands()), aside: signal => sharedDesktopInput(root).aside(signal)},
    wake: signal => sharedDesktopInput(root).wake(signal),
    lock: desktopLock, work, browser, permission: new PermissionScreens(root), watched: markScreenWatched,
  });
  const offEvents = ctx.on?.("session/event", work.event, {global: true});
  const offRoute = ctx.webServer.registerUpgrade({path: LIVE_SCREEN_ROUTE, handler: live.upgrade});
  return () => { offRoute(); offEvents?.(); live.dispose(); browser?.dispose(); };
}
