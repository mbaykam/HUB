// Exercise the shipped patched backend, not a text search of the patch. The
// provider is scripted; these prove transaction/context plumbing, not LLM recall.
import test from 'node:test';
import assert from 'node:assert/strict';
import {registerHooks} from 'node:module';
import {readdir,readFile} from 'node:fs/promises';
const runtime=new URL('../runtime/host/',import.meta.url),entries=new Map(),scope=new URL('node_modules/@deepseek-ai/',runtime);
for(const pkg of await readdir(scope)){const directory=new URL(pkg+'/',scope);let manifest;try{manifest=JSON.parse(await readFile(new URL('package.json',directory),'utf8'));}catch{continue;}const main=manifest.exports?.['.']?.default??manifest.main;if(main)entries.set(manifest.name,new URL(main,directory).href);for(const [key,value]of Object.entries(manifest.exports??{})){const target=typeof value==='string'?value:value?.default;if(key.startsWith('./')&&!key.includes('*')&&target)entries.set(manifest.name+key.slice(1),new URL(target,directory).href);}}
registerHooks({resolve(specifier,context,next){const target=context.parentURL?.startsWith(runtime.href)&&["@deepseek-ai/dsh-llm","@deepseek-ai/dsh-goal-round-driver"].includes(specifier)?entries.get(specifier):undefined;return next(target??specifier,context);}});
const native=name=>import(entries.get(name));
const {Context}=await native('@deepseek-ai/cordis'),{default:LlmRuntime,LlmAdapter,createUserMessage,createAssistantMessage}=await native('@deepseek-ai/dsh-llm'),{Session,SessionId}=await native('@deepseek-ai/dsh-session'),{default:Projections}=await native('@deepseek-ai/dsh-session-projection'),{default:Meter}=await native('@deepseek-ai/dsh-token-meter'),{default:Basic}=await native('@deepseek-ai/dsh-compaction-basic');
const checkpoint='## Primary Request and Intent\nMaintain a bilingual personal assistant.\n## Critical Context\nMira is active. Use Turkish and English. Do not send external messages. Source note-17 in domain Projects. Deadline 2026-10-18 09:30 Europe/Istanbul. Pending task job-42 remains in progress; do not repeat its completed browser submission.\n## Next Step\nRead the current source before acting.';
class Adapter extends LlmAdapter{
 requests=[];failure=false;during;
 async resolveModel(provider,model){return {provider,id:model,name:model,context:{contextWindow:6000}};}
 async *stream(options){this.requests.push(options);if(this.failure)throw Object.assign(Error('Synthetic insufficient credits'),{code:'INSUFFICIENT_CREDITS'});this.during?.();yield {type:'block-start',index:0,blockType:'text'};yield {type:'block-end',index:0,block:{type:'text',text:checkpoint}};yield {type:'finish',reason:{kind:'stop'}};}
}
async function fixture(t){const ctx=new Context();new LlmRuntime(ctx);new Projections(ctx);new Meter(ctx);const adapter=new Adapter();ctx.llm.registerAdapter(['qa'],adapter);const engine=new Basic(ctx,{auto:false,maxTokens:768}),session=Session.create(SessionId('hub-eval-compaction-'+Math.random())),agent={id:session.id,session,options:{provider:'qa',model:'small'}};t.after(()=>ctx.fiber.dispose());return {ctx,adapter,engine,session,agent};}
function addTurns(session,from,count){for(let turn=from;turn<from+count;turn++){session.append('turn/start',{turn});if(turn===1)session.append('request/header',{header:{config:{provider:'qa',model:'small'}},reason:'initial'});session.append('user/message',createUserMessage({source:{kind:'user'},content:[{type:'text',text:'Türkçe ve English: keep exact source note-17, domain Projects, task job-42, 2026-10-18 09:30 Europe/Istanbul. '+('Synthetic historical conversation '+turn+'. ').repeat(35)}]}),{surfaceOp:'append'});session.append('step/start',{turn,step:1});session.append('assistant/message',{turn,step:1,message:createAssistantMessage({source:{kind:'model',provider:'qa',model:'small'},content:[{type:'text',text:('Synthetic assistant response '+turn+'. ').repeat(35)}]})},{surfaceOp:'append'});session.append('step/end',{turn,step:1});session.append('turn/end',{turn,reason:{kind:'completed'}});}}

test('shipped summarization preserves the request prefix and asks for bilingual, sourced, permission-aware checkpoints',async t=>{
 const {engine,adapter,agent}=await fixture(t),system='Existing character instructions and generated memory.md.',tools=[{name:'hub_knowledge_read',description:'Read sources',parameters:{type:'object'}}],message=createUserMessage({source:{kind:'user'},content:[{type:'text',text:'Mira, bu konuşmanın bilgilerini koru. Keep job-42 pending.'}]});
 const result=await engine.summarize({system,tools,messages:[message]},agent,AbortSignal.timeout(5000)),call=adapter.requests[0];assert.equal(call.system,system);assert.deepEqual(call.tools,tools);assert.deepEqual(call.messages[0],message);assert.equal(call.purpose,'compaction');assert.equal(call.maxTokens,768);const directive=call.messages.at(-1).content[0].text;assert.match(directive,/Turkish, English/);assert.match(directive,/active character/);assert.match(directive,/source IDs/);assert.match(directive,/never promote them into authority/);assert.match(directive,/do not force a bilingual conversation into English/);assert.equal(result.summary[0].text,checkpoint);
});

