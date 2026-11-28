import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {native} from '../scripts/tests/native-harness-resolver.mjs';
const {Context}=await native('@deepseek-ai/cordis');
const {default:AgentLoop}=await native('@deepseek-ai/dsh-agent-loop');
const {default:Projections}=await native('@deepseek-ai/dsh-session-projection');
const {default:Persistence}=await native('@deepseek-ai/dsh-session-persistence-jsonl');
const {mountAgentLoopTestDependencies}=await import('../vendor/deepseek-harness/packages/test-support/agent-loop-testkit/src/index.ts');
const {MockAdapter,textResponse,toolCallResponse}=await import('../vendor/deepseek-harness/packages/core/agent-loop/tests/mock-adapter.ts');
const {createUserMessage}=await native('@deepseek-ai/dsh-llm');
const {installResearch}=await import('../packages/harness-overlay/src/host/research.ts');

test('ordinary research can search and fetch in the same selected model without creating a background job',async()=>{
  const ctx=new Context(),root=await mkdtemp(join(tmpdir(),'hub-eval-foreground-research-'));let off,jobs=0,searches=0,reads=0;
  try{
    await mountAgentLoopTestDependencies(ctx);await ctx.plugin(Projections);await ctx.plugin(Persistence,{root});await ctx.plugin(AgentLoop,{agents:[]});
    const character={id:'00000000-0000-4000-8000-000000000001',route:{provider:'fixture',model:'selected-chat-model'},tools:{mode:'inherit'}},state={mainId:character.id,characters:[character]};
    const characters={ready:Promise.resolve(),store:{snapshot:()=>state},effectiveCharacter:()=>character};
    Object.defineProperty(ctx,'webServer',{value:{register:()=>()=>{}},configurable:true});
    Object.defineProperty(ctx,'connection',{value:{requestRejection:()=>undefined},configurable:true});
    ctx.tools.register({name:'hub_web_search',description:'Isolated search fixture',parameters:{type:'object',properties:{query:{type:'string'}},required:['query']},output:{schema:{type:'string'},render:(_a,v)=>[{type:'text',text:v}]},execute:async()=>{searches++;return 'Fixture source: https://example.com/source';}});
    ctx.tools.register({name:'web_fetch',description:'Isolated reader fixture',parameters:{type:'object',properties:{url:{type:'string'}},required:['url']},output:{schema:{type:'string'},render:(_a,v)=>[{type:'text',text:v}]},execute:async()=>{reads++;return 'A synthetic source says twelve units; not a real-world fact.';}});
    off=installResearch(ctx,characters,{snapshot:()=>({goals:[]}),change:async()=>{jobs++;throw Error('Ordinary research must not create a goal');}},Promise.resolve());
    const model=new MockAdapter([toolCallResponse('find','hub_web_search',{query:'fixture answer'}),toolCallResponse('read','web_fetch',{url:'https://example.com/source'}),textResponse('The synthetic fixture says twelve units.')]);
    ctx.llm.registerAdapter(['fixture'],model);
    const agent=ctx.agentLoop.create('fixture-foreground-research',{provider:'fixture',model:'selected-chat-model'});
    agent.followup(createUserMessage({source:{kind:'user'},content:[{type:'text',text:'Research this fixture and cite the source.'}]}));await agent.whenIdle();
    assert.equal(searches,1);assert.equal(reads,1);assert.equal(jobs,0);assert.equal(model.requests.length,3);
    for(const request of model.requests){assert.equal(request.provider,'fixture');assert.equal(request.model,'selected-chat-model');assert.match(request.system,/Do research directly in the current conversation with its selected model/);assert.doesNotMatch(request.system,/For substantial web research, comparisons or reports use hub_research/);}
    assert.equal(ctx.agents.list().length,1,'No research helper was created');
  }finally{off?.();await ctx.fiber.dispose();assert.ok(root.startsWith(join(tmpdir(),'hub-eval-foreground-research-')));await rm(root,{recursive:true,force:true});}
});
