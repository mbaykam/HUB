/**
 * Things the assistant found, as cards on the iPhone: products to buy, places
 * to go, films to watch. The tool only checks and returns; the app reads the
 * cards from the conversation. In a voice call they are the way to show a list
 * without reading it aloud.
 */
import { externalWebUrl } from "./camofox.ts";

export const RESULTS_TOOL = "hub_show_results", RESULTS_KIND = "hub-results";

export interface ResultCard { name: string; url: string; site: string; image?: string; price?: string; before?: string; seller?: string; note?: string; tag?: string }
export interface ResultCards { items: ResultCard[]; left: string[] }

const line = (value: unknown, max: number) => typeof value === "string" ? value.replace(/\s+/g, " ").trim().slice(0, max) : "";
const link = (value: unknown) => { try { return externalWebUrl(String(value ?? "")).toString(); } catch { return undefined; } };

export function parseResults(args: any): ResultCards {
  if (!Array.isArray(args?.items) || !args.items.length) throw new Error("Give at least one item.");
  const items: ResultCard[] = [], left: string[] = [], seen = new Set<string>();
  for (const item of args.items.slice(0, 10)) {
    const name = line(item?.name, 90), url = link(item?.url);
    if (!name) throw new Error("Each item needs a name.");
    if (!url) { left.push(`${name}: no working web link`); continue; }
    if (seen.has(url)) { left.push(`${name}: same page as another item`); continue; }
    seen.add(url);
    const image = link(item?.image), card: ResultCard = { name, url, site: new URL(url).hostname.replace(/^www\./, "") };
    if (image?.startsWith("https:")) card.image = image;
    for (const [key, max] of [["price", 30], ["before", 30], ["seller", 40], ["note", 110], ["tag", 24]] as const) { const text = line(item?.[key], max); if (text) card[key] = text; }
    // A crossed-out price without a price of today says nothing.
    if (!card.price) delete card.before;
    items.push(card);
  }
  if (!items.length) throw new Error("No item has a web link. Give each the page it was found on, from hub_web_research, web_fetch or hub_web_search.");
  return { items, left };
}

export const RESULTS_DESCRIPTION = "Show things you found as cards the user swipes through on their iPhone: picture, name, price, shop and a button that opens the page. Use it whenever you recommend or compare two or more things to buy, book, visit, watch or pick, instead of a list in text. Read each item's own page first (hub_web_research with pictures true, or web_fetch): url is that page, not a search page, and price is what it says now. Best one first, usually 3 to 5. Leave out what you do not know; never guess a price or a picture.";

export const RESULTS_PARAMETERS = {
  type: "object",
  properties: {
    items: { type: "array", minItems: 1, maxItems: 10, items: { type: "object", properties: {
      name: { type: "string" },
      url: { type: "string", description: "The item's own page." },
      image: { type: "string", description: "Picture link from hub_web_research or hub_image_search." },
      price: { type: "string", description: "With its currency, e.g. £64." },
      before: { type: "string", description: "Only the earlier price that the page itself shows." },
      seller: { type: "string", description: "Shop or publisher." },
      note: { type: "string", description: "The one thing that matters, a few words, in the user's language." },
      tag: { type: "string", description: "Two words at most, e.g. Best buy, Cheapest." },
    }, required: ["name", "url"], additionalProperties: false } },
  },
  required: ["items"],
  additionalProperties: false,
} as const;

export const resultsPresentation = (value: ResultCards) => ({ kind: RESULTS_KIND, items: value.items });

export function resultsAnswer(value: ResultCards, inVoiceCall: boolean) {
  const count = value.items.length === 1 ? "One card is" : `${value.items.length} cards are`;
  return `${count} on the user's iPhone.${value.left.length ? ` Left out: ${value.left.join("; ")}.` : ""} ` + (inVoiceCall
    ? "They see the cards, so do not read them out. Say one or two short sentences: which one you would take and why. Give the others only when they ask."
    : "Do not list them again. Write one or two sentences: which one you would take and why, and anything they should know before choosing.");
}
