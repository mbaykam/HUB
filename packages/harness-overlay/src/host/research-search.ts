// Finds candidate pages for a question. Search sites that ask for a human
// check are left alone for a while, never worked around, and result lists that
// have nothing to do with the query (which is what several engines now send to
// programs) are thrown away instead of being passed on as findings.

export interface SearchHit { title: string; url: string; snippet: string; published?: string }
export interface SearchAnswer { engine: string; results: SearchHit[] }
export type Freshness = "day" | "week" | "month" | "year" | "any";
export type SourceKind = "official" | "study" | "news" | "reference" | "forum" | "social";

const BROWSER_UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Safari/537.36";
const HONEST_UA = "HUB-research/1.0 (personal assistant)";
const NAMED: Record<string, string> = { amp: "&", quot: "\"", apos: "'", lt: "<", gt: ">", nbsp: " ", hellip: "…", ndash: "–", mdash: "—", lsquo: "‘", rsquo: "’", ldquo: "“", rdquo: "”", laquo: "«", raquo: "»", bull: "•", middot: "·", euro: "€", pound: "£", deg: "°", copy: "©", reg: "®", trade: "™", times: "×", frac12: "½", plusmn: "±", micro: "µ", sup2: "²", sup3: "³", szlig: "ß", aelig: "æ", oslash: "ø", aring: "å", ccedil: "ç", ntilde: "ñ", inodot: "ı", scedil: "ş", gbreve: "ğ", shy: "", zwnj: "", rlm: "", lrm: "" };
const ACCENTS: Record<string, string> = { uml: "\u0308", acute: "\u0301", grave: "\u0300", circ: "\u0302", tilde: "\u0303" };
/** HTML character references, including the accented letters many Turkish pages use. */
export function decodeEntities(text: string) {
  return text.replace(/&(#x?[0-9a-f]+|[a-z][a-z0-9]{1,11});/gi, (whole, key: string) => {
    if (key[0] === "#") { const code = /^#x/i.test(key) ? parseInt(key.slice(2), 16) : Number(key.slice(1)); return code > 0 && code <= 0x10ffff ? String.fromCodePoint(code) : ""; }
    const exact = NAMED[key] ?? NAMED[key.toLowerCase()];
    if (exact !== undefined) return key[0] !== key[0]!.toLowerCase() && /^\p{Ll}$/u.test(exact) ? exact.toUpperCase() : exact;
    const accent = /^([a-z])(uml|acute|grave|circ|tilde)$/i.exec(key);
    return accent ? (accent[1]! + ACCENTS[accent[2]!.toLowerCase()]!).normalize("NFC") : whole;
  });
}
const plain = (html: string) => decodeEntities(html.replace(/<!\[CDATA\[|\]\]>/g, "").replace(/<[^>]+>/g, "")).replace(/\s+/g, " ").trim();

/** Words compared without case, accents or most endings, so "ücreti" meets "ücret" and "rates" meets "rate". */
export const foldText = (text: string) => text.toLocaleLowerCase("tr").normalize("NFKD").replace(/\p{M}+/gu, "").replace(/ı/g, "i");
const STOP = new Set("the and for are was were what when where which who how why does did has have had with from that this these those than then into about over under between their there they will would can could should not but its it's one all any more most some such only also very much many our your you his her him she per via ile ve veya icin bir bu su o ne nasil neden hangi kac kadar olan olarak daha en cok gibi ise de da mi mu her sonra once var yok oldu olur".split(" "));
export function stems(text: string) {
  const out: string[] = [];
  for (const word of foldText(text).match(/[\p{L}\p{N}]+(?:[.,]\d+)*/gu) ?? []) {
    if (STOP.has(word)) continue;
    if (/\d/.test(word)) { out.push(word.replace(/[.,]/g, "")); continue; }
    if (word.length < 3) continue;
    out.push(word.length <= 4 ? word : word.slice(0, Math.max(4, Math.min(7, Math.ceil(word.length * 0.7)))));
  }
  return out;
}
/** How much of the query a result's own words cover, 0 to 1. */
export function coverage(query: string, text: string) {
  const wanted = [...new Set(stems(query))];
  if (!wanted.length) return 1;
  const have = new Set(stems(text)), all = [...have];
  return wanted.filter(w => have.has(w) || w.length >= 4 && !/^\d+$/.test(w) && all.some(h => h.startsWith(w) || w.startsWith(h) && h.length >= 4)).length / wanted.length;
}
/** Keeps results that are about the query. When most of a list is not, the
 * whole list is a stand-in the site shows to programs, so nothing is kept. */
export function relevantHits(query: string, hits: SearchHit[]) {
  const wanted = new Set(stems(query)).size, need = wanted <= 2 ? 0.5 : Math.max(0.3, 1.9 / wanted);
  const good = hits.filter(h => { let address = ""; try { address = decodeURIComponent(h.url).replace(/[^\p{L}\p{N}]+/gu, " "); } catch {} return coverage(query, `${h.title} ${h.snippet} ${address}`) >= need; });
  return good.length * 5 >= hits.length * 2 ? good : [];
}

const MONTHS = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"];
const AYLAR = ["oca", "sub", "mar", "nis", "may", "haz", "tem", "agu", "eyl", "eki", "kas", "ara"];
/** A calendar day from the many ways pages write dates; undefined when it is not a plausible date. */
export function isoDay(value: unknown, now = Date.now()): string | undefined {
  if (typeof value !== "string") return undefined;
  const text = foldText(value.trim()).slice(0, 60);
  let day: string | undefined;
  const make = (y: number, m: number, d: number) => { const t = Date.UTC(y, m - 1, d); return m >= 1 && m <= 12 && new Date(t).getUTCDate() === d ? new Date(t).toISOString().slice(0, 10) : undefined; };
  const month = (name: string) => { const short = name.slice(0, 3), i = MONTHS.indexOf(short); return (i >= 0 ? i : AYLAR.indexOf(short)) + 1; };
  let m: RegExpExecArray | null;
  if ((m = /^(\d+) (minute|min|hour|day|week|month|year)s? ago/.exec(text))) day = new Date(now - Number(m[1]) * ({ minute: 6e4, min: 6e4, hour: 36e5, day: 864e5, week: 6048e5, month: 2592e6, year: 31536e6 } as Record<string, number>)[m[2]!]!).toISOString().slice(0, 10);
  else if ((m = /(\d{4})[-/](\d{1,2})[-/](\d{1,2})/.exec(text))) day = make(+m[1]!, +m[2]!, +m[3]!);
  else if ((m = /\b(\d{1,2})[./](\d{1,2})[./](\d{4})\b/.exec(text))) day = make(+m[3]!, +m[2]!, +m[1]!);
  else if ((m = /\b(\d{1,2})\.? ([a-z]{3,9})\.?,? (\d{4})\b/.exec(text))) day = make(+m[3]!, month(m[2]!), +m[1]!);
  else if ((m = /\b([a-z]{3,9})\.? (\d{1,2})(?:st|nd|rd|th)?,? (\d{4})\b/.exec(text))) day = make(+m[3]!, month(m[1]!), +m[2]!);
  else if ((m = /^(\d{4})(\d{2})(\d{2})(?:t|$)/.exec(text))) day = make(+m[1]!, +m[2]!, +m[3]!);
  return day && day >= "1990-01-01" && Date.parse(day) <= now + 2 * 864e5 ? day : undefined;
}

const TWO_PART = /^(co|com|org|net|gov|edu|ac|gen|bel|av|k12|web|info|or|ne|go)$/;
/** The publisher behind an address: pages of one publisher count as one voice. */
export function publisher(url: string) {
  let host: string; try { host = new URL(url).hostname.toLowerCase().replace(/^www\./, ""); } catch { return ""; }
  const parts = host.split("."), last = parts.length;
  if (last <= 2) return host;
  if (host.endsWith(".europa.eu") || /\.(github\.io|blogspot\.com|wordpress\.com|substack\.com|medium\.com|gitbook\.io|web\.app|vercel\.app|netlify\.app)$/.test(host)) return parts.slice(-3).join(".");
  return parts.slice(parts[last - 1]!.length === 2 && TWO_PART.test(parts[last - 2]!) ? -3 : -2).join(".");
}
const STUDY = /(^|\.)(nih\.gov|nature\.com|science\.org|sciencedirect\.com|springer\.com|wiley\.com|thelancet\.com|nejm\.org|bmj\.com|jamanetwork\.com|ahajournals\.org|cochranelibrary\.com|arxiv\.org|biorxiv\.org|medrxiv\.org|plos\.org|frontiersin\.org|mdpi\.com|copernicus\.org|acm\.org|ieee\.org|oup\.com|cambridge\.org|tandfonline\.com|sagepub\.com|pnas\.org|cell\.com|europepmc\.org|doi\.org|dergipark\.org\.tr|ssrn\.com|jstor\.org)$/;
const OFFICIAL = /(\.|^)(gov|gob|gouv|mil|int|edu)(\.[a-z]{2})?$|\.(ac|go)\.[a-z]{2}$|(^|\.)(europa\.eu|un\.org|oecd\.org|worldbank\.org|imf\.org|iea\.org|ietf\.org|rfc-editor\.org|w3\.org|iso\.org|whatwg\.org|ipcc\.ch|heart\.org|esa\.int|bis\.org|sqlite\.org|postgresql\.org|python\.org|kernel\.org|gov\.uk|admin\.ch|canada\.ca|bund\.de)$/;
const NEWS = /(^|\.)(reuters\.com|apnews\.com|bbc\.(com|co\.uk)|theguardian\.com|nytimes\.com|ft\.com|bloomberg\.com|wsj\.com|economist\.com|washingtonpost\.com|npr\.org|politico\.(com|eu)|euronews\.com|dw\.com|france24\.com|aljazeera\.com|cnbc\.com|cnn\.com|nbcnews\.com|abcnews\.go\.com|cbsnews\.com|aa\.com\.tr|trthaber\.com|ntv\.com\.tr|haberturk\.com|hurriyet\.com\.tr|milliyet\.com\.tr|cumhuriyet\.com\.tr|sozcu\.com\.tr|bloomberght\.com|dunya\.com|ekonomim\.com|t24\.com\.tr|diken\.com\.tr|bianet\.org|evrensel\.net|birgun\.net|arstechnica\.com|theverge\.com|techcrunch\.com|wired\.com|space\.com)$/;
const REFERENCE = /(^|\.)(wikipedia\.org|britannica\.com|mayoclinic\.org|clevelandclinic\.org|nhs\.uk|tdk\.gov\.tr|developer\.mozilla\.org)$/;
const FORUM = /(^|\.)(reddit\.com|stackoverflow\.com|stackexchange\.com|superuser\.com|serverfault\.com|news\.ycombinator\.com|eksisozluk\.com|donanimhaber\.com|technopat\.net|tripadvisor\.[a-z.]+|quora\.com|sikayetvar\.com)$/;
// Little readable text of their own, or only links to other people's.
const SOCIAL = /(^|\.)(tiktok\.com|instagram\.com|facebook\.com|pinterest\.[a-z.]+|twitter\.com|x\.com|threads\.(net|com)|youtube\.com|youtu\.be|vimeo\.com|dailymotion\.com|linkedin\.com|scribd\.com|slideshare\.net|coursehero\.com|studocu\.com|chegg\.com)$/;
export function sourceKind(url: string): SourceKind | undefined {
  let host: string; try { host = new URL(url).hostname.toLowerCase().replace(/^www\./, ""); } catch { return undefined; }
  return SOCIAL.test(host) ? "social" : STUDY.test(host) ? "study" : REFERENCE.test(host) ? "reference" : OFFICIAL.test(host) ? "official" : NEWS.test(host) ? "news" : FORUM.test(host) ? "forum" : undefined;
}
export const KIND_WEIGHT: Record<SourceKind, number> = { official: 0.3, study: 0.3, news: 0.12, reference: 0.12, forum: -0.12, social: -0.6 };
export const FRESH_DAYS: Record<Exclude<Freshness, "any">, number> = { day: 2, week: 9, month: 35, year: 380 };

/** Sites that asked for a human check or refused, and until when they are left alone. */
const resting = new Map<string, number>();
export const restSite = (name: string, minutes: number) => { resting.set(name, Date.now() + minutes * 60_000); if (resting.size > 300) resting.delete(resting.keys().next().value!); };
export const isResting = (name: string) => (resting.get(name) ?? 0) > Date.now();
export const wakeSites = () => resting.clear();
export const ROBOT_CHECK = /unusual traffic|not a robot|\bcaptcha\b|recaptcha|our systems have detected|press (and|&) hold|verify (that )?you are (a )?human|confirm (that )?you.re (a )?human|complete the following challenge|challenge-form|checking your browser|enable javascript and cookies to continue|robot olmad|request is being verified|verifying your request|isteğiniz doğrulanıyor/i;

const isTurkish = (text: string) => /[ğışİĞŞ]/.test(text);
async function text(url: string, signal: AbortSignal, fetcher: typeof fetch, headers: Record<string, string>, limit = 10_000) {
  const r = await fetcher(url, { headers, signal: AbortSignal.any([signal, AbortSignal.timeout(limit)]), redirect: "follow" });
  if (!r.ok || r.status === 202) { await r.body?.cancel().catch(() => {}); throw Object.assign(Error("HTTP " + r.status), { status: r.status }); }
  return r.text();
}

export function parseDuckDuckGo(html: string): SearchHit[] {
  return [...html.matchAll(/<a[^>]+class="result__a"[^>]+href="([^"]+)"[^>]*>([\s\S]*?)<\/a>(?:(?!class="result__a")[\s\S])*?(?:class="result__snippet"[^>]*>([\s\S]*?)<\/a>)?/g)].map(m => {
    let url = decodeEntities(m[1]!); const target = /[?&]uddg=([^&]+)/.exec(url); if (target) try { url = decodeURIComponent(target[1]!); } catch {}
    if (url.startsWith("//")) url = "https:" + url;
    return { title: plain(m[2]!), url, snippet: plain(m[3] ?? "") };
  }).filter(r => /^https?:\/\//.test(r.url) && !/duckduckgo\.com\/y\.js/.test(r.url)).slice(0, 10);
}
/** Bing wraps result links as bing.com/ck/a?...&u=a1<base64url target>; return the real page. */
export function bingTarget(url: string) {
  try {
    const u = new URL(url); if (!/(^|\.)bing\.com$/.test(u.hostname)) return url;
    if (u.pathname.startsWith("/news/apiclick")) return u.searchParams.get("url") ?? url;
    if (!u.pathname.startsWith("/ck/")) return url;
    const value = u.searchParams.get("u"); if (!value?.startsWith("a1")) return url;
    const target = Buffer.from(value.slice(2).replace(/-/g, "+").replace(/_/g, "/"), "base64").toString("utf8");
    return /^https?:\/\//.test(target) ? target : url;
  } catch { return url; }
}
export function parseBing(html: string): SearchHit[] {
  return [...html.matchAll(/<li class="b_algo"[\s\S]*?<h2[^>]*><a[^>]+href="([^"]+)"[^>]*>([\s\S]*?)<\/a><\/h2>([\s\S]*?)<\/li>/g)].map(m => {
    const snippet = plain(/<p[^>]*>([\s\S]*?)<\/p>/.exec(m[3]!)?.[1] ?? "").slice(0, 400), dated = /^(.{5,20}?) · /.exec(snippet), published = isoDay(dated?.[1]);
    return { title: plain(m[2]!), url: bingTarget(decodeEntities(m[1]!)), snippet: published ? snippet.slice(dated![0].length) : snippet, ...(published ? { published } : {}) };
  }).filter(r => /^https?:\/\//.test(r.url)).slice(0, 10);
}
export function parseNewsFeed(xml: string): SearchHit[] {
  const field = (item: string, name: string) => new RegExp(`<${name}[^>]*>([\\s\\S]*?)</${name}>`, "i").exec(item)?.[1] ?? "";
  return [...xml.matchAll(/<item>([\s\S]*?)<\/item>/g)].map(m => {
    const at = Date.parse(plain(field(m[1]!, "pubDate")));
    return { title: plain(plain(field(m[1]!, "title"))), url: bingTarget(decodeEntities(plain(field(m[1]!, "link")))), snippet: plain(plain(field(m[1]!, "description"))).slice(0, 300), ...(Number.isFinite(at) ? { published: new Date(at).toISOString().slice(0, 10) } : {}) };
  }).filter(r => /^https?:\/\//.test(r.url)).slice(0, 12);
}

/** One plain request per engine at most; an engine that asks for a human check rests for half an hour. */
export async function plainSearch(query: string, signal: AbortSignal, fetcher: typeof fetch = fetch): Promise<SearchAnswer> {
  const headers = { "user-agent": BROWSER_UA, "accept-language": isTurkish(query) ? "tr-TR,tr;q=0.9,en;q=0.7" : "en-US,en;q=0.8,tr;q=0.6" };
  const tried: string[] = [];
  const engines: [string, string, (html: string) => SearchHit[]][] = [
    ["DuckDuckGo", "https://html.duckduckgo.com/html/?q=", parseDuckDuckGo],
    ["Bing", `https://www.bing.com/search?${isTurkish(query) ? "mkt=tr-TR" : "setlang=en"}&q=`, parseBing],
  ];
  for (const [engine, address, parse] of engines) {
    if (isResting(engine)) { tried.push(engine + " (asked for a human check earlier)"); continue; }
    try {
      const html = await text(address + encodeURIComponent(query), signal, fetcher, headers), found = parse(html);
      if (!found.length && ROBOT_CHECK.test(plain(html.slice(0, 60_000)))) { restSite(engine, 30); tried.push(engine + " (human check)"); continue; }
      const results = relevantHits(query, found);
      if (results.length) return { engine, results };
      // A full list about something else means this site does not serve programs.
      if (found.length >= 4) restSite(engine, 5);
      tried.push(engine + (found.length ? " (results not about the question)" : " (no results)"));
    } catch (error: any) {
      signal.throwIfAborted();
      if ([202, 403, 429].includes(error?.status)) restSite(engine, 30);
      tried.push(engine + " (" + String(error?.message ?? error).slice(0, 40) + ")");
    }
  }
  throw Error("No usable results without a browser: " + tried.join(", "));
}
/** Bing's public news feed: direct links with their publication time. */
export async function newsSearch(query: string, signal: AbortSignal, fetcher: typeof fetch = fetch): Promise<SearchAnswer> {
  if (isResting("Bing News")) return { engine: "Bing News", results: [] };
  try { return { engine: "Bing News", results: relevantHits(query, parseNewsFeed(await text("https://www.bing.com/news/search?format=rss&" + (isTurkish(query) ? "mkt=tr-TR&setlang=tr&" : "") + "q=" + encodeURIComponent(query), signal, fetcher, { "user-agent": HONEST_UA }, 7000))) }; }
  catch (error: any) { signal.throwIfAborted(); if ([403, 429].includes(error?.status)) restSite("Bing News", 30); return { engine: "Bing News", results: [] }; }
}
/** Wikipedia's search, in the question's language. */
export async function encyclopediaSearch(query: string, signal: AbortSignal, fetcher: typeof fetch = fetch): Promise<SearchAnswer> {
  const lang = isTurkish(query) ? "tr" : "en";
  try {
    const value = JSON.parse(await text(`https://${lang}.wikipedia.org/w/api.php?action=query&format=json&list=search&srlimit=4&srsearch=${encodeURIComponent(query)}`, signal, fetcher, { "user-agent": HONEST_UA }, 6000));
    const results = (value?.query?.search ?? []).map((p: any) => ({ title: String(p.title), url: `https://${lang}.wikipedia.org/wiki/${encodeURIComponent(String(p.title).replace(/ /g, "_"))}`, snippet: plain(String(p.snippet ?? "")) }));
    return { engine: "Wikipedia", results: results.filter((r: SearchHit) => coverage(query, r.title + " " + r.snippet) >= 0.5).slice(0, 2) };
  } catch { signal.throwIfAborted(); return { engine: "Wikipedia", results: [] }; }
}
/** Europe PMC: health and life-science papers whose full text is open. */
export async function paperSearch(query: string, signal: AbortSignal, fetcher: typeof fetch = fetch): Promise<SearchAnswer> {
  try {
    const value = JSON.parse(await text(`https://www.ebi.ac.uk/europepmc/webservices/rest/search?format=json&pageSize=8&query=${encodeURIComponent(query + " OPEN_ACCESS:y")}`, signal, fetcher, { "user-agent": HONEST_UA }, 7000));
    const results = (value?.resultList?.result ?? []).filter((p: any) => /^PMC\d+$/.test(p.pmcid ?? "")).map((p: any) => ({ title: plain(String(p.title ?? "")), url: `https://pmc.ncbi.nlm.nih.gov/articles/${p.pmcid}/`, snippet: `${p.journalTitle ?? ""} ${p.pubYear ?? ""}, cited ${p.citedByCount ?? 0} times`, ...(isoDay(p.firstPublicationDate) ? { published: isoDay(p.firstPublicationDate)! } : {}) }));
    return { engine: "Europe PMC", results: results.filter((r: SearchHit) => coverage(query, r.title) >= 0.6).slice(0, 4) };
  } catch { signal.throwIfAborted(); return { engine: "Europe PMC", results: [] }; }
}

/** Runs in the results page: title, link and the text shown under each result. */
export const GOOGLE_RESULTS_SCRIPT = `(()=>{const out=[];for(const h of document.querySelectorAll('a h3')){const a=h.closest('a');if(!a||!a.href)continue;let box=a;for(let i=0;i<7&&box.parentElement&&box.innerText.length<h.innerText.length+140;i++){if(box.parentElement.querySelectorAll('a h3').length>1)break;box=box.parentElement;}out.push({title:h.innerText,url:a.href,cite:(a.querySelector('cite')||{}).innerText||'',text:box.innerText.slice(0,700)});if(out.length>=12)break;}return {results:out,page:out.length?'':((document.body&&document.body.innerText)||'').slice(0,1500),ready:document.readyState};})()`;
export function googleAddress(query: string, freshness: Freshness = "any") {
  const span = ({ day: "d", week: "w", month: "m", year: "y", any: "" } as const)[freshness];
  return "https://www.google.com/search?hl=en&num=10&q=" + encodeURIComponent(query) + (span ? "&tbs=qdr:" + span : "");
}
/** Google's results as read by GOOGLE_RESULTS_SCRIPT, without its own pages and video sites. */
export function parseGoogleResults(items: unknown): (SearchHit & { shownAs?: string })[] {
  const seen = new Set<string>(), out: (SearchHit & { shownAs?: string })[] = [];
  for (const item of Array.isArray(items) ? items : []) {
    const title = plain(String(item?.title ?? "")).slice(0, 200), url = String(item?.url ?? ""), cite = String(item?.cite ?? "");
    let link: URL; try { link = new URL(url); } catch { continue; }
    const redirect = isGoogleRedirect(url);
    if (!title || seen.has(url) || !/^https?:$/.test(link.protocol) || !redirect && /(^|\.)google\.[a-z.]+$/.test(link.hostname)) continue;
    const shown = /^https?:\/\/[^\s›]+/.exec(cite)?.[0] ?? (redirect ? undefined : url);
    if (shown && sourceKind(shown) === "social") continue;
    seen.add(url);
    const lines = String(item?.text ?? "").split("\n").map(line => line.trim()).filter(line => line && line !== title && line !== "·" && line !== cite && !/^(Translate this page|Highly cited|Cached|Read more)$/i.test(line) && !/^https?:\/\//.test(line));
    let snippet = lines.filter(line => line.length > 40).join(" ").replace(/\s+/g, " ");
    const dated = /^(.{4,24}?) — /.exec(snippet), published = isoDay(dated?.[1]);
    if (published) snippet = snippet.slice(dated![0].length);
    out.push({ title, url, snippet: snippet.slice(0, 320), ...(published ? { published } : {}), ...(shown ? { shownAs: shown } : {}) });
  }
  return out;
}
export const isGoogleRedirect = (url: string) => /^https:\/\/www\.google\.com\/(goto|url)\?/.test(url);
