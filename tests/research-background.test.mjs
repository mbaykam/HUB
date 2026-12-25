// Background research: steering, its allowance, what comes back to the chat
// (also unfinished, also when the chat was closed), and progress for the phone.
import test from "node:test";
import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { native } from "../scripts/tests/native-harness-resolver.mjs";
await native("@deepseek-ai/cordis");
const { createResearchService, installResearch } = await import("../packages/harness-overlay/src/host/research.ts");
const { createResearchDelivery } = await import("../packages/harness-overlay/src/host/research-delivery.ts");
const { ResearchEvidence, passageLink, readResearch } = await import("../packages/harness-overlay/src/host/research-evidence.ts");
const { GoalsStore } = await import("../packages/harness-overlay/src/host/goals-store.ts");
const { installResearchRound } = await import("../packages/harness-overlay/src/host/research-round.ts");
const { researchLive, startResearchRun } = await import("../packages/harness-overlay/src/host/research-live.ts");

const main = { id: "main", name: "Main", route: { provider: "fixture", model: "smart" }, tools: { mode: "inherit" }, delegateTo: null };
async function fixture(t) {
  const root = await mkdtemp(join(tmpdir(), "hub-eval-research-bg-"));
  t.after(() => rm(root, { recursive: true, force: true }));
  const store = new GoalsStore(root, { now: () => Date.now(), route: async () => "fixture/smart", read: async () => "", admit: () => undefined, run: async () => { throw Error("No model calls in this fixture"); } });
  await store.initialize(); t.after(() => store.dispose());
  const characters = { ready: Promise.resolve(), store: { snapshot: () => ({ mainId: "main", characters: [structuredClone(main)] }) }, effectiveCharacter: () => main, validate: async () => {}, mounts: new Map() };
  const service = createResearchService({ tools: { get: () => ({}) } }, characters, store, Promise.resolve());
  const job = await service.operate({ action: "start", requestId: "fixture-research-request-0001", query: "Which fictional bridge is longest?" }, "chat-source");
  return { store, service, characters, goal: () => store.get(job.id) };
}
/** A chat that records what is said to it. */
function chat(id) {
  const events = [], said = [];
  return { id, said, session: { snapshotEvents: () => events }, inbox: {}, ctx: { on: () => () => {}, tools: { guard: () => () => {} } }, followup(message) { said.push(message.content[0].text); events.push({ type: "user/message", data: message }); }, whenIdle: async () => {} };
}

test("a running job takes new directions and keeps what it had", async t => {
  const f = await fixture(t), before = f.goal();
  await f.service.operate({ action: "steer", id: before.id, revision: before.revision, guidance: "Only look at railway bridges" }, "chat-source");
  const after = f.goal();
  assert.match(after.instructions, /Only look at railway bridges/);
  assert.equal(after.state, "active"); assert.equal(after.objective, before.objective); assert.deepEqual(after.research, before.research);
  await assert.rejects(f.service.operate({ action: "steer", id: after.id, revision: after.revision, guidance: "  " }, "chat-source"), /few words/);
  await f.service.operate({ action: "stop", id: after.id, revision: after.revision }, "chat-source");
  await assert.rejects(f.service.operate({ action: "steer", id: after.id, revision: f.goal().revision, guidance: "more" }, "chat-source"), /has ended/);
});

test("one page costs one attempt even when every reader fails, and the phone sees why it was skipped", async t => {
  const f = await fixture(t), tools = new Map(); let calls = 0;
  const ctx = { tools: { get: () => ({}), register: tool => tools.set(tool.name, tool), execute: async () => { calls++; throw Error("Reader broke"); } }, systemPrompt: { section: () => () => {} } };
  installResearchRound(ctx, f.goal(), "round", ["web_fetch", "camofox_open", "camofox_snapshot", "camofox_close"], [], new Map(), () => {});
  const exec = { callId: "read", token: {}, agent: { id: "worker" }, signal: AbortSignal.timeout(5000) };
  await assert.rejects(tools.get("hub_research_sources").execute({ action: "read", url: "https://broken.example/page" }, exec), /unreachable/);
  assert.ok(calls >= 3); assert.equal((await readResearch(f.goal())).attempts, 1);
  const live = researchLive("chat-source");
  assert.equal(live.kind, "background"); assert.equal(live.id, f.goal().id);
  assert.deepEqual(live.pages.map(p => [p.site, p.state]), [["broken.example", "skipped"]]);
});

