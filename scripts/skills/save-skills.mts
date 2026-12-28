#!/usr/bin/env node
/**
 * Saves skills written as plain text into HUB, on the PC that HUB runs on.
 * It uses HUB's own code for saving, so the limits, the history and undo are
 * the same as on the Skills page. HUB must be closed: a running HUB does not
 * expect another program to change its Knowledge.
 *
 *   node --experimental-transform-types scripts/skills/save-skills.mts --vault <folder> <text file or folder>...
 *   node --experimental-transform-types scripts/skills/save-skills.mts --vault <folder> --from-log
 *   node --experimental-transform-types scripts/skills/save-skills.mts --vault <folder> --check <name>...
 *
 * --from-log finds the texts in the newest Claude Code session on this PC that
 * was sent them, so that nobody has to copy them out by hand.
 * --check changes nothing. It says whether HUB lists the skills, on or off, and
 * whether the assistant sees the whole description. HUB must have run since.
 *
 * One text can hold several skills:
 *
 *   ===== HUB SKILL trip-plan =====
 *   {"title":"Trip plan","summary":"Plans a trip day by day.","example":"Plan two days in Antakya","requiredTools":[],"sha256":"…"}
 *   WHEN TO USE IT
 *
 *   Use when the user plans a trip.
 *
 *   WHAT TO DO
 *
 *   At most three things a day.
 *   ===== END HUB SKILL trip-plan =====
 *
 * sha256 is of everything below its line. With it, a text that was changed on
 * its way is refused. A session log is only read with it.
 */
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { readdir, readFile, stat } from "node:fs/promises";
import { homedir } from "node:os";
import { join, resolve } from "node:path";
import { pathToFileURL } from "node:url";
import { KnowledgeStore } from "../../packages/harness-overlay/src/host/knowledge-store.ts";
import { KnowledgeSkills, type LibrarySkill } from "../../packages/harness-overlay/src/host/knowledge-skills.ts";
import { ensureKnowledgeDataset } from "../../packages/harness-overlay/src/host/knowledge-portable.ts";
import { redactKnowledgeSecrets } from "../../packages/harness-overlay/src/host/knowledge-secrets.ts";

export interface SkillText {
  name: string;
  title: string;
  description: string;
  content: string;
  summary?: string;
  example?: string;
  requiredTools: string[];
}

const BLOCK = /^([ \t]*)={5} HUB SKILL ([a-z0-9-]+) ={5}[ \t]*\n([\s\S]*?)\n[ \t]*={5} END HUB SKILL \2 ={5}[ \t]*$/gm;
const PARTS = /^WHEN TO USE IT\n+([\s\S]*?)\n+WHAT TO DO\n+([\s\S]*)$/;

/** The checksum of a skill's text: the same for Windows line ends and for
 * spaces at the end of a line. */
export function textSum(text: string): string {
  return createHash("sha256").update(tidy(text)).digest("hex");
}

function tidy(text: string): string {
  return text.replace(/\r\n?/g, "\n").replace(/[ \t]+$/gm, "").trim();
}

/** Every skill in a text. sealed: only those that carry their checksum. */
export function readSkillTexts(text: string, sealed = false): SkillText[] {
  const found: SkillText[] = [];
  for (const [, indent = "", name = "", raw = ""] of text.replace(/\r\n?/g, "\n").matchAll(BLOCK)) {
    // A message can arrive with every line moved to the right.
    const lines = raw.split("\n").map(line => line.startsWith(indent) ? line.slice(indent.length) : line.trimStart());
    const about = JSON.parse(lines[0] ?? "") as Record<string, unknown>;
    const body = tidy(lines.slice(1).join("\n"));
    if (about.sha256 === undefined ? sealed : about.sha256 !== textSum(body)) {
      throw new Error(`${name}: the text is not the one that was sent`);
    }
    const parts = PARTS.exec(body);
    if (!parts) throw new Error(`${name}: "WHEN TO USE IT" or "WHAT TO DO" is missing`);
    found.push({
      name,
      title: String(about.title ?? ""),
      description: parts[1]!.trim(),
      content: parts[2]!.trim(),
      ...(typeof about.summary === "string" ? { summary: about.summary } : {}),
      ...(typeof about.example === "string" ? { example: about.example } : {}),
      requiredTools: Array.isArray(about.requiredTools) ? about.requiredTools.map(String) : [],
    });
  }
  return found;
}

/** The newest complete set of skill texts in Claude Code's session logs. */
export async function skillTextsFromLog(root = join(process.env.CLAUDE_CONFIG_DIR ?? join(homedir(), ".claude"), "projects")): Promise<SkillText[]> {
  const logs: { path: string; at: number }[] = [];
  for (const entry of await readdir(root, { withFileTypes: true, recursive: true })) {
    if (!entry.isFile() || !entry.name.endsWith(".jsonl")) continue;
    const path = join(entry.parentPath, entry.name);
    logs.push({ path, at: (await stat(path)).mtimeMs });
  }
  for (const { path } of logs.sort((a, b) => b.at - a.at).slice(0, 20)) {
    const lines = (await readFile(path, "utf8")).split("\n").filter(line => line.includes("===== HUB SKILL "));
    for (const line of lines.reverse()) {
      let value: unknown;
      try { value = JSON.parse(line); } catch { continue; }
      for (const text of strings(value)) {
        for (const candidate of [text, unescaped(text)]) {
          try {
            const skills = readSkillTexts(candidate, true);
            if (skills.length) return skills;
          } catch { /* Only a mention of the format, or a changed copy. */ }
        }
      }
    }
  }
  throw new Error("No unchanged skill texts were found in the session logs. Save them to a file and give its path");
}

