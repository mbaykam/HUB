/**
 * Finds words inside the user's chats. The work is done in a process of its own:
 * in a thread of this one, unpacking thousands of pieces held up everything that
 * read a file meanwhile, so the first reading stopped HUB for 48 seconds. The
 * index can always be made again from the chats.
 */
import {type ChildProcess, spawn} from "node:child_process";
import {homedir} from "node:os";
import {join} from "node:path";
import {CHAT_SEARCH_WORKER} from "./chat-search-worker.ts";

export interface ChatHit {sessionId: string; snippet: string}
export interface ChatSearchAnswer {items: ChatHit[]; /** False while older chats are still being read for the first time. */ complete: boolean}

export class ChatSearch {
  private worker?: ChildProcess;
  private next = 0;
  private closed = false;
  private readonly waiting = new Map<number, {done(value: ChatSearchAnswer): void; failed(error: Error): void}>();
  constructor(private readonly chats: string, private readonly file: string) {}

  search(query: string): Promise<ChatSearchAnswer> { return this.ask(query); }
  /** Reads what is new, so that the next search has little to do. */
  refresh(): Promise<ChatSearchAnswer> { return this.ask(); }

  private ask(query?: string): Promise<ChatSearchAnswer> {
    if (this.closed) return Promise.reject(Error("The chat search is closed"));
    const worker = this.worker ??= this.start(), id = ++this.next;
    return new Promise((done, failed) => { this.waiting.set(id, {done, failed}); worker.send({id, query}, error => { if (error) { this.waiting.delete(id); failed(error); } }); });
  }
  private start() {
    // Only what Windows needs to start a program; no keys, no settings of this process.
    const env: NodeJS.ProcessEnv = {ELECTRON_RUN_AS_NODE: "1"};
    for (const name of ["SystemRoot", "windir", "SystemDrive", "PATH", "TEMP", "TMP", "HOME", "TMPDIR"]) if (process.env[name]) env[name] = process.env[name];
    const worker = spawn(process.execPath, ["--no-warnings", "--max-old-space-size=512", "-e", CHAT_SEARCH_WORKER, JSON.stringify({chats: this.chats, file: this.file})],
      {env, stdio: ["ignore", "ignore", "ignore", "ipc"], windowsHide: true});
    worker.unref(); worker.channel?.unref();
    worker.on("message", (message: any) => {
      const {id, error, ...answer} = message as {id: number; error?: string} & ChatSearchAnswer;
      const one = this.waiting.get(id); this.waiting.delete(id);
      if (error) one?.failed(Error(error)); else one?.done(answer);
    });
    // The next question starts a new one.
    const over = (error?: Error) => {
      if (this.worker !== worker) return;
      this.worker = undefined;
      for (const one of this.waiting.values()) one.failed(error ?? Error("The chat search stopped"));
      this.waiting.clear();
    };
    worker.on("error", over); worker.on("exit", () => over());
    return worker;
  }
  async dispose() {
    this.closed = true;
    const worker = this.worker;
    if (!worker || worker.exitCode !== null || worker.signalCode !== null) return;
    await new Promise<void>(done => { worker.once("exit", () => done()); worker.once("error", () => done()); if (!worker.kill()) done(); });
  }
}

export function installChatSearch(characters: {chatSearch?: ChatSearch}) {
  if (process.env.NODE_TEST_CONTEXT) return () => {};
  const home = process.env.DSH_HOME ?? join(homedir(), ".dsh");
  const search = characters.chatSearch = new ChatSearch(join(home, "sessions"), join(home, "hub-chat-search", "index.db"));
  const refresh = () => { void search.refresh().catch(() => {}); };
  const first = setTimeout(refresh, 90_000), often = setInterval(refresh, 10 * 60_000);
  first.unref?.(); often.unref?.();
  return () => { clearTimeout(first); clearInterval(often); characters.chatSearch = undefined; void search.dispose(); };
}
