import {desktopLock, OWNER_IN_CONTROL} from "./desktop-lock.ts";
import {DesktopApprovals, latestUserWords, riskOf} from "./desktop-safety.ts";
import {DESKTOP_GUIDANCE} from "./desktop-guidance.ts";
import type {DesktopPrograms} from "./desktop-programs.ts";
import {isEditor, QUICK_ACTIONS, quickStep, spokenHands, spokenStep, surely, windowsNamed, type QuickStep} from "./desktop-quick.ts";
import {ACT_TOOL, LEARN_TOOL, LOOK_TOOL, QUICK_TOOL} from "./pc-tools.ts";
import {screenWatched} from "./screen-watched.ts";
import type {ScreenText} from "./desktop-text.ts";
import {DesktopUnavailable, type DesktopChange, type DesktopCommand, type DesktopControl, type DesktopInputPort, type DesktopTarget} from "./desktop-helper.ts";
export {desktopLock} from "./desktop-lock.ts";
export {sharedDesktopInput, WindowsDesktopInput, type DesktopHand, type DesktopCommand, type DesktopControl, type DesktopInputPort, type DesktopWindow} from "./desktop-helper.ts";

/**
 * Computer use for HUB's own Windows PC: look at the screen, then click, type,
 * press keys, scroll, drag and switch windows. The Windows side lives in
 * desktop-helper.ts; what needs the user's yes first in desktop-safety.ts.
 */
export {DESKTOP_GUIDANCE} from "./desktop-guidance.ts";
export {LOOK_TOOL as DESKTOP_LOOK_TOOL, ACT_TOOL as DESKTOP_ACT_TOOL} from "./pc-tools.ts";

const VK: Record<string, number> = {
  ctrl: 0x11, control: 0x11, shift: 0x10, alt: 0x12, win: 0x5b, windows: 0x5b, cmd: 0x5b, super: 0x5b,
  enter: 0x0d, return: 0x0d, tab: 0x09, esc: 0x1b, escape: 0x1b, backspace: 0x08, delete: 0x2e, del: 0x2e,
  insert: 0x2d, space: 0x20, up: 0x26, down: 0x28, left: 0x25, right: 0x27, home: 0x24, end: 0x23,
  pageup: 0x21, pagedown: 0x22, printscreen: 0x2c, capslock: 0x14, menu: 0x5d, apps: 0x5d,
  volumeup: 0xaf, volumedown: 0xae, mute: 0xad, playpause: 0xb3, nexttrack: 0xb0, prevtrack: 0xb1,
  minus: 0xbd, plus: 0xbb, equals: 0xbb, comma: 0xbc, period: 0xbe, slash: 0xbf, semicolon: 0xba,
  quote: 0xde, backslash: 0xdc, bracketleft: 0xdb, bracketright: 0xdd, backquote: 0xc0,
};
const SIGNS: Record<string, string> = {"-": "minus", "=": "equals", ",": "comma", ".": "period", "/": "slash", ";": "semicolon", "'": "quote", "\\": "backslash", "[": "bracketleft", "]": "bracketright", "`": "backquote"};
const EXTENDED = new Set([0x2e, 0x2d, 0x26, 0x28, 0x25, 0x27, 0x24, 0x23, 0x21, 0x22, 0x5b, 0x5d]);

/** "ctrl+shift+t" or "alt+f4" → virtual-key codes, in press order. */
export function parseKeyCombo(input: string): {keys: number[]; extended: boolean[]} {
  if (typeof input !== "string") throw new Error("Give keys as text, for example ctrl+c or enter.");
  // "ctrl++" and "ctrl+-" are how people write zooming.
  const parts = input.toLowerCase().replace(/\s+/g, "").replace(/(^|\+)\+$/, "$1plus").split("+").filter(Boolean).map(part => SIGNS[part] ?? part);
  if (!parts.length || parts.length > 5) throw new Error("Give one key or a combination of up to five keys, joined with +.");
  const keys = parts.map(part => {
    if (VK[part] !== undefined) return VK[part];
    if (/^f([1-9]|1[0-9]|2[0-4])$/.test(part)) return 0x6f + Number(part.slice(1));
    if (/^[a-z]$/.test(part)) return part.toUpperCase().charCodeAt(0);
    if (/^[0-9]$/.test(part)) return part.charCodeAt(0);
    throw new Error(`Unknown key "${part}". Use names like ctrl, shift, alt, win, enter, tab, esc, up, f5, or a letter.`);
  });
  if (keys.includes(VK.win!) && keys.includes(0x4c)) throw new Error("Win+L would lock this PC, and it has no keyboard to unlock it. Not pressed.");
  return {keys, extended: keys.map(key => EXTENDED.has(key))};
}

