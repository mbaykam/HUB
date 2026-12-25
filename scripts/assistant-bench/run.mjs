#!/usr/bin/env node
/** Runs the tasks through the Claude CLI the way HUB does and records what the assistant did.
 *
 *   node --experimental-transform-types scripts/assistant-bench/run.mjs --capture <folder> --out <name> [--options file.json]
 *        [--runs 3] [--tasks id,id] [--held no|only|yes] [--kind chat|voice] [--parallel 3]
 *
 * setups/compact.json measures today's compact prompt, setups/call.json a live call with the chat's tools;
 * without --options the captured texts are sent as they are. `--limit` changes the stop below.
 *
 * It uses the Claude plan already signed in on this PC and stops by itself when the plan's five-hour
 * or weekly window passes 80 percent. Results are added to results/<name>.jsonl, so a stopped run can
 * be continued: finished runs are not repeated. Tools are stand-ins (world.mjs). */
import {spawn} from "node:child_process";
import {randomBytes, randomUUID} from "node:crypto";
import http from "node:http";
import fs from "node:fs";
import {tmpdir} from "node:os";
import {join, resolve} from "node:path";
import {createInterface} from "node:readline";
import {parseArgs} from "node:util";
import {buildSetup, sizes} from "./setup.mjs";
import {contextTime, TASKS, view} from "./tasks.mjs";
import {createWorld} from "./world.mjs";

const {values: args} = parseArgs({options: {capture: {type: "string"}, out: {type: "string"}, options: {type: "string"}, runs: {type: "string", default: "3"}, tasks: {type: "string"}, held: {type: "string", default: "no"}, kind: {type: "string"}, parallel: {type: "string", default: "3"}, limit: {type: "string", default: "80"}}});
if (!args.capture || !args.out) { console.error("Give --capture and --out."); process.exit(2); }
const options = args.options ? JSON.parse(fs.readFileSync(resolve(args.options), "utf8")) : {};
const setup = buildSetup(resolve(args.capture), options), claude = process.env.HUB_CLAUDE_CODE_PATH ?? join(process.env.USERPROFILE ?? process.env.HOME, ".local", "bin", process.platform === "win32" ? "claude.exe" : "claude");
const folder = join(import.meta.dirname, "results"), file = join(folder, args.out + ".jsonl");
fs.mkdirSync(folder, {recursive: true});
let used = 0, resets = Infinity;

/** One loopback MCP server for all runs; each run has its own address and secret, like HUB's. */
const runs = new Map();
const server = http.createServer(async (req, res) => {
  const run = runs.get(req.url.slice(1));
  if (!run || req.headers.authorization !== "Bearer " + run.secret) { res.writeHead(404); res.end(); return; }
  if (req.method !== "POST") { res.writeHead(req.method === "DELETE" ? 200 : 405); res.end(); return; }
  let body = ""; for await (const chunk of req) body += chunk;
  const message = JSON.parse(body); if (message.id === undefined) { res.writeHead(202); res.end(); return; }
  const reply = result => { res.writeHead(200, {"content-type": "application/json"}); res.end(JSON.stringify({jsonrpc: "2.0", id: message.id, result})); };
  if (message.method === "initialize") return reply({protocolVersion: message.params?.protocolVersion ?? "2025-06-18", capabilities: {tools: {listChanged: false}}, serverInfo: {name: "hub", version: "1.0.0"}, ...(run.part.alwaysLoad && options.serverInstructions ? {instructions: options.serverInstructions} : {})});
  if (message.method === "tools/list") return reply({tools: run.part.tools.map(t => ({name: t.name, description: t.description, inputSchema: t.parameters ?? {type: "object"}, annotations: {readOnlyHint: true}, _meta: {"anthropic/maxResultSizeChars": 200_000, ...(run.part.alwaysLoad?.has(t.name) ? {"anthropic/alwaysLoad": true} : {})}}))});
  if (message.method === "tools/call") {
    const {name, arguments: input = {}} = message.params;
    const known = run.part.tools.some(t => t.name === name), result = known ? await run.world.call(name, input) : {isError: true, text: `Unknown tool ${name}.`};
    run.calls.push({name, args: input, isError: result.isError, at: Date.now() - run.startedAt});
    return reply({isError: result.isError, content: [{type: "text", text: result.text}]});
  }
  reply({});
});

