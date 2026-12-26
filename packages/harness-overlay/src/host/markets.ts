import type {IncomingMessage,ServerResponse} from "node:http";
import {randomUUID} from "node:crypto";
import {mkdir,readFile,rename,writeFile} from "node:fs/promises";
import {homedir} from "node:os";
import {join} from "node:path";

/** The prices the user follows on Home: shares, indexes, currencies, metals
 * and crypto. Public prices only, no account, no key and no model call. They
 * can be delayed, so every price carries the time it is from. */
export const MARKET_TOOLS=["hub_markets"] as const;
export const MARKETS_MAX=40,MARKETS_FRESH_MS=60_000;
const HOST="https://query1.finance.yahoo.com",HEADERS={"user-agent":"Mozilla/5.0",accept:"application/json"};

export interface MarketEntry {symbol:string;name:string;by:"user"|"assistant";at:number;
  /** How many the user owns; absent when they only follow the price. */
  amount?:number}
/** What the user owns in one currency, at the prices now. */
export interface MarketTotal {currency:string;value:number;change:number;
  /** Owned, but without a price right now, so not counted. */
  missing:number}
export interface MarketQuote {symbol:string;name:string;currency:string;price:number;previousClose?:number;changePercent?:number;decimals:number;
  /** When this price is from, in epoch milliseconds. */
  at:number;open:boolean;kind:string;points:number[]}
export interface MarketMatch {symbol:string;name:string;kind:string;exchange:string}
export interface MarketsView {entries:(MarketEntry&{quote?:MarketQuote;failed?:boolean})[];totals:MarketTotal[];updatedAt:number|null}
type Fetcher=(url:string,init:RequestInit)=>Promise<Response>;

const fail=(message:string,status=400)=>Object.assign(Error(message),{status});
export function marketSymbol(value:unknown){
  const symbol=String(value??"").trim().toUpperCase();
  if(!/^[A-Z0-9^][A-Z0-9.^=-]{0,19}$/.test(symbol))throw fail("Give a market symbol, for example THYAO.IS, AAPL, USDTRY=X or BTC-USD.");
  return symbol;
}
const number=(value:unknown)=>typeof value==="number"&&Number.isFinite(value)?value:undefined;
/** 0 or null means: only follow the price. */
export function marketAmount(value:unknown){
  if(value===null||value===0)return undefined;
  const amount=number(value);if(amount===undefined||amount<0||amount>1e12)throw fail("Give how many you own as a number.");
  return amount;
}
export function marketTotals(entries:readonly (MarketEntry&{quote?:MarketQuote})[]):MarketTotal[]{
  const owned=entries.filter(e=>e.amount),totals=new Map<string,MarketTotal>();
  for(const {amount,quote} of owned)if(quote){
    const total=totals.get(quote.currency)??{currency:quote.currency,value:0,change:0,missing:0};totals.set(quote.currency,total);
    total.value+=amount!*quote.price;total.change+=amount!*(quote.price-(quote.previousClose??quote.price));
  }
  const all=[...totals.values()].sort((a,b)=>b.value-a.value),missing=owned.filter(e=>!e.quote).length;
  if(all[0])all[0].missing=missing;
  return all;
}

export function parseQuote(value:any,now:number):MarketQuote|undefined{
  const result=value?.chart?.result?.[0],meta=result?.meta,price=number(meta?.regularMarketPrice);
  if(!meta||price===undefined||typeof meta.symbol!=="string")return undefined;
  const previous=number(meta.previousClose)??number(meta.chartPreviousClose),day=meta.currentTradingPeriod?.regular;
  const closes=(Array.isArray(result.indicators?.quote?.[0]?.close)?result.indicators.quote[0].close:[]).filter((n:unknown):n is number=>number(n)!==undefined) as number[];
  // Enough for a small line; the last point is always kept.
  const step=Math.max(1,Math.ceil(closes.length/40)),points=closes.filter((_,i)=>(closes.length-1-i)%step===0);
  return {symbol:meta.symbol,name:String(meta.shortName??meta.longName??meta.symbol).slice(0,80),currency:String(meta.currency??"").slice(0,8),price,
    ...(previous?{previousClose:previous,changePercent:(price-previous)/previous*100}:{}),
    decimals:Math.min(6,Math.max(0,number(meta.priceHint)??2)),at:(number(meta.regularMarketTime)??0)*1000,
    open:!!day&&now>=day.start*1000&&now<day.end*1000,kind:String(meta.instrumentType??"").toLowerCase(),points};
}

