import {execFile} from "node:child_process";
import {access, mkdir, readFile, stat, writeFile} from "node:fs/promises";
import {connect, type Socket} from "node:net";
import {dirname, join} from "node:path";

/**
 * Windows' own screens (its permission prompt, its lock screen), which no
 * normal program can see. A small program that runs as Windows shows them
 * (scripts/permission-screens); the owner installs it once.
 *
 * HUB is only the wire. The iPhone and that program share keys HUB does not
 * have, so nothing that runs as the user, the assistant included, can see such
 * a screen or answer it. Everything here is bytes HUB cannot read.
 */
const FOLDER = join(process.env.ProgramFiles ?? "C:\\Program Files", "HUB", "Permission screens");
export const PERMISSION_SCREENS = {pipe: "hub-permission", task: "\\HUB\\HUB permission screens", exe: join(FOLDER, "hub-permission.exe"), offer: join(FOLDER, "offer.txt")};
/** The longest the phone may send at once, and the longest picture. */
const LONGEST_OUT = 12_000, LONGEST_IN = 24 * 1024 * 1024;

export interface PermissionLine {send(data: Buffer): void; close(): void}
export interface PermissionScreensPort {
  installed(): Promise<boolean>;
  /** The key of the installer that is waiting for the owner's iPhone, if one is. */
  offer(): Promise<string | undefined>;
  /** Hands the iPhone's key to that installer. */
  pair(key: string): Promise<void>;
  /** Starts the program when needed and connects to it; undefined when it does not come. */
  open(heard: (data: Buffer) => void, ended: () => void, signal: AbortSignal): Promise<PermissionLine | undefined>;
}

/** A public key as the phone and the program write it: 65 bytes. */
export function permissionKey(value: unknown): string | undefined {
  if (typeof value !== "string" || value.length > 100) return undefined;
  const bytes = Buffer.from(value, "base64");
  return bytes.length === 65 && bytes[0] === 4 && bytes.toString("base64") === value ? value : undefined;
}

const startTask = () => new Promise<void>((resolve, reject) => execFile("schtasks.exe", ["/run", "/tn", PERMISSION_SCREENS.task], {windowsHide: true, timeout: 5_000}, error => error ? reject(error) : resolve()));

interface Ports {pipe: string; exe: string; offer: string; start(): Promise<unknown>; startMs: number}
/** The installer waits this long for the code; a window that was just closed leaves its offer behind. */
const OFFER_MS = 11 * 60_000;

export class PermissionScreens implements PermissionScreensPort {
  readonly #phoneFile: string;
  readonly #ports: Ports;
  constructor(root: string, ports: Partial<Ports> = {}) {
    this.#phoneFile = join(root, "permission-phone.txt");
    this.#ports = {...PERMISSION_SCREENS, start: startTask, startMs: 8_000, ...ports};
  }
  installed() { return access(this.#ports.exe).then(() => true, () => false); }
  async offer() {
    try { return Date.now() - (await stat(this.#ports.offer)).mtimeMs < OFFER_MS ? permissionKey((await readFile(this.#ports.offer, "utf8")).trim()) : undefined; }
    catch { return undefined; }
  }
  async pair(key: string) { await mkdir(dirname(this.#phoneFile), {recursive: true}); await writeFile(this.#phoneFile, key, "utf8"); }

  async open(heard: (data: Buffer) => void, ended: () => void, signal: AbortSignal): Promise<PermissionLine | undefined> {
    if (!await this.installed()) return undefined;
    const until = Date.now() + this.#ports.startMs;
    let asked = 0;
    while (!signal.aborted && Date.now() < until) {
      const socket = await this.#connect();
      if (socket && signal.aborted) { socket.destroy(); return undefined; }
      if (socket) return this.#line(socket, heard, ended);
      // One that is just ending still counts as running, so it is asked again.
      if (Date.now() - asked > 1_200) { asked = Date.now(); await this.#ports.start().catch(() => {}); }
      await new Promise(resolve => setTimeout(resolve, 80));
    }
    return undefined;
  }
  #connect(): Promise<Socket | undefined> {
    return new Promise(resolve => {
      const socket = connect(`\\\\.\\pipe\\${this.#ports.pipe}`);
      // While another program holds the line, the system would wait for half a minute.
      const timer = setTimeout(() => { socket.destroy(); resolve(undefined); }, 1_500);
      socket.once("connect", () => { clearTimeout(timer); resolve(socket); });
      socket.on("error", () => { clearTimeout(timer); socket.destroy(); resolve(undefined); });
    });
  }
  #line(socket: Socket, heard: (data: Buffer) => void, ended: () => void): PermissionLine {
    let parts: Buffer[] = [], held = 0, open = true;
    const end = () => { if (!open) return; open = false; socket.destroy(); ended(); };
    socket.on("data", (chunk: Buffer) => {
      parts.push(chunk); held += chunk.length;
      while (open && held >= 4) {
        if (parts[0]!.length < 4) parts = [Buffer.concat(parts)];
        const size = parts[0]!.readUInt32LE(0);
        if (size < 1 || size > LONGEST_IN) { end(); return; }
        if (held < size + 4) return;
        const all = parts.length === 1 ? parts[0]! : Buffer.concat(parts);
        held -= size + 4; parts = held ? [all.subarray(size + 4)] : [];
        heard(all.subarray(4, size + 4));
      }
    });
    socket.once("close", end);
    return {
      send(data) {
        if (!open || !data.length || data.length > LONGEST_OUT) return;
        const head = Buffer.alloc(4); head.writeUInt32LE(data.length);
        socket.write(Buffer.concat([head, data]));
      },
      close() { open = false; socket.end(); },
    };
  }
}
