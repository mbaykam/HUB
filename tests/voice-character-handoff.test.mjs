// Real native voice session, tools, character routes and child persistence;
// scripted responses avoid paid inference and physical-microphone claims.
import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {native} from '../scripts/tests/native-harness-resolver.mjs';
import {MockAdapter,textResponse,toolCallResponse} from '../vendor/deepseek-harness/packages/core/agent-loop/tests/mock-adapter.ts';

const {Context}=await native('@deepseek-ai/cordis');
const {mountAgentLoopTestDependencies}=await import('../vendor/deepseek-harness/packages/test-support/agent-loop-testkit/src/index.ts');
const {installModelSelection}=await import('../vendor/deepseek-harness/packages/core/agent/src/model-selection.ts');
const {HubCharacters}=await import('../packages/harness-overlay/src/characters.ts');
const {CamofoxRuntime}=await import('../packages/harness-overlay/src/host/camofox.ts');
const {openNativeVoiceSession}=await import('../packages/harness-overlay/src/host/voice-session.ts');
const {attachNativeVoiceTasks}=await import('../packages/harness-overlay/src/host/voice-tasks.ts');
const {createVoiceTaskPolicies}=await import('../packages/harness-overlay/src/host/voice-task-policy.ts');
const {TestSessionQuery}=await import('../vendor/deepseek-harness/packages/subagent/subagent/tests/test-session-query.ts');
const {createUserMessage}=await native('@deepseek-ai/dsh-llm');
const {default:Projections}=await native('@deepseek-ai/dsh-session-projection');
const {default:SessionTitles}=await native('@deepseek-ai/dsh-session-title');
const {default:Persistence}=await native('@deepseek-ai/dsh-session-persistence-jsonl');
const {default:AgentLoop}=await native('@deepseek-ai/dsh-agent-loop');
const {default:Subagents}=await native('@deepseek-ai/dsh-subagent');
const Spawn=await native('@deepseek-ai/dsh-subagent-spawn-in-process');
const {default:Storage}=await native('@deepseek-ai/dsh-storage');
const {DomainFacility}=await native('@deepseek-ai/dsh-storage-domain');
const {JsonStorageBackend}=await native('@deepseek-ai/dsh-storage-json');

test('in a call a deletion waits until it was read back; harmless work does not',async()=>{
 const events=[],guards=[],native={parameters:{properties:{run_in_background:{}}},output:{schema:{}}};
 const agent={id:'call',session:{snapshotEvents:()=>events},ctx:{on:()=>()=>{},systemPrompt:{},tools:{get:()=>native,execute:async()=>({}),register:()=>()=>{},guard:g=>{guards.push(g);return()=>{};}}}};
 await attachNativeVoiceTasks(agent);
 const run=(name,args={})=>guards[0]({agent,name,arguments:args,callId:'c'});
 const user=text=>events.push({type:'user/message',data:{source:{kind:'user'},text}}),says=text=>events.push({type:'assistant/message',data:{message:{content:[{type:'text',text}]}}},{type:'turn/end'},{type:'turn/start'});
 assert.match(run('hub_web_search'),/background task result/,'nobody asked');
 user('Delete the tea note.');
 assert.match(run('hub_knowledge_delete_note',{id:'n'}),/Not done yet/);assert.match(run('hub_planner',{action:'remove'}),/Not done yet/);assert.match(run('hub_app_share',{id:'a'}),/Not done yet/);
 assert.equal(run('hub_web_search'),undefined);assert.equal(run('hub_schedule',{action:'save'}),undefined);assert.equal(run('hub_mail_search'),undefined);assert.equal(run('send_message'),undefined);
 says('I will delete the note about tea. Is that right?');user('Yes.');assert.equal(run('hub_knowledge_delete_note',{id:'n'}),undefined);
 assert.match(run('hub_desktop_act',{action:'click'}),/hub_use_pc/,'not by the call itself');assert.equal(run('hub_desktop_look'),undefined);
 says('It is gone.');user('Now the coffee note.');assert.match(run('hub_knowledge_delete_note',{id:'m'}),/Not done yet/,'one yes is for one action');
});

