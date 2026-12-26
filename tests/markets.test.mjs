import assert from "node:assert/strict";
import {mkdtemp, rm} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {Readable} from "node:stream";
import test from "node:test";
import {MarketsService, installMarkets, marketSymbol, parseQuote} from "../packages/harness-overlay/src/host/markets.ts";

const NOW = 1798040000000;
const chart = (symbol, price, previousClose, closes = [1, null, 2]) => ({chart: {result: [{meta: {symbol, shortName: symbol + " name", currency: "TRY", regularMarketPrice: price, previousClose, regularMarketTime: NOW / 1000 - 60, priceHint: 2, instrumentType: "EQUITY", currentTradingPeriod: {regular: {start: NOW / 1000 - 3600, end: NOW / 1000 + 3600}}}, indicators: {quote: [{close: closes}]}}]}});
async function fixture(t, prices) {
  const root = await mkdtemp(join(tmpdir(), "hub-markets-")), calls = [];
  t.after(() => rm(root, {recursive: true, force: true}));
  let now = NOW;
  const fetcher = async url => {
    calls.push(url);
    if (url.includes("/search")) return Response.json({quotes: []});
    const symbol = decodeURIComponent(/chart\/([^?]+)/.exec(url)[1]), price = prices[symbol];
    if (price instanceof Error) throw price;
    return price === undefined ? new Response("{}", {status: 404}) : Response.json(chart(symbol, ...price));
  };
  return {service: new MarketsService(root, fetcher, () => now), root, fetcher, calls, later: ms => { now += ms; }};
}

test("a price has its change, its time and a short line", () => {
  const quote = parseQuote(chart("THYAO.IS", 339, 333.5, Array.from({length: 97}, (_, i) => i)), NOW);
  assert.equal(quote.changePercent.toFixed(2), "1.65");
  assert.equal(quote.at, NOW - 60000);
  assert.equal(quote.open, true);
  assert.ok(quote.points.length <= 40);
  assert.equal(quote.points.at(-1), 96, "the newest point is kept");
  assert.equal(parseQuote({chart: {result: null}}, NOW), undefined);
  assert.equal(parseQuote(chart("X", 5, undefined), NOW).changePercent, undefined);
});

test("only symbols with a real price are saved, once, and they survive a restart", async t => {
  const f = await fixture(t, {"THYAO.IS": [339, 333.5], "BTC-USD": [46000, 47000]});
  await f.service.add("thyao.is", "user");
  await f.service.add("THYAO.IS", "assistant");
  await f.service.add("BTC-USD", "user");
  await assert.rejects(f.service.add("NOPE", "user"), /No market price was found/);
  await assert.rejects(f.service.add("../etc", "user"), /market symbol/);
  assert.throws(() => marketSymbol(""), /market symbol/);
  await f.service.move("BTC-USD", 0);
  const view = await new MarketsService(f.root, f.fetcher, () => NOW).view();
  assert.deepEqual(view.entries.map(e => [e.symbol, e.quote.price]), [["BTC-USD", 46000], ["THYAO.IS", 339]]);
  await f.service.remove("BTC-USD");
  assert.equal((await f.service.view()).entries.length, 1);
});

test("a failed update keeps the last price and says so; looking twice asks once", async t => {
  const prices = {"THYAO.IS": [339, 333.5]}, f = await fixture(t, prices);
  await f.service.add("THYAO.IS", "user");
  const before = f.calls.length;
  await f.service.view(); await f.service.view();
  assert.equal(f.calls.length, before, "a price under a minute old is not asked again");
  prices["THYAO.IS"] = Error("offline"); f.later(61000);
  const [entry] = (await f.service.view()).entries;
  assert.equal(entry.quote.price, 339);
  assert.equal(entry.failed, true);
});

test("an Istanbul share is found by its short code", async t => {
  const f = await fixture(t, {"THYAO.IS": [339, 333.5]});
  assert.deepEqual((await f.service.search("thyao")).map(m => [m.symbol, m.exchange]), [["THYAO.IS", "Istanbul"]]);
  assert.deepEqual(await f.service.search("something long"), []);
});

test("the phone route is guarded, and one wrong symbol does not hide the others", async t => {
  const f = await fixture(t, {"AAPL": [340, 341]});
  let route, tool, reject;
  installMarkets({webServer: {register: r => { route = r; return () => {}; }}, connection: {requestRejection: () => reject}, tools: {register: x => { tool = x; return () => {}; }}}, f.service);
  const call = async (method, input, headers = {"x-hub-markets": "1"}) => {
    const req = Object.assign(Readable.from(input ? [Buffer.from(JSON.stringify(input))] : []), {method, headers}), out = {};
    await route.handler(req, {writeHead: code => { out.code = code; }, end: text => { out.body = JSON.parse(text); }});
    return out;
  };
  assert.equal((await call("GET", undefined, {})).code, 403);
  reject = 401; assert.equal((await call("GET")).code, 401); reject = undefined;
  assert.equal((await call("POST", {action: "add", symbol: "AAPL"})).body.entries[0].quote.price, 340);
  assert.equal((await call("POST", {action: "add", symbol: "NOPE"})).code, 404);
  assert.equal((await call("POST", {action: "sell"})).code, 400);
  const {results} = JSON.parse(await tool.execute({action: "quote", symbols: ["AAPL", "NOPE"]}));
  assert.equal(results[0].price, 340);
  assert.match(results[1].error, /No price/);
});
