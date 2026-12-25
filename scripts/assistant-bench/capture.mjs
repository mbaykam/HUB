#!/usr/bin/env node
/** Saves exactly what a model gets from a built HUB host: every prompt section, every tool, and the
 * request the Claude CLI finally sends. The host runs with an empty home folder, an invented owner,
 * a made-up key and a local stand-in for the model API, so nothing real is read and nothing is billed.
 *
 *   node scripts/assistant-bench/capture.mjs --host <runtime/host> --out <folder> [--fixture <folder>] */
import {spawn, spawnSync} from "node:child_process";
import http from "node:http";
import fs from "node:fs";
import {dirname, join, resolve} from "node:path";
import {pathToFileURL} from "node:url";
import {parseArgs} from "node:util";
import {writeFixture} from "./fixture/write.mjs";

const {values: args} = parseArgs({options: {host: {type: "string"}, out: {type: "string"}, fixture: {type: "string"}, claude: {type: "string"}, electron: {type: "string"}}});
const here = import.meta.dirname, repo = dirname(dirname(here));
if (!args.host || !args.out) { console.error("Give --host and --out."); process.exit(2); }
const host = resolve(args.host), out = resolve(args.out), home = join(out, "home"), dsh = join(home, ".dsh");
fs.rmSync(out, {recursive: true, force: true});
for (const dir of [dsh, join(home, "AppData", "Local", "Temp"), join(home, "AppData", "Roaming")]) fs.mkdirSync(dir, {recursive: true});
writeFixture(dsh);
if (args.fixture) fs.cpSync(resolve(args.fixture), dsh, {recursive: true});
fs.writeFileSync(join(dsh, "settings.yaml"), "agent-default-model:\n  provider: claude-code\n  model: opus\n  reasoningEffort: medium\npermission:\n  defaultPreset: danger-full-access\nagent-presets:\n  default: standard\n");
const slash = path => path.replaceAll("\\", "/"), patch = join(out, "patch.yml");
fs.writeFileSync(patch, `- insert:
    - id: hub-memory
      name: "@lencx/minke-harness-overlay/memory"
      failurePolicy: isolate
      config:
        project: hub-personal
        provider: claude-code
        model: haiku
        captureSince: ${Date.now()}
        topicNotes: true
        secondBrain: true
        vault: ${slash(join(home, "vault"))}
        knowledgeRoot: ${slash(join(dsh, "hub-knowledge"))}
    - id: assistant-bench-capture
      name: "${pathToFileURL(join(here, "capture-plugin.mjs"))}"
`);

let calls = 0;
const api = http.createServer(async (req, res) => {
  let body = ""; for await (const chunk of req) body += chunk;
  if (!req.url.includes("/v1/messages") || req.url.includes("count_tokens")) { res.writeHead(404, {"content-type": "application/json"}); res.end("{}"); return; }
  fs.writeFileSync(join(out, `api-${String(++calls).padStart(2, "0")}.json`), JSON.stringify({beta: req.headers["anthropic-beta"], body: JSON.parse(body)}, null, 1));
  const event = (type, data) => res.write(`event: ${type}\ndata: ${JSON.stringify({type, ...data})}\n\n`);
  res.writeHead(200, {"content-type": "text/event-stream"});
  event("message_start", {message: {id: "msg_" + calls, type: "message", role: "assistant", model: "stand-in", content: [], stop_reason: null, stop_sequence: null, usage: {input_tokens: 1, output_tokens: 1}}});
  event("content_block_start", {index: 0, content_block: {type: "text", text: ""}});
  event("content_block_delta", {index: 0, delta: {type: "text_delta", text: "Morning. All quiet."}});
  event("content_block_stop", {index: 0});
  event("message_delta", {delta: {stop_reason: "end_turn", stop_sequence: null}, usage: {output_tokens: 5}});
  event("message_stop", {}); res.end();
});
await new Promise(done => api.listen(0, "127.0.0.1", done));

const system = process.env.SystemRoot ?? "C:\\Windows";
const env = {SystemRoot: system, windir: system, ComSpec: join(system, "System32", "cmd.exe"), SystemDrive: "C:", PATHEXT: process.env.PATHEXT, OS: "Windows_NT", PROCESSOR_ARCHITECTURE: process.env.PROCESSOR_ARCHITECTURE,
  USERNAME: "bench", USERPROFILE: home, HOME: home, HOMEDRIVE: home.slice(0, 2), HOMEPATH: home.slice(2), APPDATA: join(home, "AppData", "Roaming"), LOCALAPPDATA: join(home, "AppData", "Local"),
  TEMP: join(home, "AppData", "Local", "Temp"), TMP: join(home, "AppData", "Local", "Temp"), ProgramFiles: process.env.ProgramFiles, ProgramData: process.env.ProgramData,
  PATH: [join(host, "bin"), join(system, "System32"), join(system, "System32", "WindowsPowerShell", "v1.0"), "C:/Program Files/Git/cmd"].join(";"),
  // setup.mjs shortens a classic capture itself, so one capture can test several versions.
  HUB_PROMPT_STYLE: process.env.HUB_PROMPT_STYLE ?? "classic",
  ELECTRON_RUN_AS_NODE: "1", DSH_HOME: dsh, HUB_UI_UPDATE_ROOT: join(home, "ui"), HUB_NOTES_DIR: join(home, "notes"), MINKE_WEB_SEARCH_FALLBACK_ENABLED: "1",
  HUB_CLAUDE_CODE_PATH: args.claude ?? join(process.env.USERPROFILE ?? "", ".local", "bin", "claude.exe"), CLAUDE_CONFIG_DIR: join(home, ".claude"),
  ANTHROPIC_BASE_URL: `http://127.0.0.1:${api.address().port}`, ANTHROPIC_API_KEY: "sk-ant-made-up-for-a-local-test", DISABLE_TELEMETRY: "1", DISABLE_AUTOUPDATER: "1", CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC: "1", CAPTURE_OUT: out};
const overlay = join(host, "node_modules/@lencx/minke-harness-overlay/cordis.patch.yml");
const electron = args.electron ?? join(repo, "node_modules/electron/dist/electron.exe");
const child = spawn(electron, ["--expose-internals", join(host, "index.mjs"), "web", "--patch", overlay, "--patch", patch, "--no-open", "--host", "127.0.0.1", "--port", "0"], {cwd: home, env, stdio: ["ignore", "pipe", "pipe", "ipc"], windowsHide: true});
let text = "", ended = false;
for (const stream of [child.stdout, child.stderr]) stream.on("data", data => { text += String(data).replace(/token=[^\s&)]+/g, "token=…"); });
child.on("exit", () => { ended = true; });
const log = join(out, "capture.log"), read = () => fs.existsSync(log) ? fs.readFileSync(log, "utf8") : "";
for (const start = Date.now(); !ended && Date.now() - start < 240_000 && !read().includes("DONE");) await new Promise(done => setTimeout(done, 1000));
fs.writeFileSync(join(out, "host.log"), text);
if (!ended) spawnSync("taskkill", ["/PID", String(child.pid), "/T", "/F"]);
api.close(); api.closeAllConnections?.();
try { fs.rmSync(home, {recursive: true, force: true, maxRetries: 5, retryDelay: 500}); } catch { /* a helper may still hold a file; the folder is only invented data */ }
console.log(read() || "The host did not start:\n" + text.slice(-3000));
process.exit(read().includes("DONE") ? 0 : 1);
