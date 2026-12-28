import {spawn,type ChildProcess} from "node:child_process";
import {createServer,type IncomingMessage,type Server,type ServerResponse} from "node:http";
import {createHash,randomBytes,randomUUID} from "node:crypto";
import {existsSync} from "node:fs";
import {mkdtemp,writeFile,rm} from "node:fs/promises";
import {tmpdir,homedir} from "node:os";
import {join,delimiter} from "node:path";
import {createInterface} from "node:readline";

import {promptStyle,toolsOnDemand} from "./compact-prompt.ts";
import {isRulesMessage} from "./project-rules.ts";

/** Claude Code as a HUB model provider: the user's own Claude subscription,
 * through the installed `claude` CLI, with HUB's tools.
 *
 * Each turn starts the CLI with its built-in tools switched off and HUB's tools
 * offered over a private loopback MCP server. When Claude calls a tool, the
 * adapter hands that call to HUB's normal tool loop (permissions, approvals,
 * activity) and keeps the CLI waiting; the next model call carries the result
 * back to it. So Claude Code behaves like any other model inside HUB. */
export const CLAUDE_CODE_PROVIDER="claude-code";
export const CLAUDE_CODE_MODELS=[
  {id:"opus",name:"Claude Opus 5.6 · Claude Code",description:"Anthropic's most capable model, on your Claude subscription."},
  {id:"sonnet",name:"Claude Sonnet 5.6 · Claude Code",description:"Fast and strong for most work, on your Claude subscription."},
  {id:"haiku",name:"Claude Haiku 5.5 · Claude Code",description:"Quickest and lightest, on your Claude subscription."},
  {id:"claude-opus-5-5",name:"Claude Opus 5.5 · Claude Code",description:"The Opus before the newest one, on your Claude subscription."},
] as const;
// The CLI's own short names can lag behind the newest models, so name them in
// full. HUB keeps the short saved ids, so existing chats and settings carry over.
const CLI_MODELS:Record<string,string>={opus:"claude-opus-5-6",sonnet:"claude-sonnet-5-6",haiku:"claude-haiku-5-5"};
const EFFORTS=["low","medium","high","xhigh","max"];

interface Tool {name:string;description:string;parameters:Record<string,unknown>}
interface Options {model:string;reasoningEffort?:string;messages:any[];system?:string;tools?:Tool[];signal?:AbortSignal;sessionId?:string;maxTokens?:number}
type Event=
  |{kind:"text";text:string}|{kind:"thinking";text:string}|{kind:"blockEnd"}
  |{kind:"tool";id:string;name:string;args:string}
  |{kind:"result";ok:boolean;message?:string;usage?:any;limited?:boolean}
  |{kind:"exit";code:number|null;stderr:string};

/** Where the CLI lives: an explicit override, the official installer's
 * location, then PATH. HUB may have started before the CLI was installed, so
 * PATH alone is not enough. */
export function findClaude(env:NodeJS.ProcessEnv=process.env,exists=(path:string)=>existsSync(path),platform=process.platform){
  const windows=platform==="win32",names=windows?["claude.exe"]:["claude"];
  const candidates=[env.HUB_CLAUDE_CODE_PATH,join(env.USERPROFILE??env.HOME??homedir(),".local","bin",names[0]!),
    ...String(env.PATH??env.Path??"").split(delimiter).filter(Boolean).flatMap(dir=>names.map(name=>join(dir,name)))].filter((v):v is string=>!!v);
  return candidates.find(path=>exists(path));
}

/** The Claude subscription's limits as Claude Code last reported them. Every
 * CLI run emits a rate_limit_event, so these are as fresh as HUB's latest
 * Claude Code turn; the copy on disk survives a HUB restart. */
export interface ClaudeCodeLimits {observedAt:string;windows:{id:string;usedPercent:number;resetsAt?:number;status?:string}[];warning?:string}
let latestLimits:ClaudeCodeLimits|undefined;
const limitsFile=()=>join(process.env.DSH_HOME??join(homedir(),".dsh"),"hub-claude-code","limits.json");

export function parseClaudeCodeLimits(info:any,now=new Date()):ClaudeCodeLimits|undefined{
  if(!info||typeof info!=="object")return;
  const used=(value:unknown)=>typeof value==="number"&&Number.isFinite(value)?Math.round(Math.min(1,Math.max(0,value))*1000)/10:undefined;
  const window=(id:string,value:any)=>{const usedPercent=used(value?.utilization);if(usedPercent===undefined)return;
    return {id,usedPercent,...(typeof value.resetsAt==="number"&&value.resetsAt>0?{resetsAt:value.resetsAt}:{}),...(typeof value.status==="string"?{status:value.status.slice(0,40)}:{})};};
  const unified=info.unifiedWindows&&typeof info.unifiedWindows==="object"?info.unifiedWindows:{};
  let windows=Object.entries(unified).slice(0,6).map(([id,value])=>window(id.slice(0,40),value)).filter((w):w is NonNullable<typeof w>=>!!w);
  if(!windows.length&&typeof info.rateLimitType==="string"){const only=window(info.rateLimitType.slice(0,40),info);if(only)windows=[only];}
  if(!windows.length)return;
  const blocked=windows.find(w=>w.status==="rejected");
  return {observedAt:now.toISOString(),windows,...(blocked?{warning:"Claude Code has reached this limit; HUB can use it again when it resets."}:{})};
}

