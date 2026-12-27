/** The user has the live picture of the PC open on their phone. */
const SHARED = Symbol.for("hub.screenWatched");
const place = globalThis as {[SHARED]?: number};
export function markScreenWatched() { place[SHARED] = Date.now(); }
export function screenWatched() { return Date.now() - (place[SHARED] ?? 0) < 8000; }
