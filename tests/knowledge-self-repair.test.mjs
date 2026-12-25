import test from "node:test";
import assert from "node:assert/strict";
import {mkdtemp, readFile, rm, writeFile} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {KnowledgeStore} from "../packages/harness-overlay/src/host/knowledge-store.ts";
import {conversationMarkdown, nativeConversation} from "../packages/harness-overlay/src/host/knowledge-archive.ts";
import {KnowledgeCurator} from "../packages/harness-overlay/src/host/knowledge-curator.ts";
import {distillMemories} from "../packages/harness-overlay/src/host/knowledge-distillation.ts";

const at = 1791900000000, hour = 60 * 60_000;
const chat = (id, ...texts) => nativeConversation({id}, texts.flatMap((text, i) => [
  {seq: i * 2, time: at + i * 2, type: "user/message", data: {source: {kind: "user"}, content: [{type: "text", text}]}},
  {seq: i * 2 + 1, time: at + i * 2 + 1, type: "assistant/message", data: {message: {content: [{type: "text", text: "Noted."}]}}},
]), "pwa");
const spoken = (id, text, extra = {}) => ({id, channel: "pwa", authorRole: "user", completedAt: at, content: text, ...extra});
const answer = (extra = {}) => JSON.stringify({version: 2, expectedRegistryRevision: 0, decision: "organize", reason: "Filed", tags: [], domainOps: [], relations: [], reflections: [], profileSuggestions: [], ...extra});

async function fixture(t, generate = async () => answer({decision: "skip"}), settings = {mode: "manual"}) {
  const root = await mkdtemp(join(tmpdir(), "hub-self-repair-"));
  const store = new KnowledgeStore(join(root, "vault"), join(root, "private"));
  await store.initialize();
  const curator = new KnowledgeCurator(store, generate);
  await curator.initialize();
  await curator.configure({...curator.settings, ...settings});
  t.after(async () => { await curator.dispose(); await rm(root, {recursive: true, force: true, maxRetries: 5}); });
  return {store, curator};
}
const note = (store, id, title, body) => store.apply({decision: "update-knowledge", reason: "Fixture", changes: [{id, title, body, expectedHash: null, links: []}]}, spoken("make-" + id, "x", {completedAt: Date.now()}));

test("a link that quotes across two messages is left out and the rest of the pass is kept", async t => {
  const target = chat("older", "The pump sits in the cellar."), now = chat("newer", "The cellar pump is loud.");
  const across = "The pump sits in the cellar.\n\n## assistant";
  const {store, curator} = await fixture(t, async () => answer({
    relations: [{targetId: target.id, label: "same pump", evidence: "The cellar pump is loud.", targetEvidence: across}],
    reflections: [{scope: "user", observation: "The pump bothers them.", evidence: "The cellar pump is loud."}]}));
  await store.archive.put(target); await store.archive.put(now);
  const pass = await curator.reorganize([now.id]);
  await curator.tick(true);
  const job = curator.jobs.get(pass.jobIds[0]);
  assert.equal(job.status, "done", job.reason);
  assert.equal(job.droppedRelations, 1);
  assert.equal((await store.organization.snapshot()).reflections.length, 1);
});

test("filing survives a paraphrased quote, a domain that exists already and a full shelf", async t => {
  let reply;
  const {store, curator} = await fixture(t, async () => reply);
  await note(store, "note-bike", "Bike service", "The bike gets new brake pads in March.");
  await store.organization.changeDomains(0, [{type: "create", ref: "new-home", title: "Home"}], 1);
  const home = (await store.organization.domains()).domains[0];
  reply = answer({domainOps: [
    {type: "create", ref: "new-h", title: "home", evidence: "about the house"},
    {type: "create", ref: "new-sport", title: "Sport", evidence: "about cycling"},
    {type: "assign", domainId: "new-sport", evidence: "about cycling"},
    {type: "assign", domainId: "new-h", evidence: "a note on bicycles"}]});
  const pass = await curator.reorganize(["note-bike"], [], "domains");
  await curator.tick(true);
  const job = curator.jobs.get(pass.jobIds[0]);
  assert.equal(job.status, "done", job.reason);
  const domains = await store.organization.domains();
  assert.equal(domains.domains.filter(d => d.title.toLowerCase() === "home").length, 1, "no second Home");
  assert.ok(domains.memberships.some(m => m.domainId === home.id));
  assert.ok("The bike gets new brake pads in March.".includes(domains.memberships[0].evidence[0].quote), "the evidence is real text of the note");
});

test("an answer that is not JSON is asked for once more, and words around the JSON do not matter", async t => {
  const replies = ["I think the note is", "Here you are:\n" + answer({decision: "skip"}) + "\nDone."];
  let calls = 0;
  const {curator} = await fixture(t, async () => replies[calls++]);
  await curator.enqueue(spoken("half", "My brother moved to Kayseri."));
  await curator.tick(true);
  assert.equal(curator.jobs.get("half").status, "queued");
  await curator.tick(true);
  assert.equal(curator.jobs.get("half").status, "done");
  assert.equal(calls, 2);
});

