/**
 * The program of the chat search's own process, as text: the host is one bundled
 * file, so there is no second file to start. Plain JavaScript, no imports from HUB.
 *
 * It keeps a small index of what the user and the assistant wrote. The chat
 * files are only read, and only the part that is new since the last look. A
 * file it cannot read is skipped; the others are still found.
 */
export const CHAT_SEARCH_WORKER = String.raw`
const workerData = JSON.parse(process.argv[1]);
// Whoever answers the phone goes first.
try { require("node:os").setPriority(10); } catch {}
process.on("disconnect", () => process.exit(0));
const {readdirSync, statSync, openSync, readSync, closeSync, mkdirSync} = require("node:fs");
const {join, dirname} = require("node:path");
const {zstdDecompressSync} = require("node:zlib");
const {DatabaseSync} = require("node:sqlite");

mkdirSync(dirname(workerData.file), {recursive: true});
const db = new DatabaseSync(workerData.file);
db.exec("PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA busy_timeout=2000;");
const VERSION = 1;
if (db.prepare("PRAGMA user_version").get().user_version !== VERSION) {
  db.exec("DROP TABLE IF EXISTS words; DROP TABLE IF EXISTS said; DROP TABLE IF EXISTS chats;" +
    "CREATE TABLE chats(path TEXT PRIMARY KEY, id TEXT, size INTEGER, changed REAL, done INTEGER, skip INTEGER);" +
    "CREATE TABLE said(n INTEGER PRIMARY KEY, id TEXT, at REAL, text TEXT);" +
    "CREATE INDEX said_id ON said(id);" +
    "CREATE VIRTUAL TABLE words USING fts5(folded, content='', contentless_delete=1, tokenize='trigram');" +
    "PRAGMA user_version=" + VERSION);
}
const q = {
  chats: db.prepare("SELECT path, id, size, changed, done, skip FROM chats"),
  save: db.prepare("INSERT INTO chats VALUES(?,?,?,?,?,?) ON CONFLICT(path) DO UPDATE SET id=excluded.id, size=excluded.size, changed=excluded.changed, done=excluded.done, skip=excluded.skip"),
  add: db.prepare("INSERT INTO said(id, at, text) VALUES(?,?,?)"),
  word: db.prepare("INSERT INTO words(rowid, folded) VALUES(?,?)"),
  noWords: db.prepare("DELETE FROM words WHERE rowid IN (SELECT n FROM said WHERE id=?)"),
  noSaid: db.prepare("DELETE FROM said WHERE id=?"),
  gone: db.prepare("DELETE FROM chats WHERE path=?"),
};
/** The same letter for every way of writing it: no case, no accents, the Turkish i's alike. */
const fold = text => text.toLowerCase().normalize("NFKD").replace(/\p{M}+/gu, "").replace(/ı/g, "i");
/** Where a packed part ends, from its own header and block sizes; 0 while it is not complete yet. */
function partEnd(b, at) {
  if (at + 6 > b.length) return 0;
  const magic = b.readUInt32LE(at);
  if (magic >= 0x184d2a50 && magic <= 0x184d2a5f) { if (at + 8 > b.length) return 0; const end = at + 8 + b.readUInt32LE(at + 4); return end <= b.length ? end : 0; }
  if (magic !== 0xfd2fb528) throw Error("Not a packed chat");
  const flags = b[at + 4], single = flags & 32, size = flags >> 6;
  let p = at + 5 + (single ? 0 : 1) + [0, 1, 2, 4][flags & 3] + (size ? [0, 2, 4, 8][size] : single ? 1 : 0);
  for (;;) {
    if (p + 3 > b.length) return 0;
    const block = b.readUIntLE(p, 3), kind = (block >> 1) & 3;
    p += 3 + (kind === 1 ? 1 : block >> 3);
    if (block & 1) break;
  }
  if (flags & 4) p += 4;
  return p <= b.length ? p : 0;
}

/** The whole lines that are complete by now, and how many bytes they took. */
function unpack(bytes, packed) {
  if (!packed) { const end = bytes.lastIndexOf(10) + 1; return {text: bytes.subarray(0, end).toString("utf8"), used: end}; }
  const parts = []; let at = 0;
  while (at < bytes.length) {
    const end = partEnd(bytes, at);
    // The last part may still be being written.
    if (!end) break;
    parts.push(zstdDecompressSync(bytes.subarray(at, end))); at = end;
  }
  return {text: Buffer.concat(parts).toString("utf8"), used: at};
}
const words = content => (Array.isArray(content) ? content : []).filter(p => p && p.type === "text" && typeof p.text === "string").map(p => p.text).join("\n").trim();
function message(line) {
  if (!line.includes('"user/message"') && !line.includes('"assistant/message"')) return;
  let e; try { e = JSON.parse(line); } catch { return; }
  const d = e.data || {};
  const text = e.type === "user/message" ? d.source && d.source.kind === "user" ? words(d.content) : "" : e.type === "assistant/message" ? words(d.message && d.message.content) : "";
  return text && {at: Number(e.time) || 0, text: text.slice(0, 60000)};
}

/** Whose chat it is, from its first part alone: most logs are work of helpers
 * and notes of HUB, and unpacking all of them kept the whole program busy. */
function notAChat(path, info) {
  const start = Buffer.allocUnsafe(Math.min(info.size, 65536)), file = openSync(path, "r");
  let got = 0;
  try { got = readSync(file, start, 0, start.length, 0); } finally { closeSync(file); }
  const bytes = start.subarray(0, got);
  let text = bytes;
  try {
    if (path.endsWith(".zstd")) { const end = partEnd(bytes, 0); if (!end) return; text = zstdDecompressSync(bytes.subarray(0, end)); }
    const line = text.indexOf(10); if (line < 0) return;
    const head = JSON.parse(text.subarray(0, line).toString("utf8"));
    if (head.type === "session" && typeof head.id === "string" && (head.origin === "subagent" || head.id.startsWith("hub-"))) return head.id;
  } catch { /* read as a whole below */ }
}

function readChat(path, before, info) {
  const fresh = !before || before.skip || info.size < before.done;
  if (fresh) { const own = notAChat(path, info); if (own) { q.save.run(path, own, info.size, info.mtimeMs, 0, 2); return; } }
  const from = fresh ? 0 : before.done, bytes = Buffer.allocUnsafe(Math.max(0, info.size - from)), file = openSync(path, "r");
  let got = 0;
  try { while (got < bytes.length) { const n = readSync(file, bytes, got, bytes.length - got, from + got); if (!n) break; got += n; } } finally { closeSync(file); }
  const {text, used} = unpack(bytes.subarray(0, got), path.endsWith(".zstd")), lines = text.split("\n");
  let id = before && before.id;
  if (!from) {
    let head; try { head = JSON.parse(lines[0]); } catch { return; }
    if (head.type !== "session" || typeof head.id !== "string") return;
    id = head.id;
    // Work of helpers and HUB's own notes are not chats of the user.
    if (head.origin === "subagent" || id.startsWith("hub-")) { q.save.run(path, id, info.size, info.mtimeMs, 0, 2); return; }
  }
  db.exec("BEGIN");
  try {
    if (!from) { q.noWords.run(id); q.noSaid.run(id); }
    for (const line of lines) {
      const said = message(line);
      if (said) q.word.run(q.add.run(id, said.at, said.text).lastInsertRowid, fold(said.text));
    }
    q.save.run(path, id, info.size, info.mtimeMs, from + used, 0);
    db.exec("COMMIT");
  } catch (error) { db.exec("ROLLBACK"); throw error; }
}

/** Brings the index up to date, the newest chats first, until the time is over. */
function refresh(until) {
  const known = new Map(q.chats.all().map(c => [c.path, c])), there = new Set(), todo = [];
  let projects; try { projects = readdirSync(workerData.chats, {withFileTypes: true}); } catch { return true; }
  for (const project of projects) {
    if (!project.isDirectory()) continue;
    for (const chat of readdirSync(join(workerData.chats, project.name), {withFileTypes: true})) {
      if (!chat.isDirectory() || chat.name.startsWith("hub-")) continue;
      for (const name of ["session.jsonl.zstd", "session.jsonl"]) {
        const path = join(workerData.chats, project.name, chat.name, name);
        let info; try { info = statSync(path); } catch { continue; }
        there.add(path);
        const before = known.get(path);
        if (before && (before.skip === 2 || before.size === info.size && before.changed === info.mtimeMs)) continue;
        todo.push({path, before, info});
      }
    }
  }
  for (const [path, chat] of known) if (!there.has(path)) { if (!chat.skip) { q.noWords.run(chat.id); q.noSaid.run(chat.id); } q.gone.run(path); }
  todo.sort((a, b) => b.info.mtimeMs - a.info.mtimeMs);
  for (const one of todo) {
    if (Date.now() > until) return false;
    try { readChat(one.path, one.before, one.info); }
    // Tried again when the file changes.
    catch { try { q.save.run(one.path, (one.before && one.before.id) || "", one.info.size, one.info.mtimeMs, 0, 1); } catch {} }
  }
  return true;
}

/** A few words around the first place that fits, as the user wrote them. */
function snippet(text, wanted) {
  let folded = ""; const from = [];
  let at = 0;
  for (const letter of text) { for (const c of fold(letter)) { folded += c; for (let i = 0; i < c.length; i++) from.push(at); } at += letter.length; }
  const hits = wanted.map(w => folded.indexOf(w)).filter(i => i >= 0), hit = from[hits.length ? Math.min(...hits) : 0] || 0;
  let start = Math.max(0, hit - 50); const end = Math.min(text.length, hit + 150);
  if (start) { const space = text.indexOf(" ", start); if (space >= 0 && space < hit) start = space + 1; }
  return (start ? "…" : "") + text.slice(start, end).replace(/\s+/g, " ").trim() + (end < text.length ? "…" : "");
}
function search(query) {
  const wanted = [...new Set(fold(query).split(/\s+/).filter(Boolean))].slice(0, 12), long = wanted.filter(w => [...w].length >= 3);
  if (!wanted.length) return [];
  const rows = long.length
    ? db.prepare("SELECT s.id, s.at, s.text FROM words w JOIN said s ON s.n = w.rowid WHERE words MATCH ? ORDER BY s.at DESC LIMIT 3000").all(long.map(w => '"' + w.replaceAll('"', '""') + '"').join(" "))
    : db.prepare("SELECT id, at, text FROM said ORDER BY at DESC LIMIT 20000").all();
  const short = wanted.filter(w => !long.includes(w)), found = new Map();
  for (const row of rows) {
    if (found.has(row.id)) continue;
    // Words of one or two letters are compared as whole words.
    if (short.length) { const own = new Set(fold(row.text).split(/[^\p{L}\p{N}]+/u)); if (!short.every(w => own.has(w))) continue; }
    found.set(row.id, {sessionId: row.id, snippet: snippet(row.text, wanted)});
    if (found.size >= 200) break;
  }
  return [...found.values()];
}

let complete = false, more;
/** The rest is read in short pieces, so that a question never waits long. */
function goOn() { clearTimeout(more); more = setTimeout(() => { try { complete = refresh(Date.now() + 400); } catch {} if (!complete) goOn(); }, 50); }
process.on("message", ({id, query}) => {
  try {
    complete = refresh(Date.now() + 2500);
    if (!complete) goOn();
    process.send({id, items: query === undefined ? [] : search(query), complete});
  } catch (error) { process.send({id, error: String(error && error.message || error)}); }
});
`;
