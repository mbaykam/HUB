// Chooses which passages of a page answer the question. Words are compared by
// their stems and weighed by how rare they are; the local language model that
// already serves Knowledge then adds meaning, within a strict time limit.
import { spawn, type ChildProcessWithoutNullStreams } from "node:child_process";
import { existsSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import { stems } from "./research-search.ts";

export interface Passage { at: number; text: string; score: number }

/** Whole sentences packed into passages; a short heading stays with the text under it. */
export function splitPassages(text: string, target = 480, max = 720) {
  const out: { at: number; text: string }[] = [];
  let buffer = "", at = 0, position = 0;
  const flush = () => { const value = buffer.trim(); if (value) out.push({ at, text: value }); buffer = ""; };
  for (const line of text.split("\n")) {
    const pieces = line.length <= max ? [line] : line.split(/(?<=[.!?…])\s+(?=[\p{Lu}\p{N}"“‘(])/u);
    let inside = position;
    for (const whole of pieces) for (let cut = 0; cut < whole.length || cut === 0; cut += max) {
      const piece = whole.slice(cut, cut + max);
      if (buffer && buffer.length + piece.length > max) flush();
      if (!buffer) at = inside;
      buffer += (buffer ? " " : "") + piece;
      inside += piece.length + 1;
      if (buffer.length >= target) flush();
    }
    position += line.length + 1;
  }
  flush();
  return out;
}
const matches = (have: Map<string, number>, wanted: string) => {
  const exact = have.get(wanted); if (exact || /^\d+$/.test(wanted) || wanted.length < 4) return exact ?? 0;
  let n = 0; for (const [stem, count] of have) if (stem.length >= 4 && (stem.startsWith(wanted) || wanted.startsWith(stem))) n += count;
  return n;
};
/** Passages of one page by shared words, best first. The first term counts most. */
export function scorePassages(text: string, terms: string[]): Passage[] {
  const parts = splitPassages(text).slice(0, 1200), weight = new Map<string, number>();
  terms.forEach((term, i) => { for (const stem of stems(term)) weight.set(stem, Math.max(weight.get(stem) ?? 0, i === 0 ? 1 : 0.8)); });
  if (!parts.length || !weight.size) return parts.map(p => ({ ...p, score: 0 }));
  const bags = parts.map(p => { const bag = new Map<string, number>(); for (const s of stems(p.text)) bag.set(s, (bag.get(s) ?? 0) + 1); return bag; });
  const total: number[] = new Array(parts.length).fill(0); let full = 0;
  for (const [stem, w] of weight) {
    const counts = bags.map(bag => matches(bag, stem)), seen = counts.filter(Boolean).length, rare = Math.log(1 + (parts.length - seen + 0.5) / (seen + 0.5)) + 0.35;
    full += w * rare;
    counts.forEach((n, i) => { if (n) total[i]! += w * rare * (n / (n + 0.6)) * 1.6; });
  }
  return parts.map((p, i) => {
    const words = p.text.match(/\p{L}+/gu)?.length ?? 0;
    // Menus, link lists and cookie notices are not answers.
    const prose = /[.!?:](\s|$)/.test(p.text) || p.text.includes(" | ") ? 1 : 0.6;
    const notice = words < 60 && /cookie|çerez|javascript|sign in|log in|subscribe|abone ol|all rights reserved|tüm hakları/i.test(p.text) ? 0.5 : 1;
    return { ...p, score: Math.min(1, total[i]! / full) * prose * notice * (words < 8 ? 0.5 : 1) + (i === 0 ? 0.02 : 0) };
  }).sort((a, b) => b.score - a.score || a.at - b.at);
}
const overlap = (a: string, b: string) => { const x = new Set(stems(a)), y = new Set(stems(b)); let n = 0; for (const s of x) if (y.has(s)) n++; return n / Math.max(1, Math.min(x.size, y.size)); };
/** The best few passages that do not repeat each other, in page order. */
export function choosePassages(scored: Passage[], count: number) {
  const kept: Passage[] = [];
  for (const p of [...scored].sort((a, b) => b.score - a.score || a.at - b.at)) {
    if (kept.length >= count) break;
    if (kept.length && (p.score < kept[0]!.score * 0.35 || kept.some(k => overlap(k.text, p.text) > 0.8))) continue;
    kept.push(p);
  }
  return kept.sort((a, b) => a.at - b.at);
}
/** Share of word runs two texts have in common, to notice one article on two sites. */
export function sameText(a: string, b: string) {
  const runs = (text: string) => { const words = stems(text.slice(0, 6000)), out = new Set<string>(); for (let i = 0; i + 5 <= words.length; i++) out.add(words.slice(i, i + 5).join(" ")); return out; };
  const x = runs(a), y = runs(b); if (x.size < 30 || y.size < 30) return 0;
  let n = 0; for (const run of x) if (y.has(run)) n++;
  return n / Math.min(x.size, y.size);
}

const SCRIPT = String.raw`import os,sys,json,time
os.environ['HF_HUB_OFFLINE']='1';os.environ['HF_HUB_DISABLE_TELEMETRY']='1'
import warnings;warnings.filterwarnings('ignore')
from fastembed import TextEmbedding
import numpy as np
model=TextEmbedding(model_name='sentence-transformers/paraphrase-multilingual-MiniLM-L12-v2',cache_dir=sys.argv[1],threads=4,local_files_only=True)
def embed(texts):
 m=np.asarray(list(model.embed(texts,batch_size=4)),dtype=np.float32);return m/(np.linalg.norm(m,axis=1,keepdims=True)+1e-9)
embed(['ready'])
print(json.dumps({'ready':True}),flush=True)
for line in sys.stdin:
 r={}
 try:
  r=json.loads(line);end=time.time()+r['ms']/1000;q=embed(r['queries']);out=[]
  for i in range(0,len(r['texts']),4):
   if time.time()>=end:break
   out+=[round(float(x),4) for x in (embed(r['texts'][i:i+4])@q.T).max(axis=1)]
  print(json.dumps({'id':r['id'],'scores':out}),flush=True)
 except Exception:print(json.dumps({'id':r.get('id'),'scores':[]}),flush=True)
`;
/** How close passages are in meaning to the question, best effort: passages
 * that did not fit in the time are missing from the end of the list. */
export type MeaningRanker = (queries: string[], texts: string[], ms: number) => Promise<number[]>;

/** One small local process, started when research starts and closed after ten quiet minutes. */
export class LocalMeaning {
  private child?: ChildProcessWithoutNullStreams; private ready?: Promise<boolean>; private next = 0; private idle?: ReturnType<typeof setTimeout>;
  private waiting = new Map<number, (scores: number[]) => void>();
  readonly python: string; readonly models: string;
  constructor(home = process.env.DSH_HOME ?? join(homedir(), ".dsh")) {
    this.python = join(home, "runtimes", "basic-memory", process.platform === "win32" ? "Scripts/python.exe" : "bin/python");
    this.models = join(home, "hub-knowledge-runtime", "models");
  }
  warm(): Promise<boolean> {
    clearTimeout(this.idle); this.idle = setTimeout(() => this.dispose(), 600_000); this.idle.unref?.();
    return this.ready ??= this.launch();
  }
  private launch() {
    if (!existsSync(this.python) || !existsSync(this.models)) return Promise.resolve(false);
    return new Promise<boolean>(resolve => {
      const child = this.child = spawn(this.python, ["-u", "-c", SCRIPT, this.models], { windowsHide: true, stdio: ["pipe", "pipe", "pipe"], env: { ...process.env, PYTHONIOENCODING: "utf-8" } });
      let buffer = "";
      const stop = () => { if (this.child === child) { this.child = undefined; this.ready = undefined; for (const done of this.waiting.values()) done([]); this.waiting.clear(); } resolve(false); };
      child.stderr.resume(); child.stdin.on("error", () => {}); child.on("error", stop); child.on("exit", stop);
      child.stdout.on("data", chunk => {
        buffer += chunk; let end;
        while ((end = buffer.indexOf("\n")) >= 0) { const line = buffer.slice(0, end); buffer = buffer.slice(end + 1); try { const r = JSON.parse(line); if (r.ready) resolve(true); else { this.waiting.get(r.id)?.(r.scores ?? []); this.waiting.delete(r.id); } } catch {} }
      });
    });
  }
  rank: MeaningRanker = async (queries, texts, ms) => {
    if (!texts.length) return [];
    const until = Date.now() + ms; let timer: ReturnType<typeof setTimeout> | undefined;
    const late = new Promise<number[]>(resolve => { timer = setTimeout(() => resolve([]), ms + 600); });
    const work = async () => {
      if (!await this.warm() || !this.child || Date.now() > until - 200) return [];
      const id = ++this.next, child = this.child;
      return new Promise<number[]>(resolve => { this.waiting.set(id, resolve); child.stdin.write(JSON.stringify({ id, queries: queries.slice(0, 3).map(q => q.slice(0, 400)), texts: texts.map(t => t.slice(0, 420)), ms: until - Date.now() }) + "\n"); });
    };
    try { return await Promise.race([work(), late]); } finally { clearTimeout(timer); }
  };
  dispose() { clearTimeout(this.idle); const child = this.child; this.child = undefined; this.ready = undefined; for (const done of this.waiting.values()) done([]); this.waiting.clear(); child?.kill(); }
}
