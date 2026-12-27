import type {DesktopInputPort, DesktopWindow} from "./desktop-helper.ts";
import {namesProgram, plain, type DesktopPrograms, type Program} from "./desktop-programs.ts";
import {LEARN_TOOL} from "./pc-tools.ts";

/**
 * The steps on the PC that need no look at the screen: open something, close or
 * minimize a window, pause the music, scroll. They run in a moment, and the
 * plainest spoken ones even before a model has read them.
 */
export const QUICK_ACTIONS = ["open", "show", "close", "minimize", "maximize", "restore", "desktop", "play_pause", "next_track", "previous_track", "volume_up", "volume_down", "mute", "scroll", "keys", "type"] as const;
export type QuickAction = typeof QUICK_ACTIONS[number];
export interface QuickStep {action: QuickAction; target?: string; amount?: number; keys?: string; text?: string; approved?: boolean}

const MEDIA: Partial<Record<QuickAction, [key: number, times: number, done: string]>> = {
  play_pause: [0xb3, 1, "pressed play/pause"], next_track: [0xb0, 1, "went to the next track"], previous_track: [0xb1, 1, "went to the previous track"],
  volume_up: [0xaf, 5, "turned the volume up"], volume_down: [0xae, 5, "turned the volume down"], mute: [0xad, 1, "switched the sound off or on"],
};
/** These start code; opening one is not a step to take without looking. */
const RUNS = /\.(?:exe|com|bat|cmd|ps1|psm1|vbs|vbe|js|jse|wsf|wsh|hta|msi|msp|scr|reg|lnk|url|pif|cpl|jar|appref-ms)$/i;
const SITES: Record<string, string> = {browser: "https://www.google.com", "web browser": "https://www.google.com", tarayici: "https://www.google.com", youtube: "https://www.youtube.com", google: "https://www.google.com", gmail: "https://mail.google.com", netflix: "https://www.netflix.com",
  "google maps": "https://maps.google.com", github: "https://github.com", wikipedia: "https://www.wikipedia.org", twitter: "https://x.com", x: "https://x.com", instagram: "https://www.instagram.com", reddit: "https://www.reddit.com"};
const OWN = /^hub$/i;
/** Editors bring back what was open last, saved or not: typing there would change the user's own text. */
const EDITORS = /^(?:notepad(?:\+\+)?|wordpad|winword|excel|powerpnt|onenote|code|soffice(?:\.bin)?)$/i;
export const isEditor = (w: DesktopWindow | undefined) => !!w && EDITORS.test(w.process);
const ownText = (w: DesktopWindow | undefined) => isEditor(w) ? ". It may show text of the user's own: press ctrl+n for a new document before you type, unless their own text is what they want changed" : "";
const pause = (ms: number, signal: AbortSignal) => new Promise<void>((resolve, reject) => {
  const stop = () => { clearTimeout(timer); reject(signal.reason as Error); };
  const timer = setTimeout(() => { signal.removeEventListener("abort", stop); resolve(); }, ms);
  signal.addEventListener("abort", stop, {once: true});
});
const label = (w: DesktopWindow) => `"${w.title.replace(/\s+/g, " ").slice(0, 60)}"`;

/** The windows someone means with "Chrome", "the YouTube window" or a handle. */
export function windowsNamed(windows: readonly DesktopWindow[], target: string): DesktopWindow[] {
  if (/^-?\d{3,20}$/.test(target.trim())) return windows.filter(w => w.handle === target.trim());
  const name = plain(target).replace(/^(?:the )?(.+?)(?: (?:window|app|program|penceresi|uygulamasi))?$/, "$1");
  if (!name) return [];
  const own = windows.filter(w => plain(w.process) === name || plain(w.process) === name.replace(/ /g, "") || ` ${plain(w.title)}`.endsWith(` ${name}`));
  return own.length ? own : windows.filter(w => ` ${plain(w.title)} `.includes(` ${name} `));
}
/** The window in front, never HUB's own. */
const front = (windows: readonly DesktopWindow[]) => windows.find(w => w.focused && !OWN.test(w.process)) ?? windows.find(w => !w.minimized && !OWN.test(w.process));