test('direct picker queues a running voice reply, handles a start/save race and preserves worker continuations',async()=>{
 const first={id:'first',name:'First',route:{provider:'fixture',model:'first'},tools:{mode:'inherit'}},second={...first,id:'second',name:'Second',route:{provider:'fixture',model:'second'}},state={revision:1,mainId:'first',voiceId:'first',characters:[first,second],bindings:{}},agent={id:'hub-eval-picker',status:'running',session:{header:{}}};
 let active=state,sync=0,disposals=0;const worker={dispose:async()=>{disposals++;}},mount={revision:1,fibers:[worker],names:new Map([['first','worker-first']]),snapshot:state,turnSnapshot:state,assembled:{character:first,state},voiceCharacter:first};
 const manager={pickerAllowed:HubCharacters.prototype.pickerAllowed,mounts:new Map([[agent.id,mount]]),voiceCalls:new Set([agent.id]),store:{snapshot:()=>active,selected:(_id,s)=>s.characters.find(c=>c.id===(s.bindings[agent.id]??s.mainId)),change:async c=>active={...state,revision:2,bindings:{[agent.id]:c.id}}},host:{sessionController:{resolveAgent:async()=>({agent})}},validate:async()=>{},syncNativeRoute:async()=>{sync++;}};
 const result=await HubCharacters.prototype.selectFromUI.call(manager,{action:'select',revision:1,id:'second',sessionId:agent.id});assert.equal(result.pending,true);assert.equal(mount.assembled.character.id,'first');assert.equal(mount.voiceCharacter.id,'first');assert.equal(mount.pendingVoiceCharacter.id,'second');assert.equal(sync,0);
 await HubCharacters.prototype.prepare.call(manager,agent,active);assert.equal(disposals,0);assert.equal(mount.fibers[0],worker);assert.equal(mount.snapshot.bindings[agent.id],'second');
 agent.status='idle';const immediate=await HubCharacters.prototype.selectFromUI.call(manager,{action:'select',revision:2,id:'second',sessionId:agent.id});assert.equal(immediate.pending,false);assert.equal(mount.voiceCharacter.id,'second');assert.equal(mount.pendingVoiceCharacter,undefined);assert.equal(mount.assembled,undefined);assert.equal(sync,1);
 await assert.rejects(HubCharacters.prototype.selectFromUI.call(manager,{action:'select',revision:2,id:'second',sessionId:'hub-goal-managed'}),/assigned character/);
 agent.id='minke-im-telegram-fixture';manager.mounts.set(agent.id,mount);manager.voiceCalls.add(agent.id);await HubCharacters.prototype.selectFromUI.call(manager,{action:'select',revision:2,id:'first',sessionId:agent.id});assert.equal(mount.voiceCharacter.id,'first');manager.voiceCalls.delete(agent.id);await assert.rejects(HubCharacters.prototype.selectFromUI.call(manager,{action:'select',revision:2,id:'second',sessionId:agent.id}),/assigned character/);
});

