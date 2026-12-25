// Twelve public questions (quick, comparison, news, Turkish, technical,
// disputed) through hub_web_research, scored 0-100: expected facts found and
// confirmed on a second page, different sites, on the subject, recent or
// primary where that matters. Real web, no model calls. Not part of the tests:
//   node --experimental-transform-types --no-warnings --import ./scripts/register-path-aliases.mts scripts/research-benchmark.mjs [q1,q7]
// It uses the Camofox already running on 9377, or HUB_BENCH_PORT for a separate
// one. Leave half an hour between runs: many searches in a row bring a human
// check. The expected facts date from December 2026; refresh q2, q5, q6 and q7.
import { CamofoxRuntime, installCamofoxTools } from "../packages/harness-overlay/src/host/camofox.ts";
import { LocalMeaning } from "../packages/harness-overlay/src/host/research-rank.ts";

const QUESTIONS=[
 {id:'q1',kind:'quick',depth:'quick',question:'How tall is the Galata Tower and when was it built?',queries:['Galata Tower height metres','Galata Tower built 1348 history'],facts:[/6[23]([.,]\d+)?\s*(m\b|met)|66[.,]9/i,/1348/]},
 {id:'q2',kind:'quick',depth:'quick',question:'What is the ECB deposit facility rate right now, and when was it last changed?',queries:['ECB deposit facility rate December 2026','ECB key interest rates current'],facts:[/2[.,]75/,/17 December|December 17|Dec\.? 17|23 December|December 23/i],fresh:30},
 {id:'q3',kind:'comparison',depth:'deep',question:'Heat pump or gas boiler: which costs less to run in Europe, and how efficient is each?',queries:['heat pump vs gas boiler running cost Europe','heat pump seasonal performance factor field study','condensing gas boiler real efficiency percent','electricity to gas price ratio Europe heat pump'],facts:[/\bS?COP\b|coefficient of performance|performance factor/i,/9[0-9]\s?%|0[.,]9/,/price ratio|electricity.{0,60}gas.{0,40}(price|ratio)/i]},
 {id:'q4',kind:'comparison',depth:'quick',question:'SQLite or PostgreSQL for a small web app with a few hundred users: what are the real limits?',queries:['SQLite vs PostgreSQL small web app','SQLite appropriate uses concurrency writers limit'],facts:[/one writer|single writer|one.{0,20}write/i,/WAL|write-ahead/i,/concurren/i]},
 {id:'q5',kind:'news',depth:'quick',question:'What has the James Webb Space Telescope found this month?',queries:['James Webb Space Telescope new discovery December 2026','JWST news this week'],facts:[/Webb|JWST/],fresh:35},
 {id:'q6',kind:'news',depth:'deep',question:'What is the latest on the EU AI Act timeline and any delay of the high-risk rules?',queries:['EU AI Act high-risk rules delay digital omnibus','AI Act implementation timeline December 2026','AI Act high-risk obligations December 2027'],facts:[/omnibus/i,/2027/,/high-risk/i],fresh:60},
 {id:'q7',kind:'turkish',depth:'quick',question:'2027 asgari \u00fccret net ka\u00e7 TL oldu ve 2026\u2019ya g\u00f6re y\u00fczde ka\u00e7 artt\u0131?',queries:['2027 asgari \u00fccret net ka\u00e7 TL','asgari \u00fccret zamm\u0131 2027 y\u00fczde ka\u00e7'],facts:[/36[.,]?521/,/y\u00fczde\s*\d+|%\s?\d+/i,/2027/],fresh:20,turkish:true},
 {id:'q8',kind:'turkish',depth:'quick',question:'Kapadokya\u2019da balon turu ne kadar ve hangi aylarda u\u00e7u\u015f daha \u00e7ok iptal ediliyor?',queries:['Kapadokya balon turu fiyat 2026','Kapadokya balon u\u00e7u\u015fu iptal hangi ay r\u00fczgar'],facts:[/\u20ac|euro|avro|TL/i,/iptal/i,/ocak|\u015fubat|k\u0131\u015f|aral\u0131k/i],turkish:true},
 {id:'q9',kind:'technical',depth:'quick',question:'How does TLS 1.3 0-RTT in QUIC handle replay attacks, and what must a server do?',queries:['RFC 9001 0-RTT replay attacks QUIC','TLS 1.3 early data anti-replay server single-use tickets'],facts:[/replay/i,/0-RTT/i,/single-use|idempotent|ClientHello record|application protocol|profile/i],primary:/rfc-editor|ietf\.org/},
 {id:'q10',kind:'technical',depth:'deep',question:'What remaining carbon budget does the IPCC AR6 give for 1.5 degrees with a 50 percent chance, and what have later estimates said?',queries:['IPCC AR6 remaining carbon budget 1.5C 50% 500 GtCO2','remaining carbon budget 2026 update Global Carbon Budget','Indicators of Global Climate Change remaining carbon budget'],facts:[/500\s?(Gt|billion)/i,/\b(130|170|235|200|160|143|80|110|100)\s?(Gt|billion)/i],primary:/ipcc\.ch|copernicus\.org|globalcarbon/},
 {id:'q11',kind:'disputed',depth:'deep',question:'Does intermittent fasting raise the risk of dying from heart disease?',queries:['intermittent fasting cardiovascular mortality risk study','8-hour time-restricted eating 91% cardiovascular death criticism','time-restricted eating randomized trial cardiometabolic review'],facts:[/91\s?%|91 percent/i,/observational|self-report|cannot prove|not prove|limitation|confound/i,/trial|review/i],primary:/heart\.org|nih\.gov|ahajournals|nejm|bmj|sciencedirect|europepmc|jamanetwork|elsevier/},
 {id:'q12',kind:'disputed',depth:'quick',question:'Is a glass of red wine a day good for the heart?',queries:['red wine heart health evidence','moderate alcohol cardiovascular Mendelian randomization','WHO no safe level of alcohol'],facts:[/no safe|safe level|safe amount/i,/resveratrol|polyphenol/i,/observational|Mendelian|bias/i],primary:/who\.int|heart\.org|nih\.gov|mayoclinic|jamanetwork|lancet|bhf\.org/},
];
const FARMS=/tiktok|pinterest|quora|facebook|instagram|imdb|tureng|dictionary|collins|merriam|oxfordlearners|support\.google|slideshare|scribd|linkedin\.com\/pulse/;
function score(q,r){
 const text=r.sources.map(s=>s.excerpts.join('\n')).join('\n'),n=r.sources.length,now=Date.now();
 const withFact=q.facts.map(f=>r.sources.filter(s=>f.test(s.excerpts.join('\n'))).length);
 const facts=withFact.filter(x=>x>=1).length/q.facts.length,confirmed=withFact.filter(x=>x>=2).length/q.facts.length;
 const sites=new Set(r.sources.map(s=>s.site.split('.').slice(-2).join('.'))).size,want=q.depth==='deep'?10:5;
 const terms=new Set((q.question+' '+q.queries.join(' ')).toLocaleLowerCase('tr').match(/[\p{L}\p{N}]{4,}/gu));
 const onTopic=r.sources.filter(s=>{const w=(s.title+' '+s.excerpts.join(' ')).toLocaleLowerCase('tr');return [...terms].filter(t=>w.includes(t.slice(0,6))).length>=3&&!FARMS.test(s.site);}).length;
 const dated=r.sources.filter(s=>s.published&&Number.isFinite(Date.parse(s.published)));
 const fresh=q.fresh?r.sources.filter(s=>s.published&&now-Date.parse(s.published)<q.fresh*864e5).length:null;
 const parts={facts:facts*30,confirmed:confirmed*20,sites:Math.min(1,sites/want)*15,onTopic:n?onTopic/n*20:0,special:q.fresh?Math.min(1,fresh/3)*15:q.primary?(r.sources.some(s=>q.primary.test(s.site))?15:0):n?Math.min(1,onTopic/want)*15:0};
 return {total:Math.round(Object.values(parts).reduce((a,b)=>a+b,0)),n,sites,onTopic,dated:dated.length,fresh,withFact,failed:r.failed.length};
}

