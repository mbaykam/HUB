// The second model of a mode, on the real pinned agent loop with its own retry
// rules, checks and saved chats. Only the models' answers are scripted.
import test from "node:test";
import assert from "node:assert/strict";
import {mkdtemp,rm} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {native} from "../scripts/tests/native-harness-resolver.mjs";
const {mountAgentLoopTestDependencies}=await import("../vendor/deepseek-harness/packages/test-support/agent-loop-testkit/src/index.ts");
const {MockAdapter,textResponse,toolCallResponse}=await import("../vendor/deepseek-harness/packages/core/agent-loop/tests/mock-adapter.ts");
const {TestSessionQuery}=await import("../vendor/deepseek-harness/packages/subagent/subagent/tests/test-session-query.ts");
const {Context}=await native("@deepseek-ai/cordis"),{default:AgentLoop}=await native("@deepseek-ai/dsh-agent-loop"),{default:SessionTitles}=await native("@deepseek-ai/dsh-session-title");
const {default:Persistence}=await native("@deepseek-ai/dsh-session-persistence-jsonl"),{default:Projections}=await native("@deepseek-ai/dsh-session-projection");
const {default:Subagents}=await native("@deepseek-ai/dsh-subagent"),Spawn=await native("@deepseek-ai/dsh-subagent-spawn-in-process");
const {default:Storage}=await native("@deepseek-ai/dsh-storage"),{DomainFacility}=await native("@deepseek-ai/dsh-storage-domain"),{JsonStorageBackend}=await native("@deepseek-ai/dsh-storage-json");
const {default:Invariants}=await native("@deepseek-ai/dsh-invariants"),Retry=await native("@deepseek-ai/dsh-llm-retry"),RetryInvariant=await native("@deepseek-ai/dsh-llm-retry/invariant");
const {createUserMessage,LlmError}=await native("@deepseek-ai/dsh-llm");
const {HubCharacters}=await import("../packages/harness-overlay/src/characters.ts");
const {CamofoxRuntime}=await import("../packages/harness-overlay/src/host/camofox.ts");
const {FALLBACK_MARK,LIMIT_REST_MS,ModelFallbacks,RETURN_MARK,UNREACHABLE_REST_MS,fallbackOf,switchWhy}=await import("../packages/harness-overlay/src/host/model-fallback.ts");

/** A model whose answers are scripted; `fails` breaks off, after `said` when given. */
class Scripted extends MockAdapter{
  async *stream(options){
    const entry=this.script[0];
    if(entry?.fails){this.script.shift();this.requests.push(options);if(entry.said)yield* textResponse(entry.said).slice(0,1+entry.said.length);throw entry.fails;}
    yield* super.stream(options);
  }
}
// Signed out is not tried again by the loop's own rules; an unreachable one is, before the switch.
const limit=()=>new LlmError("You have hit your usage limit.","subscription-limit"),out=()=>new LlmError("Please sign in again.","INVALID_CREDENTIAL"),down=()=>new LlmError("Could not connect.","TRANSPORT");
const own={provider:"own",model:"big"},spare={provider:"spare",model:"other"};