function* strings(value: unknown): Generator<string> {
  if (typeof value === "string") yield value;
  else if (value && typeof value === "object") for (const inner of Object.values(value)) yield* strings(inner);
}

function unescaped(text: string): string {
  return text.replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&amp;/g, "&");
}

/** Saves each skill as the user's own. One that is already there exactly like
 * this is left alone; an earlier version of it goes to the history. */
export async function saveSkills(skills: KnowledgeSkills, texts: readonly SkillText[]): Promise<{ name: string; saved: "new" | "changed" | "same" }[]> {
  const names = new Set(texts.map(text => text.name));
  if (names.size !== texts.length) throw new Error("A skill is in the text twice");
  for (const text of texts) {
    if (redactKnowledgeSecrets(JSON.stringify(text)) !== JSON.stringify(text)) throw new Error(`${text.name}: do not save credentials in a skill`);
  }
  const done: { name: string; saved: "new" | "changed" | "same" }[] = [];
  for (const text of texts) {
    const before = await skills.find(text.name);
    if (before && before.original !== true && sameText(before, text)) { done.push({ name: text.name, saved: "same" }); continue; }
    await skills.save({ ...text, expectedHash: before?.hash ?? null });
    const after = await skills.find(text.name);
    if (!after || !sameText(after, text)) throw new Error(`${text.name}: HUB does not read back what was saved`);
    done.push({ name: text.name, saved: before ? "changed" : "new" });
  }
  return done;
}

function sameText(skill: LibrarySkill, text: SkillText): boolean {
  return skill.title === text.title.trim() && skill.description === text.description && skill.content === text.content + "\n"
    && (text.summary === undefined || skill.summary === text.summary.trim()) && (text.example === undefined || skill.example === text.example.trim())
    && JSON.stringify(skill.requiredTools) === JSON.stringify([...new Set(text.requiredTools)]);
}

/** Whether the list that every chat gets holds the whole description. */
export async function checkSkills(skills: KnowledgeSkills, index: string, names: readonly string[]): Promise<string[]> {
  const { skills: all, issues } = await skills.library();
  const lines = names.map(name => {
    const skill = all.find(s => s.name === name);
    if (!skill) return `${name}: MISSING`;
    const listed = index.split("\n").find(line => line.startsWith(`- ${name}: `));
    const whole = listed?.endsWith(" — " + JSON.stringify(skill.description.replace(/[\u0000-\u001f\s]+/g, " ").trim()));
    return `${name}: ${skill.enabled ? "on" : "off"}, description ${skill.description.length} characters, ${whole ? "whole" : "NOT whole"} in the assistant's list`;
  });
  return [...lines, `${all.length} skills in all, ${issues.length} need repair, the assistant's list has ${Buffer.byteLength(index.slice(Math.max(0, index.indexOf("\n## Skills"))))} bytes`];
}

/** HUB.exe, the window and its server both. */
function hubRuns(): boolean {
  if (process.platform !== "win32") return false;
  const found = spawnSync("tasklist", ["/fi", "imagename eq HUB.exe", "/fo", "csv", "/nh"], { encoding: "utf8", windowsHide: true });
  if (found.status !== 0) throw new Error("Could not see whether HUB is running");
  return /"HUB\.exe"/i.test(found.stdout);
}

async function main(args: string[]): Promise<void> {
  const at = args.indexOf("--vault"), vault = at < 0 ? undefined : args[at + 1];
  if (!vault) throw new Error("Give the Knowledge vault with --vault <folder>");
  const rest = args.filter((_, i) => i !== at && i !== at + 1);
  const home = process.env.DSH_HOME ?? join(homedir(), ".dsh");
  // Both exist wherever HUB has run; a wrong folder must not become a new vault.
  await stat(join(resolve(vault), ".hub", "knowledge-manifest.json"));
  await stat(join(home, "hub-knowledge", "dataset-binding.json"));
  const store = new KnowledgeStore(vault, join(home, "hub-knowledge"));
  await ensureKnowledgeDataset(store);
  const skills = new KnowledgeSkills(store);
  if (rest[0] === "--check") {
    const index = await readFile(join(home, "hub-characters", "instructions", "memory.md"), "utf8");
    for (const line of await checkSkills(skills, index, rest.slice(1))) console.log(line);
    return;
  }
  const texts: SkillText[] = [];
  if (rest[0] === "--from-log") texts.push(...await skillTextsFromLog());
  else for (const path of rest) {
    const files = (await stat(path)).isDirectory() ? (await readdir(path)).filter(f => /\.(md|txt)$/.test(f)).map(f => join(path, f)) : [path];
    for (const file of files) texts.push(...readSkillTexts(await readFile(file, "utf8")));
  }
  if (!texts.length) throw new Error("No skill texts found");
  if (hubRuns()) throw new Error("HUB is running. Close it first, then run this again");
  for (const { name, saved } of await saveSkills(skills, texts)) console.log(`${name}: ${saved}`);
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  await main(process.argv.slice(2)).catch((error: Error) => { console.error(error.message); process.exitCode = 1; });
}
