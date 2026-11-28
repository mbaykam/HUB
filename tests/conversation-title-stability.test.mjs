import test from 'node:test';
import assert from 'node:assert/strict';
import {native} from '../scripts/tests/native-harness-resolver.mjs';
import {installConversationTitles} from '../packages/harness-overlay/src/host/conversation-titles.ts';
const {Context}=await native('@deepseek-ai/cordis');
const {default:Store,SessionId}=await native('@deepseek-ai/dsh-session');
const {default:Projections}=await native('@deepseek-ai/dsh-session-projection');
const {default:Titles}=await native('@deepseek-ai/dsh-session-title');
const {createUserMessage}=await native('@deepseek-ai/dsh-llm');
const user=(session,text)=>session.append('user/message',createUserMessage({source:{kind:'user'},content:[{type:'text',text}]}),{surfaceOp:'append'});
const assistant=(session,text)=>session.append('assistant/message',{message:{role:'assistant',content:[{type:'text',text}]}},{surfaceOp:'append'});
async function fixture(id,respond){
  const ctx=new Context(),requests=[];
  await ctx.plugin(Store);await ctx.plugin(Projections);await ctx.plugin(Titles,{fallbackMaxWords:5,fallbackMaxBytes:40,maxTitleBytes:80});
  ctx.llm={stream:async function*(options){requests.push(options);const title=respond(options);yield{type:'block-start',index:0,blockType:'text'};yield{type:'text-delta',index:0,text:title};yield{type:'finish',reason:{kind:'stop'}};}};
  let off=installConversationTitles(ctx,1);
  const session=ctx.sessions.create(SessionId(id));
  session.append('request/header',{header:{config:{provider:'fixture',model:'existing'}},reason:'initial'});
  return {ctx,session,requests,async reinstall(){await off();off=installConversationTitles(ctx,1);},async close(){await off();await ctx.fiber.dispose();}};
}

test('an accepted model title survives later topics, refreshes and title-provider reload without another model call',async()=>{
  const f=await fixture('hub-eval-title-stable',()=> 'Initial irrigation pump selection');
  try{
    const first=user(f.session,'Help me choose an irrigation pump for a small field.');assistant(f.session,'We should compare the required flow and pressure.');
    const initial=await f.ctx.sessionTitle.refresh(f.session);assert.equal(initial.title,'Initial irrigation pump selection');assert.deepEqual(initial.messageSeqs,[first.seq]);assert.equal(f.requests.length,1);
    user(f.session,'Now diagnose a graphics driver crash.');assistant(f.session,'This is a different topic.');
    const later=await f.ctx.sessionTitle.refresh(f.session);assert.equal(later.title,initial.title);assert.deepEqual(later.source.model,initial.source.model);assert.deepEqual(later.messageSeqs,[first.seq]);assert.equal(f.requests.length,1);
    await f.reinstall();user(f.session,'Finally discuss apartment rental contracts.');
    assert.equal((await f.ctx.sessionTitle.refresh(f.session)).title,initial.title);assert.equal(f.requests.length,1,'Reloaded policy must recognize the persisted title provenance');
    f.ctx.sessionTitle.rename(f.session,'My chosen permanent name');user(f.session,'Another unrelated subject');
    await new Promise(r=>setTimeout(r,10));assert.equal(f.ctx.sessionTitle.get(f.session).title,'My chosen permanent name');assert.equal(f.requests.length,1);
  }finally{await f.close();}
});

test('greetings do not lock the title and delayed generation sees the first topic, never later topics',async()=>{
  const f=await fixture('hub-eval-title-opening',()=> 'Comparing initial greenhouse ventilation options');
  try{
    user(f.session,'Merhaba');await f.ctx.sessionTitle.refresh(f.session);assert.equal(f.requests.length,0);assert.equal(f.ctx.sessionTitle.get(f.session).title,'Merhaba');
    const first=user(f.session,'Compare greenhouse ventilation options.');assistant(f.session,'The opening subject is natural versus fan ventilation.');
    user(f.session,'Now plan a trip to Paris.');assistant(f.session,'LATER PARIS TOPIC');
    const result=await f.ctx.sessionTitle.refresh(f.session);assert.deepEqual(result.messageSeqs,[first.seq]);assert.equal(f.requests.length,1);
    const sent=JSON.stringify(f.requests[0].messages);assert.match(sent,/greenhouse ventilation|fan ventilation/);assert.doesNotMatch(sent,/Merhaba|Paris|LATER/);
    assert.match(f.requests[0].system,/FIRST substantive topic/);
  }finally{await f.close();}
});

test('an echoed fallback after a failed model call can retry the original topic after reload',async()=>{
  let fail=true;
  const f=await fixture('hub-eval-title-retry',()=>{if(fail)throw Error('Fixture provider unavailable');return 'Choosing the initial soil moisture sensor';});
  try{
    const first=user(f.session,'Choose a soil moisture sensor for my plant.');
    await f.ctx.sessionTitle.refresh(f.session);assert.equal(f.requests.length,1);assert.equal(f.ctx.sessionTitle.get(f.session).source.model,undefined);
    fail=false;await f.reinstall();user(f.session,'Now discuss unrelated computer hardware.');
    const result=await f.ctx.sessionTitle.refresh(f.session);assert.equal(result.title,'Choosing the initial soil moisture sensor');assert.deepEqual(result.messageSeqs,[first.seq]);assert.equal(f.requests.length,2);
    assert.doesNotMatch(JSON.stringify(f.requests[1].messages),/computer hardware/);
  }finally{await f.close();}
});
