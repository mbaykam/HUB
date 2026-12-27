import type {DesktopCommand, DesktopTarget} from "./desktop-helper.ts";

/**
 * Steps on this PC that need the user's yes first: sending, buying, deleting,
 * signing in and switching the PC off. Decided from what is really under the
 * pointer or has the keyboard, not from what the assistant says it presses.
 */
const word = (list: string) => new RegExp(`^(?:${list})(?![\\p{L}\\p{N}])`, "iu");
const RISKS: [what: string, names: RegExp][] = [
  ["send or publish something", word("send(?! feedback)|submit|post|publish|tweet|reply all and send|gönder|yayınla|paylaş ve gönder")],
  ["spend money", word("buy|purchase|pay|place (?:your )?order|order now|check ?out|proceed to checkout|subscribe|start (?:free )?trial|donate|transfer|confirm (?:order|payment|purchase)|satın al|öde|ödeme yap|siparişi? (?:ver|onayla|tamamla)|abone ol|havale")],
  ["delete or lose something", word("(?:permanently )?delete|remove|erase|uninstall|empty (?:recycle bin|trash|bin)|factory reset|reset|discard|don['’]t save|overwrite|replace the file|sil|kalıcı olarak sil|kaldır|geri dönüşüm kutusunu boşalt|sıfırla|kaydetme")],
  ["sign in or open an account", word("sign ?in|log ?in|sign ?up|register|create (?:an )?account|continue with (?:google|apple|microsoft|facebook|email|github)|giriş yap|oturum aç|kaydol|üye ol|hesap oluştur")],
  ["switch this PC off or lock it", word("shut ?down|restart|power off|hibernate|sleep|lock|sign ?out|log ?(?:off|out)|bilgisayarı kapat|yeniden başlat|uyku|hazırda beklet|kilitle|oturumu kapat|çıkış yap")],
];
const PRESSABLE = new Set(["button", "splitbutton", "menuitem", "hyperlink", "listitem", "image", "custom"]);
const YES = /^(?:yes|ok|okay|continue|confirm|proceed|allow|evet|tamam|devam|onayla|izin ver)$/iu;
const YES_TO = /\b(?:delete|remove|erase|uninstall|overwrite|replace|format|payment|purchase|order|send)\b|sil(?:inecek|insin|mek|me)?\b|kaldır|değiştir|biçimlendir|ödeme|gönder/iu;
/** Programs and pages where Enter in the message field sends it. */
const CHAT_PROGRAM = /^(?:telegram|whatsapp(?:\.root)?|discord|slack|ms-?teams|signal|messenger)$/iu;
const MAIL_PROGRAM = /^(?:outlook|olk|hxoutlook|thunderbird)$/iu;
const CHAT_PAGE = /whatsapp|telegram web|messenger|discord|slack|microsoft teams|instagram|gmail|outlook|chat\b/iu;
const BROWSER = /^(?:chrome|msedge|firefox|brave|opera|camoufox)$/iu;
const WRITING = new Set(["edit", "document", "group", "custom", "pane"]);

const ENTER = 0x0d, SPACE = 0x20, DELETE = 0x2e, CTRL = 0x11, SHIFT = 0x10;

export interface DesktopRisk {
  /** The kind of step, for the question to the user. */
  what: string;
  /** The exact thing, for example: button "Send" in "New message" (outlook). */
  where: string;
  /** Same step again after the yes: same control, same program. */
  key: string;
}

const describe = (control: {kind: string; name: string} | undefined, target: DesktopTarget) =>
  `${control?.name ? `${control.kind} "${control.name}"` : "the control in focus"} in "${target.window.slice(0, 80) || target.process}"${target.process ? ` (${target.process})` : ""}`;

/** The control a press would hit: the innermost one that can be pressed. */
export function pressed(target: DesktopTarget) {
  // A label inside a button names the same thing, so look a few levels up only.
  return target.path.slice(0, 4).find(part => PRESSABLE.has(part.kind) && part.name) ?? target.path[0];
}

function named(target: DesktopTarget): DesktopRisk | undefined {
  const control = pressed(target);
  if (!control?.name || !PRESSABLE.has(control.kind)) return;
  // Long links and list rows are content that happens to start with such a word.
  if ((control.kind === "hyperlink" || control.kind === "listitem" || control.kind === "image") && control.name.length > 32) return;
  let what = RISKS.find(([, names]) => names.test(control.name))?.[0];
  if (!what && YES.test(control.name) && YES_TO.test(target.window)) what = "confirm “" + target.window.slice(0, 80) + "”";
  return what ? {what, where: describe(control, target), key: [what, control.kind, control.name, target.process].join("|").toLowerCase()} : undefined;
}

