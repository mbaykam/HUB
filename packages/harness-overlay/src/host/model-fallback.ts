import {randomUUID} from "node:crypto";
import type {HubCharactersState} from "../character-contract.ts";
import {claudeCodeBlockedUntil,CLAUDE_CODE_PROVIDER} from "./claude-code-provider.ts";
import {isOutOfCredit,isQuotaFailure} from "./operation-failure.ts";

/**
 * The second model of a mode. When the mode's own model cannot be reached or
 * does not work, the same reply goes on with this one, once, and the chat shows
 * it. A model request that failed has started no tool, and finished tools stay
 * in the history, so nothing is done twice.
 */
export interface ModelRoute {provider:string;model:string;reasoningEffort?:string;temperature?:number;maxTokens?:number}
export type SwitchWhy="limit"|"credit"|"signed-out"|"unreachable"|"error";
/** What an agent runs on, and what takes over. */
export interface FallbackPlan {route:ModelRoute;fallback?:ModelRoute|null;
  /** The mode this belongs to, in the user's words. */
  title?:string;
  /** False where the user must not get another model, or the budget does not allow it. */
  allowed?:boolean}
export interface ModelSwitch {from:ModelRoute;to:ModelRoute;why:SwitchWhy;message:string;until?:number}
interface Failure {message:string;code:string;status?:number;subscriptionLimit?:{resetsAt?:number}}
interface Rest {until:number;why:SwitchWhy;message:string;code:string}
interface Turn {turn:number;stage:"own"|"fallback"|"back";change?:ModelSwitch;marked:boolean;quota:boolean;own:ModelRoute;tries:number}

const MINUTE=60_000;
/** A short break in the connection is tried again on the same model, this many
 * times: the loop's own five would keep the user waiting for a quarter of a minute. */
const OWN_TRIES=2;
/** How long a model that could not be reached is left alone, so that the next
 * messages do not wait for it again; a used-up one rests until it resets. */
export const UNREACHABLE_REST_MS=5*MINUTE,LIMIT_REST_MS=15*MINUTE;
export const FALLBACK_MARK="hub-fallback:",RETURN_MARK="hub-return";
export const routeKey=(r:{provider:string;model:string})=>r.provider+"/"+r.model;
export const sameModel=(a?:{provider:string;model:string}|null,b?:{provider:string;model:string}|null)=>!!a&&!!b&&routeKey(a)===routeKey(b);

/** The fallback the user chose for a mode. */
export function fallbackOf(s:HubCharactersState,id:string):ModelRoute|undefined{
  const own=s.characters.find(c=>c.id===id)?.route,spare=s.modes?.find(m=>m.id===id)?.fallback??undefined;
  return own&&spare&&!sameModel(own,spare)?spare:undefined;
}

/** Why the user gets another model. A refusal or a stop by the user is an
 * answer, not a broken model. */
export function switchWhy(failure:{message?:string;code?:string;status?:number}):SwitchWhy|undefined{
  const code=String(failure.code??""),message=String(failure.message??"");
  if(/^aborted$/i.test(code)||/refus|content.?filter|moderation|safety/i.test(code))return;
  if(isOutOfCredit(code,message)||failure.status===402)return "credit";
  if(isQuotaFailure(failure)||/^You have hit your .{0,40}limit/i.test(message))return "limit";
  if(/^(INVALID_CREDENTIAL|claude-code-auth)$/i.test(code)||failure.status===401||failure.status===403)return "signed-out";
  if(/^(RATE_LIMIT|SERVER|TIMEOUT|TRANSPORT|EMPTY_RESPONSE|NO_ADAPTER|claude-code-stalled|claude-code-exit)$/i.test(code)||/TIMEOUT/i.test(code)||(failure.status??0)>=500||failure.status===429||failure.status===408)return "unreachable";
  return "error";
}
function restOf(why:SwitchWhy,failure:Failure,route:ModelRoute,now:number):number|undefined{
  if(why==="limit"){
    const at=Number(failure.subscriptionLimit?.resetsAt)||(route.provider===CLAUDE_CODE_PROVIDER?claudeCodeBlockedUntil(now)??0:0);
    return at>now?at+MINUTE:now+LIMIT_REST_MS;
  }
  if(why==="credit")return now+LIMIT_REST_MS;
  // One request a model cannot take says nothing about the next one.
  return why==="error"?undefined:now+UNREACHABLE_REST_MS;
}