async function world(t,{ownSays=[],spareSays=[],fallback=spare}={}){
  const root=await mkdtemp(join(tmpdir(),"hub-fallback-")),ctx=new Context();
  await mountAgentLoopTestDependencies(ctx);await ctx.plugin(SessionTitles,{fallbackMaxWords:5,fallbackMaxBytes:40,maxTitleBytes:80});await ctx.plugin(Projections);await ctx.plugin(Persistence,{root:join(root,"sessions")});
  await ctx.plugin(Invariants);await ctx.plugin(RetryInvariant);await ctx.plugin(Retry);
  await ctx.plugin(AgentLoop,{agents:[]});await ctx.plugin(TestSessionQuery);await ctx.plugin(Subagents);await ctx.plugin(Spawn,{providerName:"spawn"});await ctx.plugin(Storage);
  const backend=new JsonStorageBackend(join(root,"domains"));ctx.storage.backend.register("json",backend);const facility=new DomainFacility(ctx,{backend:"json"});ctx.storage.mount("domain",facility);
  const models={own:new Scripted(ownSays),spare:new Scripted(spareSays)};ctx.llm.registerAdapter(["own"],models.own);ctx.llm.registerAdapter(["spare"],models.spare);
  const define=(key,value)=>Object.defineProperty(ctx,key,{value,configurable:true});
  define("agentDefaultModel",{currentSelection:()=>own,saveSelection:async()=>{}});define("sessionController",{selectModel:async()=>{}});define("storageDomain",facility);define("connection",{requestRejection:()=>undefined});define("webServer",{register:()=>()=>{}});
  const camo=new CamofoxRuntime({},new AbortController().signal,async()=>new Response(JSON.stringify({ok:true,engine:"camoufox",version:"test"})));
  const characters=new HubCharacters(ctx,join(root,"characters"),camo);await characters.ready;
  const change=command=>characters.store.change({...command,revision:characters.store.snapshot().revision},c=>characters.validate(c));
  const main=characters.store.snapshot().mainId;
  await change({action:"mode-save",id:main,mode:{title:"Smart",icon:"brain",unrestricted:false,route:own,fallback,instructions:"Be kind."}});
  t.after(async()=>{await ctx.fiber.dispose();await facility.closeAll();await backend.close();await rm(root,{recursive:true,force:true});});
  const chat=ctx.agentLoop.create("chat",own);let used=0;
  chat.ctx.tools.register({name:"fixture_pay",description:"Counts how often it ran",parameters:{type:"object",properties:{}},output:{schema:{type:"string"},render:()=>[{type:"text",text:"Done once."}]},execute:async()=>{used++;return "Done once.";}});
  async function say(text,agent=chat){
    const ends=()=>agent.session.snapshotEvents().filter(e=>e.type==="turn/end"),before=ends().length,from=agent.session.snapshotEvents().length;
    agent.followup(createUserMessage({content:[{type:"text",text}],source:{kind:"user"}}));
    for(const end=Date.now()+8000;agent.status!=="idle"||ends().length<=before;await new Promise(r=>setTimeout(r,5)))assert.ok(Date.now()<end,"The turn did not end");
    const events=agent.session.snapshotEvents().slice(from);
    return {events,marks:events.filter(e=>e.type==="llm/retry"),end:ends().at(-1).data,answer:events.filter(e=>e.type==="assistant/message").flatMap(e=>e.data.message.content).filter(b=>b.type==="text").map(b=>b.text).join("|"),order:events.map(e=>e.type)};
  }
  return {ctx,root,characters,models,chat,say,change,main,ran:()=>used};
}
const markOf=event=>{assert.ok(event?.data.policyKey.startsWith(FALLBACK_MARK),JSON.stringify(event?.data));return JSON.parse(event.data.policyKey.slice(FALLBACK_MARK.length));};

test("a reply that broke off goes on with the mode's second model, once, and the chat shows it",async t=>{
  const w=await world(t,{ownSays:[{fails:limit(),said:"Half an ans"}],spareSays:[textResponse("A whole answer.")]});
  const turn=await w.say("Hello");
  assert.equal(turn.answer,"A whole answer.");assert.equal(turn.end.reason?.kind??turn.end.reason,"completed",JSON.stringify(turn.end));
  assert.equal(turn.marks.length,1);const mark=markOf(turn.marks[0]);
  assert.deepEqual([mark.from,mark.to,mark.why,mark.mode],["big","other","limit","Smart"]);assert.ok(mark.until>Date.now());
  assert.equal(w.models.own.requests.length,1);assert.equal(w.models.spare.requests.length,1);
  assert.doesNotMatch(JSON.stringify(w.models.spare.requests[0].messages),/Half an ans/,"the broken half is not part of the chat");
  assert.match(w.models.spare.requests[0].system,/Be kind\./);
  // Going on by itself after a limit still waits for the mode's own model.
  assert.deepEqual([w.characters.ownRoute("chat",spare),w.characters.ownRoute("chat",own)],[own,undefined]);
});

test("what a tool already did is not done again by the second model",async t=>{
  const w=await world(t,{ownSays:[toolCallResponse("pay-1","fixture_pay",{}),{fails:out()}],spareSays:[textResponse("Paid.")]});
  const turn=await w.say("Pay it");
  assert.equal(w.ran(),1);assert.equal(turn.answer,"Paid.");assert.equal(markOf(turn.marks.at(-1)).why,"signed-out");
  assert.match(JSON.stringify(w.models.spare.requests[0].messages),/Done once\./,"it sees what was done");
});

test("the next message does not wait for the broken model, says so before the answer, and choosing the mode again tries it",async t=>{
  const w=await world(t,{ownSays:[{fails:limit()},textResponse("Back.")],spareSays:[textResponse("One."),textResponse("Two.")]});
  await w.say("First");const second=await w.say("Second");
  assert.equal(w.models.own.requests.length,1,"the used-up model is left alone");assert.equal(second.answer,"Two.");
  assert.equal(second.marks.length,1);markOf(second.marks[0]);
  assert.ok(second.order.indexOf("llm/retry")<second.order.indexOf("assistant/message"));
  assert.match(w.models.spare.requests[1].system,/spare\/other/,"and it knows which model it is");
  w.characters.fallbacks.wake(own);
  const third=await w.say("Third");assert.equal(third.answer,"Back.");assert.equal(third.marks.length,0);
});