/** Why this step needs the user's yes first, or undefined when it does not. */
export function riskOf(command: DesktopCommand, target: DesktopTarget | null | undefined): DesktopRisk | undefined {
  if (!target) return;
  if (command.op === "click") return command.button === "right" ? undefined : named(target);
  const writing = !target.path[0] || WRITING.has(target.path[0].kind);
  const sends = (keys: string) => ({what: "send or publish something", where: `${keys} in "${target.window.slice(0, 80)}" (${target.process})`, key: `send|${target.process}`.toLowerCase()});
  const chat = CHAT_PROGRAM.test(target.process) || (BROWSER.test(target.process) && CHAT_PAGE.test(target.window));
  // Typing a line break presses Enter.
  if (command.op === "type") return /[\n]/.test(command.text) && chat && writing ? sends("Enter") : undefined;
  if (command.op !== "keys") return;
  const keys = new Set(command.keys), main = command.keys[command.keys.length - 1];
  if (main === ENTER && writing && target.path[0]) {
    if (keys.has(CTRL) && (chat || MAIL_PROGRAM.test(target.process))) return sends("Ctrl+Enter");
    if (!keys.has(CTRL) && !keys.has(SHIFT) && chat && target.path[0].kind !== "document") return sends("Enter");
  }
  if (main === ENTER || main === SPACE) return writing ? undefined : named(target);
  if (main === DELETE && (keys.has(SHIFT) || !writing)) {
    const file = /^explorer$/iu.test(target.process) && target.path.some(part => part.kind === "listitem" || part.kind === "dataitem");
    if (file || (MAIL_PROGRAM.test(target.process) && !writing)) return {what: "delete or lose something", where: describe(target.path[0], target), key: `delete|${target.process}|${target.path[0]?.name}`.toLowerCase()};
  }
}

/** For the browser tools: a control of a web page. page is its title or question, site who shows it. */
export function pageRisk(control: {role: string; name: string}, page = "", site = "browser page"): DesktopRisk | undefined {
  const role = control.role.toLowerCase();
  return riskOf({op: "click", x: 0, y: 0, button: "left", count: 1}, {path: [{kind: role === "link" ? "hyperlink" : role, name: control.name}], password: false, handle: "0", window: page, process: site});
}
export const APPROVED_PARAMETER = {
  type: "boolean",
  description: "True only when the user has just agreed to this exact step after you asked. Sending, buying, deleting and signing in are stopped until then.",
} as const;

const NO = /^\s*(?:no(?! problem| worries)|nope|don['’]?t|do not|stop|cancel|hayır|dur|iptal|vazgeç|olmaz|yapma|gönderme|silme)\b/iu;
const KEEP_MS = 30 * 60_000;

interface UserWords {id: string; text: string}
/** The latest message the user really wrote in this conversation. */
export function latestUserWords(agent: any): UserWords | undefined {
  const events: any[] = agent?.session?.snapshotEvents?.() ?? [];
  for (let index = events.length - 1; index >= 0; index--) {
    const event = events[index], source = event?.data?.source;
    if (event?.type !== "user/message" || source?.kind !== "user" || source.rpcId?.startsWith?.("hub-quota-resume-")) continue;
    const content = event.data.content ?? event.data.message?.content ?? [];
    const text = Array.isArray(content) ? content.filter((block: any) => block?.type === "text").map((block: any) => block.text).join(" ") : "";
    return {id: String(event.seq ?? event.time ?? index), text};
  }
}

/** The latest message of any kind that reached this agent. */
function latestMessage(agent: any): string | undefined {
  const events: any[] = agent?.session?.snapshotEvents?.() ?? [];
  for (let index = events.length - 1; index >= 0; index--) if (events[index]?.type === "user/message") return String(events[index].seq ?? events[index].time ?? index);
}

/**
 * Remembers what the user was asked about. The yes has to be a message they
 * wrote after the question, and it covers that one step once.
 */
export class DesktopApprovals {
  readonly #asked = new Map<string, {since?: string; by: string; heard?: string; at: number}>();

  /** Throws with instructions to ask, unless the user has answered since. For a
   * helper, chat is the conversation it works for: the user answers there. */
  require(agent: any, risk: DesktopRisk, approved: boolean, chat: any = agent): void {
    const id = chat.id + "|" + risk.key, asked = this.#asked.get(id), words = latestUserWords(chat), heard = latestMessage(agent);
    // A helper that keeps working while the user talks about something else has
    // no yes: it takes a new helper, or a new message to this one.
    const told = agent === chat || asked?.by !== agent.id || asked?.heard !== heard;
    if (approved && asked && told && words && words.id !== asked.since && Date.now() - asked.at < KEEP_MS) {
      this.#asked.delete(id);
      if (!NO.test(words.text)) return;
      throw new Error(`The user's last message reads as a no, so ${risk.where} was not pressed. Do not try again unless they ask for it.`);
    }
    if (!asked || Date.now() - asked.at >= KEEP_MS || (words && asked.since !== words.id && !approved)) this.#asked.set(id, {since: words?.id, by: agent.id, heard, at: Date.now()});
    if (agent !== chat) throw new Error(`Not done: this would ${risk.what} (${risk.where}), and the user has to agree first. You cannot ask them. Stop here and report exactly this step, so the assistant can ask; when a new task says that they agreed to it, repeat it with approved: true.`);
    throw new Error(`Not done: this would ${risk.what} (${risk.where}), and the user has to agree first. Ask them with hub_ask_choice, saying exactly what will happen, then end your turn. After their yes, look again and repeat this step with approved: true. A background helper cannot ask: stop and report this instead.`);
  }
  forget(agentId: string) { for (const id of [...this.#asked.keys()]) if (id.startsWith(agentId + "|")) this.#asked.delete(id); }
}
