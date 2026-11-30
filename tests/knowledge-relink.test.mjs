import test from "node:test";
import assert from "node:assert/strict";
import {pickForRelink, pickForRhythm, relinkDue, RELINK_EVERY, RHYTHM_EVERY, RHYTHM_MAX} from "../packages/harness-overlay/src/host/knowledge-curator.ts";
import {dropUnsupportedAnnotations} from "../packages/harness-overlay/src/host/knowledge-organization.ts";

test("the nightly link pass picks the least-connected notes, newest first, at most ten", () => {
  const notes = Array.from({length: 14}, (_, i) => ({id: "n" + i, degree: i % 3, modifiedAt: i}));
  const picked = pickForRelink(notes);
  assert.ok(picked.length <= 10);
  assert.deepEqual(picked.slice(0, 5), ["n12", "n9", "n6", "n3", "n0"]);
  assert.ok(!picked.includes("n2"), "well-linked notes are left alone");
  assert.equal(RELINK_EVERY, 24 * 60 * 60 * 1000);
});

test("the nightly pass starts at night once a day, or when it is far overdue", () => {
  const day = RELINK_EVERY, last = 0;
  assert.equal(relinkDue(last, day - 1, 3), false, "not a day yet");
  assert.equal(relinkDue(last, day, 3), true, "a day later, at 03:00");
  assert.equal(relinkDue(last, day, 14), false, "not in the afternoon");
  assert.equal(relinkDue(last, day * 1.5, 14), true, "HUB slept through the night");
});

test("the rhythm looks again at what changed since last time, each note once a day", () => {
  const now = 10 * RELINK_EVERY, last = now - RHYTHM_EVERY;
  const notes = [
    {id: "old", modifiedAt: last - 1},
    {id: "a", modifiedAt: last + 10},
    {id: "b", modifiedAt: last + 30},
    {id: "seen", modifiedAt: last + 20},
    ...Array.from({length: 8}, (_, i) => ({id: "x" + i, modifiedAt: last + 100 + i})),
  ];
  const picked = pickForRhythm(notes, last, {seen: now - 60_000}, now);
  assert.equal(picked.length, RHYTHM_MAX);
  assert.equal(picked[0], "x7", "newest first");
  assert.ok(!picked.includes("old") && !picked.includes("seen"));
  assert.deepEqual(pickForRhythm(notes.slice(0, 1), last, {}, now), [], "nothing changed: no pass, no cost");
  assert.ok(RHYTHM_EVERY >= 15 * 60_000 && RHYTHM_EVERY <= 30 * 60_000);
});

test("one bad reflection no longer throws away the verified rest of a pass", () => {
  const source = {id: "s", conversationId: "c", completedAt: 1, channel: "pwa", characterId: "vera",
    content: "User: I want the knowledge AI to run every fifteen minutes in the background.\nAssistant: Noted."};
  const plan = {version: 2, decision: "organize", relations: [{targetId: "t"}], domainOps: [],
    reflections: [
      {scope: "user", observation: "Wants a background learner", evidence: "run every fifteen minutes"},
      {scope: "character", characterId: "someone-else", observation: "x", evidence: "run every fifteen minutes"},
      {scope: "user", observation: "paraphrase", evidence: "runs each quarter hour"},
    ],
    profileSuggestions: [{target: "USER.md", text: "Prefers background learning", evidence: "not in the source"}]};
  assert.equal(dropUnsupportedAnnotations(plan, source), 3);
  assert.equal(plan.reflections.length, 1);
  assert.equal(plan.reflections[0].observation, "Wants a background learner");
  assert.equal(plan.profileSuggestions.length, 0);
  assert.equal(plan.decision, "organize", "verified parts are kept");
  const empty = {version: 2, decision: "organize", relations: [], domainOps: [], reflections: [{scope: "user", observation: "x", evidence: "invented"}], profileSuggestions: []};
  dropUnsupportedAnnotations(empty, source);
  assert.equal(empty.decision, "archive-only", "nothing left: a no-op, not a failure");
});