test("when both models fail the turn ends once, with the limit of the mode's own model",async t=>{
  const w=await world(t,{ownSays:[{fails:limit()},{fails:limit()}],spareSays:[{fails:out()}]});
  const turn=await w.say("Hello");
  assert.equal(w.models.spare.requests.length,1);assert.ok(w.models.own.requests.length<=2);
  assert.match(JSON.stringify(turn.end),/usage limit/);assert.equal(turn.marks.at(-1).data.policyKey,RETURN_MARK);
});

test("a second model that is down too never starts a loop",async t=>{
  const w=await world(t,{ownSays:[{fails:out()}],spareSays:[{fails:out()}]});
  const turn=await w.say("Hello");
  assert.deepEqual([w.models.own.requests.length,w.models.spare.requests.length],[1,1]);assert.match(JSON.stringify(turn.end),/sign in again/);
});

test("a mode without a second model fails as before",async t=>{
  const w=await world(t,{ownSays:[{fails:out()}],fallback:null});
  const turn=await w.say("Hello");assert.equal(turn.marks.length,0);assert.equal(w.models.spare.requests.length,0);assert.match(JSON.stringify(turn.end),/sign in again/);
});

test("a short break in the connection is tried again on the same model first",async t=>{
  const w=await world(t,{ownSays:[{fails:down()},textResponse("Fine.")],spareSays:[]});
  const turn=await w.say("Hello");assert.equal(turn.answer,"Fine.");assert.equal(turn.marks.filter(e=>e.data.policyKey.startsWith(FALLBACK_MARK)).length,0);assert.equal(w.models.spare.requests.length,0);
});

test("a model that stays out of reach is left after two more tries, not after the loop's five",{timeout:15000},async t=>{
  const w=await world(t,{ownSays:Array.from({length:6},()=>({fails:down()})),spareSays:[textResponse("Here.")]});
  const turn=await w.say("Hello");assert.equal(turn.answer,"Here.");assert.equal(w.models.own.requests.length,3);assert.equal(markOf(turn.marks.at(-1)).why,"unreachable");
});

test("a chat with a switch in it opens again after a restart",async t=>{
  const w=await world(t,{ownSays:[{fails:limit()}],spareSays:[textResponse("One."),textResponse("After.")]});
  await w.say("First");
  let raw;for(const end=Date.now()+4000;!raw?.content?.includes("turn/end");await new Promise(r=>setTimeout(r,10))){assert.ok(Date.now()<end,"The chat was not saved");raw=await w.ctx.sessionPersistence.readRaw("chat");}
  assert.match(raw.content,/hub-fallback:/);
  const again=new Context();t.after(()=>again.fiber.dispose());
  await mountAgentLoopTestDependencies(again);await again.plugin(Projections);await again.plugin(Persistence,{root:join(w.root,"sessions")});await again.plugin(Invariants);await again.plugin(RetryInvariant);await again.plugin(Retry);await again.plugin(AgentLoop,{agents:[]});
  again.llm.registerAdapter(["own"],new Scripted([textResponse("Still here.")]));
  const handle=await again.agentLoop.resume(again,{resumeSessionId:"chat",agentOptions:own}),agent=handle.agent??handle;
  assert.equal(agent.session.snapshotEvents().filter(e=>e.type==="llm/retry").length,1);
});

test("why a model is left, and for how long",()=>{
  assert.equal(switchWhy({code:"subscription-limit",message:"x"}),"limit");assert.equal(switchWhy({code:"x",status:402,message:""}),"credit");
  assert.equal(switchWhy({code:"INVALID_CREDENTIAL",message:""}),"signed-out");assert.equal(switchWhy({code:"SERVER",message:""}),"unreachable");assert.equal(switchWhy({code:"UNKNOWN",message:"odd"}),"error");
  assert.equal(switchWhy({code:"aborted",message:""}),undefined,"the user's own stop");assert.equal(switchWhy({code:"content-filter",message:""}),undefined,"a refusal is an answer");
  let now=1e12;const f=new ModelFallbacks(()=>now);
  f.rest(own,{code:"SERVER",message:"down"});assert.ok(f.resting(own));now+=UNREACHABLE_REST_MS;assert.equal(f.resting(own),undefined);
  f.rest(own,{code:"subscription-limit",message:"used up",subscriptionLimit:{resetsAt:now+3600_000}});now+=LIMIT_REST_MS*2;assert.ok(f.resting(own),"until the plan resets");now+=3600_000;assert.equal(f.resting(own),undefined);
  f.rest(own,{code:"UNKNOWN",message:"odd"});assert.equal(f.resting(own),undefined,"one odd answer says nothing about the next");
  const state=fallback=>({characters:[{id:"m",route:own}],modes:[{id:"m",fallback}]});
  assert.deepEqual(fallbackOf(state(spare),"m"),spare);assert.equal(fallbackOf(state(own),"m"),undefined);assert.equal(fallbackOf(state(undefined),"m"),undefined);
});