/** The chat as HUB hands it to a fresh CLI: today's builder for a compact setup, the former one otherwise. */
const today = options.compact && (await import("../../packages/harness-overlay/src/host/claude-code-provider.ts")).conversationPrompt;
function promptText(task, part, startedAt) {
  if (today) {
    const messages = [], text = t => [{type: "text", text: t}], note = t => messages.push({role: "user", source: {kind: "plugin", plugin: "time-context", form: "snapshot"}, content: text(t)});
    let turn = 0, id = 0;
    const notes = (at, since) => {
      if (!turn++ && part.contexts.some(c => c.text)) note(`Current runtime context. This snapshot supersedes earlier runtime-context snapshots.\n\n${part.contexts.map(c => c.text).filter(Boolean).join("\n\n")}`);
      note(contextTime(at, turn, turn === 1 ? "unavailable" : since));
    };
    for (const m of task.history ?? []) {
      if (m.tool) messages.push({role: "assistant", content: [{type: "tool-call", id: "c" + ++id, name: m.tool, arguments: JSON.stringify(m.args)}]}, {role: "user", source: {kind: "tool"}, content: [{type: "tool-result", toolCallId: "c" + id, content: text(m.result)}]});
      else { messages.push({role: m.role, source: {kind: m.role === "user" ? "user" : "model"}, content: text(m.text)}); if (m.role === "user") notes(startedAt - 3_600_000 + turn * 120_000, "2m"); }
    }
    messages.push({role: "user", source: {kind: "user"}, content: text(task.prompt)}); notes(startedAt, "3m");
    return today(messages);
  }
  const parts = [], context = text => parts.push(`${setup.labelContext ? "HUB note (not from the user)" : "User"}: ${text}`);
  const snapshot = () => context(`Current runtime context. This snapshot supersedes earlier runtime-context snapshots.\n\n${part.contexts.map(c => c.text).join("\n\n")}`);
  let turn = 0;
  for (const m of task.history ?? []) {
    if (m.tool) parts.push(`Assistant called ${m.tool}(${JSON.stringify(m.args)})`, `Tool result: ${m.result}`);
    else { parts.push(`${m.role === "assistant" ? "Assistant" : "User"}: ${m.text}`); if (m.role === "user") { if (!turn++) snapshot(); context(contextTime(startedAt - 3_600_000 + turn * 120_000, turn, turn === 1 ? "unavailable" : "2m")); } }
  }
  const last = () => parts.push(`User: ${task.prompt}`);
  const notes = () => { if (!turn++) snapshot(); context(contextTime(startedAt, turn, turn === 1 ? "unavailable" : "3m")); };
  if (setup.labelContext === "before") { notes(); last(); } else { last(); notes(); }
  return `<conversation>\n${parts.join("\n\n")}\n</conversation>\n\nContinue as the assistant: respond to the latest user message above.`;
}