export interface QuickPorts {
  input: DesktopInputPort;
  programs: DesktopPrograms;
  /** Keys, typing and scrolling with the same checks as every other step. */
  step(args: Record<string, unknown>, exec: any): Promise<string>;
}

/** Does one step and says what happened. */
export async function quickStep(step: QuickStep, exec: any, ports: QuickPorts): Promise<string> {
  const {input} = ports, signal: AbortSignal = exec.signal, target = typeof step.target === "string" ? step.target.trim() : "";
  const media = MEDIA[step.action];
  if (media) {
    for (let i = 0; i < media[1]; i++) await input.run({op: "keys", keys: [media[0]], extended: [true]}, signal);
    return media[2];
  }
  switch (step.action) {
    case "desktop": await input.run({op: "keys", keys: [0x5b, 0x44], extended: [true, false]}, signal); return "showed the desktop";
    case "keys": return ports.step({action: "keys", keys: step.keys, approved: step.approved}, exec);
    case "type": return ports.step({action: "type", text: step.text, approved: step.approved}, exec);
    case "scroll": {
      // The wheel works where the pointer is, so it goes to the window in front.
      const [info, list] = await Promise.all([input.info(signal), input.windows(signal)]), w = front(list);
      const amount = Math.trunc(Number(step.amount ?? -5));
      if (!amount || Math.abs(amount) > 30) throw new Error("Give amount between -30 and 30 (not 0).");
      const inside = w && info.cursorX > w.left && info.cursorX < w.left + w.width && info.cursorY > w.top && info.cursorY < w.top + w.height;
      const x = !w || inside ? info.cursorX : Math.min(info.width - 1, Math.max(0, Math.round(w.left + w.width / 2)));
      const y = !w || inside ? info.cursorY : Math.min(info.height - 1, Math.max(0, Math.round(w.top + w.height / 2)));
      await input.run({op: "scroll", x, y, amount, horizontal: false}, signal);
      return amount > 0 ? "scrolled up" : "scrolled down";
    }
    case "open": return open(target, signal, ports);
    case "show": {
      const w = windowsNamed(await input.windows(signal), target)[0];
      if (!w) return open(target, signal, ports);
      await input.run({op: "focus", handle: w.handle}, signal);
      return `brought ${label(w)} to the front`;
    }
    case "close": case "minimize": case "maximize": case "restore": {
      const list = await input.windows(signal), one = front(list);
      const wanted = target ? windowsNamed(list, target) : one ? [one] : [];
      if (!wanted.length) throw new Error(target ? `No open window belongs to "${target.slice(0, 60)}". Open now: ${list.slice(0, 12).map(label).join(", ") || "nothing"}.` : "No window is open.");
      if (step.action === "close" && wanted.some(w => OWN.test(w.process))) throw new Error("HUB itself runs in that window, so it stays open.");
      const some = step.action === "close" || step.action === "minimize" ? wanted : wanted.slice(0, 1);
      for (const w of some) await input.run({op: "window", handle: w.handle, to: step.action}, signal);
      const names = some.slice(0, 3).map(label).join(", ") + (some.length > 3 ? ` and ${some.length - 3} more` : "");
      const past = {close: "closed", minimize: "minimized", maximize: "maximized", restore: "restored"}[step.action];
      // Asking a window to close is not the same as closed: it may want to save first.
      for (let i = 0; i < 12; i++) {
        const now = new Map((await input.windows(signal)).map(w => [w.handle, w]));
        const left = some.filter(w => step.action === "close" ? now.has(w.handle) : step.action === "minimize" ? now.get(w.handle)?.minimized === false : false);
        if (!left.length) return `${past} ${names}`;
        await pause(100, signal);
        if (i === 11) throw new Error(`${left.map(label).join(", ")} is still ${step.action === "close" ? "open; it may be asking something, such as whether to save. Look at the screen" : "shown"}.`);
      }
      return `${past} ${names}`;
    }
    default: throw new Error(`Choose an action: ${QUICK_ACTIONS.join(", ")}.`);
  }
}

