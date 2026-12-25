/**
 * 3D builds, tried on twelve objects.
 *   node --experimental-transform-types scripts/builds-bench/run.mjs <folder> [plain|guided|replay] [--only id,id] [--calls 40]
 * plain   one script from the bare list of functions; nothing is shown back
 * guided  as in HUB: the full guide, then the report and picture come back, at most twice
 * replay  builds and measures the scripts already in <folder>/guided again, without any model
 * Uses the signed-in `claude` program. The number of calls in <folder>/calls.json is never passed.
 */
import {spawn} from "node:child_process";
import {existsSync, mkdirSync, readFileSync, writeFileSync} from "node:fs";
import {dirname, join, resolve} from "node:path";
import {fileURLToPath} from "node:url";
import {BuildEngine, enginePython} from "../../packages/harness-overlay/src/host/builds-engine.ts";
import {BUILDS_GUIDE, describeReport} from "../../packages/harness-overlay/src/host/builds.ts";
import {CASES} from "./cases.mjs";

const here = dirname(fileURLToPath(import.meta.url)), args = process.argv.slice(2), option = name => { const i = args.indexOf(name); return i < 0 ? undefined : args[i + 1]; };
const root = resolve(args[0]), mode = args[1] ?? "guided", only = option("--only")?.split(","), limit = Number(option("--calls") ?? 40), model = option("--model") ?? "opus";
mkdirSync(join(root, mode), {recursive: true});
const counter = join(root, "calls.json"), used = () => existsSync(counter) ? JSON.parse(readFileSync(counter, "utf8")) : 0;

const REPLY = "\n\nHere there are no tools. Do not ask anything; choose sensible values. Reply with the whole script in one ```python block and at most two sentences for the user after it. When you are shown a result that is right in every way, reply with only the word OK and those sentences.";
const section = name => { const at = BUILDS_GUIDE.indexOf("## " + name); return BUILDS_GUIDE.slice(at, BUILDS_GUIDE.indexOf("\n## ", at + 3)); };
const system = (mode === "plain" ? "You write one build123d script for the object the user describes.\n" + section("The script") : BUILDS_GUIDE) + REPLY;

function run(command, list, input, ms) {
  return new Promise((done, fail) => {
    const child = spawn(command, list, {windowsHide: true, cwd: root}); let out = "", err = "";
    const timer = setTimeout(() => { child.kill(); fail(Error("too slow")); }, ms);
    child.stdout.on("data", d => { out += d; }); child.stderr.on("data", d => { err += d; });
    child.on("error", fail); child.on("close", code => { clearTimeout(timer); code ? fail(Error((err || out).slice(-500))) : done(out); });
    if (input) child.stdin.write(input); child.stdin.end();
  });
}
async function ask(text, image) {
  if (used() >= limit) throw Error("the call limit is reached");
  writeFileSync(counter, JSON.stringify(used() + 1));
  const prompt = join(root, `system-${mode}.txt`); writeFileSync(prompt, system);
  const content = [{type: "text", text}, ...(image ? [{type: "image", source: {type: "base64", media_type: "image/png", data: image.toString("base64")}}] : [])];
  const out = await run("claude", ["-p", "--model", model, "--tools", "", "--strict-mcp-config", "--setting-sources", "", "--no-session-persistence", "--system-prompt-file", prompt,
    "--input-format", "stream-json", "--output-format", "stream-json", "--verbose"], JSON.stringify({type: "user", message: {role: "user", content}}) + "\n", 600_000);
  const result = out.split("\n").filter(Boolean).map(l => { try { return JSON.parse(l); } catch { return {}; } }).find(e => e.type === "result");
  if (!result || result.is_error) throw Error("no answer: " + JSON.stringify(result ?? "").slice(0, 300));
  return result.result;
}
const scriptIn = reply => /```(?:python)?\r?\n([\s\S]*?)```/.exec(reply)?.[1];