test('in a call hard work runs on the main assistant while the quick voice model keeps talking and says the result',{timeout:25000},async()=>{
 const root=await mkdtemp(join(tmpdir(),'hub-eval-voice-handoff-')),ctx=new Context();
 let backend,facility,policies,voice;
 try{
  await mountAgentLoopTestDependencies(ctx,{systemPrompt:{persona:'You are powered by {{provider}}/{{model}}.'}});
  await ctx.plugin(Projections);await ctx.plugin(Persistence,{root:join(root,'sessions')});await ctx.plugin(AgentLoop,{agents:[]});
  await ctx.plugin(TestSessionQuery);await ctx.plugin(Subagents);await ctx.plugin(Spawn,{providerName:'hub-character-spawn'});await ctx.plugin(Storage);
  backend=new JsonStorageBackend(join(root,'domains'));ctx.storage.backend.register('json',backend);facility=new DomainFacility(ctx,{backend:'json'});ctx.storage.mount('domain',facility);
  await ctx.plugin(SessionTitles,{fallbackMaxWords:5,fallbackMaxBytes:40,maxTitleBytes:80});
  let deployment={provider:'main',model:'mock'};const selections=new Map(),children=[];
  ctx.on('agent/created',({agent})=>{if(agent.session.header.origin==='subagent'){children.push(agent);return;}const ref={current:{provider:'main',model:'mock'},assembled:undefined};selections.set(agent.id,ref);installModelSelection(agent.ctx,ref);},{global:true});
  const main=new MockAdapter([toolCallResponse('worker-check','fixture_allowed',{}),toolCallResponse('worker-pc','hub_desktop_act',{action:'click'}),textResponse('Fixture verified.')]);
  class WithEffort extends MockAdapter{async resolveModel(provider,model){return {...await super.resolveModel(provider,model),reasoning:{efforts:[{id:'low',name:'Low'}]}};}}
  const fast=new WithEffort([
   toolCallResponse('hard-work','hub_task',{description:'Check a harmless fixture',prompt:'Use fixture_allowed once and report the result.'},'I will check it.'),
   textResponse('Istanbul is ahead of London.'),textResponse('The check is done: verified.'),textResponse('The check is done: verified.'),
  ]);
  ctx.llm.registerAdapter(['main'],main);ctx.llm.registerAdapter(['fast'],fast);
  const controller={
   async resolveAgent(id){const agent=ctx.agents.get(id);return agent?{agent}:{error:'missing'};},
   async selectModel({sessionId,...route}){selections.get(sessionId).current=route;ctx.agents.get(sessionId).session.append('model/selection',route);},
   async prompt({sessionId,requestId,content}){ctx.agents.get(sessionId).followup(createUserMessage({source:{kind:'user',rpcId:requestId},content}));},
  };
  for(const [name,value]of Object.entries({sessionController:controller,agentDefaultModel:{currentSelection:()=>deployment,saveSelection:async value=>{deployment={...value};}},storageDomain:facility,connection:{requestRejection:()=>undefined},webServer:{register:()=>()=>{}}}))Object.defineProperty(ctx,name,{value,configurable:true});
  let checks=0;ctx.tools.register({name:'fixture_allowed',description:'Check an isolated harmless fixture',parameters:{type:'object',properties:{}},output:{schema:{type:'string'},render:()=>[]},execute:async()=>{checks++;return 'Fixture verified.';}});
  let hands=0;for(const name of ['hub_desktop_look','hub_desktop_act'])ctx.tools.register({name,description:'The PC screen',parameters:{type:'object',properties:{}},output:{schema:{type:'string'},render:()=>[]},execute:async()=>{hands++;return 'Done.';}});
  const camo=new CamofoxRuntime({},new AbortController().signal,async()=>new Response(JSON.stringify({ok:true,engine:'camoufox',version:'test'})));
  const characters=new HubCharacters(ctx,join(root,'characters'),camo);await characters.ready;
  const state=characters.store.snapshot(),initial=state.characters.find(c=>c.id===state.voiceId);
  const names=['hub_task','hub_delegate','hub_switch_character','list_agents','send_message','interrupt_agent','hub_present','fixture_allowed'];
  await characters.store.change({action:'save',revision:state.revision,character:{...initial,name:'Old name',route:{provider:'fast',model:'mock',reasoningEffort:'low',temperature:0.1},instructions:'SPEAK_LIKE_THIS',tools:{mode:'allow',names}}},c=>characters.validate(c));
  policies=createVoiceTaskPolicies(ctx,facility);
  assert.equal((await characters.voiceProfile()).route.provider,'main','a new call talks in the default mode, never in a cheaper one by itself');
  const chosen=characters.store.snapshot();await characters.store.change({action:'select',revision:chosen.revision,id:chosen.voiceId,sessionId:'hub-eval-voice-handoff'},c=>characters.validate(c));
  const parent=ctx.agentLoop.create('hub-eval-voice-handoff',{provider:'main',model:'mock'}),profile=await characters.voiceProfile('hub-eval-voice-handoff');let lease;
  voice=await openNativeVoiceSession(ctx,profile.route,{sessionId:parent.id,profile,taskPolicies:policies,tasks:async agent=>{
   lease=await characters.beginVoice(agent,profile);const off=await attachNativeVoiceTasks(agent,undefined,lease);
   return Object.assign(async()=>{await off();},{allowNested:off.allowNested,currentProfile:lease.currentProfile,releaseIdentity:lease.release});
  }});
  const events=[];
  await voice.speak(1,'Can you check the harmless fixture?',e=>events.push(e));
  assert.match(events.filter(e=>e.type==='text').map(e=>e.text).join(''),/I will check it/);
  const request=fast.requests[0],offered=request.tools.map(t=>t.name);
  assert.equal(request.provider,'fast');assert.equal(request.reasoningEffort,'low');assert.equal(request.temperature,0.1);
  assert.ok(offered.includes('hub_task'));for(const name of ['fixture_allowed','hub_schedule','hub_mail_search','web_fetch'])if(ctx.tools.get(name))assert.ok(offered.includes(name),'the call has the chat tool '+name);
  assert.ok(!offered.some(name=>['hub_switch_character','hub_delegate'].includes(name)),'one helper tool, nobody to switch to');
  // Steps on the PC would keep the call silent: looking is quick, using it is the helper's work.
  assert.ok(offered.includes('hub_desktop_look')&&!offered.includes('hub_desktop_act'));
  assert.match(request.system,/SPEAK_LIKE_THIS/);assert.doesNotMatch(request.system,/Old name/,'the assistant has one name in every mode');
  // Outside a turn that the user asked for, nothing starts by itself.
  assert.equal((await parent.ctx.tools.execute({agent:parent,name:'fixture_allowed',arguments:{},callId:'nobody-asked',signal:AbortSignal.timeout(1000)})).isError,true);assert.equal(checks,0);
  await voice.speak(2,'Meanwhile, which city is ahead?',()=>{});
  const deadline=Date.now()+8000;let told=[];
  while(!told.length){assert.ok(Date.now()<deadline,'the result was never said');await new Promise(r=>setTimeout(r,10));told=voice.notifications(0).events;}
  assert.match(told.at(-1).text,/verified/);assert.equal(checks,1);assert.equal(hands,1,'the helper used the PC');assert.equal(children.length,1);assert.equal(children[0].session.header.parentSession,parent.id);
  assert.equal(main.requests.length,3);assert.equal(main.requests[0].provider,'main','the hard work ran on the main assistant');
  assert.deepEqual(deployment,{provider:'main',model:'mock'});assert.deepEqual(characters.store.snapshot().characters.find(c=>c.id===initial.id).tools,{mode:'inherit'},'the voice model follows the main assistant');
  await voice.close();voice=undefined;assert.equal(characters.voiceCalls.has(parent.id),false);assert.equal(parent.ctx.tools.get('hub_task',parent),undefined);
 }finally{await voice?.close();await policies?.close();await ctx.fiber.dispose();await facility?.closeAll();await backend?.close();assert.ok(root.startsWith(join(tmpdir(),'hub-eval-voice-handoff-')));await rm(root,{recursive:true,force:true});}
});
