import type { IncomingMessage, ServerResponse } from "node:http";
import { dirname, join } from "node:path";
import { homedir } from "node:os";
import { createHash, randomUUID } from "node:crypto";
import { mkdir, open, readdir, rename, rm, stat, writeFile } from "node:fs/promises";
import { localSpeechSchema, type LocalSpeechCatalog, type LocalSpeechConfig } from "../voice-profile-contract.ts";
import { voiceRuntimeEnvironment, type VoiceSubprocess } from "./voice-sidecar.ts";

/** Bilingual and standalone engines share the same fixed, persistent recordings. */
export function speechSampleName(tts: LocalSpeechConfig["tts"], language: string) {
  const voice = tts.engine === "bilingual" && language === "tr" ? tts.turkishVoice : tts.voice;
  if (!voice || !/^[a-zA-Z0-9_-]{1,80}$/.test(voice)) throw new Error("Invalid sample voice");
  return `v1-${language}-${voice}.wav`;
}
/** A sample with the user's own speed, rests and quality is made once and kept. */
export function exactSampleName(tts: LocalSpeechConfig["tts"], language: string) {
  if (tts.engine !== "supertonic") throw new Error("Only this engine can be tuned");
  const voice = language === "tr" ? tts.turkishVoice ?? tts.voice : tts.voice;
  const what = JSON.stringify([language, voice, tts.steps ?? 6, tts.speed ?? null, tts.pauses ?? 1]);
  return `x1-${language}-${createHash("sha256").update(what).digest("hex").slice(0, 24)}.wav`;
}
const KEPT_EXACT = 40;
export function createSpeechPreviewHandler(ports: {
  subprocess: VoiceSubprocess; python: string; script: string; signal: AbortSignal;
  reject(request: IncomingMessage): 401 | 403 | undefined;
  catalog(): Promise<LocalSpeechCatalog>; sampleDir?: string;
}) {
  const directory = ports.sampleDir ?? join(homedir(), ".dsh", "hub-voice-samples");
  async function sample(name: string) {
    const file = await open(join(directory, name), "r");
    try {
      const stat = await file.stat();
      if (!stat.isFile() || stat.size < 44 || stat.size > 2_000_000) throw new Error("Invalid sample size");
      const wav = await file.readFile();
      if (wav.toString("ascii", 0, 4) !== "RIFF" || wav.toString("ascii", 8, 12) !== "WAVE") throw new Error("Invalid sample format");
      return wav;
    } finally { await file.close(); }
  }
  let preparing: Promise<void> | undefined;
  async function prepare() {
    if (preparing || ports.signal.aborted) return preparing;
    preparing = (async () => {
      const catalog = await ports.catalog();
      const names = new Set(catalog.tts.filter(t => t.available && t.engine !== "bilingual").flatMap(t => t.voices.flatMap(voice =>
        (t.engine === "supertonic" ? ["en", "tr"] : [voice.startsWith("tr_") ? "tr" : "en"]).map(language => speechSampleName({ engine: t.engine, model: t.model, voice } as LocalSpeechConfig["tts"], language)))));
      if ((await Promise.all([...names].map(n => sample(n).then(() => true, () => false)))).every(Boolean)) return;
      const signal = AbortSignal.any([ports.signal, AbortSignal.timeout(300000)]);
      const executable = await ports.subprocess.resolveExecutable(ports.python, {}, signal);
      const child = ports.subprocess.spawn({ argv: [executable, "-u", ports.script, "--prepare-all", directory], cwd: dirname(ports.script),
        env: voiceRuntimeEnvironment(process.env), stdio: { stdin: "ignore", stdout: "pipe", stderr: { maxBytes: 4096 } }, graceMs: 1000, signal });
      try {
        if (child.stdout) for await (const _chunk of child.stdout) { /* finite fixed catalog, no user content */ }
        if ((await child.done).exitCode !== 0) throw new Error("Sample preparation failed");
      } finally { child.terminate(); if (!await child.waitForExit(AbortSignal.timeout(5000))) throw new Error("Sample cleanup uncertain"); }
    })().finally(() => { preparing = undefined; });
    return preparing;
  }
  let making: Promise<unknown> = Promise.resolve();
  /** One at a time: a call on the same PC must keep its processor. */
  function exact(tts: LocalSpeechConfig["tts"], language: string): Promise<Buffer> {
    const name = exactSampleName(tts, language);
    const next = making.then(async () => {
      const kept = await sample(name).catch(() => undefined);
      if (kept) return kept;
      const signal = AbortSignal.any([ports.signal, AbortSignal.timeout(45_000)]);
      const executable = await ports.subprocess.resolveExecutable(ports.python, {}, signal);
      const child = ports.subprocess.spawn({ argv: [executable, "-u", ports.script, Buffer.from(JSON.stringify({ tts, language })).toString("base64url")],
        cwd: dirname(ports.script), env: voiceRuntimeEnvironment(process.env), stdio: { stdin: "ignore", stdout: "pipe", stderr: { maxBytes: 4096 } }, graceMs: 1000, signal });
      const parts: Buffer[] = []; let size = 0;
      try {
        if (child.stdout) for await (const chunk of child.stdout) { const part = Buffer.from(chunk as Uint8Array); size += part.length; if (size > 2_000_000) throw new Error("Invalid sample size"); parts.push(part); }
        if ((await child.done).exitCode !== 0) throw new Error("Sample failed");
      } finally { child.terminate(); await child.waitForExit(AbortSignal.timeout(5000)); }
      await mkdir(directory, { recursive: true });
      const temporary = join(directory, `${randomUUID()}.tmp`);
      try { await writeFile(temporary, Buffer.concat(parts), { flag: "wx" }); await rename(temporary, join(directory, name)); }
      finally { await rm(temporary, { force: true }); }
      const wav = await sample(name);
      const older = (await Promise.all((await readdir(directory)).filter(file => /^x1-(en|tr)-[a-f0-9]{24}\.wav$/.test(file))
        .map(async file => ({ file, at: (await stat(join(directory, file))).mtimeMs })))).sort((a, b) => b.at - a.at).slice(KEPT_EXACT);
      await Promise.all(older.map(({ file }) => rm(join(directory, file), { force: true })));
      return wav;
    });
    making = next.catch(() => undefined);
    return next;
  }
  const handler = async (request: IncomingMessage, response: ServerResponse) => {
    const send = (status: number, error: string) => { response.writeHead(status, { "content-type": "application/json", "cache-control": "no-store" }); response.end(JSON.stringify({ error })); };
    const rejection = ports.reject(request);
    if (rejection || request.headers["sec-fetch-site"] === "cross-site") { send(rejection ?? 403, "unauthorized"); return; }
    if (request.method !== "POST") { send(405, "method-not-allowed"); return; }
    if (request.headers["x-hub-speech-preview"] !== "1" || request.headers["content-type"]?.split(";")[0] !== "application/json") { send(403, "preview-marker-required"); return; }
    try {
      let text = ""; for await (const chunk of request) { text += chunk.toString(); if (Buffer.byteLength(text) > 2048) { send(413, "request-too-large"); return; } }
      const input = JSON.parse(text);
      if (!["language,tts", "exact,language,tts"].includes(Object.keys(input).sort().join(",")) || "exact" in input && input.exact !== true || !["en", "tr"].includes(input.language)) { send(400, "invalid-preview"); return; }
      const parsed = localSpeechSchema.shape.tts.safeParse(input.tts);
      if (!parsed.success) { send(400, "invalid-preview"); return; }
      const tts = parsed.data, catalog = await ports.catalog();
      if (!catalog.tts.some(item => item.engine === tts.engine && item.model === tts.model && item.available && item.voices.some(voice => voice === tts.voice))) { send(409, "voice-not-installed"); return; }
      if (tts.engine === "kokoro" && input.language !== "en" || tts.engine === "piper" && input.language !== (tts.voice.startsWith("tr_") ? "tr" : "en")) { send(400, "voice-language-unavailable"); return; }
      if (tts.engine === "bilingual" && input.language === "tr" && !catalog.tts.some(item => item.engine === "piper" && item.model === tts.turkishVoice && item.available)) { send(409, "voice-not-installed"); return; }
      if (input.exact && tts.engine !== "supertonic") { send(400, "invalid-preview"); return; }
      // Listen only reads recordings, unless the user wants to hear their own settings.
      const wav = input.exact ? await exact(tts, input.language) : await sample(speechSampleName(tts, input.language));
      response.writeHead(200, { "content-type": "audio/wav", "content-length": wav.length, "cache-control": "private, no-store", "x-content-type-options": "nosniff" }); response.end(wav);
    } catch { send(503, "sample-not-ready"); }
  };
  return Object.assign(handler, { prepare });
}
