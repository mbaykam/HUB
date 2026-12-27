import {execFile} from "node:child_process";
import {randomUUID} from "node:crypto";
import {mkdir, readFile, rename, writeFile} from "node:fs/promises";
import {join} from "node:path";

/**
 * What this PC has and how its programs are used: the installed programs, how
 * often each was opened, and short notes the assistant writes down when it
 * found out how something works. Kept in ~/.dsh/hub-desktop, so the next job in
 * the same program needs fewer steps.
 */
export interface Program {name: string; id: string}
export interface Learned {id: string; program: string; text: string; at: number; used: number}
interface Saved {programs: Program[]; readAt: number; opened: Record<string, number>; learned: Learned[]}

const REFRESH_MS = 6 * 3_600_000;
const MAX_LEARNED = 200, MAX_PER_PROGRAM = 12, MAX_TEXT = 240;

/** Lower case, without accents and signs; ı and İ count as i. */
export const plain = (text: string) => text.toLowerCase().replace(/ı/g, "i").normalize("NFD").replace(/[\u0300-\u036f]/g, "").replace(/[^a-z0-9]+/g, " ").trim();

/** Windows' own programs carry the name of the display language; people use either. */
const ALSO: [names: string[], id: RegExp][] = [
  [["file explorer", "explorer", "files", "dosya gezgini", "dosyalar"], /Microsoft\.Windows\.Explorer$/i],
  [["notepad", "not defteri"], /WindowsNotepad|\\notepad\.exe$/i],
  [["calculator", "hesap makinesi"], /WindowsCalculator/i],
  [["settings", "ayarlar", "windows settings"], /immersivecontrolpanel/i],
  [["control panel", "denetim masasi"], /Windows\.ControlPanel$/i],
  [["task manager", "gorev yoneticisi"], /taskmgr/i],
  [["paint"], /Microsoft\.Paint/i],
  [["terminal", "powershell"], /WindowsTerminal/i],
  [["chrome"], /^Chrome$|\\chrome\.exe$/i],
  [["edge"], /MSEdge/i],
  [["store", "microsoft store"], /WindowsStore/i],
];

/** One of the everyday names above. */
export const namesProgram = (wanted: string) => ALSO.some(([names]) => names.includes(plain(wanted)));

/** The program that is meant, or undefined. A tie goes to the one opened more often. */
export function findProgram(programs: readonly Program[], wanted: string, opened: Record<string, number> = {}): Program | undefined {
  const name = plain(wanted);
  if (!name) return;
  const also = ALSO.find(([names]) => names.includes(name));
  const known = also && programs.find(p => also[1].test(p.id));
  if (known) return known;
  const words = name.split(" ");
  const scored = programs.flatMap(p => {
    const has = plain(p.name);
    if (!has || /\b(?:uninstall|kaldir)\b/.test(has)) return [];
    const all = has.split(" ");
    const score = has === name ? 4 : has.startsWith(name + " ") ? 3 : words.every(word => all.includes(word)) ? 2 : words.every(word => word.length > 2 && all.some(part => part.startsWith(word))) ? 1 : 0;
    return score ? [{p, score, count: opened[p.id] ?? 0, length: has.length}] : [];
  });
  scored.sort((a, b) => b.score - a.score || b.count - a.count || a.length - b.length);
  return scored[0]?.p;
}

const readInstalled = () => new Promise<Program[]>((resolve, reject) => {
  // The Start menu, and the programs Windows can start that have no entry there.
  const command = `[Console]::OutputEncoding=[Text.Encoding]::UTF8
$all=@(Get-StartApps | Select-Object Name,AppID)
$names=@($all | ForEach-Object { $_.Name })
foreach($root in 'HKLM:','HKCU:'){ Get-ChildItem "$root\\Software\\Microsoft\\Windows\\CurrentVersion\\App Paths" -ErrorAction SilentlyContinue | ForEach-Object {
  $file=[Environment]::ExpandEnvironmentVariables([string]$_.GetValue('')).Trim('"')
  if($file -match '\\.exe$' -and $file -notmatch '\\\\(Windows|WindowsApps|Internet Explorer|Windows Mail|Windows Media Player|Common Files)\\\\' -and (Test-Path -LiteralPath $file)){
    $name=([string](Get-Item -LiteralPath $file).VersionInfo.FileDescription).Trim()
    if($name -and $names -notcontains $name){ $names+=$name; $all+=[pscustomobject]@{Name=$name;AppID=$file} } } } }
$all | ConvertTo-Json -Compress`;
  execFile("powershell.exe", ["-NoLogo", "-NoProfile", "-NonInteractive", "-EncodedCommand", Buffer.from(command, "utf16le").toString("base64")], {windowsHide: true, timeout: 20_000, maxBuffer: 4_000_000, encoding: "utf8"}, (error, out) => {
    if (error) { reject(error); return; }
    try {
      const list = [JSON.parse(out.replace(/^\ufeff/, ""))].flat() as {Name?: unknown; AppID?: unknown}[];
      resolve(list.filter(one => typeof one?.Name === "string" && typeof one.AppID === "string").map(one => ({name: String(one.Name), id: String(one.AppID)})));
    } catch (bad) { reject(bad as Error); }
  });
});

