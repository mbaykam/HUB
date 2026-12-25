/**
 * Who has the PC's mouse and keyboard. While the owner uses the PC from the
 * phone, the assistant's desktop and browser steps wait before their next
 * action, and look at the screen again before they go on.
 *
 * The owner's hold is a lease: a phone that loses its connection must not
 * block the assistant for good, so the phone side calls take again (or touch)
 * while it is in control.
 */
export class DesktopLock {
  #until = 0;
  #turns = 0;
  #timer?: ReturnType<typeof setTimeout>;
  readonly #waiting = new Set<() => void>();
  readonly #watching = new Set<(held: boolean) => void>();

  /** True while the owner is in control. */
  get held(): boolean { return Date.now() < this.#until; }
  /** Goes up each time the owner takes control. A step planned at another number is out of date. */
  get turns(): number { return this.#turns; }

  /** The owner takes control, or keeps it for another leaseMs. */
  take(leaseMs = 20_000): void {
    const fresh = !this.held;
    this.#until = Date.now() + leaseMs;
    clearTimeout(this.#timer);
    this.#timer = setTimeout(() => this.giveBack(), leaseMs);
    this.#timer.unref?.();
    if (fresh) { this.#turns++; for (const tell of this.#watching) tell(true); }
  }
  /** Keeps a hold that is still there; does nothing after it has ended. */
  touch(leaseMs = 20_000): boolean { if (!this.held) return false; this.take(leaseMs); return true; }
  /** The owner is done; waiting steps carry on. */
  giveBack(): void {
    if (!this.#until) return;
    this.#until = 0;
    clearTimeout(this.#timer);
    for (const go of [...this.#waiting]) go();
    for (const tell of this.#watching) tell(false);
  }
  /** Tells the phone side when control changes hands; returns the way to stop listening. */
  watch(listener: (held: boolean) => void): () => void { this.#watching.add(listener); return () => { this.#watching.delete(listener); }; }

  /**
   * Before each step of the assistant: waits while the owner is in control.
   * "free" when nothing stood in the way, "resumed" after a wait (look at the
   * screen again first), "held" when the owner still has the PC after maxMs.
   */
  async free(signal: AbortSignal, maxMs = 45_000): Promise<"free" | "resumed" | "held"> {
    signal.throwIfAborted();
    if (!this.held) return "free";
    return await new Promise((resolve, reject) => {
      const end = () => { clearTimeout(timer); signal.removeEventListener("abort", stop); this.#waiting.delete(go); };
      const go = () => { end(); resolve("resumed"); };
      const stop = () => { end(); reject(signal.reason as Error); };
      const timer = setTimeout(() => { end(); resolve("held"); }, maxMs);
      this.#waiting.add(go);
      signal.addEventListener("abort", stop, {once: true});
    });
  }
}

const SHARED = Symbol.for("hub.desktopLock");
const place = globalThis as {[SHARED]?: DesktopLock};
/** One for the whole host, also across separately bundled parts. */
export const desktopLock: DesktopLock = place[SHARED] ??= new DesktopLock();

export const OWNER_IN_CONTROL = "The user has taken control of the PC from their phone, so this step was not done. Tell them where you are and end your turn; carry on, after a fresh look, when they say so.";