/** Maps a point on the screenshot to physical screen pixels. */
export function toScreen(x: number, y: number, image: {width: number; height: number}, screen: {width: number; height: number}) {
  if (![x, y].every(Number.isFinite)) throw new Error("Give x and y as numbers from the latest screenshot.");
  if (x < 0 || y < 0 || x > image.width || y > image.height) {
    throw new Error(`The point ${Math.round(x)},${Math.round(y)} is outside the ${image.width}x${image.height} screenshot.`);
  }
  return {
    x: Math.min(screen.width - 1, Math.round(x * screen.width / image.width)),
    y: Math.min(screen.height - 1, Math.round(y * screen.height / image.height)),
  };
}

function pngSize(data: Buffer) {
  if (data.length < 24 || data.toString("ascii", 12, 16) !== "IHDR") throw new Error("The screenshot is not a PNG.");
  return {width: data.readUInt32BE(16), height: data.readUInt32BE(20)};
}

/** One line for the phone: what the step did and whether it showed. */
export function stepName(value: any): string {
  const done = [value?.done].flat().filter((one): one is string => typeof one === "string");
  const text = short(done.map(one => one.charAt(0).toUpperCase() + one.slice(1)).join(" · "), 220) || "Used the PC";
  return value?.changed === "no visible change" ? text + " · nothing changed on the screen" : text;
}

interface ControlPorts {
  capture(sessionId: string, signal: AbortSignal): Promise<Buffer>;
  input: DesktopInputPort;
  vision(agent: any, signal: AbortSignal): Promise<boolean>;
  save(data: Buffer): Promise<unknown>;
  /** Reads the text in a picture, for windows that name none of their controls. */
  read?(picture: Buffer, signal: AbortSignal): Promise<ScreenText[]>;
  /** What is installed and what was learned about it; without it there are no quick steps. */
  programs?: DesktopPrograms;
  /** Tells the phone that the PC cannot be used until the user does something. */
  stuck?(agent: any, reason: string): void;
}

const MAX_ACTIONS_PER_REQUEST = 120;
const MAX_STEPS = 8;
const MAX_CONTROLS = 80;
const ACTIONS = ["click", "double_click", "right_click", "move", "drag", "scroll", "type", "keys", "focus", "wait"];
/** Kinds that Windows itself can press, without the mouse. */
const PRESSES = new Set(["button", "splitbutton", "menuitem", "hyperlink", "checkbox", "radiobutton", "tabitem"]);
/** Fewer named controls than this: the text is read from the picture as well. */
const FEW_CONTROLS = 3;
/** Rows are the first to go when a window has more controls than fit. */
const ROWS = new Set(["listitem", "dataitem", "treeitem"]);
/** Shortest wait before the screen is judged; settling takes it from there. */
const SETTLE_MS = 60;
/** Without a helper that can watch the screen: time for a click to show. */
const BLIND_SETTLE_MS = 400;
const pause = (ms: number, signal: AbortSignal) => new Promise<void>((resolve, reject) => {
  const timer = setTimeout(() => { signal.removeEventListener("abort", stop); resolve(); }, ms);
  const stop = () => { clearTimeout(timer); reject(signal.reason); };
  signal.addEventListener("abort", stop, {once: true});
});

interface Look {
  image: {width: number; height: number}; screen: {width: number; height: number};
  controls: Map<string, DesktopControl>; windows: Set<string>; at: number; turns: number;
}
interface Wait {op: "wait"; text: string; gone: boolean; ms: number}
type Step = {command: DesktopCommand | Wait; control?: DesktopControl; label: string; pointed: boolean};
const middle = (c: DesktopControl) => ({x: Math.round(c.left + c.width / 2), y: Math.round(c.top + c.height / 2)});
const short = (text: string, max = 60) => { const line = text.replace(/\s+/g, " ").trim(); return line.length > max ? line.slice(0, max) + "…" : line; };

