// The real native agent loop and helpers with scripted models: no paid request,
// and the PC's own mouse, keyboard and windows are never touched.
import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {native} from '../scripts/tests/native-harness-resolver.mjs';
import {MockAdapter,textResponse,toolCallResponse} from '../vendor/deepseek-harness/packages/core/agent-loop/tests/mock-adapter.ts';

const {Context}=await native('@deepseek-ai/cordis');
const {mountAgentLoopTestDependencies}=await import('../vendor/deepseek-harness/packages/test-support/agent-loop-testkit/src/index.ts');
const {HubCharacters}=await import('../packages/harness-overlay/src/characters.ts');
const {CamofoxRuntime}=await import('../packages/harness-overlay/src/host/camofox.ts');
const {attachNativeVoiceTasks}=await import('../packages/harness-overlay/src/host/voice-tasks.ts');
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

const PC=['hub_pc','hub_desktop_look','hub_desktop_act','hub_pc_learned'];
async function hub(main,quick,run){
  const root=await mkdtemp(join(tmpdir(),'hub-eval-pc-helper-')),ctx=new Context();let backend,facility;
  try{
    await mountAgentLoopTestDependencies(ctx,{systemPrompt:{persona:'Fixture deployment.'}});await ctx.plugin(SessionTitles,{fallbackMaxWords:5,fallbackMaxBytes:40,maxTitleBytes:80});
    await ctx.plugin(Projections);await ctx.plugin(Persistence,{root:join(root,'sessions')});await ctx.plugin(AgentLoop,{agents:[]});await ctx.plugin(TestSessionQuery);await ctx.plugin(Subagents);await ctx.plugin(Spawn,{providerName:'hub-character-spawn'});await ctx.plugin(Storage);
    backend=new JsonStorageBackend(join(root,'domains'));ctx.storage.backend.register('json',backend);facility=new DomainFacility(ctx,{backend:'json'});ctx.storage.mount('domain',facility);
    ctx.llm.registerAdapter(['main'],main);ctx.llm.registerAdapter(['quick'],quick);
    for(const [name,value]of Object.entries({agentDefaultModel:{currentSelection:()=>({provider:'main',model:'mock'})},storageDomain:facility,connection:{requestRejection:()=>undefined},webServer:{register:()=>()=>{}}}))Object.defineProperty(ctx,name,{value,configurable:true});
    const used=[];let onStep=async()=>{};
    for(const name of PC)ctx.tools.register({name,description:'The PC',parameters:{type:'object',properties:{}},output:{schema:{type:'string'},render:(_a,v)=>[{type:'text',text:v}]},execute:async(args,exec)=>{used.push([name,exec.agent.id]);await onStep(exec);return 'Done.';}});
    const characters=new HubCharacters(ctx,join(root,'characters'),new CamofoxRuntime({},new AbortController().signal,async()=>new Response(JSON.stringify({ok:true,engine:'camoufox',version:'test'}))));await characters.ready;
    const change=async command=>characters.store.change({...command,revision:characters.store.snapshot().revision},c=>characters.validate(c));
    await change({action:'computer-model',route:{provider:'quick',model:'mock'}});
    const chat=ctx.agentLoop.create('hub-eval-pc-chat',{provider:'main',model:'mock'});await characters.prepare(chat);
    const say=text=>chat.followup(createUserMessage({source:{kind:'user'},content:[{type:'text',text}]}));
    const until=async(is,what)=>{for(const end=Date.now()+9000;!is();){assert.ok(Date.now()<end,what);await new Promise(r=>setTimeout(r,10));}};
    const calm=()=>ctx.agents.list().every(agent=>agent.status==='idle');
    await run({ctx,characters,chat,say,until,calm,used,change,step:fn=>{onStep=fn;}});
  }finally{await ctx.fiber.dispose();await facility?.closeAll();await backend?.close();await rm(root,{recursive:true,force:true});}
}