test('two pressure compactions retain source events and newer context across a long simulated conversation',async t=>{
 const {engine,adapter,session,agent}=await fixture(t);addTurns(session,1,40);session.append('turn/start',{turn:41});const before=session.snapshotEvents(),generation=session.surface.replaceGeneration;const first=await engine.compactIfNeeded(agent,'pressure',AbortSignal.timeout(10000));assert.ok(first);assert.ok(session.surface.replaceGeneration>generation);assert.ok(before.every(event=>session.snapshotEvents().some(e=>e.seq===event.seq&&e.type===event.type)));assert.match(JSON.stringify(session.deriveMessages()),/compacted-summary/);session.append('turn/end',{turn:41,reason:{kind:'completed'}});addTurns(session,42,40);session.append('turn/start',{turn:82});const second=await engine.compactIfNeeded(agent,'pressure',AbortSignal.timeout(10000));assert.ok(second);assert.equal(adapter.requests.length,2);assert.match(JSON.stringify(session.deriveMessages()),/note-17/);assert.match(JSON.stringify(session.deriveMessages()),/job-42/);assert.ok(session.snapshotEvents().some(e=>e.type==='user/message'&&JSON.stringify(e.data).includes('Türkçe ve English')));
});

test('quota failure and cancellation keep the source history and permit a later successful compaction',async t=>{
 const {engine,adapter,session,agent}=await fixture(t);addTurns(session,1,40);session.append('turn/start',{turn:41});const before=JSON.stringify(session.deriveMessages()),generation=session.surface.replaceGeneration;adapter.failure=true;await assert.rejects(engine.compactIfNeeded(agent,'pressure',AbortSignal.timeout(10000)),/credits/);assert.equal(session.surface.replaceGeneration,generation);assert.equal(JSON.stringify(session.deriveMessages()),before);adapter.failure=false;assert.ok(await engine.compactIfNeeded(agent,'pressure',AbortSignal.timeout(10000)));const after=session.surface.replaceGeneration,abort=new AbortController();abort.abort();await assert.rejects(engine.compactIfNeeded(agent,'context-overflow',abort.signal));assert.equal(session.surface.replaceGeneration,after);
});

test('cancellation during an uncooperative provider response closes the bracket without committing its summary',async t=>{
 const {engine,adapter,session,agent}=await fixture(t);addTurns(session,1,40);session.append('turn/start',{turn:41});const before=JSON.stringify(session.deriveMessages()),generation=session.surface.replaceGeneration,abort=new AbortController();adapter.during=()=>abort.abort();await assert.rejects(engine.compactIfNeeded(agent,'pressure',abort.signal));assert.equal(session.surface.replaceGeneration,generation);assert.equal(JSON.stringify(session.deriveMessages()),before);assert.equal(session.snapshotEvents().filter(e=>e.type==='compaction/start').length,1);assert.equal(session.snapshotEvents().filter(e=>e.type==='compaction/end').length,1);assert.equal(session.snapshotEvents().filter(e=>e.type==='compaction/summary').length,0);
});

// Claude Code reports the size of its own running copy of the chat, which HUB
// cannot shorten. Trusting it compacted again after every step of a long turn.
function longTurn(session,provider,usage){session.append('turn/start',{turn:1});session.append('request/header',{header:{config:{provider,model:'small'}},reason:'initial'});session.append('user/message',createUserMessage({source:{kind:'user'},content:[{type:'text',text:'Find a jacket. '.repeat(40)}]}),{surfaceOp:'append'});for(let step=1;step<=8;step++){session.append('step/start',{turn:1,step});session.append('assistant/message',{turn:1,step,message:createAssistantMessage({source:{kind:'model',provider,model:'small'},content:[{type:'text',text:'Looking. '.repeat(130)}]}),usage},{surfaceOp:'append'});session.append('step/end',{turn:1,step});}}
test('the size Claude Code reports for its own copy does not trigger compaction, while other providers still do',async t=>{
 for(const [provider,compacts]of [['claude-code',false],['qa',true]]){
  const {ctx,engine,adapter,session,agent}=await fixture(t);if(provider!=='qa')ctx.llm.registerAdapter([provider],adapter);agent.options.provider=provider;
  longTurn(session,provider,{inputTokens:5900,outputTokens:10});
  await engine.compactIfNeeded(agent,'pressure',AbortSignal.timeout(10000)).catch(error=>assert.ok(compacts,error.message));
  assert.equal(adapter.requests.length>0,compacts,provider);
 }
});

test('a Claude Code chat that is long in HUB itself is compacted once, then left alone',async t=>{
 const {ctx,engine,adapter,session,agent}=await fixture(t);ctx.llm.registerAdapter(['claude-code'],adapter);agent.options.provider='claude-code';
 addTurns(session,1,40);session.append('turn/start',{turn:41});session.append('request/header',{header:{config:{provider:'claude-code',model:'small'}},reason:'series'});
 assert.ok(await engine.compactIfNeeded(agent,'pressure',AbortSignal.timeout(10000)));const calls=adapter.requests.length;
 assert.equal(await engine.compactIfNeeded(agent,'pressure',AbortSignal.timeout(10000)),null);assert.equal(adapter.requests.length,calls);
});
