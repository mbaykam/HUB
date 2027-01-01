/** In a call HUB waits a moment to be sure that the user has finished. The
 * notes for the answer are looked up in that moment, so the answer starts
 * sooner. Only for the same words, once, and only for a few seconds. */
export class RecallAhead<T> {
  #prepared = new Map<string, {query: string; at: number; found: T}>();
  constructor(readonly look: (sessionId: string, query: string) => T | undefined, readonly now = () => Date.now(), readonly keepMs = 8_000) {}
  prepare(sessionId: string, text: string) {
    const query = text.trim().slice(0, 2000);
    if (!query || this.#prepared.get(sessionId)?.query === query) return;
    const found = this.look(sessionId, query);
    if (found === undefined) return;
    if (this.#prepared.size > 20) this.#prepared.clear();
    this.#prepared.set(sessionId, {query, at: this.now(), found});
  }
  take(sessionId: string, query: string): T | undefined {
    const prepared = this.#prepared.get(sessionId);
    this.#prepared.delete(sessionId);
    return prepared && prepared.query === query && this.now() - prepared.at <= this.keepMs ? prepared.found : undefined;
  }
}
