/** Lets a few jobs run at once and keeps the rest in order until one is free.
 * A job that is stopped while it waits leaves the queue at once. */
export function lanes(most: number) {
  let going = 0; const waiting: (() => void)[] = [];
  return async <T>(signal: AbortSignal, work: () => Promise<T>): Promise<T> => {
    signal.throwIfAborted();
    if (going < most) going++;
    else await new Promise<void>((go, stop) => {
      const turn = () => { signal.removeEventListener("abort", leave); go(); };
      const leave = () => { waiting.splice(waiting.indexOf(turn), 1); stop(signal.reason); };
      signal.addEventListener("abort", leave, { once: true }); waiting.push(turn);
    });
    // The place is handed on, not given back and taken again, so nobody slips in between.
    try { return await work(); } finally { const next = waiting.shift(); if (next) next(); else going--; }
  };
}