async function open(target: string, signal: AbortSignal, {input, programs}: QuickPorts): Promise<string> {
  if (!target) throw new Error("Say what to open: a program, a web address, or the full path of a file or folder.");
  const before = await input.windows(signal);
  const wait = async (is: (w: DesktopWindow) => boolean, ms: number) => {
    for (let gone = 0; gone < ms; gone += 120) {
      const found = (await input.windows(signal)).find(is);
      if (found) return found;
      await pause(120, signal);
    }
  };
  const had = new Map(before.map(w => [w.handle, w.title]));
  const fresh = (w: DesktopWindow) => !OWN.test(w.process) && !had.has(w.handle);
  const toFront = async (w: DesktopWindow) => { if (!w.focused) await input.run({op: "focus", handle: w.handle}, signal).catch(() => { signal.throwIfAborted(); }); };
  const address = /^https?:\/\/\S+$/i.test(target) ? target : /^(?:www\.)?[a-z0-9-]+(?:\.[a-z0-9-]+)*\.(?:com|org|net|io|dev|app|tv|co|ai|edu|gov|tr|uk|de)(?:\/\S*)?$/i.test(target) ? "https://" + target : undefined;
  const path = !address && (/^[a-z]:[\\/]/i.test(target) || /^\\\\[^\\]+\\/.test(target)) ? target : undefined;
  const page = async (url: string) => {
    await input.run({op: "open", target: new URL(url).href}, signal);
    const w = await wait(one => fresh(one) || /^(?:chrome|msedge|firefox|brave|opera)$/i.test(one.process) && had.get(one.handle) !== one.title, 3_000);
    if (w) await toFront(w);
    return `opened ${new URL(url).hostname.replace(/^www\./, "")} in the browser${w ? "" : "; it may still be loading"}`;
  };
  if (address) return page(address);
  if (path) {
    if (RUNS.test(path)) throw new Error("That file is a program or script. Open an installed program by its name instead.");
    await input.run({op: "open", target: path}, signal);
    const w = await wait(one => fresh(one) || had.has(one.handle) && had.get(one.handle) !== one.title, 4_000);
    if (w) await toFront(w);
    return `opened ${path.split(/[\\/]/).filter(Boolean).at(-1)}${w ? "" : "; no window has come up yet"}`;
  }
  const program = await programs.find(target);
  // It is open already: a second copy is rarely what was meant.
  const running = windowsNamed(before, target)[0] ?? (program && windowsNamed(before, program.name)[0]);
  if (running && !OWN.test(running.process)) { await toFront(running); return `${label(running)} was open already; it is in front now${ownText(running)}`; }
  if (!program) {
    const site = SITES[plain(target)];
    if (site) return page(site);
    throw new Error(`"${target.slice(0, 60)}" is not installed on this PC, and it is no web address or path. ${LEARN_TOOL} with action programs lists what is installed.`);
  }
  await input.run({op: "open", target: /^[a-z]:\\/i.test(program.id) ? program.id : "shell:AppsFolder\\" + program.id}, signal);
  void programs.countOpen(program.id).catch(() => {});
  const w = await wait(fresh, 8_000);
  if (w) await toFront(w);
  return `opened ${program.name}${w ? "" : "; its window has not come up yet"}${ownText(w)}`;
}

// ---- Said in a call -----------------------------------------------------

const VERBS: [RegExp, QuickAction][] = [
  [/^(?:minimi[sz]e|küçült|simge durumuna küçült)$/iu, "minimize"], [/^(?:maximi[sz]e|büyült|tam ekran yap)$/iu, "maximize"], [/^(?:close|kapat)$/iu, "close"],
  [/^(?:open(?: up)?|launch|aç|başlat)$/iu, "open"], [/^(?:pause|resume|duraklat|devam ettir)$/iu, "play_pause"],
];
/** The verbs that may stand at the end of a sentence; "what is open" is a question. */
const LAST = /^(?:küçült|büyült|yap|kapat|aç|başlat|duraklat|ettir)$/iu;
const IT = /^(?:it|this|that|(?:the|this|that) (?:window|app|program|tab)|(?:bu|şu)?\s*(?:pencereyi|uygulamayı|programı)|bunu|şunu|onu)$/iu;
const MEDIA_THING = /^(?:it|(?:the |this )?(?:video|music|song|movie)|(?:videoyu|müziği|şarkıyı|filmi|bunu))$/iu;
const FILLER = /^(?:(?:hey|okay|ok|now|then|and|please|just|can you|could you|lütfen|tamam|şimdi|hadi)[\s,]+)+|[\s,]+(?:please|now|for me|on (?:the|my) (?:pc|computer)|again|lütfen|şimdi)$/giu;