export class DesktopPrograms {
  readonly #file: string;
  readonly #read: () => Promise<Program[]>;
  #state: Saved = {programs: [], readAt: 0, opened: {}, learned: []};
  #loaded?: Promise<void>;
  #reading?: Promise<void>;
  #writing: Promise<void> = Promise.resolve();

  constructor(root: string, read = readInstalled) { this.#file = join(root, "programs.json"); this.#read = read; }

  #load(): Promise<void> {
    return this.#loaded ??= readFile(this.#file, "utf8").then(text => {
      const saved = JSON.parse(text) as Partial<Saved>;
      this.#state = {programs: Array.isArray(saved.programs) ? saved.programs : [], readAt: Number(saved.readAt) || 0,
        opened: saved.opened && typeof saved.opened === "object" ? saved.opened : {}, learned: Array.isArray(saved.learned) ? saved.learned : []};
    }).catch(() => {});
  }
  #save(): Promise<void> {
    const text = JSON.stringify(this.#state, null, 1);
    return this.#writing = this.#writing.catch(() => {}).then(async () => {
      await mkdir(join(this.#file, ".."), {recursive: true});
      const temp = this.#file + "." + randomUUID().slice(0, 8) + ".tmp";
      await writeFile(temp, text, {mode: 0o600});
      await rename(temp, this.#file);
    });
  }
  /** Reads the installed programs again; several callers share one reading. */
  refresh(): Promise<void> {
    return this.#reading ??= (async () => {
      await this.#load();
      const programs = await this.#read();
      if (programs.length) { this.#state.programs = programs; this.#state.readAt = Date.now(); await this.#save(); }
    })().finally(() => { this.#reading = undefined; });
  }
  async list(): Promise<Program[]> {
    await this.#load();
    if (!this.#state.programs.length) await this.refresh().catch(() => {});
    else if (Date.now() - this.#state.readAt > REFRESH_MS) void this.refresh().catch(() => {});
    return this.#state.programs;
  }
  /** Looks once more at what is installed before it says no: it may be new. */
  async find(wanted: string): Promise<Program | undefined> {
    const found = findProgram(await this.list(), wanted, this.#state.opened);
    if (found || Date.now() - this.#state.readAt < 60_000) return found;
    await this.refresh().catch(() => {});
    return findProgram(this.#state.programs, wanted, this.#state.opened);
  }
  async countOpen(id: string): Promise<void> { await this.#load(); this.#state.opened[id] = (this.#state.opened[id] ?? 0) + 1; await this.#save(); }
  /** The programs used most, for a short answer to "what can you use?". */
  async mostUsed(max = 10): Promise<string[]> {
    const programs = await this.list();
    return Object.entries(this.#state.opened).sort((a, b) => b[1] - a[1]).flatMap(([id]) => programs.find(p => p.id === id)?.name ?? []).slice(0, max);
  }

  async learned(about?: string): Promise<Learned[]> {
    await this.#load();
    const name = about === undefined ? undefined : plain(about);
    return this.#state.learned.filter(one => name === undefined || plain(one.program) === name);
  }
  /** What is known about the program or site in front. */
  async helpFor(process: string, title: string): Promise<string[]> {
    await this.#load();
    const place = ` ${plain(process)} ${plain(title)} `;
    return this.#state.learned.filter(one => place.includes(` ${plain(one.program)} `)).sort((a, b) => b.at - a.at).slice(0, 6).map(one => one.text);
  }
  async learn(program: string, text: string): Promise<Learned> {
    await this.#load();
    const name = program.replace(/\s+/g, " ").trim().slice(0, 60), words = text.replace(/\s+/g, " ").trim();
    if (!plain(name) || !words) throw new Error("Give the program or site, and one sentence about it.");
    if (words.length > MAX_TEXT) throw new Error(`Keep it to one sentence of at most ${MAX_TEXT} characters.`);
    const list = this.#state.learned, same = list.find(one => plain(one.program) === plain(name) && plain(one.text) === plain(words));
    if (same) { same.at = Date.now(); same.used++; await this.#save(); return same; }
    const made: Learned = {id: randomUUID().slice(0, 8), program: name, text: words, at: Date.now(), used: 0};
    list.push(made);
    const mine = list.filter(one => plain(one.program) === plain(name)).sort((a, b) => a.at - b.at);
    const drop = new Set([...mine.slice(0, Math.max(0, mine.length - MAX_PER_PROGRAM)), ...[...list].sort((a, b) => a.at - b.at).slice(0, Math.max(0, list.length - MAX_LEARNED))].map(one => one.id));
    this.#state.learned = list.filter(one => !drop.has(one.id));
    await this.#save();
    return made;
  }
  async forget(id: string): Promise<boolean> {
    await this.#load();
    const before = this.#state.learned.length;
    this.#state.learned = this.#state.learned.filter(one => one.id !== id);
    if (this.#state.learned.length === before) return false;
    await this.#save();
    return true;
  }
}
