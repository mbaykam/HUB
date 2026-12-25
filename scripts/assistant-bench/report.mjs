#!/usr/bin/env node
/** Compares finished benchmark runs: node scripts/assistant-bench/report.mjs <name> [<name> …] [--held] [--tasks] */
import fs from "node:fs";
import {join} from "node:path";
import {TASKS, view} from "./tasks.mjs";

const flags = process.argv.slice(2).filter(a => a.startsWith("--")), names = process.argv.slice(2).filter(a => !a.startsWith("--"));
const task = new Map(TASKS.map(t => [t.id, t]));
const load = name => fs.readFileSync(join(import.meta.dirname, "results", name + ".jsonl"), "utf8").split("\n").filter(Boolean).map(l => JSON.parse(l)).filter(r => !r.error && task.has(r.task));
const median = list => { const s = list.filter(Number.isFinite).sort((a, b) => a - b); return s.length ? s[Math.floor((s.length - 1) / 2)] : NaN; };
const mean = list => list.reduce((a, b) => a + b, 0) / (list.length || 1);
/** What a run costs the plan, in fresh-input tokens: a one-hour cache write counts 2, a cache read 0.1, output 5 (Anthropic's price ratios). */
const weight = r => r.input + r.cacheWrite * 2 + r.cacheRead * 0.1 + r.output * 5;
for (const kind of ["chat", "voice"]) {
  console.log(`\n${kind}`);
  for (const name of names) {
    const rows = load(name).filter(r => (task.get(r.task).kind ?? "chat") === kind && (flags.includes("--held") || !task.get(r.task).held));
    if (!rows.length) continue;
    // Checks are applied again, so a corrected check counts for every saved run.
    // "Tomorrow" in a check means the day after that run.
    const now = Date.now;
    for (const r of rows) { Date.now = () => r.startedAt; try { r.checks = task.get(r.task).check(view(r)); } finally { Date.now = now; } r.ok = Object.values(r.checks).every(Boolean); }
    const byRun = [...new Set(rows.map(r => r.run))].map(n => mean(rows.filter(r => r.run === n).map(r => r.ok ? 100 : 0)));
    const all = rows.reduce((n, r) => n + r.input + r.cacheRead + r.cacheWrite, 0);
    console.log(`  ${name.padEnd(22)} ok ${rows.filter(r => r.ok).length}/${rows.length} (${mean(rows.map(r => r.ok ? 100 : 0)).toFixed(0)}%, runs ${byRun.map(v => v.toFixed(0)).join("/")})  first prompt ${median(rows.map(r => r.firstPrompt))}  in/run ${Math.round(all / rows.length)}  cached ${(100 * rows.reduce((n, r) => n + r.cacheRead, 0) / all).toFixed(0)}%  out/run ${Math.round(mean(rows.map(r => r.output)))}  weighted ${Math.round(mean(rows.map(weight)))}  steps ${mean(rows.map(r => r.steps)).toFixed(1)}  first words ${(median(rows.map(r => r.firstWordsMs)) / 1000).toFixed(1)}s  total ${(median(rows.map(r => r.totalMs)) / 1000).toFixed(1)}s  words ${median(rows.map(r => view(r).words))}`);
    for (const id of new Set(rows.map(r => r.task))) {
      const bad = rows.filter(r => r.task === id && !r.ok); if (!bad.length && !flags.includes("--tasks")) continue;
      const why = [...new Set(bad.flatMap(r => Object.entries(r.checks).filter(([, v]) => !v).map(([k]) => k)))];
      console.log(`      ${id}: ${rows.filter(r => r.task === id && r.ok).length}/${rows.filter(r => r.task === id).length} ${why.join("; ")}`);
    }
  }
}
