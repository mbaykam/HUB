// Real agent loop and assistant service; only the model's replies are scripted.
import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {native} from '../scripts/tests/native-harness-resolver.mjs';
import {MockAdapter,textResponse} from '../vendor/deepseek-harness/packages/core/agent-loop/tests/mock-adapter.ts';

const {Context}=await native('@deepseek-ai/cordis');
const {mountAgentLoopTestDependencies}=await import('../vendor/deepseek-harness/packages/test-support/agent-loop-testkit/src/index.ts');
const {TestSessionQuery}=await import('../vendor/deepseek-harness/packages/subagent/subagent/tests/test-session-query.ts');
const {HubCharacters}=await import('../packages/harness-overlay/src/characters.ts');
const {CamofoxRuntime}=await import('../packages/harness-overlay/src/host/camofox.ts');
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

test("Fast in a text chat and a call both have the main assistant's tools",{timeout:20000},async()=>{
  const root=await mkdtemp(join(tmpdir(),'hub-eval-fast-tools-')),ctx=new Context();let backend,facility,lease;
  try{
    await mountAgentLoopTestDependencies(ctx);
    await ctx.plugin(SessionTitles,{fallbackMaxWords:5,fallbackMaxBytes:40,maxTitleBytes:80});
    await ctx.plugin(Projections);await ctx.plugin(Persistence,{root:join(root,'sessions')});await ctx.plugin(AgentLoop,{agents:[]});
    await ctx.plugin(TestSessionQuery);await ctx.plugin(Subagents);await ctx.plugin(Spawn,{providerName:'hub-character-spawn'});await ctx.plugin(Storage);
    backend=new JsonStorageBackend(join(root,'domains'));ctx.storage.backend.register('json',backend);facility=new DomainFacility(ctx,{backend:'json'});ctx.storage.mount('domain',facility);
    const fast=new MockAdapter([textResponse('In the chat.'),textResponse('On the call.')]);ctx.llm.registerAdapter(['fast'],fast);
    for(const [name,value]of Object.entries({agentDefaultModel:{currentSelection:()=>({provider:'fast',model:'mock'})},storageDomain:facility,connection:{requestRejection:()=>undefined},webServer:{register:()=>()=>{}}}))Object.defineProperty(ctx,name,{value,configurable:true});
    for(const name of ['fixture_everyday','fixture_call'])ctx.tools.register({name,description:'Harmless fixture',parameters:{type:'object',properties:{}},output:{schema:{type:'string'},render:()=>[]},execute:async()=>'done'});
    const camo=new CamofoxRuntime({},new AbortController().signal,async()=>new Response(JSON.stringify({ok:true,engine:'camoufox',version:'test'})));
    const characters=new HubCharacters(ctx,join(root,'characters'),camo);await characters.ready;
    let state=characters.store.snapshot();const spoken=state.characters.find(c=>c.id===state.voiceId);
    assert.notEqual(state.voiceId,state.mainId);
    await characters.store.change({action:'save',revision:state.revision,character:{...spoken,route:{provider:'fast',model:'mock'},tools:{mode:'allow',names:['fixture_call']}}},c=>characters.validate(c));
    state=characters.store.snapshot();
    const chat='hub-eval-fast-chat',call='hub-eval-fast-call';
    await characters.store.change({action:'select',revision:state.revision,id:state.voiceId,sessionId:chat},c=>characters.validate(c));
    const say=async(agent,text)=>{agent.followup(createUserMessage({source:{kind:'user'},content:[{type:'text',text}]}));await agent.whenIdle();return fast.requests.at(-1);};

    const written=await say(ctx.agentLoop.create(chat,{provider:'fast',model:'mock'}),'Hello.');
    assert.ok(written.tools.some(tool=>tool.name==='fixture_everyday'),'A text chat on Fast can still do everyday work');
    const {compactPrompt}=await import('../packages/harness-overlay/src/host/compact-prompt.ts');
    assert.match(compactPrompt({sections:[],tools:[{name:'hub_desktop_act',description:'Use this PC.'}]}).tools[0].description,/never to get around a missing, disabled or failing tool/,'Desktop control is not a way around a blocked tool');

    const caller=ctx.agentLoop.create(call,{provider:'fast',model:'mock'});
    lease=await characters.beginVoice(caller,await characters.voiceProfile());
    const heard=await say(caller,'Hello.');
    assert.equal(fast.requests.length,2);
    assert.ok(heard.tools.some(tool=>tool.name==='fixture_call'));
    assert.ok(heard.tools.some(tool=>tool.name==='fixture_everyday'),'A call can do what the chat can');
    assert.deepEqual(heard.tools.map(tool=>tool.name).sort(),written.tools.map(tool=>tool.name).filter(name=>name!=='hub_delegate').sort(),'No second tool list to maintain');
  }finally{
    lease?.release();await ctx.fiber.dispose();await facility?.closeAll();await backend?.close();await rm(root,{recursive:true,force:true});
  }
});