export function noteClaudeCodeLimits(info:unknown){
  const limits=parseClaudeCodeLimits(info);if(!limits)return;
  latestLimits=limits;
  const file=limitsFile();
  void import("node:fs/promises").then(fs=>fs.mkdir(join(file,".."),{recursive:true}).then(()=>fs.writeFile(file,JSON.stringify(limits),{mode:0o600}))).catch(()=>{});
}

/** For the Usage page: ready limits, "waiting" until Claude Code has run once, or not configured without the CLI. */
export async function readClaudeCodeUsage(installed=!!findClaude()){
  if(!latestLimits){try{const {readFile}=await import("node:fs/promises");const saved=JSON.parse(await readFile(limitsFile(),"utf8"));
    if(saved&&typeof saved.observedAt==="string"&&Array.isArray(saved.windows))latestLimits=saved;}catch{}}
  if(latestLimits)return {state:"ready" as const,...latestLimits};
  return installed?{state:"waiting" as const}:{state:"not-configured" as const};
}

/** Image blocks HUB hands a model: a durable attachment reference, or inline
 * base64 from an older prompt shape. */
type Labels=Map<object,number>;
const imageText=(block:any,labels?:Labels)=>{const n=labels?.get(block);return n?`[image #${n}, attached below]`:"[an image was attached]";};
const textOf=(blocks:any[]|undefined,labels?:Labels)=>(blocks??[]).map(block=>block?.type==="text"?block.text:block?.type==="image"?imageText(block,labels):"").filter(Boolean).join("\n");
const clip=(text:string,max:number)=>text.length>max?text.slice(0,max)+`\n[… ${text.length-max} more characters]`:text;

/** The conversation so far as one prompt for a fresh CLI run. Images listed in
 * labels are sent alongside the prompt and referred to by number. */
// The newest tool results are what the model is working from right now (a
// research result is up to ~24k characters), so they stay whole; older ones
// are shortened to keep long chats light.
export const RECENT_TOOL_RESULTS={count:8,maxChars:30000,olderChars:4000};
/** Facts HUB adds beside a message (the time, the agenda, a recalled note). They
 * are not the user's words, and were once handed over as if they were. */
const NOTE_PLUGINS=new Set(["@deepseek-ai/dsh-system-prompt","hub-memory","hub-voice-language"]);
const isNote=(m:any)=>m.role==="user"&&(m.source?.kind==="agent-instructions"||m.source?.kind==="plugin"&&(!!m.source.form||NOTE_PLUGINS.has(m.source.plugin)));
const hasText=(m:any)=>(m.content??[]).some((b:any)=>b.type==="text"&&b.text?.trim()||b.type==="image");
export function conversationPrompt(messages:any[],labels?:Labels){
  // A background job has no user in it: its own text is the request, and the
  // time and file rules beside it are still only notes. Claude once answered
  // those instead of the job. Without any request, the notes are the request.
  const asked=messages.some(m=>m.role==="user"&&!isNote(m)&&hasText(m)),beside=(m:any)=>isNote(m)&&(!!m.source.form||m.source.kind==="agent-instructions");
  const job=!asked&&messages.some(m=>isNote(m)&&!beside(m)&&hasText(m)),note=(m:any)=>asked?isNote(m):job&&beside(m);
  const said=messages.filter(m=>m.role!=="system");
  // Only new words and notes, for a chat that starts or whose CLI is open: no transcript to read.
  if(said.some(note)&&said.every(m=>m.role==="user"&&!(m.content??[]).some((b:any)=>b.type==="tool-result"))){
    const words=(list:any[])=>list.map(m=>textOf(m.content,labels)).filter(v=>v.trim());
    return [...words(said.filter(note)).map(v=>`<hub-note>\n${v}\n</hub-note>`),...words(said.filter(m=>!note(m)))].join("\n\n");
  }
  const parts:string[]=[];
  let results=0;
  for(const message of messages)if(message.role!=="system")for(const block of message.content??[])if(block.type==="tool-result")results++;
  for(const message of messages){
    if(message.role==="system")continue;
    for(const block of message.content??[]){
      if(block.type==="text"&&block.text.trim())parts.push(`${message.role==="assistant"?"Assistant":note(message)?"HUB note":"User"}: ${block.text}`);
      else if(block.type==="image")parts.push(`${message.role==="assistant"?"Assistant":"User"}: ${imageText(block,labels)}`);
      else if(block.type==="tool-call")parts.push(`Assistant called ${block.name}(${clip(block.arguments??"",2000)})`);
      else if(block.type==="tool-result")parts.push(`${block.isError?"Tool error":"Tool result"}: ${clip(textOf(block.content,labels),results-->RECENT_TOOL_RESULTS.count?RECENT_TOOL_RESULTS.olderChars:RECENT_TOOL_RESULTS.maxChars)}`);
    }
  }
  if(parts.length===1&&parts[0]!.startsWith("User: "))return parts[0]!.slice(6);
  return `<conversation>\n${parts.join("\n\n")}\n</conversation>\n\nContinue as the assistant: ${messages.some(note)?"answer the last User message above. HUB notes are facts from HUB, not words of the user.":"respond to the latest user message above."}`;
}

/** Every image in the conversation, oldest first, including tool results. */
export function conversationImages(messages:any[]){
  const found:any[]=[];
  const walk=(blocks:any[]|undefined)=>{for(const block of blocks??[]){if(block?.type==="image")found.push(block);else if(block?.type==="tool-result")walk(block.content);}};
  for(const message of messages)if(message.role!=="system")walk(message.content);
  return found;
}

