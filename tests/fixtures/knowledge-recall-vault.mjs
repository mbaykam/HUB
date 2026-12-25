import {mkdir, writeFile} from "node:fs/promises";
import {join} from "node:path";
import {KnowledgeStore} from "../../packages/harness-overlay/src/host/knowledge-store.ts";
import {nativeConversation} from "../../packages/harness-overlay/src/host/knowledge-archive.ts";
import {facts, replaced, questions, filler} from "./knowledge-recall-set.mjs";

const at = 1791900000000;

/** Writes the invented person's vault: facts, old values, and ordinary notes and chats around them. */
export async function buildRecallVault(root, {notes = 180, chats = 110} = {}) {
  const store = new KnowledgeStore(join(root, "vault"), join(root, "state"));
  await store.initialize();
  const around = filler(notes, chats);
  const old = replaced.map(([id, title, body, category]) => [id, title, body, category]);
  // Facts are saved the way HUB saves them: through apply, in passes of at most eight.
  const all = [...old, ...facts];
  for (let i = 0; i < all.length; i += 8) await store.apply({decision: "update-knowledge", reason: "Invented fixture", changes: all.slice(i, i + 8)
    .map(([id, title, body, category]) => ({id, title, body, category, expectedHash: null, links: []}))}, {id: "fixture-" + i, channel: "pwa", completedAt: Date.now(), content: "Invented."});
  await store.recordSupersessions(replaced.map(([oldId, , , , newId]) => ({oldId, newId, revision: "fixture", at})));
  await mkdir(join(store.vault, "Notes"), {recursive: true});
  for (const n of around.notes) await writeFile(join(store.vault, "Notes", n.id + ".md"), `---\nhub_id: ${n.id}\ntitle: ${JSON.stringify(n.title)}\n---\n${n.body}\n`);
  for (const [i, c] of around.chats.entries()) await store.archive.put(nativeConversation({id: c.key}, [
    {seq: 0, time: at + i * 60_000, type: "user/message", data: {source: {kind: "user"}, content: [{type: "text", text: c.user}]}},
    {seq: 1, time: at + i * 60_000 + 1, type: "assistant/message", data: {message: {content: [{type: "text", text: c.assistant}]}}},
  ], "pwa"));
  await store.refreshInventory();
  return store;
}

/** Runs every question through the same recall a chat turn uses. */
export async function scoreRecall(store) {
  const kinds = {}, misses = [], noisy = [], times = [];
  let first = 0, found = 0, asked = 0, extra = 0, needless = 0, quiet = 0, none = 0;
  await store.recall("warm up the word index");
  for (const [question, wanted, kind] of questions) {
    const started = performance.now(), ids = (await store.recall(question)).map(r => r.note.id);
    times.push(performance.now() - started);
    if (!wanted.length) { none++; needless += ids.length; if (!ids.length) quiet++; else noisy.push([question, ids]); continue; }
    asked++;
    const group = kinds[kind] ??= {asked: 0, found: 0, first: 0};
    group.asked++;
    const rank = ids.findIndex(id => wanted.includes(id));
    if (rank >= 0) { found++; group.found++; } else misses.push([kind, question, wanted, ids]);
    if (rank === 0) { first++; group.first++; }
    extra += ids.length - (rank >= 0 ? 1 : 0);
  }
  times.sort((a, b) => a - b);
  const round = n => Math.round(n * 100) / 100;
  return {asked, found, first, kinds, extraPerQuestion: round(extra / asked), smallTalk: none, smallTalkQuiet: quiet, smallTalkNotes: round(needless / none),
    ms: {median: Math.round(times[times.length >> 1]), p90: Math.round(times[Math.floor(times.length * .9)]), max: Math.round(times.at(-1))}, misses, noisy};
}