test("a finished report reaches a chat that was closed, once, also after a restart", async t => {
  const f = await fixture(t), ledger = new ResearchEvidence(f.goal());
  const page = await ledger.observe({ kind: "web", url: "https://bridge.example/a", title: "Bridges", text: "The Long Fixture Bridge measures nine kilometres.", partial: false, toolCallId: "r" });
  await ledger.report({ claims: [{ text: "The Long Fixture Bridge is nine kilometres.", citations: [{ sourceId: page.id, quote: "The Long Fixture Bridge measures nine kilometres." }] }], limitations: ["Fixture."], conflicts: ["None seen."] }, "round");
  const goal = { ...f.goal(), status: "completed" }, closed = chat("chat-source"); let opened = 0;
  const ctx = { agents: { get: () => undefined } }, controller = () => ({ resolveAgent: async id => { opened++; assert.equal(id, "chat-source"); return { agent: closed }; } });
  await createResearchDelivery(ctx, controller).notify(goal);
  await createResearchDelivery(ctx, controller).notify(goal);
  assert.equal(closed.said.length, 1); assert.equal(opened, 1, "the chat is not opened again to find out");
  assert.match(closed.said[0], /is complete/); assert.match(closed.said[0], /nine kilometres/);
});

test("a job that stopped early still says why and what it had read", async t => {
  const f = await fixture(t); await new ResearchEvidence(f.goal()).observe({ kind: "web", url: "https://bridge.example/b", title: "Bridge list", text: "Seven bridges are listed here.", partial: false, toolCallId: "r" });
  const open = chat("chat-source"), delivery = createResearchDelivery({ agents: { get: () => open } });
  await delivery.notify({ ...f.goal(), status: "needs-input", reason: "Allowance used up" });
  assert.equal(open.said.length, 1);
  assert.match(open.said[0], /stopped before it was finished \(Allowance used up\)/); assert.match(open.said[0], /https:\/\/bridge\.example\/b/);
  await delivery.notify({ ...f.goal(), status: "paused" });
  assert.equal(open.said.length, 1, "a pause by the user is not a result");
});

test("the phone's address answers with progress, waits for changes, and ends a run with its reply", async t => {
  const f = await fixture(t); let route, onEvent;
  const ctx = { webServer: { register: r => { route = r; return () => {}; } }, connection: { requestRejection: () => undefined }, agents: { list: () => [], get: () => undefined }, tools: { get: () => ({}) }, systemPrompt: { section: () => {} }, on: (name, fn) => { if (name === "session/event") onEvent = fn; return () => {}; } };
  const off = installResearch(ctx, f.characters, f.store, Promise.resolve()); t.after(off);
  const ask = query => new Promise(resolve => { let status; void route.handler({ method: "GET", url: "/api/hub/research?" + query, headers: { "x-hub-research": "1" } }, { writeHead: s => { status = s; }, end: body => resolve({ status, ...JSON.parse(body) }), on: () => {} }); });
  assert.deepEqual(await ask("live=1&sessionId=chat-nothing"), { status: 200, live: null });
  const run = startResearchRun({ id: "call-9", sessionId: "chat-route", kind: "quick", question: "q" }), first = await ask("live=1&sessionId=chat-route");
  assert.equal(first.live.id, "call-9");
  const waiting = ask("live=1&sessionId=chat-route&since=" + first.live.seq);
  run.phase("writing"); assert.equal((await waiting).live.phase, "writing");
  onEvent({ header: { id: "chat-route" } }, { type: "turn/end", data: { reason: { kind: "completed" } } });
  assert.equal((await ask("live=1&sessionId=chat-route")).live.phase, "done");
  assert.ok(Array.isArray((await ask("sessionId=chat-route")).jobs), "without live the address answers as before");
});

test("citation links open the page at the quoted words", () => {
  assert.equal(passageLink("https://a.example/x", "The well-known (old) bridge"), "https://a.example/x#:~:text=The%20well%2Dknown%20%28old%29%20bridge");
  assert.equal(passageLink("https://a.example/x.pdf", "Some quoted words"), "https://a.example/x.pdf");
  assert.equal(passageLink(undefined, "Some quoted words"), undefined);
});
