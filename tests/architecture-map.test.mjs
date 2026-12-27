import assert from "node:assert/strict";
import test from "node:test";
import { architecture, architecturePage } from "../scripts/architecture-map.mjs";

const data = architecture("1.2.3");

test("the architecture page knows every file, part and step", () => {
  const parts = new Set(data.parts.map(part => part.id));
  assert.ok(data.files.length > 1000);
  for (const file of data.files) { assert.ok(parts.has(file.part), file.path); assert.ok(file.name && file.about, file.path); }
  for (const part of data.parts) assert.ok(part.count > 0 && part.about, part.id);
  for (const step of data.tour) { assert.ok(step.files.length); for (const at of step.files) assert.ok(data.files[at]); }
  for (const [from, to] of [...data.uses, ...data.calls]) assert.ok(data.files[from] && data.files[to]);
  const asks = (phone, address, pc) => assert.ok(data.calls.some(([from, to, path]) => path === address && data.files[from].path.endsWith(phone) && data.files[to].path.endsWith(pc)), address);
  asks("HubSavedFiles.swift", "/api/hub/files", "host/knowledge.ts");
  asks("HubBuilds.swift", "/api/hub/builds", "host/builds.ts");
  // This address is one of a list with one handler.
  asks("HubConversationAPI.swift", "/api/hub/conversations", "host/daily-use-web.ts");
});

test("the page carries its data whole and cannot be broken by it", () => {
  const page = architecturePage({ ...data, version: "</script><b>" }), open = '<script type="application/json" id="hub-map">', from = page.indexOf(open) + open.length;
  const kept = JSON.parse(page.slice(from, page.indexOf("</script>", from)));
  assert.equal(kept.version, "</script><b>");
  assert.equal(kept.files.length, data.files.length);
  assert.ok(Buffer.byteLength(page) < 4_000_000);
});