export interface SpokenStep {step: QuickStep; /** Only when the PC is what they are talking about. */ aboutPC: boolean}

/** A whole sentence that is one plain step, or undefined. Anything longer or
 * less certain is for the model. */
export function spokenStep(text: string): SpokenStep | undefined {
  let said = text.replace(/[.!?…]+$/u, "").replace(/\s+/g, " ").trim();
  if (!said || said.length > 60) return;
  for (let i = 0; i < 3; i++) said = said.replace(FILLER, "").trim();
  const words = said.toLocaleLowerCase(/[ğışçöüİ]/iu.test(said) ? "tr" : "en");
  const scroll = /^(?:scroll|sayfayı|biraz)?\s*(down|up|aşağı|yukarı)(?: (?:kaydır|in|çık|a (?:bit|little)|more|some))*$/u.exec(words);
  if (scroll && words !== scroll[1]) return {step: {action: "scroll", amount: /down|aşağı/.test(scroll[1]!) ? -8 : 8}, aboutPC: true};
  if (/^(?:next|skip)(?: (?:song|track|video))$|^sonraki (?:şarkı|video)$/u.test(words)) return {step: {action: "next_track"}, aboutPC: true};
  if (/^(?:previous (?:song|track)|önceki şarkı)$/u.test(words)) return {step: {action: "previous_track"}, aboutPC: true};
  if (/^(?:show|go to) (?:me )?the desktop$|^masaüstünü göster$/u.test(words)) return {step: {action: "desktop"}, aboutPC: false};
  const parts = words.split(" ");
  // English puts the verb first, Turkish last.
  for (const [verb, rest] of [[parts[0]!, parts.slice(1).join(" ")], [parts.at(-1)!, parts.slice(0, -1).join(" ")], [parts.slice(0, 2).join(" "), parts.slice(2).join(" ")]] as const) {
    const action = VERBS.find(([names]) => names.test(verb))?.[1];
    if (!action || verb === parts.at(-1) && parts.length > 1 && !LAST.test(verb)) continue;
    if (action === "play_pause") return MEDIA_THING.test(rest) ? {step: {action}, aboutPC: true} : undefined;
    if (!rest || IT.test(rest)) return action === "open" || !rest ? undefined : {step: {action}, aboutPC: true};
    const target = rest.replace(/^(?:the|my) /, "").replace(/['’](?:u|ü|ı|i|yu|yü|yı|yi|nu|nü|nı|ni)$/u, "");
    // More than a name is a sentence with more in it.
    if (target.split(" ").length > 3 || /\b(?:and|then|with|to|for|ve|sonra|ile|all|every|tab|sekme\p{L}*|chat|note|door|light)\b/iu.test(target)) return;
    return {step: {action, target}, aboutPC: false};
  }
}
/** "Stop", said on its own while something runs on the PC. */
export const saysStop = (text: string) => /^(?:(?:no|okay|ok|hey|wait|hayır|tamam)[\s,]+)*(?:stop(?: (?:it|that|this|now|there|working))?|cancel(?: (?:it|that))?|dur(?:dur)?|dur artık|iptal(?: et)?|bırak|vazgeç)[.! ]*$/iu.test(text.trim());

/** Whether a spoken name is surely something this PC can open. */
export const surely = (target: string, program: Program | undefined) =>
  !!SITES[plain(target)] || !!program && (plain(program.name) === plain(target) || plain(program.name).startsWith(plain(target) + " ") || namesProgram(target));

/** Shared by the parts of HUB that are bundled apart: the call and the tools. */
export interface SpokenHands {
  /** Does a plain spoken step; the text says what was done. Undefined: not one, ask the model. */
  say?(agent: any, text: string, signal: AbortSignal): Promise<string | undefined>;
  /** Stops the PC helpers of a conversation; how many there were. */
  stop?(sessionId: string): number;
}
const SHARED = Symbol.for("hub.spokenHands");
const place = globalThis as {[SHARED]?: SpokenHands};
export const spokenHands: SpokenHands = place[SHARED] ??= {};