/** Writes the switch into the chat. HUB may not add event types of its own
 * to a chat (one holding such an event could not be opened again), so it is written as what it is:
 * a retry of the model request, with the names in its policy key. */
function mark(agent:any,turn:number,step:number,provider:string,policyKey:string,failure:{message:string;code:string}){
  const retryId=randomUUID();
  try{
    agent.session.append("llm/retry",{retryId,turn,step,provider,mode:"normal",policyKey,retry:1,maxRetries:1,delayMs:0,failure:{message:failure.message||"The model did not answer.",code:failure.code||"UNKNOWN"}});
    agent.session.append("llm/retry-started",{retryId,turn,step,retry:1});
  }catch{/* The reply matters more than its mark. */}
}

export class ModelFallbacks {
  readonly #rests=new Map<string,Rest>();
  readonly #turns=new Map<string,Turn>();
  readonly #steps=new Map<string,{turn:number;step:number}>();
  readonly #plans=new Map<string,(agent:any)=>FallbackPlan|undefined>();
  readonly #told=new Map<string,(change:ModelSwitch)=>void>();
  /** The name people know a model by. */
  nameOf:(route:ModelRoute)=>Promise<string>=async route=>route.model;
  readonly now:()=>number;
  constructor(now:()=>number=()=>Date.now()){this.now=now;}

