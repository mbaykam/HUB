import test from "node:test";
import assert from "node:assert/strict";
import {makeVisual, visualAnswer, visualPresentation, weatherSymbol, VISUAL_TOOL} from "../packages/harness-overlay/src/host/visuals.ts";
import {compactEvent} from "../packages/harness-overlay/src/host/chat-history.ts";
import {CALL_TOOLS, CORE_TOOLS, compactPrompt} from "../packages/harness-overlay/src/host/compact-prompt.ts";

const asked = [], ports = {
  maps: {async search(query) { asked.push(query); return query === "Nowhere" ? [] : [{name: query, address: query + ", Ankara", lat: 39.92123, lon: 32.85987, mapsUrl: ""}]; }},
  async fetcher(url) {
    asked.push(String(url));
    return new Response(JSON.stringify({current: {temperature_2m: 9.6, weather_code: 61}, daily: {time: ["2027-01-02", "2027-01-03"], weather_code: [0, 95], temperature_2m_max: [14.4, 11], temperature_2m_min: [3.2, 4], precipitation_probability_max: [5, 80]}}));
  },
};
const make = args => makeVisual(args, ports, AbortSignal.timeout(5000));
const bullets = {type: "sizes", title: "Cartridges", unit: "mm", items: [
  {name: "9 mm", width: 9.93, height: 29.69, shape: "cartridge", part: 19.15, tip: 9.01}, {name: ".22 LR", width: 7.1, height: 25.4, shape: "cartridge", part: 15.6, tip: 5.7}]};

test("sizes are drawn from checked numbers only", async () => {
  const value = await make(bullets);
  assert.deepEqual(value.items[0], {name: "9 mm", width: 9.93, height: 29.69, shape: "cartridge", part: 19.15, tip: 9.01});
  assert.deepEqual(Object.keys(visualPresentation(value)).includes("left"), false);
  const first = bullets.items[0], change = more => ({...bullets, items: [{...first, ...more}, bullets.items[1]]});
  await assert.rejects(make(change({width: "9"})), /width of 9 mm has to be a number/);
  await assert.rejects(make(change({part: 40})), /length of the case/);
  await assert.rejects(make(change({tip: 12})), /diameter of the bullet/);
  await assert.rejects(make({...bullets, unit: ""}), /Give unit/);
  await assert.rejects(make({...bullets, items: [first]}), /at least two/);
  await assert.rejects(make({...bullets, items: [{name: "Ant", width: 1, height: 1}, {name: "Tower", width: 9000, height: 66000}]}), /too far apart/);
});

test("places are looked up, unknown ones are named, and a route needs two ends", async () => {
  const value = await make({type: "map", title: "Two cafés", route: true, mode: "walking", items: [{name: "Café A", rating: 4.5, image: "http://plain.example/a.jpg", url: "https://cafe.example/"}, {name: "Nowhere"}, {name: "B", lat: 37, lon: 35.3, via: true}]});
  assert.deepEqual(value.items.map(i => i.name), ["Café A", "B"]);
  assert.deepEqual([value.route, value.items[0].image, value.items[0].address, value.items[1].via], [true, undefined, "Café A, Ankara", true]);
  assert.match(visualAnswer(value, false), /Left out: Nowhere.*Do not repeat/);
  const one = await make({type: "map", title: "One", route: true, items: [{name: "Café A"}]});
  assert.equal(one.route, undefined);
  await assert.rejects(make({type: "map", title: "None", items: [{name: "Nowhere"}]}), /None of the places/);
});

test("the weather comes from the service, with the town and not the street", async () => {
  asked.length = 0;
  const value = await make({type: "weather", title: "Ankara", place: "Ankara", days: 2});
  assert.match(asked[1], /latitude=39\.9&longitude=32\.9&/);
  assert.deepEqual(value.items[0], {name: "Ankara", value: 10, symbol: "cloud.rain.fill"});
  assert.deepEqual(value.items[2], {name: "2027-01-03", start: "2027-01-03", high: 11, low: 4, symbol: "cloud.bolt.rain.fill", rain: 80});
  assert.match(visualAnswer(value, true), /now 10 °C in Ankara.*Say the one thing/);
  assert.equal(weatherSymbol(0), "sun.max.fill");
});

test("steps, timelines, charts and dates refuse what cannot be drawn", async () => {
  assert.equal((await make({type: "steps", title: "S", items: [{name: "One", state: "done"}, {name: "Two", state: "odd"}]})).items[1].state, undefined);
  await assert.rejects(make({type: "timeline", title: "T", items: [{name: "One"}]}), /Say when/);
  await assert.rejects(make({type: "chart", title: "C", items: [{name: "A", value: 1}, {name: "A", value: 2}]}), /two values/);
  await assert.rejects(make({type: "dates", title: "D", items: [{name: "A", start: "2027-02-30"}]}), /real day/);
  await assert.rejects(make({type: "dates", title: "D", items: [{name: "A", start: "2027-02-03", end: "2027-02-01"}]}), /ends before/);
  const dates = await make({type: "dates", title: "D", items: [{name: "B", start: "2027-02-03T09:30"}, {name: "A", start: "2027-02-01"}]});
  assert.deepEqual(dates.items.map(i => i.name), ["A", "B"]);
  await assert.rejects(make({type: "pie", title: "x", items: []}), /type has to be one of/);
});

test("visuals stay with their reply in older messages and are offered from the start", async () => {
  const meta = visualPresentation(await make(bullets));
  const event = compactEvent({type: "tool/result", seq: 4, data: {turn: 1, name: VISUAL_TOOL, meta, message: {content: [{type: "tool-result", toolCallId: "c", content: []}]}}});
  assert.deepEqual(event.data.meta, meta);
  for (const list of [CORE_TOOLS, CALL_TOOLS]) assert.ok(list.includes(VISUAL_TOOL));
  const tools = [VISUAL_TOOL, "hub_knowledge_search"].map(name => ({name, description: name, parameters: {}}));
  assert.match(compactPrompt({sections: [], tools, voice: false}).sections.map(s => s.text).join("\n"), /hub_show_visual/);
});