const engine = new BuildEngine(join(root, "engine"), {startMs: 600_000});
async function build(code, folder) {
  const started = Date.now();
  try {
    const report = await engine.run({code, full: true, exports: ["step"]}, folder);
    return {report, text: describeReport(report), picture: readFileSync(join(folder, "views.png")), seconds: (Date.now() - started) / 1000};
  } catch (error) { return {error: error.message, text: error.message, seconds: (Date.now() - started) / 1000}; }
}
async function measure(folder, truth, report) {
  return JSON.parse((await run(enginePython(), ["-I", join(here, "check.py"), join(folder, "model.step"), JSON.stringify(truth), JSON.stringify({parts: report.parts})], "", 300_000)).trim().split(/\r?\n/).at(-1));
}

const results = [];
for (const item of CASES.filter(c => !only || only.includes(c.id))) {
  const folder = join(root, mode, item.id), started = Date.now(); mkdirSync(folder, {recursive: true});
  const row = {id: item.id, tries: 0, calls: 0};
  try {
    let code, reply = "", made, first;
    if (mode === "replay") { code = readFileSync(join(root, "guided", item.id, "final.py"), "utf8"); row.tries = 1; made = await build(code, folder); }
    else {
      const sketch = item.sketch ? readFileSync(join(here, "bracket-sketch.png")) : undefined;
      reply = await ask(item.ask, sketch); row.calls++;
      code = scriptIn(reply); if (!code) throw Error("no script in the reply");
      made = await build(code, folder); row.tries = 1; writeFileSync(join(folder, "try1.py"), code);
      first = made;
      row.first = made.error ? "error: " + made.error.slice(0, 160) : made.report.problems.length ? "problems: " + made.report.problems.join("; ").slice(0, 200) : (await measure(folder, item.truth, made.report)).wrong.join("; ") || "right";
      for (let round = 0; mode === "guided" && round < 2; round++) {
        const state = made.error || made.report.problems.length ? "Not saved: fix this and reply with the whole new script." : "Saved. Check the picture against the request. Reply OK when all is right, or with the whole corrected script.";
        if (round && !made.error && !made.report.problems.length) break;
        const answer = await ask(`The request was: ${item.ask}\n\nYour script:\n\`\`\`python\n${code}\n\`\`\`\n\n${made.text}\n\n${state}`, made.picture); row.calls++;
        reply = answer;
        const next = scriptIn(answer); if (!next) break;
        const better = await build(next, folder); row.tries++; writeFileSync(join(folder, `try${row.tries}.py`), next);
        // A correction that broke a sound version is not kept, as in HUB.
        if (made.error || made.report.problems.length || !better.error && !better.report.problems.length) { made = better; code = next; } else { made = await build(code, folder); break; }
      }
    }
    writeFileSync(join(folder, "final.py"), code); writeFileSync(join(folder, "reply.txt"), reply);
    row.buildSeconds = Math.round(made.seconds * 10) / 10;
    if (made.error) row.final = "error: " + made.error.slice(0, 200);
    else {
      const {wrong} = await measure(folder, item.truth, made.report);
      row.final = [...made.report.problems, ...wrong].join("; ") || "right"; row.warnings = made.report.warnings.length;
      row.sliders = made.report.sizes.length;
      writeFileSync(join(folder, "report.json"), JSON.stringify(made.report));
    }
    if (item.honest) row.words = reply.replace(/```[\s\S]*?```/g, "").trim().slice(0, 400);
  } catch (error) { row.final = "failed: " + error.message.slice(0, 300); }
  row.seconds = Math.round((Date.now() - started) / 1000);
  results.push(row); console.log(JSON.stringify(row));
  writeFileSync(join(root, mode, only ? "results-part.json" : "results.json"), JSON.stringify(results, null, 1));
}
await engine.dispose();
console.log(`${mode}: ${results.filter(r => r.final === "right").length} of ${results.length} right, ${results.filter(r => r.first === "right").length} at the first try, ${used()} calls used in all`);