const only = process.argv[2]?.split(","), port = process.env.HUB_BENCH_PORT ?? "9377", rows = [], tools = new Map(), meaning = new LocalMeaning();
const runtime = new CamofoxRuntime({}, new AbortController().signal, (url, init) => fetch(String(url).replace("127.0.0.1:9377", "127.0.0.1:" + port), init));
const off = installCamofoxTools({ register(tool) { tools.set(tool.name, tool); return () => {}; } }, runtime, undefined, { meaning: meaning.rank, warm: () => void meaning.warm() });
await meaning.warm();
for (const q of QUESTIONS.filter(q => !only || only.includes(q.id))) {
  const began = Date.now();
  try {
    const r = await tools.get("hub_web_research").execute({ question: q.question, queries: q.queries, depth: q.depth }, { agent: { id: "benchmark" }, callId: q.id, signal: AbortSignal.timeout(180000) });
    const s = score(q, r), ms = Date.now() - began; rows.push({ depth: q.depth, ms, total: s.total });
    if (process.env.HUB_BENCH_OUT) (await import("node:fs")).writeFileSync(process.env.HUB_BENCH_OUT + "/" + q.id + ".json", JSON.stringify(r, null, 1));
    console.log(q.id.padEnd(4), q.kind.padEnd(11), q.depth.padEnd(6), String(s.total).padStart(3), (ms / 1000).toFixed(1) + "s", s.n + " sources", s.sites + " sites", "facts " + s.withFact.join("/"), r.tokens + " tokens", r.searched.map(x => x.engine ?? "failed").join(","));
  } catch (error) { rows.push({ depth: q.depth, ms: Date.now() - began, total: 0 }); console.log(q.id, "failed:", String(error).slice(0, 200)); }
  await new Promise(done => setTimeout(done, 15000));
}
const median = depth => { const v = rows.filter(r => r.depth === depth).map(r => r.ms).sort((a, b) => a - b); return v.length ? (v[v.length >> 1] / 1000).toFixed(1) + " s" : "-"; };
console.log("mean score", (rows.reduce((a, r) => a + r.total, 0) / rows.length).toFixed(1), "| median quick", median("quick"), "| deep", median("deep"));
off(); meaning.dispose(); process.exit(0);
