import {execFile} from "node:child_process";
import {access} from "node:fs/promises";
import {connect, type Socket} from "node:net";
import {join} from "node:path";
import {createInterface} from "node:readline";
import {DesktopBehind, type DesktopHand} from "./desktop-helper.ts";

/**
 * The owner's own taps inside administrator windows. Windows ignores HUB there,
 * so a separate small program with administrator rights does the clicking
 * (scripts/admin-hands). The owner installs it once; without it HUB works as
 * before. Only the live screen uses it: the assistant's tools never do.
 */
export const ADMIN_HANDS = {pipe: "hub-hands", task: "\\HUB\\HUB administrator clicks",
  exe: join(process.env.ProgramFiles ?? "C:\\Program Files", "HUB", "hub-hands.exe")};

export interface AdminHandsPorts {
  pipe?: string;
  installed?(): Promise<boolean>;
  /** Asks Windows to start the program. */
  start?(): Promise<unknown>;
  startMs?: number;
  /** After a failed start: no new try for this long. */
  restMs?: number;
}

const startTask = () => new Promise<void>((resolve, reject) => execFile("schtasks.exe", ["/run", "/tn", ADMIN_HANDS.task], {windowsHide: true, timeout: 5_000}, error => error ? reject(error) : resolve()));

export class AdminHands {
  readonly #ports: Required<AdminHandsPorts>;
  #socket?: Socket;
  #opening?: Promise<boolean>;
  #restUntil = 0;
  /** Counts what ends a session, so a late connection is not kept. */
  #turn = 0;
  constructor(ports: AdminHandsPorts = {}) {
    this.#ports = {pipe: ADMIN_HANDS.pipe, installed: () => access(ADMIN_HANDS.exe).then(() => true, () => false), start: startTask, startMs: 5_000, restMs: 30_000, ...ports};
  }

  get on() { return this.#socket !== undefined; }

  /** True when taps can go to administrator windows; starts the program when needed. */
  ready(): Promise<boolean> {
    // The program lets go and ends when it hears nothing, so it is told that HUB is still here.
    if (this.#socket) { this.#socket.write("{\"kind\":\"beat\"}\n"); return Promise.resolve(true); }
    if (Date.now() < this.#restUntil) return Promise.resolve(false);
    return this.#opening ??= this.#open().catch(() => false).finally(() => { this.#opening = undefined; });
  }

  async #open(): Promise<boolean> {
    if (!await this.#ports.installed()) { this.#restUntil = Date.now() + this.#ports.restMs; return false; }
    const turn = this.#turn, until = Date.now() + this.#ports.startMs;
    let asked = 0;
    while (turn === this.#turn && Date.now() < until) {
      const socket = await this.#connect();
      if (socket) {
        if (turn !== this.#turn) { socket.destroy(); return false; }
        const gone = () => { if (this.#socket === socket) this.#socket = undefined; };
        socket.once("close", gone);
        this.#socket = socket;
        return true;
      }
      // A program that is just ending still counts as running, so it is asked again.
      if (Date.now() - asked > 1_200) { asked = Date.now(); await this.#ports.start().catch(() => {}); }
      await new Promise(resolve => setTimeout(resolve, 80));
    }
    if (turn === this.#turn) this.#restUntil = Date.now() + this.#ports.restMs;
    return false;
  }

  #connect(): Promise<Socket | undefined> {
    return new Promise(resolve => {
      const socket = connect(`\\\\.\\pipe\\${this.#ports.pipe}`);
      const timer = setTimeout(() => fail(), 1_500);
      const fail = () => { clearTimeout(timer); socket.destroy(); resolve(undefined); };
      socket.on("error", fail);
      socket.once("close", fail);
      // Its greeting means that it accepted this program.
      createInterface({input: socket}).on("error", () => {}).once("line", line => {
        if (line !== "{\"ready\":true}") { fail(); return; }
        clearTimeout(timer); socket.off("close", fail); socket.resume(); resolve(socket);
      });
    });
  }

  /** False when it is not connected and somebody else has to do it. */
  hand(event: DesktopHand): boolean {
    if (!this.#socket) return false;
    this.#socket.write(JSON.stringify(event) + "\n");
    return true;
  }

  done() {
    this.#turn++; this.#restUntil = 0;
    const socket = this.#socket; this.#socket = undefined;
    socket?.end();
  }
}

export interface OwnerHands {handReady(signal: AbortSignal): Promise<void>; hand(event: DesktopHand): void}

/** The owner's hands: through the administrator program when it is there, else HUB's own. */
export function ownerHands(own: OwnerHands, admin: Pick<AdminHands, "ready" | "hand" | "done">): OwnerHands & {done(): void} {
  // A button comes up where it went down, also when the program appears or ends in between.
  const pressed = new Map<string, "own" | "admin">();
  const send = (event: DesktopHand): "own" | "admin" => { if (admin.hand(event)) return "admin"; own.hand(event); return "own"; };
  return {
    async handReady(signal) {
      const higher = admin.ready();
      try { await own.handReady(signal); }
      // Only the window in front was the trouble, and that is what the program is for.
      catch (error) { if (!(error instanceof DesktopBehind) || !await higher) throw error; }
    },
    hand(event) {
      if (event.kind === "release") { pressed.clear(); admin.hand(event); own.hand(event); return; }
      if (event.kind === "up") {
        const where = pressed.get(event.button); pressed.delete(event.button);
        if (where === "own") own.hand(event); else send(event);
        return;
      }
      const where = send(event);
      if (event.kind === "down") pressed.set(event.button, where);
    },
    done() { pressed.clear(); admin.done(); },
  };
}
