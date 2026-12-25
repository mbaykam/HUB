// Turns one web address into readable text with its title and dates: HTML in
// any character set, plain text and PDF. Page text is untrusted data.
import { execFile } from "node:child_process";
import { existsSync } from "node:fs";
import { mkdtemp, rm, writeFile } from "node:fs/promises";
import { homedir, tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { decodeEntities, isoDay, ROBOT_CHECK } from "./research-search.ts";
import { voiceRuntimeEnvironment } from "./voice-sidecar.ts";
import { publicOnly } from "./public-address.ts";

/** The real network only reaches public addresses, on every redirect; a stand-in is used as it is. */
const guarded = (fetcher: typeof fetch) => fetcher === globalThis.fetch ? publicOnly(fetcher) : fetcher;

export const PAGE_LIMITS = { htmlBytes: 3_000_000, pdfBytes: 25_000_000, pageMs: 9_000, pdfMs: 25_000, textChars: 400_000 };
export interface ReadPage { url: string; title: string; text: string; published?: string; updated?: string; image?: string; pdf?: true; paywalled?: true; archived?: string }
export type PageProblem = "refused" | "missing" | "timeout" | "not-text" | "empty" | "failed";
export class PageError extends Error { constructor(readonly problem: PageProblem, message: string) { super(message); this.name = "PageError"; } }

const UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Safari/537.36";
const attribute = (tag: string, name: string) => { const m = new RegExp(`\\b${name}\\s*=\\s*(?:"([^"]*)"|'([^']*)'|([^\\s>]+))`, "i").exec(tag); return m ? decodeEntities(m[1] ?? m[2] ?? m[3] ?? "") : undefined; };
function metas(html: string) {
  const found = new Map<string, string>();
  for (const [tag] of html.slice(0, 400_000).matchAll(/<meta\b[^>]*>/gi)) {
    const key = (attribute(tag, "property") ?? attribute(tag, "name") ?? attribute(tag, "itemprop"))?.toLowerCase(), content = attribute(tag, "content");
    if (key && content && !found.has(key)) found.set(key, content);
  }
  return found;
}
/** When a page says it was published and last changed: its own data first, then its address, then a date near its start. */
export function pageDates(html: string, url = "", text = "") {
  const meta = metas(html), pick = (keys: string[]) => { for (const key of keys) { const day = isoDay(meta.get(key)); if (day) return day; } return undefined; };
  const data = (name: string) => { for (const m of html.matchAll(new RegExp(`"${name}"\\s*:\\s*"([^"]{6,40})"`, "gi"))) { const day = isoDay(m[1]); if (day) return day; } return undefined; };
  const inAddress = /[/-](20\d{2})[/-]?(0[1-9]|1[0-2])[/-]?(0[1-9]|[12]\d|3[01])(?=[/.-]|$)/.exec(url);
  let published = pick(["article:published_time", "datepublished", "citation_publication_date", "citation_online_date", "dc.date.issued", "dcterms.issued", "dcterms.created", "parsely-pub-date", "sailthru.date", "pubdate", "publishdate", "publish-date", "dc.date", "date"]) ?? data("datePublished") ?? (inAddress ? isoDay(inAddress.slice(1, 4).join("-")) : undefined);
  const updated = pick(["article:modified_time", "datemodified", "og:updated_time", "last-modified", "dcterms.modified"]) ?? data("dateModified");
  if (!published) {
    const near = text.slice(0, 1200), written = /\b\d{1,2}[./]\d{1,2}[./]20\d{2}\b|\b\d{1,2}\.? \p{L}{3,9}\.?,? 20\d{2}\b|\b\p{L}{3,9}\.? \d{1,2}(?:st|nd|rd|th)?,? 20\d{2}\b/gu;
    for (const [value] of near.matchAll(written)) { published = isoDay(value); if (published) break; }
  }
  // An encyclopedia article's first day says nothing about how old its text is.
  if (/^https?:\/\/[^/]*wikipedia\.org\//.test(url)) return updated ? { updated } : {};
  return { ...(published ? { published } : {}), ...(updated && updated !== published && (!published || updated > published) ? { updated } : {}) };
}
/** Readable text from HTML: drops scripts, menus and markup, keeps paragraph breaks and table cells apart. */
export function htmlToText(html: string, url = ""): Omit<ReadPage, "url"> {
  const title = decodeEntities(/<title[^>]*>([\s\S]*?)<\/title>/i.exec(html)?.[1] ?? "").replace(/<[^>]+>/g, " ").replace(/\s+/g, " ").trim();
  const strip = (part: string) => decodeEntities(part
    .replace(/<!--[\s\S]*?-->/g, " ")
    .replace(/<(script|style|noscript|svg|nav|footer|aside|iframe|template|select|button|dialog)\b[\s\S]*?<\/\1>/gi, " ")
    .replace(/<header\b[\s\S]*?<\/header>/gi, block => /<h1\b/i.test(block) ? block : " ")
    .replace(/<\/t[dh]>\s*(?=<t[dh]\b)/gi, " | ")
    .replace(/<(h[1-6])\b[^>]*>/gi, "\n")
    .replace(/<\/(p|div|section|article|li|h[1-6]|tr|table|ul|ol|dt|dd|blockquote|pre|figcaption)>|<br\s*\/?>/gi, "\n")
    .replace(/<[^>]+>/g, " "))
    .split("\n").map(line => line.replace(/[\s\u200b\ufeff]+/g, " ").trim()).filter(line => line.length > 1).join("\n");
  const whole = strip(html.replace(/<head\b[\s\S]*?<\/head>/i, " "));
  // The article alone when it is clearly the page; a list of small cards is not.
  let main = "";
  for (const m of html.matchAll(/<(article|main)\b[^>]*>[\s\S]*?<\/\1>/gi)) { if (m[0].length < 1200) continue; const part = strip(m[0]); if (part.length > main.length) main = part; }
  const text = (main.length > 1200 && main.length > whole.length * 0.25 ? main : whole).slice(0, PAGE_LIMITS.textChars);
  const meta = metas(html), picture = meta.get("og:image:secure_url") ?? meta.get("og:image") ?? meta.get("twitter:image");
  let image: string | undefined; try { if (picture) { const u = new URL(picture, url || undefined); if (u.protocol === "https:" && u.href.length < 1000) image = u.href; } } catch {}
  const paywalled = /"isAccessibleForFree"\s*:\s*"?false/i.test(html);
  return { title: title || meta.get("og:title") || "", text, ...pageDates(html, url, text), ...(image ? { image } : {}), ...(paywalled ? { paywalled: true as const } : {}) };
}
/** Decodes a page in the character set it declares; Turkish pages are often not UTF-8. */
export function decodePage(bytes: Uint8Array, contentType = "") {
  const start = Buffer.from(bytes.subarray(0, 2048)).toString("latin1");
  const named = /charset=["']?([\w-]+)/i.exec(contentType)?.[1] ?? /<meta[^>]+charset=["']?([\w-]+)/i.exec(start)?.[1] ?? /encoding=["']([\w-]+)["']/i.exec(start)?.[1];
  if (bytes[0] === 0xef && bytes[1] === 0xbb || !named || /^utf-?8$/i.test(named)) {
    try { return new TextDecoder("utf-8", { fatal: !named }).decode(bytes); } catch { return new TextDecoder("windows-1254").decode(bytes); }
  }
  try { return new TextDecoder(/^iso-8859-9$|^latin5$/i.test(named) ? "windows-1254" : named).decode(bytes); } catch { return new TextDecoder("utf-8").decode(bytes); }
}
/** The text of a PDF, read by the same local reader that reads the user's own documents. */
export async function pdfText(bytes: Uint8Array, signal: AbortSignal): Promise<string> {
  const python = join(process.env.DSH_HOME ?? join(homedir(), ".dsh"), "runtimes", "pipecat", process.platform === "win32" ? "Scripts/python.exe" : "bin/python");
  const script = [new URL("../voice/knowledge_extract.py", import.meta.url), new URL("../../voice/knowledge_extract.py", import.meta.url)].map(u => fileURLToPath(u)).find(existsSync);
  if (!script || !existsSync(python)) throw new PageError("not-text", "PDF reading is not installed on this PC");
  const folder = await mkdtemp(join(tmpdir(), "hub-research-pdf-"));
  try {
    const path = join(folder, "page.pdf"); await writeFile(path, bytes);
    return await new Promise<string>((resolve, reject) => execFile(python, ["-u", script, path, "--full"], { cwd: dirname(script), windowsHide: true, timeout: PAGE_LIMITS.pdfMs, signal, maxBuffer: 20_000_000, encoding: "utf8", env: { ...voiceRuntimeEnvironment(process.env), HF_HUB_OFFLINE: "1", PYTHONIOENCODING: "utf-8" } as NodeJS.ProcessEnv },
      (error, stdout) => error ? reject(signal.aborted ? signal.reason : new PageError("not-text", "the PDF could not be read")) : resolve(String(stdout).slice(0, PAGE_LIMITS.textChars))));
  } finally { await rm(folder, { recursive: true, force: true }).catch(() => {}); }
}
/** A page that only asks for a human check, whatever its status code says. */
export const isRobotCheck = (text: string) => text.length < 6000 && ROBOT_CHECK.test(text.slice(0, 3000));

/** Fetches one public page, following at most four redirects, each checked by `allow`. */
export async function readPage(url: string, signal: AbortSignal, fetcher: typeof fetch, allow: (url: string) => string, pdf: typeof pdfText = pdfText): Promise<ReadPage> {
  let current = allow(url);
  const get = guarded(fetcher);
  for (let hop = 0; hop < 5; hop++) {
    const response = await get(current, { headers: { "user-agent": UA, accept: "text/html,application/xhtml+xml,application/pdf;q=0.9,text/plain;q=0.9,*/*;q=0.5", "accept-language": "en,tr;q=0.8" }, redirect: "manual", signal: AbortSignal.any([signal, AbortSignal.timeout(PAGE_LIMITS.pageMs)]) });
    const drop = () => response.body?.cancel().catch(() => {});
    const next = response.headers.get("location");
    if (response.status >= 300 && response.status < 400 && next) { await drop(); current = allow(new URL(next, current).href); continue; }
    if (!response.ok) { await drop(); throw new PageError([401, 403, 429, 451, 503].includes(response.status) ? "refused" : [404, 410].includes(response.status) ? "missing" : "failed", "HTTP " + response.status); }
    const type = response.headers.get("content-type") ?? "", isPdf = /application\/pdf/i.test(type) || /octet-stream/i.test(type) && /\.pdf($|\?)/i.test(current);
    if (!isPdf && !/text\/html|xhtml|text\/plain|text\/markdown|^$/i.test(type)) { await drop(); throw new PageError("not-text", "not a web page"); }
    const limit = isPdf ? PAGE_LIMITS.pdfBytes : PAGE_LIMITS.htmlBytes, chunks: Uint8Array[] = []; let size = 0, cut = false;
    for await (const chunk of response.body as any as AsyncIterable<Uint8Array>) { size += chunk.length; if (size > limit) { cut = true; break; } chunks.push(chunk); }
    await drop();
    const bytes = Buffer.concat(chunks);
    if (isPdf) {
      if (cut) throw new PageError("not-text", "the PDF is too large");
      const text = await pdf(bytes, signal);
      return { url: current, title: text.split("\n").find(line => /\p{L}{3}/u.test(line) && line.length > 8 && !/^\[|^page \d+$/i.test(line.trim()))?.trim().slice(0, 160) ?? "", text, pdf: true, ...pageDates("", current, text) };
    }
    const raw = decodePage(bytes, type);
    if (/text\/(plain|markdown)/i.test(type)) return { url: current, title: "", text: raw.slice(0, PAGE_LIMITS.textChars), ...pageDates("", current, raw.slice(0, 2000)) };
    // Pages that forward with a tag instead of a redirect.
    const forward = raw.length < 4000 ? /<meta[^>]+http-equiv=["']?refresh["']?[^>]+url=([^"'>\s]+)/i.exec(raw)?.[1] : undefined;
    if (forward) { current = allow(new URL(decodeEntities(forward), current).href); continue; }
    const page = { url: current, ...htmlToText(raw, current) };
    if (isRobotCheck(page.title + "\n" + page.text)) throw new PageError("refused", "asks for a human check");
    return page;
  }
  throw new PageError("failed", "too many redirects");
}
/** The Internet Archive's newest copy of a page, when it has one. */
export async function archivedPage(url: string, signal: AbortSignal, fetcher: typeof fetch, allow: (url: string) => string): Promise<ReadPage | undefined> {
  const response = await fetcher("https://archive.org/wayback/available?url=" + encodeURIComponent(url), { headers: { "user-agent": "HUB-research/1.0 (personal assistant)" }, signal: AbortSignal.any([signal, AbortSignal.timeout(6000)]) });
  if (!response.ok) { await response.body?.cancel().catch(() => {}); return undefined; }
  const copy = (await response.json() as any)?.archived_snapshots?.closest, stamp = isoDay(String(copy?.timestamp ?? "").slice(0, 8));
  if (copy?.available !== true || typeof copy.url !== "string" || !stamp) return undefined;
  const page = await readPage(copy.url.replace(/^http:/, "https:"), signal, fetcher, allow);
  return page.text.length < 400 ? undefined : { ...page, archived: stamp };
}
/** Whether an address really serves a picture the phone can load. */
export async function servesPicture(url: string, signal: AbortSignal, fetcher: typeof fetch = fetch): Promise<boolean> {
  if (!/^https:\/\//.test(url)) return false;
  try {
    const get = guarded(fetcher), init: RequestInit = { headers: { "user-agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15", accept: "image/*" }, redirect: "manual", signal: AbortSignal.any([signal, AbortSignal.timeout(4000)]) };
    let current = url, r = await get(current, init);
    for (let hop = 0; hop < 3 && r.status >= 300 && r.status < 400 && r.headers.get("location"); hop++) {
      await r.body?.cancel().catch(() => {});
      current = new URL(r.headers.get("location")!, current).href;
      if (!current.startsWith("https://")) return false;
      r = await get(current, init);
    }
    const size = Number(r.headers.get("content-length") ?? NaN), good = r.ok && /^image\/(jpeg|jpg|png|webp|gif|avif|heic)/i.test(r.headers.get("content-type") ?? "") && !(size < 2500);
    await r.body?.cancel().catch(() => {});
    return good;
  } catch { signal.throwIfAborted(); return false; }
}
