import test from "node:test";
import assert from "node:assert/strict";
import {mkdtemp, rm} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {buildRecallVault, scoreRecall} from "./fixtures/knowledge-recall-vault.mjs";
import {sameWord} from "../packages/harness-overlay/src/host/knowledge-words.ts";
import {shownKnowledge} from "../packages/harness-overlay/src/host/knowledge-evidence.ts";
import {NotesStore} from "../packages/harness-overlay/src/host/notes-store.ts";
import {KnowledgeStore} from "../packages/harness-overlay/src/host/knowledge-store.ts";
import {conversationSources, nativeConversation} from "../packages/harness-overlay/src/host/knowledge-archive.ts";
import {RESEARCH_RESULT_PLUGIN} from "../packages/harness-overlay/src/research-contract.ts";

// Words only: the meaning model is not on every machine that runs the tests.
// scripts/memory/recall-score.mts measures with it.
test("recall finds the right note first, in English and Turkish, and stays quiet in small talk", async t => {
  const root = await mkdtemp(join(tmpdir(), "hub-recall-quality-"));
  t.after(() => rm(root, {recursive: true, force: true, maxRetries: 5}));
  const store = await buildRecallVault(root, {notes: 20, chats: 8}), score = await scoreRecall(store);
  const report = JSON.stringify({...score, misses: score.misses.map(m => m[1])});
  assert.ok(score.kinds.words.first >= 9, report);
  assert.ok(score.kinds.form.first >= 8, report);
  assert.ok(score.extraPerQuestion <= 1.5, report);
  assert.ok(score.smallTalkQuiet >= 10, report);
});

test("word forms match and look-alikes do not", () => {
  for (const [asked, word] of [["kirayi", "kiram"], ["domateslere", "domatesler"], ["books", "book"], ["pasaportum", "pasaportumun"]]) assert.ok(sameWord(asked, word) >= .7, asked);
  for (const [asked, word] of [["car", "card"], ["is", "this"], ["station", "status"], ["2016", "2017"], ["art", "party"]]) assert.equal(sameWord(asked, word), 0, asked);
});

test("what a chat was already given counts until its history is shortened", () => {
  const given = {type: "user/message", data: {source: {kind: "plugin", plugin: "hub-memory"}, content: [{type: "text", text: "Pamuk is nine"}]}};
  assert.match(shownKnowledge([given]), /Pamuk/);
  assert.equal(shownKnowledge([given, {type: "compaction/summary", data: {}}]), "");
  assert.equal(shownKnowledge([{...given, data: {...given.data, source: {kind: "user"}}}]), "");
});

test("the user's own notes come along for what they are about, also by meaning", async t => {
  const root = await mkdtemp(join(tmpdir(), "hub-own-notes-"));
  t.after(() => rm(root, {recursive: true, force: true, maxRetries: 5}));
  const notes = new NotesStore(root);
  await notes.save({body: "# Boat trip\nPack the blue tent and the gas stove."});
  await notes.save({body: "# Alışveriş\nSüt, yumurta, ekmek."});
  assert.equal((await notes.related("Which tent did we want for the boat trip?"))[0].title, "Boat trip");
  assert.deepEqual(await notes.related("Can you make that a bit shorter for me please?"), []);
  const close = async (_text, list) => list.map(n => ({id: n.id, score: n.title === "Alışveriş" ? .7 : .1}));
  assert.equal((await notes.related("What groceries are missing?", 2, close))[0].title, "Alışveriş");
});

test("a finished background report is found weeks later by its topic, with its sources", async t => {
  const root = await mkdtemp(join(tmpdir(), "hub-research-recall-"));
  t.after(() => rm(root, {recursive: true, force: true, maxRetries: 5}));
  const store = new KnowledgeStore(join(root, "vault"), join(root, "private")), day = 24 * 60 * 60_000, start = Date.now() - 40 * day;
  await store.initialize();
  const said = (seq, text) => ({seq, time: start + seq, type: "user/message", data: {source: {kind: "user"}, content: [{type: "text", text}]}});
  const replied = (seq, text) => ({seq, time: start + seq, type: "assistant/message", data: {message: {content: [{type: "text", text}]}}});
  const report = "# Heat pumps for old houses\n\nA low flow temperature matters most [S1].\n\n" + "Radiators were compared room by room. ".repeat(60) + "\n\nSources\n[S1] https://energy.example.org/flow-temperature";
  const delivered = {seq: 3, time: start + 3, type: "user/message", data: {source: {kind: "plugin", plugin: RESEARCH_RESULT_PLUGIN}, content: [{type: "text", text: `MARKER 1\nThe research is complete. Do not start tools.\nQuestion: Do heat pumps work in old houses?\nBEGIN RESEARCH RESULT DATA\n${report}\nEND RESEARCH RESULT DATA`}]}};
  const chat = nativeConversation({id: "asked"}, [said(1, "Please look into this in the background."), replied(2, "I started it."), delivered, replied(4, "It is done. Short version: yes, mostly.")], "pwa");
  await store.archive.put(chat);
  for (let i = 0; i < 12; i++) await store.archive.put(nativeConversation({id: "other-" + i}, [said(1, `Which film should we see on evening ${i}?`), replied(2, "The quiet one.")], "pwa"));
  const [found] = await store.recall("What did we learn about heat pumps in old houses?");
  assert.equal(found.note.id, chat.id);
  const saved = (await store.note(chat.id)).content;
  assert.ok(saved.includes("https://energy.example.org/flow-temperature"));
  assert.ok(!saved.includes("Do not start tools"), "HUB's own notes to the assistant stay out");
  assert.ok(conversationSources(chat).filter(s => s.content.includes("Radiators")).every(s => s.authorRole !== "user"), "a report is never the user's own words");
});
