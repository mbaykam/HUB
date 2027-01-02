/**
 * Ready-made visuals on the iPhone, beside the message they belong to: sizes
 * drawn to scale, steps, a timeline, a chart, a map with a route, the weather
 * and dates. The assistant gives the facts; HUB checks them, looks up places
 * and the weather, and the app draws them in its own look.
 */
import {externalWebUrl} from "./camofox.ts";
import {MapsService} from "./maps.ts";

export const VISUAL_TOOL = "hub_show_visual", VISUAL_KIND = "hub-visual";
export const VISUAL_TYPES = ["sizes", "steps", "timeline", "chart", "map", "weather", "dates"] as const;
export type VisualType = typeof VISUAL_TYPES[number];
type Item = Record<string, string | number | boolean>;
export interface Visual {type: VisualType; title: string; note?: string; approximate?: true; unit?: string; chart?: "bar" | "line"; mode?: "driving" | "walking" | "transit"; route?: true; fromHere?: true; source?: string; items: Item[]; left: string[]}

const SHAPES = ["box", "round", "cylinder", "cartridge", "person"], STATES = ["done", "now", "next"];
const line = (value: unknown, max: number) => typeof value === "string" ? value.replace(/\s+/g, " ").trim().slice(0, max) : "";
const link = (value: unknown) => { try { return externalWebUrl(String(value ?? "")).toString(); } catch { return undefined; } };
const number = (value: unknown, what: string, low: number, high: number) => {
  if (typeof value !== "number" || !Number.isFinite(value) || value < low || value > high) throw new Error(`${what} has to be a number between ${low} and ${high}.`);
  return value;
};
/** A day, or a day with its time, as it is on the user's clock. */
const DAY = /^\d{4}-\d{2}-\d{2}(?:T\d{2}:\d{2})?$/;
const moment = (value: unknown, what: string) => {
  const text = typeof value === "string" ? value.trim().slice(0, 16) : "";
  const at = new Date((text.length === 10 ? text + "T00:00" : text) + "Z");
  if (!DAY.test(text) || Number.isNaN(at.getTime()) || at.toISOString().slice(0, 10) !== text.slice(0, 10)) throw new Error(`${what} has to be a real day like 2027-01-31, or 2027-01-31T14:30.`);
  return text;
};

/** WMO weather codes as the phone's own symbols. */
export function weatherSymbol(code: number) {
  if (code === 0) return "sun.max.fill";
  if (code <= 2) return "cloud.sun.fill";
  if (code === 3) return "cloud.fill";
  if (code === 45 || code === 48) return "cloud.fog.fill";
  if (code >= 51 && code <= 57) return "cloud.drizzle.fill";
  if (code >= 71 && code <= 77 || code === 85 || code === 86) return "cloud.snow.fill";
  if (code >= 95) return "cloud.bolt.rain.fill";
  return "cloud.rain.fill";
}

export interface VisualPorts {maps: Pick<MapsService, "search">; fetcher: typeof fetch}

