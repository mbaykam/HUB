import test from "node:test";
import assert from "node:assert/strict";
import {mkdtemp, readFile, rm} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {InstructionFiles} from "../packages/harness-overlay/src/host/instruction-files.ts";
import {ProfileMerger, placeInProfile, profileEntries, restates} from "../packages/harness-overlay/src/host/knowledge-profile.ts";
import {digest} from "../packages/harness-overlay/src/host/knowledge-store.ts";

const fact = (date, text) => `\n\n### Reviewed user fact · ${date}\n${text}\nSource: chat-${date}\n`;
const OWN = "# About me\nI wrote this line myself.\nDrinks tea without sugar.";
const PROFILE = OWN
  + fact("2026-01-02", "Drinks tea without sugar.")
  + fact("2026-02-03", "Çayı şekersiz içer.")
  + fact("2026-03-04", "Rent is 24,500 lira.")
  + fact("2026-04-05", "Rent is 31,000 lira.")
  + fact("2026-05-06", "Has a cat called Pamuk, nine years old.")
  + fact("2026-06-07", "Pamuk adında bir kedisi var.");

async function fixture(t, groups) {
  const root = await mkdtemp(join(tmpdir(), "hub-profile-merge-"));
  t.after(() => rm(root, {recursive: true, force: true, maxRetries: 5}));
  const files = new InstructionFiles(join(root, "instructions"));
  await files.load();
  await files.save("USER.md", digest(""), PROFILE);
  const port = {
    read: async () => { await files.refresh(); return {content: files.text("USER.md"), hash: digest(files.text("USER.md"))}; },
    save: (hash, content) => files.save("USER.md", hash, content),
  };
  return {files, port, merger: new ProfileMerger(root, port, async () => JSON.stringify({groups}))};
}
const GROUPS = [{keep: 1, drop: [2]}, {keep: 4, drop: [3]}, {keep: 5, drop: [6]}, {keep: 99, drop: [1]}];

test("a merge shows its plan first, keeps the user's own text and every different value, and makes a backup", async t => {
  const {files, merger} = await fixture(t, GROUPS);
  const plan = await merger.preview();
  assert.equal(files.text("USER.md"), PROFILE, "a preview changes nothing");
  assert.equal(plan.remove, 2);
  assert.deepEqual(plan.groups.map(g => g.drop[0].text), ["Çayı şekersiz içer.", "Pamuk adında bir kedisi var."]);
  await assert.rejects(merger.apply("another-preview"), /Preview/);
  const merge = await merger.apply(plan.previewHash);
  const after = files.text("USER.md");
  assert.ok(after.startsWith(OWN));
  assert.deepEqual(profileEntries(after).map(e => e.text), ["Drinks tea without sugar.", "Rent is 24,500 lira.", "Rent is 31,000 lira.", "Has a cat called Pamuk, nine years old."]);
  assert.equal(await readFile(merge.backup, "utf8"), PROFILE);
  await assert.rejects(merger.apply(plan.previewHash), /Preview/, "a plan is used once");
});

test("undo brings back the exact file, and keeps what was added after the merge", async t => {
  const {files, port, merger} = await fixture(t, GROUPS);
  const first = await merger.apply((await merger.preview()).previewHash);
  await merger.undo(first.id);
  assert.equal(files.text("USER.md"), PROFILE);
  await assert.rejects(merger.undo(first.id), /cannot be undone/);
  const second = await merger.apply((await merger.preview()).previewHash);
  const now = await port.read();
  await port.save(now.hash, now.content + fact("2026-07-08", "Plays the guitar."));
  await merger.undo(second.id);
  const texts = profileEntries(files.text("USER.md")).map(e => e.text);
  assert.equal(texts.length, 7);
  for (const text of ["Plays the guitar.", "Çayı şekersiz içer.", "Pamuk adında bir kedisi var."]) assert.equal(texts.filter(x => x === text).length, 1);
});

test("a profile edited after the preview, or an unusable answer, is left alone", async t => {
  const {files, port, merger} = await fixture(t, GROUPS);
  const plan = await merger.preview(), now = await port.read();
  await port.save(now.hash, now.content + "\nEdited by hand.");
  await assert.rejects(merger.apply(plan.previewHash), /changed/);
  assert.ok(files.text("USER.md").endsWith("Edited by hand."));
  const broken = await fixture(t, "nothing");
  await assert.rejects(broken.merger.preview());
  assert.equal(broken.files.text("USER.md"), PROFILE);
});

test("a fact that is already there is recognised; a changed or opposite one is not", async () => {
  const never = async () => assert.fail("no question needed"), day = "2026-09-01";
  assert.equal((await placeInProfile(PROFILE, "Drinks the tea without sugar", day, never)).known, true);
  assert.equal((await placeInProfile(OWN, "Works from home on Fridays.", day, never)).known, false, "nothing learned yet");
  assert.equal(restates("Does not like olives", "Does like olives"), false);
  const asked = [], says = answer => async prompt => { asked.push(prompt); return JSON.stringify(answer); };
  const byMeaning = async (_text, entries) => entries.map((e, index) => ({index, score: /tea|Çay/.test(e.text) ? .8 : .1}));
  assert.equal((await placeInProfile(PROFILE, "Never puts sweetener in hot drinks.", day, says({known: true}), byMeaning)).known, true);
  assert.deepEqual(await placeInProfile(PROFILE, "Never puts sweetener in hot drinks.", day, says({known: false}), byMeaning), {known: false, replaces: []});
  assert.ok(asked[0].includes("Çayı şekersiz içer.") && asked[0].includes("Pamuk"), "a fact that seems unrelated is shown too");
  const long = OWN + Array.from({length: 40}, (_, i) => fact("2026-01-02", `Saved fact number ${i}.`)).join("");
  await placeInProfile(long, "Plays chess.", day, says({known: false}));
  assert.equal(JSON.parse(asked.at(-1).match(/SAVED: (.*)/)[1]).length, 24, "a long profile sends only the nearest");
  await assert.rejects(placeInProfile(PROFILE, "Never puts sweetener in hot drinks.", day, async () => "{}", byMeaning));
});

test("a changed fact takes the place of the old one, but an old chat never overrules a newer one", async () => {
  const rent = async (_text, entries) => entries.map((e, index) => ({index, score: /Rent/.test(e.text) ? .9 : .1}));
  const number = (prompt, words) => JSON.parse(prompt.match(/SAVED: (.*)/)[1]).find(e => e.text.includes(words)).n;
  const place = (text, day, answer) => placeInProfile(PROFILE, text, day, async prompt => JSON.stringify(answer(prompt)), rent);
  const changed = await place("Rent is 35,000 lira.", "2026-09-01", p => ({known: true, outdated: [number(p, "24,500"), number(p, "31,000"), 77]}));
  assert.equal(changed.known, false, "another amount is news, whatever the model says");
  assert.deepEqual(changed.replaces.map(e => e.text).sort(), ["Rent is 24,500 lira.", "Rent is 31,000 lira."]);
  assert.equal((await place("Rent is 20,000 lira.", "2026-01-01", p => ({known: false, outdated: [number(p, "31,000")]}))).known, true);
  const covered = await place("Pays rent every month.", "2026-09-01", p => ({known: false, covered: [number(p, "31,000")]}));
  assert.deepEqual(covered.replaces, [], "an amount the new fact does not have is kept");
});
