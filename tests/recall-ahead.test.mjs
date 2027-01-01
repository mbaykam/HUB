import assert from "node:assert/strict";
import test from "node:test";
import {RecallAhead} from "../packages/harness-overlay/src/host/recall-ahead.ts";

test("notes looked up ahead are used once, for the same words and only while fresh", () => {
  let now = 0; const looked = [], ahead = new RecallAhead((id, query) => { looked.push([id, query]); return {query}; }, () => now);
  ahead.prepare("call", " When is my flight? "); ahead.prepare("call", "When is my flight?");
  assert.equal(looked.length, 1, "the same words are looked up once");
  assert.equal(ahead.take("other", "When is my flight?"), undefined);
  assert.deepEqual(ahead.take("call", "When is my flight?"), {query: "When is my flight?"});
  assert.equal(ahead.take("call", "When is my flight?"), undefined, "never for a later message");
  ahead.prepare("call", "When is"); assert.equal(ahead.take("call", "When is my train?"), undefined, "the user went on speaking");
  ahead.prepare("call", "And then?"); now += 9_000; assert.equal(ahead.take("call", "And then?"), undefined);
  ahead.prepare("call", "  "); assert.equal(looked.length, 3);
});