export class MarketsService {
  #entries?:MarketEntry[];#queue:Promise<unknown>=Promise.resolve();
  #quotes=new Map<string,{quote?:MarketQuote;failed:boolean;checkedAt:number}>();#refreshing?:Promise<void>;
  constructor(readonly root=join(homedir(),".dsh","hub-markets"),readonly fetcher:Fetcher=fetch,readonly now=()=>Date.now()){}

  async #load(){
    if(this.#entries)return this.#entries;
    try{const value=JSON.parse(await readFile(join(this.root,"markets.json"),"utf8"));this.#entries=Array.isArray(value.entries)?value.entries:[];}
    catch(error:any){if(error?.code!=="ENOENT")throw error;this.#entries=[];}
    return this.#entries!;
  }
  #change<T>(work:(entries:MarketEntry[])=>Promise<T>|T){
    const next=this.#queue.then(async()=>{
      const entries=structuredClone(await this.#load()),result=await work(entries),temp=join(this.root,randomUUID()+".tmp");
      await mkdir(this.root,{recursive:true});await writeFile(temp,JSON.stringify({entries},null,2)+"\n",{mode:0o600});
      await rename(temp,join(this.root,"markets.json"));this.#entries=entries;return result;
    });
    this.#queue=next.catch(()=>{});return next;
  }
  async #json(path:string){
    const response=await this.fetcher(HOST+path,{headers:HEADERS,signal:AbortSignal.timeout(7000)});
    if(response.status===404)return undefined;
    if(!response.ok)throw fail("Prices are not available right now ("+response.status+").",502);
    return response.json();
  }
  /** One price now, or undefined when the symbol does not exist. */
  async quote(symbol:string){return parseQuote(await this.#json(`/v8/finance/chart/${encodeURIComponent(marketSymbol(symbol))}?range=1d&interval=15m`),this.now());}

  async search(query:unknown):Promise<MarketMatch[]>{
    const text=String(query??"").trim().slice(0,60);if(!text)throw fail("Write a name or a symbol.");
    const value=await this.#json(`/v1/finance/search?q=${encodeURIComponent(text)}&quotesCount=8&newsCount=0`);
    const matches:MarketMatch[]=(Array.isArray(value?.quotes)?value.quotes:[]).filter((q:any)=>typeof q?.symbol==="string"&&q.quoteType!=="OPTION")
      .map((q:any)=>({symbol:q.symbol,name:String(q.shortname??q.longname??q.symbol).slice(0,80),kind:String(q.quoteType??"").toLowerCase(),exchange:String(q.exchDisp??"").slice(0,40)}));
    // The search misses many Istanbul shares, so their short code is tried directly.
    if(/^[A-Za-z0-9]{3,6}$/.test(text)&&!matches.some(m=>m.symbol===text.toUpperCase()+".IS")){
      const local=await this.quote(text+".IS").catch(()=>undefined);
      if(local)matches.unshift({symbol:local.symbol,name:local.name,kind:local.kind,exchange:"Istanbul"});
    }
    return matches.slice(0,8);
  }

  /** Saves a symbol only after a price was really found for it. */
  async add(value:unknown,by:"user"|"assistant"){
    const symbol=marketSymbol(value),quote=await this.quote(symbol);
    if(!quote)throw fail(`No market price was found for ${symbol}.`,404);
    this.#quotes.set(quote.symbol,{quote,failed:false,checkedAt:this.now()});
    return this.#change(entries=>{
      const existing=entries.find(e=>e.symbol===quote.symbol);if(existing)return existing;
      if(entries.length>=MARKETS_MAX)throw fail(`Home follows at most ${MARKETS_MAX} prices. Remove one first.`);
      const entry:MarketEntry={symbol:quote.symbol,name:quote.name,by,at:this.now()};entries.push(entry);return entry;
    });
  }
  /** How many of it the user owns. Follows the price too when it was not on the list. */
  async hold(value:unknown,amount:unknown,by:"user"|"assistant"){
    const count=marketAmount(amount),wanted=marketSymbol(value),known=(await this.#load()).some(e=>e.symbol===wanted);
    if(!known&&count===undefined)throw fail("That price is not on Home.",404);
    const symbol=known?wanted:(await this.add(wanted,by)).symbol;
    return this.#change(entries=>{
      const entry=entries.find(e=>e.symbol===symbol);if(!entry)throw fail("That price is not on Home.",404);
      if(count===undefined)delete entry.amount;else entry.amount=count;
      return entry;
    });
  }
  remove(value:unknown){
    const symbol=marketSymbol(value);
    return this.#change(entries=>{const at=entries.findIndex(e=>e.symbol===symbol);if(at<0)throw fail("That price is not on Home.",404);entries.splice(at,1);this.#quotes.delete(symbol);});
  }
  move(value:unknown,to:unknown){
    const symbol=marketSymbol(value);
    return this.#change(entries=>{
      const from=entries.findIndex(e=>e.symbol===symbol),index=Math.max(0,Math.min(entries.length-1,Number(to)));
      if(from<0||!Number.isInteger(index))throw fail("That price is not on Home.",404);
      const [entry]=entries.splice(from,1);entries.splice(index,0,entry!);
    });
  }

  #refresh(symbols:string[]){
    this.#refreshing??=Promise.all(symbols.map(async symbol=>{
      const old=this.#quotes.get(symbol);
      try{const quote=await this.quote(symbol);this.#quotes.set(symbol,{quote:quote??old?.quote,failed:!quote,checkedAt:this.now()});}
      // The last known price stays, marked as not updated.
      catch{this.#quotes.set(symbol,{quote:old?.quote,failed:true,checkedAt:this.now()});}
    })).then(()=>{}).finally(()=>{this.#refreshing=undefined;});
    return this.#refreshing;
  }
  /** Waits only shortly for fresh prices; late ones are there on the next look. */
  async view(waitMs=2500):Promise<MarketsView>{
    const entries=await this.#load(),now=this.now();
    const old=entries.filter(e=>{const known=this.#quotes.get(e.symbol);return !known||now-known.checkedAt>MARKETS_FRESH_MS;}).map(e=>e.symbol);
    if(old.length){
      let timer:ReturnType<typeof setTimeout>|undefined;
      try{await Promise.race([this.#refresh(old),new Promise<void>(done=>{timer=setTimeout(done,waitMs);})]);}finally{clearTimeout(timer);}
    }
    const checked=entries.map(e=>this.#quotes.get(e.symbol)?.checkedAt).filter((n):n is number=>n!==undefined);
    const shown=entries.map(e=>{const known=this.#quotes.get(e.symbol);return {...e,...(known?.quote?{quote:known.quote}:{}),...(known?.failed?{failed:true}:{})};});
    return {entries:shown,totals:marketTotals(shown),updatedAt:checked.length?Math.min(...checked):null};
  }
}

async function body(req:IncomingMessage){
  const chunks:Buffer[]=[];let size=0;
  for await(const chunk of req){size+=chunk.length;if(size>4000)throw fail("This is too large.",413);chunks.push(chunk as Buffer);}
  return JSON.parse(Buffer.concat(chunks).toString("utf8")||"{}");
}

export function installMarkets(ctx:any,service=new MarketsService()){
  const send=(res:ServerResponse,code:number,value:unknown)=>{res.writeHead(code,{"content-type":"application/json; charset=utf-8","cache-control":"no-store","x-content-type-options":"nosniff"});res.end(JSON.stringify(value));};
  const offRoute=ctx.webServer.register({kind:"exact",path:"/api/hub/markets",async handler(req:IncomingMessage,res:ServerResponse){
    const reject=ctx.connection.requestRejection(req);
    if(reject||req.headers["sec-fetch-site"]==="cross-site"||req.headers["x-hub-markets"]!=="1"){send(res,reject??403,{error:"unauthorized"});return;}
    try{
      if(req.method==="GET"){send(res,200,await service.view());return;}
      if(req.method!=="POST"){send(res,405,{error:"method-not-allowed"});return;}
      const input=await body(req);
      switch(input.action){
        case "search":send(res,200,{matches:await service.search(input.query)});return;
        case "add":await service.add(input.symbol,"user");break;
        case "hold":await service.hold(input.symbol,input.amount??null,"user");break;
        case "remove":await service.remove(input.symbol);break;
        case "move":await service.move(input.symbol,input.to);break;
        default:send(res,400,{error:"unknown-action"});return;
      }
      send(res,200,await service.view());
    }catch(error:any){send(res,error?.status??502,{error:String(error?.message??error).slice(0,300)});}
  }});
  const offTool=ctx.tools?.register?.({name:"hub_markets",
    description:"Market prices, and the list of prices on the user's Home screen: shares, indexes, currencies, metals and crypto. quote reads prices now (symbols); search finds a symbol by name (query); list shows Home's list with prices; add and remove change that list when the user asks; hold saves how many of ONE symbol the user says they own (amount, 0 when they own none now), and list then also gives what each is worth and the totals. Never guess an amount. Symbols: Istanbul shares end in .IS (THYAO.IS, XU100.IS), US shares are plain (AAPL), USDTRY=X, EURTRY=X, GC=F (gold per ounce, USD), BTC-USD. Prices can be delayed: say what time a price is from when it matters. This reports prices only and cannot trade.",
    parameters:{type:"object",properties:{action:{type:"string",enum:["list","quote","search","add","remove","hold"]},symbols:{type:"array",items:{type:"string"},maxItems:10},query:{type:"string",maxLength:60},amount:{type:"number",minimum:0}},required:["action"],additionalProperties:false},
    output:{schema:{type:"string"},render:(_a:any,v:any)=>[{type:"text",text:String(v)}]},
    async execute(args:any){
      const short=(q?:MarketQuote)=>q?{price:q.price,currency:q.currency,changePercent:q.changePercent===undefined?undefined:Number(q.changePercent.toFixed(2)),from:new Date(q.at).toISOString(),marketOpen:q.open}:{};
      if(args.action==="search")return JSON.stringify({matches:await service.search(args.query)});
      if(args.action==="list"){
        const view=await service.view(7000),money=(n:number)=>Number(n.toFixed(2));
        return JSON.stringify({home:view.entries.map(e=>({symbol:e.symbol,name:e.name,...short(e.quote),...(e.amount?{owned:e.amount,...(e.quote?{worth:money(e.amount*e.quote.price)}:{})}:{}),...(e.failed?{notUpdated:true}:{})})),
          ...(view.totals.length?{totals:view.totals.map(t=>({currency:t.currency,worth:money(t.value),changeSinceLastClose:money(t.change),...(t.missing?{withoutPrice:t.missing}:{})}))}:{})});
      }
      const symbols:string[]=Array.isArray(args.symbols)?args.symbols.slice(0,10):[];if(!symbols.length)throw Error("Give at least one symbol.");
      if(args.action==="hold"){
        if(symbols.length!==1||typeof args.amount!=="number")throw Error("Give one symbol and how many the user owns.");
        const entry=await service.hold(symbols[0],args.amount,"assistant");return JSON.stringify({symbol:entry.symbol,name:entry.name,owned:entry.amount??0});
      }
      // One wrong symbol does not hide the others.
      return JSON.stringify({results:await Promise.all(symbols.map(async symbol=>{
        try{
          if(args.action==="add"){const entry=await service.add(symbol,"assistant");return {added:entry.symbol,name:entry.name};}
          if(args.action==="remove"){await service.remove(symbol);return {removed:symbol};}
          const quote=await service.quote(symbol);return quote?{symbol:quote.symbol,name:quote.name,...short(quote)}:{symbol,error:"No price was found."};
        }catch(error:any){return {symbol,error:String(error?.message??error).slice(0,200)};}
      }))});
    }});
  return ()=>{offRoute();if(typeof offTool==="function")offTool();};
}
