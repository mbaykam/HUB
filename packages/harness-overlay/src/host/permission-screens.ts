import {execFile} from "node:child_process";
import {access} from "node:fs/promises";
import {connect, type Socket} from "node:net";
import {join} from "node:path";
import type {DesktopHand} from "./desktop-helper.ts";

/**
 * Windows' own screens (its permission prompt, its lock screen,
 * Ctrl+Alt+Del), which no
 * normal program can open. A small program that runs as Windows shows them and
 * passes the owner's taps on (scripts/admin-hands). The owner installs
 * it once; without it HUB says in words what is going on. Only the live screen
 * uses it.
 */
export const PERMISSION_SCREENS = {pipe: "hub-permission", task: "\\HUB\\HUB permission screens",
  exe: join(process.env.ProgramFiles ?? "C:\\Program Files", "HUB", "hub-permission.exe")};

export interface PermissionScreen {
  /** The next picture, as from live-picture.ts; undefined when the normal desktop is back. Throws when the program is gone. */
  look(wish: {quality: number; waitMs: number; whole: boolean}): Promise<Buffer | undefined>;
  hand(event: DesktopHand): void;
  close(): void;
}
export interface PermissionPort {
  installed(): Promise<boolean>;
  /** Starts the program when needed; undefined when it does not come. */
  open(signal: AbortSignal): Promise<PermissionScreen | undefined>;
}
interface Ports {pipe: string; installed(): Promise<boolean>; start(): Promise<unknown>; startMs: number}

const startTask = () => new Promise<void>((resolve, reject) => execFile("schtasks.exe", ["/run", "/tn", PERMISSION_SCREENS.task], {windowsHide: true, timeout: 5_000}, error => error ? reject(error) : resolve()));

export class PermissionScreens implements PermissionPort {
  readonly #ports: Ports;
  constructor(ports: Partial<Ports> = {}) {
    this.#ports = {pipe: PERMISSION_SCREENS.pipe, installed: () => access(PERMISSION_SCREENS.exe).then(() => true, () => false), start: startTask, startMs: 8_000, ...ports};
  }
  installed() { return this.#ports.installed(); }

  async open(signal: AbortSignal): Promise<PermissionScreen | undefined> {
    if (!await this.installed()) return undefined;
    const until = Date.now() + this.#ports.startMs;
    let asked = 0;
    while (!signal.aborted && Date.now() < until) {
      const line = await Line.open(this.#ports.pipe);
      if (line && signal.aborted) { line.close(); return undefined; }
      if (line) return line;
      // One that is just ending still counts as running, so it is asked again.
      if (Date.now() - asked > 1_200) { asked = Date.now(); await this.#ports.start().catch(() => {}); }
      await new Promise(resolve => setTimeout(resolve, 80));
    }
    return undefined;
  }
}

class Line implements PermissionScreen {
  readonly #socket: Socket;
  #waiting: {resolve(body: Buffer): void; reject(error: Error): void}[] = [];
  #held: Buffer = Buffer.alloc(0);

  static async open(pipe: string): Promise<Line | undefined> {
    const line = new Line(connect(`\\\\.\\pipe\\${pipe}`));
    // Its greeting means that it accepted this program.
    try { await line.#next(1_500); return line; } catch { line.close(); return undefined; }
  }
  private constructor(socket: Socket) {
    this.#socket = socket;
    socket.on("error", () => {});
    socket.once("close", () => { for (const one of this.#waiting.splice(0)) one.reject(new Error("The program for Windows' own screens stopped.")); });
    socket.on("data", (chunk: Buffer) => {
      this.#held = this.#held.length ? Buffer.concat([this.#held, chunk]) : chunk;
      while (this.#held.length >= 4) {
        const end = this.#held.readUInt32LE(0) + 4;
        if (this.#held.length < end) return;
        const body = this.#held.subarray(4, end);
        this.#held = this.#held.subarray(end);
        this.#waiting.shift()?.resolve(body);
      }
    });
  }
  #next(ms: number): Promise<Buffer> {
    if (this.#socket.destroyed) return Promise.reject(new Error("The program for Windows' own screens stopped."));
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => this.#socket.destroy(), ms);
      this.#waiting.push({resolve: body => { clearTimeout(timer); resolve(body); }, reject: error => { clearTimeout(timer); reject(error); }});
    });
  }
  #say(value: unknown) { if (this.#socket.writable) this.#socket.write(JSON.stringify(value) + "\n"); }

  async look(wish: {quality: number; waitMs: number; whole: boolean}): Promise<Buffer | undefined> {
    const answer = this.#next(wish.waitMs + 8_000);
    this.#say({kind: "look", whole: wish.whole, quality: Math.trunc(wish.quality), wait: Math.trunc(wish.waitMs)});
    const body = await answer;
    return body.length ? body : undefined;
  }
  hand(event: DesktopHand) { this.#say(event); }
  close() { this.#socket.end(); }
}