test("a failed chat is read again by itself; a failed look at a note is closed", async t => {
  let broken = true, calls = 0;
  const {store, curator} = await fixture(t, async () => { calls++; if (broken) throw Error("Invalid something"); return answer({decision: "skip"}); }, {mode: "automatic", idleSeconds: 10, extractMemories: true});
  await curator.enqueue(spoken("chat-1", "My aunt has a bakery in Urla."));
  await curator.tick(true);
  await note(store, "note-1", "A note", "A note about nothing in particular.");
  const own = await curator.reorganize(["note-1"], [], undefined, true);
  await curator.tick(true);
  assert.equal(curator.jobs.get("chat-1").status, "failed");
  assert.equal(curator.jobs.get(own.jobIds[0]).status, "failed");
  await curator.tick();
  assert.equal(curator.jobs.get("chat-1").status, "failed", "not at once");
  for (const job of curator.jobs.values()) if (job.status === "failed") job.updatedAt -= 2 * hour;
  // The note is filed, so nothing else is due.
  await store.organization.changeDomains(0, [{type: "create", ref: "new-x", title: "Things"}, {type: "assign", nodeId: "note-1", domainId: "new-x"}]);
  broken = false; const before = calls;
  await curator.tick();
  assert.equal(curator.jobs.get(own.jobIds[0]).status, "done");
  await curator.tick(true);
  assert.equal(curator.jobs.get("chat-1").status, "done");
  assert.ok(calls > before);
  assert.equal((await curator.snapshot()).counts.failed, 0);
});

test("the nightly pass moves on to other notes instead of reading the same ones every night", async t => {
  const {store, curator} = await fixture(t);
  for (let i = 0; i < 14; i++) await note(store, "lonely-" + i, "Lonely " + i, `Nothing links to note number ${i} yet.`);
  const now = Date.now() + 1000, day = 24 * hour, file = join(store.root, "relink.json");
  const read = async () => JSON.parse(await readFile(file, "utf8")).noteIds;
  const finish = () => { for (const job of curator.jobs.values()) job.status = "done"; };
  await curator.relinkNightly(now, 3);
  await curator.relinkNightly(now + day, 3); const first = await read(); finish();
  await curator.relinkNightly(now + 2 * day, 3); const second = await read(); finish();
  await curator.relinkNightly(now + 3 * day, 3); const third = await read(); finish();
  assert.equal(first.length, 10);
  assert.equal(second.length, 4);
  assert.equal(new Set([...first, ...second]).size, 14, "every note had its turn");
  assert.deepEqual(third, [], "and then it rests, at no cost");
});

test("a readable chat copy that HUB left one message behind is completed; a person's edit is not touched", async t => {
  const {store} = await fixture(t);
  const whole = chat("grows", "First message.", "Second message."), behind = conversationMarkdown({...whole, messages: whole.messages.slice(0, 3)});
  await store.archive.put(whole);
  const path = join(store.vault, "Conversations", whole.id + ".md");
  await writeFile(path, behind);
  await store.archive.projectRelations(whole.id, ["Notes/Something"]);
  assert.ok((await store.note(whole.id)).content.includes("Second message."));
  await writeFile(path, behind);
  await store.archive.put(whole);
  assert.equal(await readFile(path, "utf8"), conversationMarkdown(whole));
  const edited = behind + "\nMy own remark.\n";
  await writeFile(path, edited);
  await assert.rejects(store.archive.put(whole), /edited externally/);
  await assert.rejects(store.archive.projectRelations(whole.id, []), {code: "KNOWLEDGE_PROJECTION_DEFERRED"});
  assert.equal(await readFile(path, "utf8"), edited);
});

test("a changed fact is saved under the same subject and replaces the old one; old history never does", async t => {
  const {store, curator} = await fixture(t);
  const learn = (id, completedAt, text, extra = {}) => distillMemories(store, {version: 1, decision: "organize", reason: "Learned", tags: [], relations: [], reflections: [], profileSuggestions: [],
    memories: [{title: "Kira", category: "life", evidence: text, ...extra}]}, spoken(id, text, {completedAt}), curator.settings);
  await learn("one", at, "Kiram ayda 24.500 lira.");
  const [old] = (await store.scan()).filter(n => n.id.startsWith("memory-"));
  assert.equal((await learn("again", at + 5, "Kiram ayda 24.500 lira.")).count, 0, "the same fact once");
  assert.equal((await learn("two", at + 90 * 24 * hour, "Kiram ocaktan itibaren 31.000 lira oldu.", {supersedes: old.id})).count, 1);
  const recalled = await store.recall("Kiram ne kadar?");
  assert.match(recalled[0].note.body, /31\.000/, "today's value first");
  assert.match(recalled.find(r => r.note.id === old.id).freshness, /outdated/);
  await learn("late import", at - 400 * 24 * hour, "Kiram 9.000 lira olacak.", {supersedes: recalled[0].note.id});
  assert.equal((await store.outdated(await store.scan())).size, 1, "an older chat cannot outdate a newer fact");
});
