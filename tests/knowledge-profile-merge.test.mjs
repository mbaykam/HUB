import test from "node:test";
import assert from "node:assert/strict";
import {mkdtemp, readFile, rm} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {InstructionFiles} from "../packages/harness-overlay/src/host/instruction-files.ts";
import {ProfileMerger, alreadyInProfile, profileEntries, restates} from "../packages/harness-overlay/src/host/knowledge-profile.ts";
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
  const never = async () => assert.fail("no question needed");
  assert.equal(await alreadyInProfile(PROFILE, "Drinks the tea without sugar", never), true);
  assert.equal(await alreadyInProfile(PROFILE, "Rent is 35,000 lira.", never), false, "another amount is news");
  assert.equal(await alreadyInProfile(PROFILE, "Works from home on Fridays.", never), false);
  assert.equal(restates("Does not like olives", "Does like olives"), false);
  const asked = [], says = known => async prompt => { asked.push(prompt); return JSON.stringify({known}); };
  const byMeaning = async (_text, entries) => entries.map((e, index) => ({index, score: /tea|Çay/.test(e.text) ? .8 : .1}));
  assert.equal(await alreadyInProfile(PROFILE, "Never puts sweetener in hot drinks.", says(true), byMeaning), true);
  assert.equal(await alreadyInProfile(PROFILE, "Never puts sweetener in hot drinks.", says(false), byMeaning), false);
  assert.ok(asked[0].includes("Çayı şekersiz içer.") && !asked[0].includes("Pamuk"), "only the close ones are sent");
  await assert.rejects(alreadyInProfile(PROFILE, "Never puts sweetener in hot drinks.", async () => "{}", byMeaning));
});
