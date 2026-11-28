import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

const source = await readFile(new URL("../packages/harness-overlay/src/characters.ts", import.meta.url), "utf8");

test("Fast in a text chat keeps the main assistant's tools; the short list is for voice calls", () => {
  assert.match(source, /if\(!mount\.voiceCharacter&&selected\.id===s\.voiceId\)\{const main=s\.characters\.find\(c=>c\.id===s\.mainId\);if\(main\)selected=\{\.\.\.selected,tools:main\.tools\};\}/);
  assert.match(source, /if\(selected\.id!==s\.voiceId\|\|!mount\.voiceCharacter\)tools=tools\.filter/);
  // The execution guard reads the same derived character.
  assert.match(source, /const policy=selected\?\.tools;/);
});

test("desktop control is never a workaround for a blocked tool", () => {
  assert.match(source, /Never use it to work around a tool that is missing, disabled or failing/);
});
