import assert from "node:assert/strict";
import test from "node:test";
import {assistantBriefingWriter} from "../packages/harness-overlay/src/host/briefing.ts";

test("the briefing run asks only for tools that exist, and reports why the model stopped", async () => {
  const known = new Set(["hub_web_search", "hub_web_research", "camofox_open"]);
  let allowed, events = [];
  const ctx = {
    tools: {get: name => known.has(name) ? {name} : undefined},
    agents: {async create({setup}) {
      setup({
        tools: {presentAs() {}, restrict({allow}) {
          // The real runtime refuses the whole run when one name is unknown.
          const unknown = allow.filter(name => !known.has(name));
          if (unknown.length) throw Error("tools.restrict() names unknown global tools " + unknown);
          allowed = allow;
        }},
        systemPrompt: {section() {}},
        on() {},
      });
      return {agent: {followup() {}, async whenIdle() {}, cancel() {}, session: {snapshotEvents: () => events}}, async dispose() {}};
    }},
  };
  const main = {id: "m", name: "Vera", instructions: "", route: {provider: "p", model: "x"}};
  const characters = {ready: Promise.resolve(), store: {snapshot: () => ({mainId: "m", characters: [main]})}};
  const write = () => assistantBriefingWriter(ctx, characters)({topics: [], headlines: []}, AbortSignal.timeout(2000));

  events = [{type: "assistant/message", data: {message: {content: [{type: "text", text: "{}"}]}}}, {type: "turn/end", data: {reason: {kind: "completed"}}}];
  assert.deepEqual(await write(), {text: "{}", by: "Vera"});
  assert.deepEqual([...allowed].sort(), ["camofox_open", "hub_web_research", "hub_web_search"]);

  events = [{type: "turn/end", data: {reason: {kind: "error", error: {message: "The usage limit has been reached"}}}}];
  await assert.rejects(write(), error => !/did not return/.test(error.message));

  known.clear();
  await assert.rejects(write(), /Web search is not available/);
});