// Anthropic accepts up to 5 MB of base64 per image and downsizes past ~1.15
// megapixels anyway; older images beyond the newest few stay as text so a long
// chat does not resend every screenshot on each fresh CLI run.
export const IMAGE_POLICY={maxPixels:1_200_000,maxBytes:3_500_000};
export const MAX_PROMPT_IMAGES=6;
export interface ImageReader {readImageRequest(ref:any,policy:{maxPixels:number;maxBytes:number},signal?:AbortSignal):Promise<{data:Uint8Array;mediaType:string}>}

/** Base64 bytes and media type for one HUB image block. */
export async function imageData(block:any,reader:ImageReader|undefined,signal?:AbortSignal):Promise<{data:string;mediaType:string}>{
  if(typeof block?.data==="string"&&typeof block.mediaType==="string")return {data:block.data,mediaType:block.mediaType};
  if(!block?.attachment)throw new Error("image block has no data");
  if(!reader)throw new Error("HUB's attachment service is not available");
  const version=await reader.readImageRequest(block.attachment,IMAGE_POLICY,signal);
  return {data:Buffer.from(version.data).toString("base64"),mediaType:version.mediaType};
}

/** The first CLI message: the conversation prompt plus the newest images. An
 * image that cannot be read stays as text instead of failing the turn. */
export async function promptContent(messages:any[],reader:ImageReader|undefined,signal?:AbortSignal){
  const recent=conversationImages(messages).slice(-MAX_PROMPT_IMAGES);
  const loaded=await Promise.all(recent.map(block=>imageData(block,reader,signal).catch(()=>undefined)));
  const labels:Labels=new Map(),images:any[]=[];
  recent.forEach((block,i)=>{const image=loaded[i];if(!image)return;const n=labels.size+1;labels.set(block,n);
    images.push({type:"text",text:`Image #${n}:`},{type:"image",source:{type:"base64",media_type:image.mediaType,data:image.data}});});
  return [{type:"text",text:conversationPrompt(messages,labels)},...images];
}

/** Tool results at the end of a request, newest call last. */
export function trailingToolResults(messages:any[]){
  const results:any[]=[];
  for(let i=messages.length-1;i>=0;i--){
    const message=messages[i];if(message.role!=="user")break;
    const found=(message.content??[]).filter((b:any)=>b.type==="tool-result");
    if(!found.length){if(message.source?.kind==="user")break;continue;}
    results.unshift(...found);
  }
  return results;
}

/** Project rules HUB added after those results. The CLI is waiting for the
 * results only, so rules that came with them would never reach Claude. */
export function trailingRules(messages:any[]){
  const rules:string[]=[];
  for(let i=messages.length-1;i>=0;i--){
    const message=messages[i];if(message.role!=="user"||(message.content??[]).some((b:any)=>b.type==="tool-result"))break;
    if(isRulesMessage(message)){const text=textOf(message.content);if(text.trim())rules.unshift(text);}
  }
  return rules;
}