test('a PC job in a chat runs on the chosen computer model, which sees only the PC, and its report comes back in the same reply',{timeout:25000},async()=>{
  const main=new MockAdapter([toolCallResponse('job','hub_use_pc',{task:'Play a tea video on YouTube.',title:'Play a video'}),textResponse('The video is playing.')]);
  const quick=new MockAdapter([toolCallResponse('open','hub_pc',{action:'open',target:'youtube'}),toolCallResponse('click','hub_desktop_act',{action:'click'}),textResponse('A tea video is playing.')]);
  await hub(main,quick,async({chat,say,until,calm,used})=>{
    say('Play a tea video on the PC.');await until(()=>main.requests.length===2&&calm(),'the job never came back');
    const offered=main.requests[0].tools.map(t=>t.name);
    assert.ok(offered.includes('hub_use_pc')&&offered.includes('hub_pc')&&offered.includes('hub_desktop_look'));
    assert.ok(!offered.includes('hub_desktop_act'),'the expensive model does not click by itself');
    assert.ok(!offered.some(name=>name.startsWith('hub_character_')),'the machinery behind it stays hidden');
    assert.deepEqual(quick.requests[0].tools.map(t=>t.name).sort(),[...PC].sort());
    assert.match(quick.requests[0].system,/hands of the user's assistant/);assert.ok(quick.requests[0].system.length<6000,'a short prompt: '+quick.requests[0].system.length);
    assert.deepEqual(used.map(([name])=>name),['hub_pc','hub_desktop_act']);assert.ok(used.every(([,id])=>id!==chat.id));
    assert.match(JSON.stringify(main.requests[1].messages),/A tea video is playing/);
  });
});

test('"stop" ends the work on the PC at once, before any model has read it',{timeout:25000},async()=>{
  const main=new MockAdapter([toolCallResponse('job','hub_use_pc',{task:'Something long.'}),textResponse('Stopped.'),textResponse('It is stopped.')]);
  const quick=new MockAdapter([toolCallResponse('one','hub_desktop_act',{action:'click'}),toolCallResponse('two','hub_desktop_act',{action:'click'}),textResponse('Finished.')]);
  await hub(main,quick,async({say,until,calm,used,step})=>{
    let asked=0;step(exec=>new Promise((resolve,reject)=>{asked=main.requests.length;exec.signal.addEventListener('abort',()=>reject(exec.signal.reason),{once:true});say('Stop.');}));
    say('Do something long on the PC.');await until(()=>main.requests.length>=2&&calm(),'it did not stop');
    assert.equal(asked,1);assert.equal(used.length,1,'no further step');assert.equal(quick.requests.length,1);
    assert.match(JSON.stringify(main.requests[1].messages),/Stopped, because the user said so/);
  });
});

test('in a call the job runs beside the talk, and the call stays on the mode of the chat',{timeout:25000},async()=>{
  const main=new MockAdapter([toolCallResponse('job','hub_use_pc',{task:'Open the settings.'}),textResponse('The settings are open.')]);
  const quick=new MockAdapter([toolCallResponse('one','hub_pc',{action:'open'}),textResponse('Settings are open.')]);
  await hub(main,quick,async({characters,chat,say,until,calm,used})=>{
    const profile=await characters.voiceProfile(chat.id);assert.equal(profile.route.provider,'main');
    const lease=await characters.beginVoice(chat,profile),off=await attachNativeVoiceTasks(chat,undefined,lease);
    say('Open the settings on the PC.');await until(()=>main.requests.length>=2&&calm(),'the result never came back');
    assert.equal(used.length,1);assert.match(JSON.stringify(main.requests[1].messages),/Settings are open/);
    assert.equal(characters.stopPC(chat.id),0,'nothing is left to stop');
    await off();lease.release();
  });
});

test('without a choice the quick mode uses the PC; a choice is kept and can be taken back',{timeout:25000},async()=>{
  const {computerRouteOf,modeView}=await import('../packages/harness-overlay/src/host/modes.ts');
  await hub(new MockAdapter([]),new MockAdapter([]),async({characters,change})=>{
    let s=characters.store.snapshot();assert.equal(modeView(s).computer.chosen,true);assert.equal(computerRouteOf(s).provider,'quick');
    await change({action:'computer-model',route:null});s=characters.store.snapshot();
    assert.equal(modeView(s).computer.chosen,false);assert.deepEqual(computerRouteOf(s),s.characters.find(c=>c.id===s.voiceId).route??s.characters.find(c=>c.id===s.mainId).route);
    await assert.rejects(change({action:'computer-model',route:{provider:'nobody',model:'none'}}));
  });
});