  /** Why this model is left alone right now; nothing when it can be asked. */
  resting(route:ModelRoute):Rest|undefined{
    const key=routeKey(route),rest=this.#rests.get(key);
    if(rest&&rest.until<=this.now()){this.#rests.delete(key);return;}
    return rest;
  }
  rest(route:ModelRoute,failure:Failure,why=switchWhy(failure)){
    if(!why)return;
    const until=restOf(why,failure,route,this.now());
    if(until)this.#rests.set(routeKey(route),{until,why,message:failure.message,code:failure.code});
    return until;
  }
  /** The user chose this model again, so it gets its chance at once. */
  wake(route?:ModelRoute|null){if(route)this.#rests.delete(routeKey(route));}

  /** What this agent's next request goes to. */
  routeNow(id:string,plan:FallbackPlan|undefined):ModelRoute|undefined{
    if(!plan)return;
    const turn=this.#turns.get(id);
    if(turn&&sameModel(turn.own,plan.route))return turn.stage==="fallback"?turn.change!.to:plan.route;
    return plan.fallback&&plan.allowed!==false&&this.resting(plan.route)?plan.fallback:plan.route;
  }
  /** Whether this agent answers on its fallback in this turn. */
  standingIn(id:string){const turn=this.#turns.get(id);return turn?.stage==="fallback"?turn.change:undefined;}

  /** Follows one agent. `plan` is asked at every request; `told` hears of a switch once. */
  attach(id:string,agentCtx:any,plan:(agent:any)=>FallbackPlan|undefined,told?:(change:ModelSwitch)=>void){
    this.#plans.set(id,plan);if(told)this.#told.set(id,told);
    const offRequest=agentCtx.on("agent/request",async({agent,turn,step}:any,next:()=>Promise<any>)=>{
      if(agent.id!==id)return next();
      const current=this.#turns.get(id);if(current&&current.turn!==turn)this.#turns.delete(id);
      this.#steps.set(id,{turn,step});
      const now=plan(agent),config=await next();if(!now)return config;
      if(now.fallback&&!this.#turns.has(id))this.#begin(id,turn,now);
      const route=this.routeNow(id,now)!;
      // The request already goes there, with everything the mode or task set.
      if(sameModel(route,config))return config;
      const {reasoningEffort:_effort,temperature:_temperature,maxTokens:_most,...base}=config;
      return {...base,...route};
    },{prepend:true});
    const offError=agentCtx.on("agent/request-error",async({agent,turn,step,failure,signal}:any,next:()=>Promise<any>)=>{
      if(agent.id!==id)return next();
      const now=plan(agent),state=this.#turns.get(id),why=switchWhy(failure);
      const enough=why==="unreachable"&&!!now?.fallback&&now.allowed!==false&&state?.stage==="own"&&state.turn===turn&&state.tries++>=OWN_TRIES;
      // Its own retries and the shortening of a long chat come first.
      const action=enough?undefined:await next();if(action?.kind==="retry"||signal.aborted)return action;
      if(!now?.fallback||!state||state.turn!==turn||!why||!sameModel(state.own,now.route))return action;
      if(state.stage==="own"){
        const until=this.rest(now.route,failure,why);
        if(now.allowed===false)return action;
        const change:ModelSwitch={from:now.route,to:now.fallback,why,message:failure.message,...(until?{until}:{})};
        this.#turns.set(id,{...state,stage:"fallback",change,marked:true,quota:why==="limit"});
        await this.#show(agent,turn,step,now.route.provider,change,now.title,failure.code);
        if(signal.aborted)return action;
        return {kind:"retry"};
      }
      if(state.stage==="fallback"){
        this.rest(state.change!.to,failure,why);
        // Both failed. When the own model is only used up, the turn ends with
        // that, so the chat can go on by itself once the plan resets.
        if(state.quota){this.#turns.set(id,{...state,stage:"back"});mark(agent,turn,step,state.change!.to.provider,RETURN_MARK,failure);return {kind:"retry"};}
      }
      return action;
    },{prepend:true});
    return ()=>{offRequest?.();offError?.();this.forget(id);};
  }
  #begin(id:string,turn:number,plan:FallbackPlan){
    const rest=plan.allowed===false?undefined:this.resting(plan.route);
    this.#turns.set(id,{turn,own:plan.route,marked:false,tries:0,quota:rest?.why==="limit",...(rest?{stage:"fallback",change:{from:plan.route,to:plan.fallback!,why:rest.why,message:rest.message,until:rest.until}}:{stage:"own"})});
  }
  async #show(agent:any,turn:number,step:number,provider:string,change:ModelSwitch,title?:string,code="UNKNOWN"){
    const name=(r:ModelRoute)=>Promise.race([this.nameOf(r).catch(()=>r.model),new Promise<string>(done=>setTimeout(done,1500,r.model).unref?.())]);
    const [from,to]=await Promise.all([name(change.from),name(change.to)]);
    mark(agent,turn,step,provider,FALLBACK_MARK+JSON.stringify({from,to,why:change.why,...(title?{mode:title}:{}),...(change.until?{until:change.until}:{})}),{message:change.message,code});
    try{this.#told.get(agent.id)?.(change);}catch{/* Telling must not stop the reply. */}
  }
  /** A turn that starts on the fallback shows it too, before the first word. */
  async *stream(agent:any,options:any,next:()=>AsyncIterable<any>):AsyncGenerator<any>{
    const state=this.#turns.get(agent.id),at=this.#steps.get(agent.id);
    if(state?.stage==="fallback"&&!state.marked&&at&&at.turn===state.turn&&state.change&&options.provider===state.change.to.provider&&options.model===state.change.to.model){
      state.marked=true;await this.#show(agent,at.turn,at.step,options.provider,state.change,this.#plans.get(agent.id)?.(agent)?.title);
    }
    yield* next();
  }
  forget(id:string){this.#turns.delete(id);this.#steps.delete(id);this.#plans.delete(id);this.#told.delete(id);}
  install(ctx:any){
    // A new message starts over with the mode's own model.
    const offTurn=ctx.on("session/event",(session:any,event:any)=>{if(event.type==="turn/start")this.#turns.delete(session.header.id);},{global:true});
    const offGone=ctx.on("agent/disposed",({agent}:any)=>this.forget(agent.id),{global:true});
    const offStream=ctx.on("llm/stream",(options:any,next:()=>any)=>{
      const agent=options.sessionId&&!options.purpose&&this.#turns.has(options.sessionId)?ctx.agents.get(options.sessionId):undefined;
      return agent?this.stream(agent,options,next):next();
    },{global:true,prepend:true});
    return ()=>{offTurn?.();offGone?.();offStream?.();};
  }
}