async function weather(place: string, days: number, ports: VisualPorts, signal: AbortSignal) {
  const [found] = await ports.maps.search(place, 1, signal);
  if (!found) throw new Error(`No place called ${place} was found for the weather.`);
  // A tenth of a degree is the town, not the street.
  const query = new URLSearchParams({latitude: found.lat.toFixed(1), longitude: found.lon.toFixed(1), current: "temperature_2m,weather_code", daily: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max", timezone: "auto", forecast_days: String(days)});
  const answer = await ports.fetcher("https://api.open-meteo.com/v1/forecast?" + query, {signal: AbortSignal.any([signal, AbortSignal.timeout(10_000)])});
  if (!answer.ok) throw new Error("The weather service did not answer. Say so, or look it up on the web.");
  const data: any = await answer.json(), daily = data.daily ?? {}, whole = (value: unknown) => typeof value === "number" && Number.isFinite(value) ? Math.round(value) : undefined;
  const items: Item[] = [];
  const now = whole(data.current?.temperature_2m);
  if (now !== undefined) items.push({name: found.name, value: now, symbol: weatherSymbol(Number(data.current.weather_code))});
  for (const [i, day] of (Array.isArray(daily.time) ? daily.time : []).entries()) {
    const high = whole(daily.temperature_2m_max?.[i]), low = whole(daily.temperature_2m_min?.[i]), rain = whole(daily.precipitation_probability_max?.[i]);
    if (DAY.test(day) && high !== undefined && low !== undefined) items.push({name: day, start: day, high, low, symbol: weatherSymbol(Number(daily.weather_code?.[i])), ...(rain === undefined ? {} : {rain})});
  }
  if (items.length < 2) throw new Error("The weather service gave no forecast for this place.");
  return items;
}

export async function makeVisual(args: any, ports: VisualPorts, signal: AbortSignal): Promise<Visual> {
  const type = args?.type as VisualType, title = line(args?.title, 80), left: string[] = [];
  if (!VISUAL_TYPES.includes(type)) throw new Error("type has to be one of: " + VISUAL_TYPES.join(", ") + ".");
  if (!title) throw new Error("Give a short title.");
  const base: Visual = {type, title, items: [], left}, note = line(args.note, 200), source = link(args.source);
  if (note) base.note = note;
  if (source) base.source = source;
  if (args.approximate === true) base.approximate = true;
  if (type === "weather") {
    const place = line(args.place, 120);
    if (!place) throw new Error("Give place, for example Ankara. Use hub_phone_context first when they mean here.");
    return {...base, source: "https://open-meteo.com/", items: await weather(place, Math.max(1, Math.min(7, Number(args.days) || 5)), ports, signal)};
  }
  const given: any[] = Array.isArray(args.items) ? args.items.slice(0, type === "chart" ? 60 : 14) : [];
  if (!given.length) throw new Error("Give at least one item.");
  const named = (item: any) => { const name = line(item?.name, 60); if (!name) throw new Error("Each item needs a name."); return name; };
  const extra = (item: any, out: Item, keys: [string, number][]) => { for (const [key, max] of keys) { const text = line(item?.[key], max); if (text) out[key] = text; } return out; };
  switch (type) {
    case "sizes": {
      const unit = line(args.unit, 8);
      if (!unit) throw new Error("Give unit, for example mm. All sizes use the same one.");
      if (given.length < 2) throw new Error("Give at least two things to compare.");
      base.unit = unit;
      for (const item of given.slice(0, 8)) {
        const name = named(item), out: Item = {name, width: number(item.width, `The width of ${name}`, 1e-6, 1e9), height: number(item.height, `The height of ${name}`, 1e-6, 1e9), shape: SHAPES.includes(item.shape) ? item.shape : "box"};
        if (out.shape === "cartridge") {
          // The case is the lower part; the bullet stands in it.
          out.part = number(item.part, `part, the length of the case of ${name},`, 1e-6, out.height as number);
          if (item.tip !== undefined) out.tip = number(item.tip, `tip, the diameter of the bullet of ${name},`, 1e-6, out.width as number);
        }
        base.items.push(extra(item, out, [["note", 80]]));
      }
      const tall = base.items.map(i => Math.max(i.height as number, i.width as number));
      if (Math.max(...tall) / Math.min(...tall) > 400) throw new Error("The sizes are too far apart to draw in one picture: the smallest would not be visible. Compare fewer, or say it in words.");
      return base;
    }
    case "steps": case "timeline":
      for (const item of given) {
        const out = extra(item, {name: named(item)}, [["note", 200], ["when", 40]]);
        if (STATES.includes(item.state)) out.state = item.state;
        if (type === "timeline" && !out.when) throw new Error(`Say when for "${out.name}".`);
        base.items.push(out);
      }
      return base;
    case "chart": {
      if (given.length < 2) throw new Error("A chart needs at least two values.");
      base.chart = args.chart === "line" ? "line" : "bar";
      const unit = line(args.unit, 12); if (unit) base.unit = unit;
      for (const item of given) { const name = named(item); base.items.push(extra(item, {name, value: number(item.value, `The value of ${name}`, -1e15, 1e15)}, [["series", 40]])); }
      if (new Set(base.items.map(i => i.series ?? "")).size > 4) throw new Error("At most four series fit in one chart.");
      const seen = new Set<string>();
      for (const i of base.items) { const key = `${i.series ?? ""}|${i.name}`; if (seen.has(key)) throw new Error(`"${i.name}" has two values${i.series ? ` in ${i.series}` : ""}.`); seen.add(key); }
      return base;
    }
    case "map": {
      if (["driving", "walking", "transit"].includes(args.mode)) base.mode = args.mode;
      for (const item of given) {
        const name = named(item), out = extra(item, {name}, [["note", 110], ["address", 160], ["hours", 80], ["phone", 30]]);
        if (item.lat !== undefined || item.lon !== undefined) { out.lat = number(item.lat, `lat of ${name}`, -90, 90); out.lon = number(item.lon, `lon of ${name}`, -180, 180); }
        else {
          const [found] = await ports.maps.search(line(item.address, 160) || name, 1, signal).catch(() => { signal.throwIfAborted(); return []; });
          if (!found) { left.push(name + ": not found on the map"); continue; }
          out.lat = found.lat; out.lon = found.lon; out.address ||= found.address.slice(0, 160);
        }
        if (item.rating !== undefined) out.rating = number(item.rating, `The rating of ${name}`, 0, 5);
        const image = link(item.image), url = link(item.url);
        if (image?.startsWith("https:")) out.image = image;
        if (url) out.url = url;
        if (item.via === true) out.via = true;
        base.items.push(out);
      }
      if (!base.items.some(i => !i.via)) throw new Error("None of the places was found on the map. Give their address, or lat and lon.");
      if (args.fromHere === true) base.fromHere = true;
      if (args.route === true && base.items.length + (base.fromHere ? 1 : 0) > 1) base.route = true;
      return base;
    }
    case "dates":
      for (const item of given) {
        const name = named(item), out = extra(item, {name, start: moment(item.start, `start of "${name}"`)}, [["place", 80], ["note", 110]]);
        if (item.end !== undefined) { out.end = moment(item.end, `end of "${name}"`); if (String(out.end) < String(out.start)) throw new Error(`"${name}" ends before it starts.`); }
        base.items.push(out);
      }
      base.items.sort((a, b) => String(a.start).localeCompare(String(b.start)));
      return base;
  }
  throw new Error("Unknown type.");
}

export const visualPresentation = ({left: _left, ...value}: Visual) => ({kind: VISUAL_KIND, ...value});
export function visualAnswer(value: Visual, inVoiceCall: boolean) {
  const facts = value.type === "weather" ? " What it shows: " + value.items.map(i => i.start ? `${i.start} ${i.low} to ${i.high} °C${i.rain === undefined ? "" : `, rain ${i.rain} %`}` : `now ${i.value} °C in ${i.name}`).join("; ") + "." : "";
  const route = value.route || value.fromHere ? " The phone works out distance and time by itself; do not guess them in your text." : "";
  return `"${value.title}" stands under your reply on the user's iPhone.${facts}${route}${value.left.length ? ` Left out: ${value.left.join("; ")}.` : ""} Do not repeat in text what it shows. ` + (inVoiceCall ? "Say the one thing that matters." : "Write the point it makes in one to three sentences.");
}

export const VISUAL_DESCRIPTION = "Draw one visual on the user's iPhone, under your reply, in the look of the app. Use it without being asked when seeing is clearer than reading: comparing sizes, where places are and how to get there, a sequence of dates, numbers that go up and down, the weather. Not in every reply, and not for what one sentence says. \"Show me\" in any words means use it; \"just text\" in any words means stop until they want it again. "
  + "sizes: two or more things drawn to the same scale; unit, and for each width and height in it (shape round uses width as its diameter; cartridge needs part, the length of its case, and takes tip, the diameter of the bullet). steps: what to do in order, with state when some are done. timeline: with when. chart: bar or line, name and value per point, series for more than one line. map: places with what you found about them (hours, rating, phone, image, url only when a page said so), route true to go through them in order, fromHere true to start where the user is, via true for a point the route only passes, such as a side street. weather: place; HUB gets the forecast itself. dates: appointments with start and end. "
  + "Look numbers up before you draw them; when they are rounded or from memory set approximate true. source is the page they came from. Labelled drawings of other things: a fenced svg block in the reply. Photos: hub_image_search. Things to buy or pick: hub_show_results.";
const text = {type: "string"}, amount = {type: "number"}, flag = {type: "boolean"};
export const VISUAL_PARAMETERS = {
  type: "object",
  properties: {
    type: {type: "string", enum: [...VISUAL_TYPES]}, title: text, note: {type: "string", description: "One line under it, only if needed."},
    unit: text, chart: {type: "string", enum: ["bar", "line"]}, mode: {type: "string", enum: ["driving", "walking", "transit"]}, route: flag, fromHere: flag,
    place: {type: "string", description: "Only for weather."}, days: {type: "integer", minimum: 1, maximum: 7},
    approximate: flag, source: text,
    items: {type: "array", maxItems: 60, items: {type: "object", properties: {
      name: text, note: text, width: amount, height: amount, shape: {type: "string", enum: SHAPES}, part: amount, tip: amount,
      when: text, state: {type: "string", enum: STATES}, value: amount, series: text,
      address: text, lat: amount, lon: amount, hours: text, rating: amount, phone: text, image: text, url: text, via: flag,
      start: {type: "string", description: "2027-01-31 or 2027-01-31T14:30"}, end: text, place: text,
    }, required: ["name"], additionalProperties: false}},
  },
  required: ["type", "title"],
  additionalProperties: false,
} as const;
