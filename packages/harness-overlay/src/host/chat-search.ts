/**
 * Finds words inside the user's chats. The work is done in a thread of its own,
 * so a search never holds up a reply or the phone. The index can always be made
 * again from the chats.
 */
import {homedir} from "node:os";
import {join} from "node:path";
import {Worker} from "node:worker_threads";
import {CHAT_SEARCH_WORKER} from "./chat-search-worker.ts";

export interface ChatHit {sessionId: string; snippet: string}
export interface ChatSearchAnswer {items: ChatHit[]; /** False while older chats are still being read for the first time. */ complete: boolean}

export class ChatSearch {
  private worker?: Worker;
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
    return new Promise((done, failed) => { this.waiting.set(id, {done, failed}); worker.postMessage({id, query}); });
  }
  private start() {
    const worker = new Worker(CHAT_SEARCH_WORKER, {eval: true, execArgv: ["--no-warnings"], workerData: {chats: this.chats, file: this.file}, resourceLimits: {maxOldGenerationSizeMb: 512}});
    worker.unref();
    worker.on("message", ({id, error, ...answer}: {id: number; error?: string} & ChatSearchAnswer) => {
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
  async dispose() { this.closed = true; await this.worker?.terminate(); }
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