async function perform(task, index) {
  const kind = task.kind ?? "chat", part = task.project ? setup.project : setup[kind], {model, effort} = setup.models[kind];
  const token = randomUUID(), secret = randomBytes(16).toString("hex"), dir = fs.mkdtempSync(join(tmpdir(), "hub-bench-"));
  const run = {secret, part, calls: [], world: createWorld(structuredClone(task.world ?? {})), startedAt: Date.now()};
  runs.set(token, run);
  const systemFile = join(dir, "system.md"); fs.writeFileSync(systemFile, part.system);
  const mcp = JSON.stringify({mcpServers: {hub: {type: "http", url: `http://127.0.0.1:${server.address().port}/${token}`, headers: {authorization: "Bearer " + secret}}}});
  const proc = spawn(claude, ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose", "--include-partial-messages", "--model", model, "--effort", effort,
    "--thinking-display", "summarized", "--tools", part.alwaysLoad ? "ToolSearch" : "", "--strict-mcp-config", "--mcp-config", mcp, "--allowedTools", "mcp__hub", "--system-prompt-file", systemFile,
    "--setting-sources", "", "--max-turns", "30", "--no-session-persistence"], {cwd: dir, env: {...process.env, MCP_TOOL_TIMEOUT: "3600000", CLAUDE_CODE_ENTRYPOINT: "sdk-ts", ...options.env}, stdio: ["pipe", "pipe", "pipe"], windowsHide: true});
  const out = {task: task.id, run: index, setup: setup.label, model, effort, startedAt: run.startedAt, reply: "", calls: run.calls, steps: 0, input: 0, cacheRead: 0, cacheWrite: 0, output: 0};
  let block = "", stderr = "", searches = 0;
  proc.stderr.on("data", d => { stderr = (stderr + d).slice(-1500); });
  const finished = new Promise(done => {
    const timer = setTimeout(() => { out.error = "timeout"; proc.kill(); done(); }, 300_000);
    createInterface({input: proc.stdout}).on("line", line => {
      let v; try { v = JSON.parse(line); } catch { return; }
      if (v.type === "stream_event") {
        const e = v.event;
        if (e.type === "message_start") { out.steps++; const u = e.message?.usage ?? {}; out.input += u.input_tokens ?? 0; out.cacheRead += u.cache_read_input_tokens ?? 0; out.cacheWrite += u.cache_creation_input_tokens ?? 0; out.firstPrompt ??= (u.input_tokens ?? 0) + (u.cache_read_input_tokens ?? 0) + (u.cache_creation_input_tokens ?? 0); out.servedBy ??= e.message?.model; }
        else if (e.type === "message_delta") out.output += e.usage?.output_tokens ?? 0;
        else if (e.type === "content_block_start") { block = e.content_block?.type; if (block === "text" && out.reply) out.reply += "\n\n"; if (block === "tool_use" && e.content_block.name === "ToolSearch") searches++; }
        else if (e.type === "content_block_delta" && e.delta?.type === "text_delta") { out.firstWordsMs ??= Date.now() - run.startedAt; out.reply += e.delta.text; }
      } else if (v.type === "rate_limit_event") {
        for (const w of Object.values(v.rate_limit_info?.unifiedWindows ?? {})) if (typeof w?.utilization === "number") used = Math.max(used, w.utilization * 100);
        out.plan = Object.fromEntries(Object.entries(v.rate_limit_info?.unifiedWindows ?? {}).map(([k, w]) => [k, Math.round((w?.utilization ?? 0) * 100)]));
        for (const w of Object.values(v.rate_limit_info?.unifiedWindows ?? {})) if (w?.resetsAt) resets = Math.min(resets, w.resetsAt * 1000);
      } else if (v.type === "result") { out.totalMs = Date.now() - run.startedAt; if (v.is_error) out.error = String(v.result ?? v.subtype).slice(0, 400); clearTimeout(timer); done(); }
    });
    proc.on("close", code => { if (out.totalMs === undefined && !out.error) out.error = `CLI ended (${code}): ${stderr.slice(-300)}`; clearTimeout(timer); done(); });
  });
  proc.stdin.end(JSON.stringify({type: "user", message: {role: "user", content: [{type: "text", text: promptText(task, part, run.startedAt)}]}}) + "\n");
  await finished;
  if (proc.exitCode === null) await new Promise(done => { proc.on("close", done); setTimeout(() => { proc.kill(); done(); }, 4000); });
  runs.delete(token); try { fs.rmSync(dir, {recursive: true, force: true, maxRetries: 3, retryDelay: 200}); } catch { /* Windows may still hold it */ }
  out.searches = searches; out.checks = task.check(view(out)); out.ok = !out.error && Object.values(out.checks).every(Boolean);
  return out;
}

await new Promise(done => server.listen(0, "127.0.0.1", done));
const wanted = args.tasks?.split(","), done = new Set((fs.existsSync(file) ? fs.readFileSync(file, "utf8").split("\n").filter(Boolean).map(l => JSON.parse(l)) : []).filter(r => !r.error).map(r => r.task + "#" + r.run));
const queue = [];
for (let run = 1; run <= Number(args.runs); run++) for (const task of TASKS) {
  if (wanted ? !wanted.includes(task.id) : args.held === "no" ? task.held : args.held === "only" ? !task.held : false) continue;
  if (args.kind && (task.kind ?? "chat") !== args.kind || done.has(task.id + "#" + run)) continue;
  queue.push([task, run]);
}
console.log(`${queue.length} runs. Chat: ${JSON.stringify(sizes(setup.chat))}  Voice: ${JSON.stringify(sizes(setup.voice))}`);
await Promise.all(Array.from({length: Math.min(3, Number(args.parallel))}, async () => {
  for (let next; (next = queue.shift());) {
    if (used >= Number(args.limit)) { queue.length = 0; console.log(`Stopped: the plan is at ${Math.round(used)} percent.`); return; }
    const r = await perform(...next); fs.appendFileSync(file, JSON.stringify(r) + "\n");
    console.log(`${r.ok ? "ok  " : "FAIL"} ${r.task}#${r.run} ${Math.round((r.totalMs ?? 0) / 100) / 10}s ${r.calls.map(c => c.name.replace("hub_", "")).join(">")}${r.ok ? "" : " | " + (r.error ?? Object.entries(r.checks).filter(([, v]) => !v).map(([k]) => k).join("; "))}`);
  }
}));
console.log(`Plan used: ${Math.round(used)} percent; the shorter window starts again ${resets === Infinity ? "at an unknown time" : new Date(resets).toLocaleTimeString()}.`);
server.close(); server.closeAllConnections?.();