/** Registers hub_desktop_look and hub_desktop_act for every agent on this host. */
export function installDesktopControl(ctx: any, ports: ControlPorts): () => void {
  if (!ctx.tools?.register) return () => {};
  // The latest look per agent: actions use its pixel grid and control list.
  const looks = new Map<string, Look>();
  const counts = new Map<string, {request?: string; actions: number}>();
  /** When a conversation last used the PC, so "close it" can be understood. */
  const usedAt = new Map<string, number>();
  /** Which tips an agent has already been told. */
  const told = new Map<string, Set<string>>();
  /** The conversation a helper works for: there the user talks, agrees and starts new requests. */
  const chatOf = (agent: any): any => {
    let chat = agent;
    for (let i = 0; i < 4 && chat?.session?.header?.origin === "subagent" && chat.session.header.parentSession; i++) {
      const parent = ctx.agents?.get?.(chat.session.header.parentSession);
      if (!parent) break;
      chat = parent;
    }
    return chat;
  };
  const count = (agent: any, actions: number) => {
    const chat = chatOf(agent), request = latestUserWords(chat)?.id, before = counts.get(chat.id);
    // A new message from the user starts a new count.
    const used = before && before.request === request ? before.actions : 0;
    if (used + actions > MAX_ACTIONS_PER_REQUEST) throw new Error("That is many desktop actions in a row. Tell the user where you are and ask whether to continue.");
    counts.set(chat.id, {request, actions: used + actions});
    usedAt.set(chat.id, Date.now());
  };
  const tipsFor = async (agent: any, front: {process: string; title: string} | undefined) => {
    if (!front || !ports.programs) return {};
    const known = told.get(agent.id) ?? new Set<string>(), tips = (await ports.programs.helpFor(front.process, front.title).catch(() => [])).filter(tip => !known.has(tip));
    if (!tips.length) return {};
    told.set(agent.id, new Set([...known, ...tips]));
    return {learned: tips};
  };
  /** Agents that opened an editor and have neither seen its text nor started a new document. */
  const unseen = new Set<string>();
  const approvals = new DesktopApprovals();
  const projections = new WeakMap<object, {value: unknown; content: unknown[]}>();
  // One notification per spell of trouble, not one for every try.
  let toldAt: number | undefined;
  const orTell = async <T>(agent: any, work: Promise<T>): Promise<T> => {
    try { const value = await work; toldAt = undefined; return value; }
    catch (error) {
      if (error instanceof DesktopUnavailable && (toldAt === undefined || Date.now() - toldAt > 12 * 3_600_000)) {
        toldAt = Date.now();
        try { ports.stuck?.(agent, error.message); } catch { /* The chat still says it. */ }
      }
      throw error;
    }
  };

  const observe = async (exec: any, extra: Record<string, unknown> = {}, windowsOnly = false) => {
    const agent = exec.agent;
    const seeing = windowsOnly ? Promise.resolve(false) : ports.vision(agent, exec.signal).catch(() => false);
    // Side by side: on this PC the picture and the control list each take a while.
    const [info, windows, found, data] = await Promise.all([
      ports.input.info(exec.signal), ports.input.windows(exec.signal),
      windowsOnly || !ports.input.controls ? [] as DesktopControl[] : ports.input.controls(exec.signal).catch(() => { exec.signal.throwIfAborted(); return [] as DesktopControl[]; }),
      seeing.then(sees => sees ? orTell(agent, ports.capture(agent?.session?.header?.id ?? "desktop", exec.signal)) : undefined),
    ]);
    const list = windows.slice(0, 40).map(w => ({...w, title: w.title.slice(0, 120)}));
    const screen = {width: info.width, height: info.height};
    const base = {...extra, ...await tipsFor(agent, windows.find(w => w.focused)), screen, cursor: {x: info.cursorX, y: info.cursorY}, windows: list};
    if (windowsOnly) return {...base, screenshot: "not taken"};
    unseen.delete(agent.id);
    // Without a picture, positions are given in screen pixels.
    const image = data ? pngSize(data) : screen;
    // A game, a remote screen or an old program draws its own buttons: their words are read from the picture.
    const look = found.length < FEW_CONTROLS && ports.read ? data ?? (await ports.input.capture?.(exec.signal).catch(() => undefined))?.data : undefined;
    const lines = look ? await ports.read!(look, exec.signal).catch(() => { exec.signal.throwIfAborted(); return [] as ScreenText[]; }) : [];
    if (look && lines.length) {
      const size = pngSize(look), sx = screen.width / size.width, sy = screen.height / size.height;
      found.push(...lines.map(l => ({kind: "text", name: short(l.text, 80), left: Math.round(l.left * sx), top: Math.round(l.top * sy), width: Math.round(l.width * sx), height: Math.round(l.height * sy)})));
    }
    const onScreen = found.filter(c => { const p = middle(c); return p.x >= 0 && p.y >= 0 && p.x < screen.width && p.y < screen.height; });
    const others = onScreen.filter(c => !ROWS.has(c.kind)).length, room = Math.max(20, MAX_CONTROLS - others);
    let rows = 0;
    const points = new Map<string, DesktopControl>(), controls: string[] = [];
    for (const c of onScreen) {
      if (controls.length >= MAX_CONTROLS) break;
      if (ROWS.has(c.kind) && rows++ >= room) continue;
      const id = "c" + (controls.length + 1), p = middle(c);
      points.set(id, c);
      controls.push(`${id} ${c.kind} "${c.name}" ${Math.round(p.x * image.width / screen.width)},${Math.round(p.y * image.height / screen.height)}${c.state ? " " + c.state : ""}`);
    }
    looks.set(agent.id, {image, screen, controls: points, windows: new Set(windows.map(w => w.handle)), at: Date.now(), turns: desktopLock.turns});
    const left = onScreen.length - controls.length;
    const listed = {...(controls.length ? {controls} : {}), ...(left > 0 ? {controlsNotListed: left} : {})};
    if (!data) return {...base, ...listed, screenshot: "Your current model does not read images; use the controls, the window list and the keyboard, or delegate to a vision-capable character."};
    const attachment = await ports.save(data);
    exec.signal.throwIfAborted();
    const value = {...base, ...listed, screenshot: {width: image.width, height: image.height, note: "Use this image's pixel coordinates in hub_desktop_act."}};
    projections.set(exec, {value, content: [{type: "text", text: JSON.stringify(value)}, {type: "image", attachment}]});
    return value;
  };
  /** A part of the screen, enlarged. Positions stay those of the whole picture. */
  const zoom = async (exec: any, wanted: any) => {
    const last = looks.get(exec.agent.id);
    if (!last) throw new Error("Look at the whole screen first, then at a part of it.");
    if (!ports.input.capture) throw new Error("This PC cannot show a part of its screen. Look at the whole screen.");
    let area: {left: number; top: number; width: number; height: number};
    if (wanted.control !== undefined) {
      const c = last.controls.get(String(wanted.control));
      if (!c) throw new Error(`There is no control "${String(wanted.control).slice(0, 12)}" in your latest look.`);
      area = {left: c.left - 20, top: c.top - 20, width: c.width + 40, height: c.height + 40};
    } else {
      const a = toScreen(Number(wanted.x), Number(wanted.y), last.image, last.screen), b = toScreen(Number(wanted.x2), Number(wanted.y2), last.image, last.screen);
      area = {left: Math.min(a.x, b.x), top: Math.min(a.y, b.y), width: Math.abs(a.x - b.x), height: Math.abs(a.y - b.y)};
    }
    const left = Math.max(0, area.left), top = Math.max(0, area.top);
    area = {left, top, width: Math.min(last.screen.width, area.left + area.width) - left, height: Math.min(last.screen.height, area.top + area.height) - top};
    if (area.width < 8 || area.height < 8) throw new Error("That part is too small. Give two opposite corners, x and y to x2 and y2.");
    const [sees, {data}] = await Promise.all([ports.vision(exec.agent, exec.signal).catch(() => false), orTell(exec.agent, ports.input.capture(exec.signal, {area}))]);
    const sx = last.image.width / last.screen.width, sy = last.image.height / last.screen.height;
    const value = {part: `${Math.round(area.left * sx)},${Math.round(area.top * sy)} to ${Math.round((area.left + area.width) * sx)},${Math.round((area.top + area.height) * sy)}`, note: "An enlarged part, only for reading. To click, keep using the positions and control ids of the whole picture."};
    if (!sees) return {...value, text: (await ports.read?.(data, exec.signal).catch(() => []) ?? []).map(l => l.text)};
    const attachment = await ports.save(data);
    exec.signal.throwIfAborted();
    projections.set(exec, {value, content: [{type: "text", text: JSON.stringify(value)}, {type: "image", attachment}]});
    return value;
  };
  const finalizeContent = (exec: any, result: any) => {
    const projection = projections.get(exec);
    projections.delete(exec);
    if (!projection || result.isError) return;
    return projection.content;
  };

  const offLook = ctx.tools.register({
    name: LOOK_TOOL,
    description: "Look at this Windows PC's screen: returns a screenshot (when your model reads images), its pixel size, the cursor, the open windows with their handles, and the named buttons and fields of the front window (id, kind, name, position). Call before the first action; hub_desktop_act returns the new screen by itself.",
    parameters: {type: "object", properties: {
      windowsOnly: {type: "boolean", description: "Only list the open windows, without a screenshot."},
      zoom: {type: "object", description: "Only a part of the screen, enlarged, to read small text: a control id, or two corners x,y and x2,y2 in the latest picture.", properties: {control: {type: "string", maxLength: 8}, x: {type: "number"}, y: {type: "number"}, x2: {type: "number"}, y2: {type: "number"}}, additionalProperties: false},
    }, additionalProperties: false},
    output: {schema: {type: "object"}, render: (_: unknown, value: unknown) => [{type: "text", text: JSON.stringify(value)}], presentationMeta: () => ({kind: "hub-desktop", name: "Looked at the PC screen"})},
    async execute(args: {windowsOnly?: boolean; zoom?: any} = {}, exec: any) {
      exec.signal.throwIfAborted();
      if (args?.zoom) return zoom(exec, args.zoom);
      return observe(exec, {}, args?.windowsOnly === true);
    },
    finalizeContent,
  });

  const resolveStep = async (args: any, agentId: string, signal: AbortSignal): Promise<Step> => {
    // Small models leave the action out when keys or text already say it.
    if (args && args.action === undefined && args.steps === undefined) { const only = [args.keys !== undefined && "keys", args.text !== undefined && "type"].filter(Boolean); if (only.length === 1) args.action = only[0]; }
    const current = () => {
      const look = looks.get(agentId);
      if (!look) throw new Error("Look at the screen with hub_desktop_look first, then use its coordinates.");
      if (Date.now() - look.at > 10 * 60_000) throw new Error("Your last look is old. Look again before clicking.");
      return look;
    };
    const point = (x: unknown, y: unknown) => { const look = current(); return toScreen(Number(x), Number(y), look.image, look.screen); };
    let control: DesktopControl | undefined;
    const target = () => {
      if (args.control === undefined) return point(args.x, args.y);
      control = current().controls.get(String(args.control));
      if (!control) throw new Error(`There is no control "${String(args.control).slice(0, 12)}" in your latest look. Use an id from its list, or x and y.`);
      return middle(control);
    };
    const what = () => control ? (control.name ? `${control.kind} "${short(control.name)}"` : control.kind) : `${Math.round(Number(args.x))},${Math.round(Number(args.y))}`;
    const made = (command: DesktopCommand | Wait, label: string): Step => ({command, control, label, pointed: "x" in command});
    switch (args?.action) {
      case "click": case "double_click": case "right_click": {
        const p = target(), verb = args.action === "click" ? "click" : args.action === "double_click" ? "double-click" : "right-click";
        return made({op: "click", ...p, button: args.action === "right_click" ? "right" : "left", count: args.action === "double_click" ? 2 : 1,
          ...(args.action === "click" && control?.name && PRESSES.has(control.kind) ? {named: {kind: control.kind, name: control.name}} : {})}, `${verb} ${what()}`);
      }
      case "move": { const p = target(); return made({op: "move", ...p}, `point at ${what()}`); }
      case "drag": {
        const from = target(), to = point(args.x2, args.y2);
        return made({op: "drag", x: from.x, y: from.y, x2: to.x, y2: to.y}, `drag ${what()} to ${Math.round(args.x2)},${Math.round(args.y2)}`);
      }
      case "scroll": {
        const amount = Math.trunc(Number(args.amount ?? -3)), horizontal = args.horizontal === true;
        if (!amount || Math.abs(amount) > 30) throw new Error("Give amount between -30 and 30 (not 0).");
        const way = horizontal ? (amount > 0 ? "right" : "left") : amount > 0 ? "up" : "down";
        if (args.x !== undefined || args.control !== undefined) return made({op: "scroll", ...target(), amount, horizontal}, `scroll ${way}`);
        const info = await ports.input.info(signal);
        return {...made({op: "scroll", x: info.cursorX, y: info.cursorY, amount, horizontal}, `scroll ${way}`), pointed: false};
      }
      case "type":
        if (typeof args.text !== "string" || !args.text.length) throw new Error("Give the text to type.");
        return made({op: "type", text: args.text}, `type ${args.text.length} character${args.text.length === 1 ? "" : "s"}`);
      case "keys": return made({op: "keys", ...parseKeyCombo(args.keys)}, `press ${args.keys.toLowerCase().replace(/\s+/g, "")}`);
      case "focus":
        if (typeof args.window !== "string" || !/^-?\d{1,20}$/.test(args.window)) throw new Error("Give a window handle from the window list.");
        return made({op: "focus", handle: args.window}, "bring a window to the front");
      case "wait": {
        if (typeof args.text !== "string" || !args.text.trim()) throw new Error("Give as text what to wait for: words of a window title, a button or a label.");
        if (!ports.input.sees) throw new Error("This PC cannot wait for something on the screen. Use wait_ms and look.");
        const seconds = Math.max(1, Math.min(30, Number(args.seconds) || 10));
        return made({op: "wait", text: args.text.trim().slice(0, 200), gone: args.gone === true, ms: seconds * 1000}, `wait until "${short(args.text)}" ${args.gone === true ? "is gone" : "is there"}`);
      }
      default: throw new Error("Choose an action: click, double_click, right_click, move, drag, scroll, type, keys, focus or wait.");
    }
  };

  const same = (control: DesktopControl, target: DesktopTarget) => target.path.some(part => part.name === control.name && (part.kind === control.kind || control.name !== ""));
  const waitFor = async (wait: Wait, signal: AbortSignal) => {
    const until = Date.now() + wait.ms;
    while (await ports.input.sees!(wait.text, signal) === wait.gone) {
      if (Date.now() >= until) throw new Error(`"${short(wait.text)}" ${wait.gone ? "is still there" : "has not come up"} after ${wait.ms / 1000} seconds.`);
      await pause(300, signal);
    }
  };
  /** Just before a step runs: is the thing still there, and may it be pressed? */
  const verify = async (one: Step, agent: any, first: boolean, approved: boolean, signal: AbortSignal): Promise<void> => {
    const {input} = ports, command = one.command;
    if (command.op === "wait") return;
    if (command.op === "type" && unseen.has(agent.id)) throw new Error("Nothing was typed: this window may show the user's own text. Press ctrl+n for a new document and type there, or look at the screen first if their own text is what they want changed.");
    if (!input.at || !input.focused) return;
    let target: DesktopTarget | null = null;
    if (one.pointed && "x" in command) {
      target = await input.at(command.x, command.y, signal);
      // Words read from the picture have no control to compare with, but they say what would be pressed.
      if (one.control?.kind === "text") { if (target) target = {...target, path: [{kind: "button", name: one.control.name}, ...target.path]}; }
      else if (one.control && target?.path.length && !same(one.control, target)) {
        // The window changed since the picture. Follow the control if it only
        // moved; press nothing if it is gone.
        const wanted = one.control, there = ((await input.controls?.(signal).catch(() => [])) ?? []).filter(c => c.name === wanted.name && c.kind === wanted.kind);
        const moved = there.length === 1 ? there[0] : undefined, at = moved && await input.at(middle(moved).x, middle(moved).y, signal);
        if (!moved || (at?.path.length && !same(wanted, at))) {
          const now = target.path.find(part => part.name);
          throw new Error(`${wanted.kind} "${short(wanted.name)}" is no longer where it was${now ? `; "${short(now.name)}" is there now` : ""}. Nothing was pressed. Look again.`);
        }
        Object.assign(command, middle(moved)); target = at ?? null;
      }
      const look = looks.get(agent.id);
      // Menus have no title; a titled window that was not there is a surprise.
      if (first && (!one.control || one.control.kind === "text") && look && target?.window && target.handle !== "0" && !look.windows.has(target.handle))
        throw new Error(`"${short(target.window)}" has come up at that place since your last look. Nothing was pressed. Look again.`);
    } else if (command.op === "type" || command.op === "keys") target = await input.focused(signal);
    if (command.op === "type" && target?.password) throw new Error("The cursor is in a password field. Never type into it: ask the user to do this themselves on the PC or with remote desktop.");
    const risk = riskOf(command, target);
    if (risk) approvals.require(agent, risk, approved, chatOf(agent));
  };
  const changeText = (change: DesktopChange, look: Look | undefined) => {
    if (!change.changed) return "no visible change";
    if (change.share > 0.5) return "most of the screen";
    const sx = look ? look.image.width / look.screen.width : 1, sy = look ? look.image.height / look.screen.height : 1;
    return `${change.share < 0.004 ? "only a small spot" : "part of the screen"}, ${Math.round(change.left * sx)},${Math.round(change.top * sy)} to ${Math.round((change.left + change.width) * sx)},${Math.round((change.top + change.height) * sy)}`;
  };

  const step = {
    action: {type: "string", enum: ACTIONS},
    control: {type: "string", maxLength: 8, description: "Id of a control from the latest look, for example c12; surer than x and y."},
    x: {type: "number"}, y: {type: "number"}, x2: {type: "number"}, y2: {type: "number"},
    amount: {type: "integer", minimum: -30, maximum: 30, description: "Scroll steps; positive scrolls up."},
    horizontal: {type: "boolean"},
    text: {type: "string", maxLength: 4000, description: "What to type; for wait, words of the window title, button or label to wait for."},
    gone: {type: "boolean", description: "With wait: until the text is no longer there, for example Loading."},
    seconds: {type: "integer", minimum: 1, maximum: 30, description: "With wait: how long at most (default 10)."},
    keys: {type: "string", maxLength: 60, description: "Key or combination, for example enter, ctrl+shift+t, alt+f4."},
    window: {type: "string", maxLength: 24, description: "Window handle from the window list."},
    approved: {type: "boolean", description: "True only when the user has just agreed to this exact step after you asked."},
    wait_ms: {type: "integer", minimum: 0, maximum: 5000, description: "Shortest time to wait afterwards. HUB already waits until the screen stops moving, so give this only for something slow, such as an app that is opening."},
  };
  const offAct = ctx.tools.register({
    name: ACT_TOOL,
    description: "Use this Windows PC: click, double_click, right_click, move, drag (to x2,y2), scroll (amount: + up, - down), type text, press keys (like ctrl+c, alt+tab, enter), focus a window by handle, or wait until a text is on the screen (or gone). Point with a control id from the latest look, or with x and y in its screenshot's pixels. Give one action, or steps for up to 8 predictable actions in a row. Returns the screen afterwards and what changed: check it before you continue. A step that sends, buys, deletes or signs in is stopped until the user agrees.",
    parameters: {type: "object", properties: {
      ...step,
      steps: {type: "array", minItems: 1, maxItems: MAX_STEPS, items: {type: "object", properties: step, required: ["action"], additionalProperties: false}, description: "Several actions in order, instead of action. All of them point into the latest look."},
      look: {type: "boolean", description: "False skips the picture afterwards."},
    }, additionalProperties: false},
    output: {schema: {type: "object"}, render: (_: unknown, value: unknown) => [{type: "text", text: JSON.stringify(value)}], presentationMeta: (_: unknown, value: any) => ({kind: "hub-desktop", name: stepName(value)})},
    async execute(args: any, exec: any) {
      const agent = exec.agent;
      exec.signal.throwIfAborted();
      if (args?.steps !== undefined && (!Array.isArray(args.steps) || !args.steps.length || args.steps.length > MAX_STEPS)) throw new Error(`Give between 1 and ${MAX_STEPS} steps.`);
      const steps: any[] = args?.steps ?? [args];
      // Every step is checked before the first one runs, so a mistake in the
      // last step cannot leave the others half done.
      const plan: Step[] = [];
      for (const one of steps) plan.push(await resolveStep(one, agent.id, exec.signal));
      count(agent, steps.length);
      const {input} = ports, watching = input.mark !== undefined && input.settle !== undefined;
      const done: string[] = [], typed: string[] = [];
      let change: DesktopChange | undefined;
      // What was planned from an older picture is not done blindly once the
      // owner has used the PC: the assistant gets the new screen instead.
      const interrupted = async () => {
        const state = await desktopLock.free(exec.signal), look = looks.get(agent.id);
        if (state === "held") throw new Error(OWNER_IN_CONTROL + (done.length ? ` Already done: ${done.join(", ")}.` : ""));
        return look !== undefined && look.turns !== desktopLock.turns;
      };
      const handBack = (from: number) => observe(exec, {done, notDone: plan.slice(from).map(one => one.label), note: "The user used the PC in between. This is the screen now: decide again from here."});
      if (await interrupted()) return handBack(0);
      if (watching) await input.mark!(exec.signal);
      for (const [i, one] of plan.entries()) {
        exec.signal.throwIfAborted();
        if (await interrupted()) return handBack(i);
        try {
          await verify(one, agent, i === 0, (steps[i].approved ?? args.approved) === true, exec.signal);
          const command = one.command, result = await orTell(agent, command.op === "wait" ? waitFor(command, exec.signal) : input.run(command, exec.signal));
          if (one.label === "press ctrl+n") unseen.delete(agent.id);
          if (result?.typed === "not seen") typed.push(plan.length > 1 ? `step ${i + 1}: not found in the field` : "not found in the field; check the picture");
        } catch (error) {
          exec.signal.throwIfAborted();
          if (!done.length || error instanceof DesktopUnavailable) throw error;
          throw new Error(`Step ${i + 1} (${steps[i].action}) failed: ${(error as Error).message} Already done: ${done.join(", ")}. Look again before you continue; do not repeat those.`);
        }
        done.push(one.label);
        const asked = Number.isSafeInteger(steps[i].wait_ms) ? Math.max(0, Math.min(5000, steps[i].wait_ms)) : undefined;
        if (i === plan.length - 1 && args.look === false) break;
        if (watching) change = await input.settle!(asked ?? SETTLE_MS, exec.signal);
        else if (asked ?? BLIND_SETTLE_MS) await pause(asked ?? BLIND_SETTLE_MS, exec.signal);
      }
      const report = {done: args?.steps ? done : done[0], ...(change ? {changed: changeText(change, looks.get(agent.id))} : {}), ...(typed.length ? {typed: typed.join("; ")} : {})};
      if (args?.look === false) return {...report, next: "Look again to confirm the result."};
      // The action happened: a failed picture must not read as a failed action.
      try { return await observe(exec, report); }
      catch (error) { exec.signal.throwIfAborted(); return {...report, screenshot: `The action was done, but the screen could not be captured: ${(error as Error).message}`}; }
    },
    finalizeContent,
  });
  // ---- Quick steps: nothing to look at first ----
  const programs = ports.programs;
  const quick = async (step: QuickStep, exec: any): Promise<string> => orTell(exec.agent, quickStep(step, exec, {input: ports.input, programs: programs!, async step(args, exec) {
    const one = await resolveStep(args, exec.agent.id, exec.signal);
    await verify(one, exec.agent, true, args.approved === true, exec.signal);
    if (one.command.op === "wait") throw new Error("Use hub_desktop_act to wait.");
    const result = await ports.input.run(one.command, exec.signal);
    if (one.label === "press ctrl+n") unseen.delete(exec.agent.id);
    return one.label + (result?.typed === "not seen" ? "; the text was not found in the field" : "");
  }}));
  const inFront = async (signal: AbortSignal) => (await ports.input.windows(signal).catch(() => { signal.throwIfAborted(); return []; })).find(w => w.focused);
  const offQuick = programs && ctx.tools.register({
    name: QUICK_TOOL,
    description: "One quick step on this Windows PC, without looking at the screen first. open: a program by its name (Chrome, Spotify, Settings), a web address, or the full path of a file or folder; a program that is open already comes to the front. show, close, minimize, maximize, restore: target is a program or part of a window title; without target the window in front. desktop: show the desktop. play_pause, next_track, previous_track, volume_up, volume_down, mute. scroll: amount, + up, - down. keys: a combination such as ctrl+t or enter. type: text where the cursor is. Returns what was done and the window in front. The user can watch the PC live on their phone.",
    parameters: {type: "object", properties: {
      action: {type: "string", enum: [...QUICK_ACTIONS]},
      target: {type: "string", maxLength: 600},
      amount: {type: "integer", minimum: -30, maximum: 30},
      keys: {type: "string", maxLength: 60},
      text: {type: "string", maxLength: 4000},
      approved: step.approved,
    }, required: ["action"], additionalProperties: false},
    output: {schema: {type: "object"}, render: (_: unknown, value: unknown) => [{type: "text", text: JSON.stringify(value)}], presentationMeta: (_: unknown, value: any) => ({kind: "hub-desktop", name: stepName(value)})},
    async execute(args: QuickStep, exec: any) {
      exec.signal.throwIfAborted();
      if (await desktopLock.free(exec.signal) === "held") throw new Error(OWNER_IN_CONTROL);
      count(exec.agent, 1);
      const done = await quick(args, exec), front = await inFront(exec.signal);
      if (args.action === "open" || args.action === "show") { if (isEditor(front)) unseen.add(exec.agent.id); else unseen.delete(exec.agent.id); }
      return {done, ...(front ? {inFront: front.title.slice(0, 120)} : {}), ...await tipsFor(exec.agent, front)};
    },
  });
  const offLearn = programs && ctx.tools.register({
    name: LEARN_TOOL,
    description: "What you know about using this PC's programs. programs: which are installed and which are used most. list: what was learned earlier, for one program or all. learn: save one sentence about how something in a program or on a site works, after you found it out by trying (a shortcut, where a setting is, what does not work); it is shown by itself the next time that program is in front. forget: remove one by id. Nothing personal and no passwords.",
    parameters: {type: "object", properties: {
      action: {type: "string", enum: ["programs", "list", "learn", "forget"]},
      program: {type: "string", maxLength: 60, description: "The program or site, by the name in its window title."},
      text: {type: "string", maxLength: 240}, id: {type: "string", maxLength: 40},
    }, required: ["action"], additionalProperties: false},
    output: {schema: {type: "object"}, render: (_: unknown, value: unknown) => [{type: "text", text: JSON.stringify(value)}]},
    async execute(args: {action: string; program?: string; text?: string; id?: string}) {
      if (args.action === "programs") return {installed: (await programs.list()).map(one => one.name), usedMost: await programs.mostUsed()};
      if (args.action === "learn") return {saved: await programs.learn(args.program ?? "", args.text ?? "")};
      if (args.action === "forget") return {removed: await programs.forget(args.id ?? "")};
      return {learned: (await programs.learned(args.program)).map(({id, program, text}) => ({id, program, text}))};
    },
  });
  // In a call the plainest sentences are done at once, before a model reads them.
  const say = programs && (async (agent: any, text: string, signal: AbortSignal): Promise<string | undefined> => {
    const spoken = spokenStep(text);
    if (!spoken || desktopLock.held) return;
    const {step: one, aboutPC} = spoken;
    // "Close it" is about the PC only while the two of them are using it.
    if (aboutPC && !screenWatched() && Date.now() - (usedAt.get(agent.id) ?? 0) > 5 * 60_000) return;
    if (one.target) {
      const there = windowsNamed(await ports.input.windows(signal), one.target).length > 0;
      if (!there && (one.action !== "open" || !surely(one.target, await programs.find(one.target)))) return;
    }
    count(agent, 1);
    return quick(one, {agent, signal});
  });
  if (say) spokenHands.say = say;
  // Ready before the first question about them.
  if (programs) void programs.list().catch(() => {});
  const offGuide = ctx.systemPrompt?.section?.({name: "hub:desktop-control", order: 93, text: DESKTOP_GUIDANCE});
  const offDisposed = ctx.on?.("agent/disposed", ({agent}: any) => { looks.delete(agent.id); counts.delete(agent.id); usedAt.delete(agent.id); told.delete(agent.id); unseen.delete(agent.id); approvals.forget(agent.id); }, {global: true});
  return () => { offGuide?.(); offDisposed?.(); offAct(); offLook(); offQuick?.(); offLearn?.(); if (spokenHands.say === say) delete spokenHands.say; ports.input.dispose(); };
}
