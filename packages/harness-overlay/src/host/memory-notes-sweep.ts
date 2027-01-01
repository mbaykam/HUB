/**
 * HUB makes a small session of its own for every memory note it writes. What
 * it taught is in Knowledge as soon as the note is written; the session itself
 * is never opened again, and they soon outnumber the user's chats many times.
 * The ones older than a month are removed. Nothing else is ever looked at: the
 * name must be that of a memory note, and so must the folder it is in.
 */
import {readdir, rmdir, stat, unlink} from "node:fs/promises";
import {basename, join} from "node:path";

const NAME = /^hub-memory-reflection-[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
export const KEPT_DAYS = 30;

export const isMemoryNote = (id: unknown): id is string => typeof id === "string" && NAME.test(id);

export async function sweepMemoryNotes(ports: {
  /** The folder of every stored session, with its identity from the log itself. */
  stored(): Promise<readonly {id: string; origin?: string; path: string}[]>;
  isOpen(id: string): boolean;
  forget?(id: string): Promise<unknown>;
}, now = Date.now(), most = 400): Promise<number> {
  let removed = 0;
  for (const {id, origin, path} of await ports.stored()) {
    if (removed >= most) break;
    if (!isMemoryNote(id) || origin !== "subagent" || ports.isOpen(id) || !/^session\.jsonl(\.zstd)?$/.test(basename(path))) continue;
    const folder = join(path, "..");
    if (!basename(folder).includes(id)) continue;
    const info = await stat(path).catch(() => undefined);
    if (!info?.isFile() || now - info.mtimeMs < KEPT_DAYS * 86_400_000) continue;
    // Anything beside the log would be something this does not know: leave it.
    if ((await readdir(folder)).length !== 1) continue;
    await unlink(path);
    await rmdir(folder).catch(() => {});
    await ports.forget?.(id)?.catch?.(() => {});
    removed++;
  }
  return removed;
}

export function installMemoryNotesSweep(ctx: any) {
  if (process.env.NODE_TEST_CONTEXT) return () => {};
  const service = (name: string) => ctx.get?.(name) ?? ctx[name];
  const run = () => {
    const files = service("sessionPersistence"), query = service("sessionQuery");
    if (!files?.locate || !query?.listSessions) return;
    void sweepMemoryNotes({
      stored: async () => (await query.listSessions(AbortSignal.timeout(60_000))).map(({header}: any) => ({id: header.id, origin: header.origin, path: isMemoryNote(header.id) ? files.locate(header)?.path ?? "" : ""})),
      isOpen: id => !!(service("sessions")?.get?.(id) ?? service("agents")?.get?.(id)),
      forget: id => Promise.resolve(service("sessionProjectionCache")?.table?.delete?.(id)),
    }).catch(() => {});
  };
  const first = setTimeout(run, 20 * 60_000), daily = setInterval(run, 24 * 3_600_000);
  first.unref?.(); daily.unref?.();
  return () => { clearTimeout(first); clearInterval(daily); };
}
