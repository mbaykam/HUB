// Thirty public questions, half of them Turkish, through one search each: how
// long it takes, how many pages it finds and whether the titles and snippets
// already hold the answer. Real web, no model calls. Not part of the tests:
//   node --experimental-transform-types --no-warnings --import ./scripts/register-path-aliases.mts scripts/search-benchmark.mjs new|old
// "old" leaves out the quick search; it uses the Camofox running on 9377 and
// pauses between questions, because many in a row bring a human check.
import { CamofoxRuntime } from "../packages/harness-overlay/src/host/camofox.ts";
import { createResearchTools } from "../packages/harness-overlay/src/host/research-browser.ts";

const QUESTIONS = [
  ["Galata Tower height metres", /6[2367]([.,]\d+)?\s*(m\b|met)/i], ["speed of light in vacuum exact value", /299[,.\s]?792/], ["who wrote The Left Hand of Darkness", /Le Guin/i],
  ["SQLite maximum database size terabytes", /281/], ["HTTP status code 418 meaning", /teapot/i], ["Mount Ararat elevation", /5[,.\s]?137|16[,.\s]?8[45]\d/],
  ["IPv6 address length bits", /128/], ["when was the Treaty of Lausanne signed", /1923/], ["boiling point of ethanol celsius", /78/],
  ["RFC number for HTTP/3", /9114/], ["what is the capital of Kazakhstan", /Astana/i], ["Python 3.12 release date", /2023/],
  ["diameter of 9mm Parabellum bullet mm", /9[.,]0\d/], ["ISO 8601 week starts on which day", /Monday/i], ["half-life of carbon-14 years", /5[,.\s]?7[03]\d/],
  ["Türkiye'nin en uzun nehri hangisi kaç km", /Kızılırmak/i], ["İstanbul'un fethi hangi yıl", /1453/], ["Çay demleme sıcaklığı kaç derece", /\b(8\d|9\d|100)\b/],
  ["Nutuk kim tarafından yazıldı", /Atatürk/i], ["Antep baklavası AB coğrafi işaret tescil yılı", /2013/], ["Atatürk Barajı hangi yıl açıldı", /1992/],
  ["Kapıkule sınır kapısı hangi ilde", /Edirne/i], ["Van Gölü yüzölçümü kaç km2", /3[.,\s]?7\d\d/], ["Türk Lirasından altı sıfır ne zaman atıldı", /2005/],
  ["Osmaniye hangi yıl il oldu", /1996/], ["Göbeklitepe kaç yıl önce yapıldı", /1[0-2][.,\s]?\d00|MÖ 9|12 bin|11 bin/i], ["kira artış oranı nasıl hesaplanır TÜFE", /TÜFE/],
  ["Ayasofya ne zaman yapıldı", /53[27]/], ["Erciyes Dağı yüksekliği", /3[.,\s]?9[01]\d/], ["pasaport başvurusu için gerekli belgeler", /kimlik|fotoğraf/i],
];
const mode = process.argv[2] === "old" ? "old" : "new", rows = [], signal = new AbortController().signal;
const plain = (url, init) => mode === "old" && String(url).includes("parallel.ai") ? Promise.resolve(new Response("", { status: 429 })) : fetch(url, init);
const tools = createResearchTools(new CamofoxRuntime({}, signal, fetch), plain, url => url, () => false);
for (const [query, fact] of QUESTIONS) {
  const began = Date.now(); let row;
  try {
    const answer = await tools.search(query, "any", AbortSignal.timeout(25_000));
    row = { ms: Date.now() - began, engine: answer.engine, pages: answer.results.length, fact: answer.results.some(r => fact.test(r.title + " " + r.snippet)) };
  } catch (error) { row = { ms: Date.now() - began, engine: "none: " + String(error?.message).slice(0, 80), pages: 0, fact: false }; }
  rows.push(row); console.log(String(row.ms).padStart(6), "ms", String(row.pages).padStart(2), "pages", row.fact ? "answer" : "  -   ", row.engine, "|", query);
  await new Promise(done => setTimeout(done, mode === "old" ? 9000 : 300));
}
const times = rows.map(r => r.ms).sort((a, b) => a - b), part = list => `${list.filter(r => r.fact).length}/${list.length}`;
console.log(mode, "| answer already in the results: English", part(rows.slice(0, 15)), "Turkish", part(rows.slice(15)), "| median", times[15], "ms, slowest", times.at(-1), "ms | nothing found", rows.filter(r => !r.pages).length);
tools.dispose(); setTimeout(() => process.exit(0), 1500);