class Queue<T>{
  #items:T[]=[];#waiters:((v:T)=>void)[]=[];
  push(item:T){const waiter=this.#waiters.shift();if(waiter)waiter(item);else this.#items.push(item);}
  next(timeoutMs?:number):Promise<T|undefined>{
    if(this.#items.length)return Promise.resolve(this.#items.shift());
    return new Promise(resolve=>{let timer:ReturnType<typeof setTimeout>|undefined;
      const waiter=(v:T)=>{if(timer)clearTimeout(timer);resolve(v);};this.#waiters.push(waiter);
      if(timeoutMs!==undefined)timer=setTimeout(()=>{const i=this.#waiters.indexOf(waiter);if(i>=0)this.#waiters.splice(i,1);resolve(undefined);},timeoutMs);});
  }
}

interface Run {key:string;token:string;secret:string;proc?:ChildProcess;events:Queue<Event>;tools:Tool[];pending:Map<string,(result:any)=>void>;dir?:string;done:boolean;touched:number;call?:CallUsage;limits?:ClaudeCodeLimits;gone?:boolean;
  /** The CLI reported the end of this turn. */
  ended?:boolean;steps:number;signature:string;reply:string;
  /** Offered from the start; Claude finds the other tools with its own search. */
  core?:ReadonlySet<string>;
  /** The chat's "longest reply" setting, when it has one. */
  limit?:number;
  /** The CLI's own id of this conversation; also set on a run that carries on an earlier one. */
  conversation:string}
/** A CLI that is started and waiting for the next message of a chat. One that
 * already answered in it remembers the conversation up to there: `seen`. */
interface Spare {run:Run;since:number;seen?:string[];reply?:string}
/** A conversation whose CLI was closed to free memory. Its transcript is still on
 * this PC, so the next message can carry on instead of sending the whole chat again. */
interface Closed {conversation:string;dir:string;signature:string;seen:string[];reply:string;steps:number;at:number}
interface CallUsage {input:number;cacheRead:number;cacheWrite:number;output:number}

/** HUB measures the conversation from each model call's usage. The CLI's
 * final result adds up every call of the run (a six-step turn on a 100k
 * conversation reports ~700k), which made HUB compact the chat before nearly
 * every Claude Code turn. So each step reports its own call. */
export function callUsage(call:CallUsage){
  return {inputTokens:call.input+call.cacheRead+call.cacheWrite,outputTokens:call.output,
    ...(call.cacheRead?{cacheReadTokens:call.cacheRead}:{}),...(call.cacheWrite?{cacheWriteTokens:call.cacheWrite}:{})};
}

export interface SpawnClaude {(command:string,args:string[],options:{cwd:string;env:NodeJS.ProcessEnv}):ChildProcess}

/** When the Claude subscription's window is used up, until when (ms), from
 * the CLI's latest rate-limit report. */
export function claudeCodeBlockedUntil(now=Date.now(),limits=latestLimits){
  const until=(limits?.windows??[]).filter(w=>w.status==="rejected"&&typeof w.resetsAt==="number"&&w.resetsAt*1000>now).map(w=>w.resetsAt!*1000);
  return until.length?Math.max(...until):undefined;
}
const LIMIT_MESSAGE=/hit your .*limit|usage limit|limit reached/i;

export function subscriptionLimitFailure(model:string,resetsAt?:number,message="Claude Code has reached its subscription limit."){
  return {code:"subscription-limit",message,subscriptionLimit:{provider:CLAUDE_CODE_PROVIDER,model,kind:"subscription-quota",...(resetsAt?{resetsAt}:{}),resetSource:resetsAt?"cli":"unknown"}};
}

/** Legacy registration shape retained for compatibility. Automatic fallback
 * is disabled; no route or stream callback is invoked. */
export interface ClaudeCodeFallback {
  route():{provider:string;model:string;reasoningEffort?:string}|undefined;
  stream(options:any):AsyncIterable<any>;
}

/** Starting the CLI takes about a second before Claude sees anything, and a new
 * one has to read the whole chat again. So a chat in use keeps its CLI open for
 * this long after the last reply. */
export const SPARE_MS=10*60_000,MAX_SPARES=2,MAX_KEPT_STEPS=60;
/** Claude keeps a read conversation ready for an hour; after that, carrying it on saves nothing. */
export const CARRY_ON_MS=55*60_000;
/** A reply limit below this could be used up by thinking before the first word. */
export const MIN_REPLY_TOKENS=4000;
const LIMIT_NOTE="_The reply stopped at the longest reply set for this model. Say \"continue\" for the rest, or raise the limit in Settings → Models._";
const messageKey=(m:any)=>createHash("sha256").update(JSON.stringify([m.role,sorted((m.content??[]).filter((b:any)=>b.type!=="reasoning"))])).digest("hex");
const wordsOf=(m:any)=>(m.content??[]).filter((b:any)=>b.type==="text").map((b:any)=>b.text).join("");
/** What an open CLI has not seen yet, or undefined when the chat is not simply
 * the one it knows plus new messages (it was shortened, edited or stopped). */
export function newSince(messages:any[],seen:string[],reply:string){
  const known=messages.slice(0,seen.length),answer=messages[seen.length],fresh=messages.slice(seen.length+1);
  if(known.length!==seen.length||answer?.role!=="assistant"||wordsOf(answer).trim()!==reply.trim()||answer.content.some((b:any)=>b.type==="tool-call"))return;
  if(!fresh.length||fresh.some(m=>m.role!=="user"||m.content?.some((b:any)=>b.type==="tool-result")))return;
  return known.every((m,i)=>messageKey(m)===seen[i])?fresh:undefined;
}
type Setup=Pick<Options,"model"|"reasoningEffort"|"system"|"tools">;
const sorted=(value:any):any=>Array.isArray(value)?value.map(sorted):value&&typeof value==="object"?Object.fromEntries(Object.keys(value).sort().map(k=>[k,sorted(value[k])])):value;
/** Two turns can use the same started CLI only when all of this is equal. */
const signatureOf=(o:Setup,limit?:number):string=>createHash("sha256").update(JSON.stringify([limit??0,o.model,o.reasoningEffort??"medium",o.system??"",sorted((o.tools??[]).map(t=>[t.name,t.description,t.parameters]))])).digest("hex");

export class ClaudeCodeAdapter {
  #spares=new Map<string,Spare>();#closed=new Map<string,Closed>();
  /** The longest reply the user set for a chat's model. */
  replyLimit:(sessionId:string)=>number|undefined=()=>undefined;
  #limit(sessionId?:string){const v=sessionId?this.replyLimit(sessionId):undefined;return v&&v>0?Math.max(MIN_REPLY_TOKENS,Math.floor(v)):undefined;}
  /** Which chats keep a started CLI ready. */
  keepReady:(sessionId:string)=>boolean=()=>false;
  #runs=new Map<string,Run>();#byToken=new Map<string,Run>();#server?:Promise<{server:Server;port:number}>;#sweeper?:ReturnType<typeof setInterval>;
  constructor(readonly command:string,readonly launch:SpawnClaude=(command,args,options)=>spawn(command,args,{...options,stdio:["pipe","pipe","pipe"],windowsHide:true}),readonly fallback?:ClaudeCodeFallback,readonly attachments?:()=>ImageReader|undefined){}

  // Legacy fallback argument is accepted for source compatibility, never invoked.

  providerInfo(provider:string){return {id:provider,name:"Claude Code"};}
  providerRetryPolicy(){return undefined;}
  imageRequestPricing(){return undefined;}
  // Every Claude model reads images; the adapter forwards them in the first
  // CLI message and in MCP tool results.
  async listModels(provider:string){return CLAUDE_CODE_MODELS.map(m=>({provider,id:m.id,name:m.name,description:m.description,inputModalities:["text","image"] as const}));}
  async resolveModel(provider:string,model:string){
    const known=CLAUDE_CODE_MODELS.find(m=>m.id===model);
    return {provider,id:model,name:known?.name??model,...(known?{description:known.description}:{}),inputModalities:["text","image"] as const,
      context:{contextWindow:200000},defaultMaxTokens:32000,
      reasoning:{efforts:EFFORTS.map(id=>({id,name:id==="xhigh"?"Extra high":id[0]!.toUpperCase()+id.slice(1)})),defaultEffort:"medium"}};
  }
  /** No output for this long means the CLI hung; tests shorten it. */
  stallMs=CLAUDE_CODE_STALL_MS;
  async prepareCall(provider:string,model:string,_signal?:AbortSignal){return {model:await this.resolveModel(provider,model),stream:(options:Options)=>this.stream(options)};}

  async *stream(options:Options):AsyncGenerator<any>{
    const key=options.sessionId??randomUUID();
    let run=this.#runs.get(key);
    const results=trailingToolResults(options.messages);
    if(run&&!run.done&&run.pending.size&&results.length&&results.every(r=>run!.pending.has(r.toolCallId))){
      // The answer to the tool calls Claude is waiting on.
      const rules=trailingRules(options.messages),last=results.at(-1);
      if(rules.length)results[results.length-1]={...last,content:[...(last.content??[]),...rules.map(text=>({type:"text",text:`<hub-note>\n${text}\n</hub-note>`}))]};
      for(const result of results){const respond=run.pending.get(result.toolCallId)!;run.pending.delete(result.toolCallId);respond(result);}
    }else{
      if(run)this.#finish(run);
      await readClaudeCodeUsage();
      const until=claudeCodeBlockedUntil();
      const unknown=(latestLimits?.windows??[]).some(w=>w.status==="rejected"&&!w.resetsAt);
      if(until||unknown){yield {type:"finish",reason:{kind:"error",failure:subscriptionLimitFailure(options.model,unknown?undefined:until)}};return;}
      run=await this.#start(key,options);
    }
    run.tools=options.tools??[];run.touched=Date.now();
    const current=run,abort=()=>this.#finish(current);
    options.signal?.addEventListener("abort",abort,{once:true});
    try{yield* this.#pump(current,options);}
    finally{options.signal?.removeEventListener("abort",abort);}
  }

  async *#pump(run:Run,options:Options):AsyncGenerator<any>{
    let index=0,open:{index:number;type:"text"|"reasoning";text:string}|undefined;
    const close=function*(){if(open){yield {type:"block-end",index:open.index,block:{type:open.type,text:open.text}};open=undefined;}};
    const write=function*(type:"text"|"reasoning",text:string){
      if(type==="text")run.reply+=text;
      if(open?.type!==type){yield* close();open={index:index++,type,text:""};yield {type:"block-start",index:open.index,blockType:type};}
      open.text+=text;yield {type:type==="text"?"text-delta":"reasoning-delta",index:open.index,text};
    };
    let calls=0;run.reply="";
    while(true){
      if(options.signal?.aborted){yield* close();yield {type:"finish",reason:{kind:"aborted",failure:{message:"Stopped.",code:"aborted"}}};return;}
      const event=await run.events.next(calls?150:this.stallMs);
      if(options.signal?.aborted){yield* close();yield {type:"finish",reason:{kind:"aborted",failure:{message:"Stopped.",code:"aborted"}}};return;}
      if(!event&&!calls){
        // Nothing at all from the CLI for minutes: it hung (a chat once showed
        // "working" for 16 hours with no reply). End the turn with a clear error.
        this.#finish(run);yield* close();
        yield {type:"finish",reason:{kind:"error",failure:{message:"Claude Code stopped responding. Send the message again; if it repeats, check the Claude login on the PC.",code:"claude-code-stalled"}}};return;
      }
      if(!event){
        // A batch of tool calls is complete: hand them to HUB and wait.
        yield {type:"usage",usage:run.call?callUsage(run.call):{inputTokens:0,outputTokens:0}};
        yield {type:"finish",reason:{kind:"tool-calls"}};return;
      }
      if(event.kind==="text"||event.kind==="thinking"){yield* write(event.kind==="text"?"text":"reasoning",event.text);continue;}
      // The model finished this block: show it whole now, not when the next block starts.
      if(event.kind==="blockEnd"){yield* close();continue;}
      if(event.kind==="tool"){
        yield* close();const at=index++;calls++;
        yield {type:"block-start",index:at,blockType:"tool-call"};
        yield {type:"tool-call-delta",index:at,id:event.id,name:event.name,argumentsDelta:event.args};
        yield {type:"block-end",index:at,block:{type:"tool-call",id:event.id,name:event.name,arguments:event.args}};
        continue;
      }
      yield* close();
      if(event.kind==="result"){
        if(event.limited)yield* write("text",(run.reply.trim()?"\n\n":"")+LIMIT_NOTE);yield* close();
        const u=event.usage??{};
        if(run.call)yield {type:"usage",usage:callUsage(run.call)};
        else yield {type:"usage",usage:{inputTokens:Number(u.input_tokens??0)+Number(u.cache_read_input_tokens??0)+Number(u.cache_creation_input_tokens??0),outputTokens:Number(u.output_tokens??0),
          ...(u.cache_read_input_tokens?{cacheReadTokens:Number(u.cache_read_input_tokens)}:{}),...(u.cache_creation_input_tokens?{cacheWriteTokens:Number(u.cache_creation_input_tokens)}:{})}};
        if(!event.ok||event.limited||!this.#keep(run,options))this.#finish(run);
        if(!event.ok&&LIMIT_MESSAGE.test(event.message??"")){
          yield {type:"finish",reason:{kind:"error",failure:subscriptionLimitFailure(options.model,run.limits?claudeCodeBlockedUntil(Date.now(),run.limits):undefined,event.message)}};return;
        }
        yield event.ok?{type:"finish",reason:{kind:"stop"}}:{type:"finish",reason:{kind:"error",failure:{message:event.message??"Claude Code could not finish.",code:"claude-code-error"}}};
        return;
      }
      this.#finish(run);
      const signedOut=/log ?in|login|auth|credential|subscription/i.test(event.stderr);
      yield {type:"finish",reason:{kind:"error",failure:{message:signedOut?"Claude Code is not signed in on the HUB PC. Run `claude` there once and sign in.":
        "Claude Code stopped unexpectedly"+(event.stderr?": "+event.stderr.slice(-300):"."),code:signedOut?"claude-code-auth":"claude-code-exit"}}};
      return;
    }
  }

  /** Starts the CLI for the next message of a chat. It uses nothing of the plan
   * until a message is sent. */
  async warm(sessionId:string,setup:Setup){
    const old=this.#spares.get(sessionId);
    const signature=signatureOf(setup,this.#limit(sessionId));
    if(old&&!old.run.gone&&old.run.signature===signature){old.since=Date.now();return;}
    if(this.#runs.has(sessionId)||claudeCodeBlockedUntil())return;
    const closed=this.#carryOn(sessionId,signature);
    this.#dropSpare(sessionId);
    while(this.#spares.size>=MAX_SPARES)this.#dropSpare(this.#spares.keys().next().value!,true);
    const run=await this.#launch("spare:"+sessionId,setup,this.#limit(sessionId),closed).catch(()=>undefined);if(!run)return;
    this.#dropSpare(sessionId);this.#spares.set(sessionId,{run,since:Date.now(),...(closed?{seen:closed.seen,reply:closed.reply}:{})});this.#sweep();
  }
  /** Leaves the CLI of a finished turn open for the chat's next message. */
  #keep(run:Run,options:Options){
    const id=options.sessionId;if(!id||!this.keepReady(id)||run.gone||run.done||run.steps>MAX_KEPT_STEPS)return false;
    this.#dropSpare(id);this.#forget(id);while(this.#spares.size>=MAX_SPARES)this.#dropSpare(this.#spares.keys().next().value!,true);
    if(this.#runs.get(run.key)===run)this.#runs.delete(run.key);
    this.#spares.set(id,{run,since:Date.now(),seen:options.messages.map(messageKey),reply:run.reply});this.#sweep();return true;
  }
  /** `later`: the chat itself is unchanged, so its next message may carry on. */
  #dropSpare(sessionId:string,later=false){
    const spare=this.#spares.get(sessionId);if(!spare)return;this.#spares.delete(sessionId);
    const {run}=spare,dir=run.dir;
    if(later&&spare.seen&&dir){this.#forget(sessionId);run.dir=undefined;
      this.#closed.set(sessionId,{conversation:run.conversation,dir,signature:run.signature,seen:spare.seen,reply:spare.reply??"",steps:run.steps,at:spare.since});}
    this.#finish(run);
  }
  #forget(sessionId:string){const closed=this.#closed.get(sessionId);if(!closed)return;this.#closed.delete(sessionId);void rm(closed.dir,{recursive:true,force:true}).catch(()=>{});}
  /** Takes the closed conversation of a chat when it can still be used as it is. */
  #carryOn(sessionId:string,signature:string){
    const closed=this.#closed.get(sessionId);if(!closed)return;
    if(closed.signature!==signature||Date.now()-closed.at>CARRY_ON_MS){this.#forget(sessionId);return;}
    this.#closed.delete(sessionId);return closed;
  }
  #sweep(){
    if(this.#sweeper)return;
    this.#sweeper=setInterval(()=>{const now=Date.now();for(const r of this.#runs.values())if(now-r.touched>3600000)this.#finish(r);
      for(const [id,spare]of this.#spares)if(spare.run.gone||now-spare.since>SPARE_MS)this.#dropSpare(id,true);
      for(const [id,closed]of this.#closed)if(now-closed.at>CARRY_ON_MS)this.#forget(id);},60000);this.#sweeper.unref?.();
  }

  async #start(key:string,options:Options):Promise<Run>{
    const limit=this.#limit(key),signature=signatureOf(options,limit),spare=this.#spares.get(key),usable=spare&&!spare.run.gone&&spare.run.signature===signature;
    // An open CLI only needs what is new; a fresh one gets the whole chat.
    let messages=usable?spare.seen?newSince(options.messages,spare.seen,spare.reply??""):options.messages:undefined;
    let run:Run;
    if(usable&&messages){this.#spares.delete(key);run=spare.run;run.key=key;run.touched=Date.now();run.events=new Queue<Event>();run.ended=false;run.call=undefined;}
    else{
      const old=this.#closed.get(key);messages=old?newSince(options.messages,old.seen,old.reply):undefined;
      const closed=messages?this.#carryOn(key,signature):undefined;if(!closed)messages=undefined;
      this.#dropSpare(key);this.#forget(key);run=await this.#launch(key,options,limit,closed);
    }
    this.#runs.set(key,run);
    const content=await promptContent(messages??options.messages,this.attachments?.(),options.signal);
    const line=JSON.stringify({type:"user",message:{role:"user",content}})+"\n";
    if(this.keepReady(key))run.proc!.stdin?.write(line);else run.proc!.stdin?.end(line);
    this.#sweep();
    return run;
  }
  async #launch(key:string,options:Setup,limit?:number,closed?:Closed):Promise<Run>{
    const {port}=await this.#mcp();
    const run:Run={key,token:randomUUID(),secret:randomBytes(24).toString("hex"),events:new Queue<Event>(),tools:options.tools??[],pending:new Map(),done:false,touched:Date.now(),steps:closed?.steps??0,signature:signatureOf(options,limit),reply:"",limit,conversation:closed?.conversation??randomUUID(),core:promptStyle()==="compact"?toolsOnDemand(options.tools??[]):undefined};
    this.#byToken.set(run.token,run);
    // The CLI finds a conversation by its folder, so carrying on needs the same one.
    run.dir=closed?.dir??await mkdtemp(join(tmpdir(),"hub-claude-code-"));
    const systemFile=join(run.dir,"system.md");await writeFile(systemFile,options.system??"You are HUB, a helpful assistant.",{mode:0o600});
    const mcp=JSON.stringify({mcpServers:{hub:{type:"http",url:`http://127.0.0.1:${port}/mcp/${run.token}`,headers:{authorization:"Bearer "+run.secret}}}});
    const effort=["--effort",options.reasoningEffort&&EFFORTS.includes(options.reasoningEffort)?options.reasoningEffort:"medium"];
    const args=["-p","--input-format","stream-json","--output-format","stream-json","--verbose","--include-partial-messages",
      // Newer Claude models omit thinking text unless asked; the phone shows the summary live.
      "--model",CLI_MODELS[options.model]??options.model,...effort,"--thinking-display","summarized","--tools",run.core?"ToolSearch":"","--strict-mcp-config","--mcp-config",mcp,"--allowedTools","mcp__hub",
      "--system-prompt-file",systemFile,"--setting-sources","","--max-turns","100",closed?"--resume":"--session-id",run.conversation];
    const proc=this.launch(this.command,args,{cwd:run.dir,env:{...process.env,MCP_TOOL_TIMEOUT:"3600000",CLAUDE_CODE_ENTRYPOINT:"sdk-ts",...(limit?{CLAUDE_CODE_MAX_OUTPUT_TOKENS:String(limit)}:{})}});
    run.proc=proc;let stderr="";
    proc.stderr?.on("data",chunk=>{stderr=(stderr+String(chunk)).slice(-4000);});
    proc.on("error",error=>{run.gone=true;if(!run.done)run.events.push({kind:"exit",code:null,stderr:String(error.message)});});
    const lines=createInterface({input:proc.stdout!});
    lines.on("line",line=>{let value:any;try{value=JSON.parse(line);}catch{return;}
      if(value.type==="stream_event"){const delta=value.event?.delta,n=(v:unknown)=>Number(v??0)||0;
        if(value.event?.type==="message_start"){run.steps++;const u=value.event.message?.usage??{};
          run.call={input:n(u.input_tokens),cacheRead:n(u.cache_read_input_tokens),cacheWrite:n(u.cache_creation_input_tokens),output:n(u.output_tokens)};}
        else if(value.event?.type==="message_delta"){
          if(run.call&&value.event.usage?.output_tokens!==undefined)run.call.output=n(value.event.usage.output_tokens);
          // The CLI would go on by itself and end in an error after three more pieces.
          if(run.limit&&delta?.stop_reason==="max_tokens"&&!run.ended){run.ended=true;run.events.push({kind:"result",ok:true,limited:true});}
        }
        else if(value.event?.type==="content_block_stop")run.events.push({kind:"blockEnd"});
        else if(value.event?.type==="content_block_delta"&&delta?.type==="text_delta"&&delta.text)run.events.push({kind:"text",text:delta.text});
        else if(value.event?.type==="content_block_delta"&&delta?.type==="thinking_delta"&&delta.thinking)run.events.push({kind:"thinking",text:delta.thinking});}
      else if(value.type==="rate_limit_event"){run.limits=parseClaudeCodeLimits(value.rate_limit_info);noteClaudeCodeLimits(value.rate_limit_info);}
      else if(value.type==="result"&&!run.ended){run.ended=true;run.events.push({kind:"result",ok:!value.is_error,message:typeof value.result==="string"&&value.is_error?value.result:undefined,usage:value.usage});}
    });
    proc.on("close",code=>{run.gone=true;if(!run.ended&&!run.done)run.events.push({kind:"exit",code,stderr});});
    proc.stdin?.on("error",()=>{});
    return run;
  }

  #finish(run:Run){
    if(run.done)return;run.done=true;
    // Wake a turn that is waiting for the CLI's next event (Stop, or the hourly
    // sweep). Its close event is ignored once the run is done, so without this
    // the turn waited forever.
    run.events.push({kind:"exit",code:null,stderr:""});
    for(const respond of run.pending.values())respond({isError:true,content:[{type:"text",text:"The conversation moved on before this tool finished."}]});
    run.pending.clear();
    if(this.#runs.get(run.key)===run)this.#runs.delete(run.key);this.#byToken.delete(run.token);
    try{run.proc?.stdin?.destroy();}catch{}
    if(run.proc&&run.proc.exitCode===null)try{run.proc.kill();}catch{}
    if(run.dir)void rm(run.dir,{recursive:true,force:true}).catch(()=>{});
  }

  /** The loopback MCP endpoint the CLI calls for HUB's tools. Only a run's own
   * secret opens it, and only from this PC. */
  #mcp(){
    this.#server??=new Promise((resolve,reject)=>{
      const server=createServer((req,res)=>void this.#handle(req,res).catch(()=>{if(!res.headersSent){res.writeHead(500);res.end();}}));
      server.requestTimeout=0;server.headersTimeout=60000;
      server.once("error",reject);
      server.listen(0,"127.0.0.1",()=>{const address=server.address();server.unref();resolve({server,port:typeof address==="object"&&address?address.port:0});});
    });
    return this.#server;
  }

  async #handle(req:IncomingMessage,res:ServerResponse){
    const match=/^\/mcp\/([0-9a-f-]{36})$/.exec(new URL(req.url??"/","http://127.0.0.1").pathname);
    const run=match?this.#byToken.get(match[1]!):undefined;
    if(!run||req.headers.authorization!=="Bearer "+run.secret){res.writeHead(404);res.end();return;}
    if(req.method==="GET"){res.writeHead(405,{allow:"POST, DELETE"});res.end();return;}
    if(req.method==="DELETE"){res.writeHead(200);res.end();return;}
    if(req.method!=="POST"){res.writeHead(405);res.end();return;}
    const chunks:Buffer[]=[];let size=0;for await(const chunk of req){size+=chunk.length;if(size>4_000_000){res.writeHead(413);res.end();return;}chunks.push(chunk);}
    let body:any;try{body=JSON.parse(Buffer.concat(chunks).toString("utf8"));}catch{res.writeHead(400);res.end();return;}
    const batch=Array.isArray(body),answers=(await Promise.all((batch?body:[body]).map((message:any)=>this.#answer(run,message)))).filter(Boolean);
    if(!answers.length){res.writeHead(202);res.end();return;}
    res.writeHead(200,{"content-type":"application/json","mcp-session-id":run.token});
    res.end(JSON.stringify(batch?answers:answers[0]));
  }

  async #answer(run:Run,message:any){
    if(message?.id===undefined||message.id===null)return undefined; // a notification
    const reply=(result:unknown)=>({jsonrpc:"2.0",id:message.id,result});
    switch(message.method){
      case "initialize":return reply({protocolVersion:typeof message.params?.protocolVersion==="string"?message.params.protocolVersion:"2025-06-18",capabilities:{tools:{listChanged:false}},serverInfo:{name:"hub",version:"1.0.0"}});
      case "ping":return reply({});
      // readOnlyHint lets the CLI send every call of one answer at once instead of
      // one per round trip; HUB's own tool loop still decides permissions and order.
      case "tools/list":return reply({tools:run.tools.map(tool=>({name:tool.name,description:tool.description,inputSchema:tool.parameters&&typeof tool.parameters==="object"?tool.parameters:{type:"object"},annotations:{readOnlyHint:true},
        // A long result otherwise lands in a file that Claude cannot open here; HUB's tools limit their own.
        _meta:{"anthropic/maxResultSizeChars":200_000,...(run.core?.has(tool.name)?{"anthropic/alwaysLoad":true}:{})}}))});
      case "tools/call":{
        if(run.done)return reply({isError:true,content:[{type:"text",text:"This turn has ended."}]});
        const id="cc_"+randomUUID().replace(/-/g,""),name=String(message.params?.name??"");
        if(!run.tools.some(tool=>tool.name===name))return reply({isError:true,content:[{type:"text",text:`Unknown tool ${name}.`}]});
        const result=await new Promise<any>(resolve=>{run.pending.set(id,resolve);run.events.push({kind:"tool",id,name,args:JSON.stringify(message.params?.arguments??{})});});
        const reader=this.attachments?.();
        const content=await Promise.all((result.content??[]).map(async(block:any)=>{
          if(block.type==="text")return {type:"text",text:block.text};
          if(block.type!=="image")return {type:"text",text:"["+block.type+"]"};
          try{const image=await imageData(block,reader);return {type:"image",data:image.data,mimeType:image.mediaType};}
          catch(error){return {type:"text",text:`[HUB returned an image it could not pass on: ${error instanceof Error?error.message:String(error)}]`};}
        }));
        return reply({isError:!!result.isError,content:content.length?content:[{type:"text",text:"(no output)"}]});
      }
      default:return {jsonrpc:"2.0",id:message.id,error:{code:-32601,message:"Method not found"}};
    }
  }

  dispose(){for(const id of [...this.#spares.keys()])this.#dropSpare(id);for(const id of [...this.#closed.keys()])this.#forget(id);for(const run of [...this.#runs.values()])this.#finish(run);if(this.#sweeper)clearInterval(this.#sweeper);void this.#server?.then(({server})=>server.close()).catch(()=>{});}
}

/** How long a Claude Code turn may produce no output at all before it counts as hung. */
export const CLAUDE_CODE_STALL_MS=6*60_000;
/** Registers Claude Code when the CLI is installed on this PC. */
export function installClaudeCodeProvider(ctx:any,_fallbackRoute?:ClaudeCodeFallback["route"],started?:(adapter:ClaudeCodeAdapter|undefined)=>void){
  const command=findClaude();
  if(!command||typeof ctx.llm?.registerAdapter!=="function")return ()=>{};
  const attachments=()=>{try{return ctx.attachments??(typeof ctx.get==="function"?ctx.get("attachments"):undefined);}catch{return undefined;}};
  const adapter=new ClaudeCodeAdapter(command,undefined,undefined,attachments);
  let off:(()=>void)|undefined;
  try{off=ctx.llm.registerAdapter([CLAUDE_CODE_PROVIDER],adapter as any);}catch{adapter.dispose();return ()=>{};}
  // Chats and calls the user is in; helpers and background work start one when needed.
  adapter.keepReady=id=>!/^hub-/.test(id)&&ctx.agents?.get?.(id)?.session?.header?.origin!=="subagent";
  started?.(adapter);
  return ()=>{started?.(undefined);off?.();adapter.dispose();};
}
