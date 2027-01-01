import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm,readFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {randomUUID} from 'node:crypto';
import {CharacterStore} from '@minke/harness-overlay/host/characters-store.ts';
import {modesOf,modeView,isUnrestricted,isMade} from '@minke/harness-overlay/host/modes.ts';
import {selectHelperRoute} from '@minke/harness-overlay/host/helper-routing.ts';
import {withMode,ruleRoute} from '@minke/harness-overlay/host/siri.ts';

const route=(model='model',provider='claude-code')=>({provider,model});
const seed=()=>{
  const mainId=randomUUID(),voiceId=randomUUID(),free=randomUUID();
  const character=(id,name,extra)=>({id,name,avatar:'hub',description:'',instructions:'',route:route(),tools:{mode:'inherit'},speech:null,delegateTo:null,...extra});
  return {revision:0,mainId,voiceId,unrestrictedId:free,bindings:{},characters:[character(mainId,'Study'),
    character(voiceId,'Conversation',{avatar:'voice',speech:{stt:{engine:'whisper',model:'base.en'},tts:{engine:'kokoro',model:'82m',voice:'af_heart'}},delegateTo:mainId}),
    character(free,'Open',{route:route('uncensored','unlid')})]};
};
async function withStore(run){
  const root=await mkdtemp(join(tmpdir(),'hub-modes-'));
  try{
    const store=new CharacterStore(root);await store.load(async()=>seed());
    const change=command=>store.change({...command,revision:store.snapshot().revision},async()=>{});
    const reopened=async()=>{const copy=new CharacterStore(root);await copy.load(async()=>{throw Error('Must load saved state');});return copy;};
    await run({store,change,reopened,root});
  }finally{await rm(root,{recursive:true,force:true});}
}
const mode=(title,extra={})=>({title,icon:'book',unrestricted:false,route:route('opus'),instructions:'',...extra});
const titles=s=>modesOf(s).map(m=>m.title);

test('the three earlier modes are the first ones, and nothing is rewritten until something changes',()=>withStore(async({store,root})=>{
  const s=store.snapshot();
  assert.deepEqual(titles(s),['Smart','Fast','Unrestricted']);
  assert.deepEqual(modesOf(s).map(m=>m.id),[s.mainId,s.voiceId,s.unrestrictedId]);
  assert.equal(modeView(s).defaultId,s.mainId);
  assert.equal(JSON.parse(await readFile(join(root,'characters.json'),'utf8')).modes,undefined);
}));

test('a new mode gets its own model and instructions, survives a restart and can be chosen in one chat',()=>withStore(async({store,change,reopened})=>{
  const s=await change({action:'mode-save',id:null,mode:mode('Study',{instructions:'Quiz me at the end.'})});
  const made=modesOf(s).at(-1),character=s.characters.find(c=>c.id===made.id);
  assert.deepEqual([made.title,made.icon,made.made],['Study','book',true]);
  assert.deepEqual([character.route.model,character.instructions],['opus','Quiz me at the end.']);
  assert.notEqual(character.name,'Study','The assistant itself is called Study here, and keeps its name');
  assert.equal(s.characters.find(c=>c.id===s.mainId).name,'Study');
  await change({action:'select',id:made.id,sessionId:'chat-1'});
  const copy=await reopened();
  assert.equal(copy.selected('chat-1').id,made.id);assert.equal(copy.selected('chat-2').id,s.mainId);
  await assert.rejects(change({action:'mode-save',id:null,mode:mode(' study ')}),/mode-title-taken/);
  await assert.rejects(store.change({action:'mode-save',id:null,revision:0,mode:mode('Late')},async()=>{}),/changed on another screen/);
}));

test('renaming the first mode leaves the name of the assistant alone',()=>withStore(async({store,change})=>{
  const id=store.snapshot().mainId,s=await change({action:'mode-save',id,mode:mode('Everyday',{instructions:'Be calm.'})});
  assert.equal(titles(s)[0],'Everyday');
  const main=s.characters.find(c=>c.id===id);assert.deepEqual([main.name,main.instructions,main.route.model],['Study','Be calm.','opus']);
}));

test('a mode keeps a second model; an older app that does not know it leaves it alone',()=>withStore(async({store,change,reopened})=>{
  const id=store.snapshot().mainId,spare=route('gpt','codex'),of=s=>modesOf(s).find(m=>m.id===id).fallback;
  assert.equal(modeView(store.snapshot()).fallbacks,true);assert.equal(of(store.snapshot()),undefined);
  assert.deepEqual(of(await change({action:'mode-save',id,mode:mode('Smart',{fallback:spare})})),spare);
  assert.deepEqual(of(await change({action:'mode-save',id,mode:mode('Smart',{instructions:'New.'})})),spare,'not named: kept');
  const copy=await reopened();assert.deepEqual(of(copy.snapshot()),spare);
  assert.equal(of(await change({action:'mode-save',id,mode:mode('Smart',{route:spare})})),undefined,'the same model again would fail the same way');
  await change({action:'mode-save',id,mode:mode('Smart',{fallback:spare})});
  assert.equal(of(await change({action:'mode-save',id,mode:mode('Smart',{fallback:null})})),undefined);
  const refuses=store.change({action:'mode-save',id,revision:store.snapshot().revision,mode:mode('Smart',{fallback:route('gone','codex')})},async c=>{if(c.route.model==='gone')throw Error('No such model');});
  await assert.rejects(refuses,/No such model/);assert.equal(of(store.snapshot()),undefined);
}));

test('the mode of new chats counts where none was chosen, never for jobs',()=>withStore(async({store,change})=>{
  let s=await change({action:'mode-save',id:null,mode:mode('Quick')});const id=modesOf(s).at(-1).id;
  await change({action:'select',id:s.voiceId,sessionId:'picked'});
  s=await change({action:'mode-default',id});
  assert.equal(modeView(s).defaultId,id);
  assert.equal(store.selected('new-chat').id,id);assert.equal(store.selected('picked').id,s.voiceId);
  for(const other of ['hub-goal-1',undefined])assert.equal(store.selected(other).id,s.mainId);
  s=await change({action:'mode-default',id:s.mainId});assert.equal(store.selected('new-chat').id,s.mainId);
}));

test('any mode can answer calls and keeps the voice',()=>withStore(async({store,change})=>{
  const speech=store.snapshot().characters[1].speech;
  let s=await change({action:'mode-save',id:null,mode:mode('Talk')});const id=modesOf(s).at(-1).id;
  s=await change({action:'mode-calls',id});
  assert.equal(s.voiceId,id);assert.deepEqual(s.characters.find(c=>c.id===id).speech,speech);
  assert.deepEqual(titles(s),['Smart','Fast','Unrestricted','Talk'],'Fast stays in the list');
  s=await change({action:'mode-calls',id:s.mainId});assert.equal(s.voiceId,s.mainId,'One mode can do both');
}));

test('deleting gives chats and calls back to the first mode; the first one stays',()=>withStore(async({store,change})=>{
  let s=await change({action:'mode-save',id:null,mode:mode('Talk')});const id=modesOf(s).at(-1).id;
  await change({action:'mode-calls',id});await change({action:'mode-default',id});await change({action:'select',id,sessionId:'chat-1'});
  s=await change({action:'mode-delete',id});
  assert.equal(s.voiceId,s.mainId);assert.equal(store.selected('chat-1').id,s.mainId);assert.equal(store.selected('new-chat').id,s.mainId);
  assert.equal(s.characters.some(c=>c.id===id),false);
  await assert.rejects(change({action:'mode-delete',id:s.mainId}),/main-mode-stays/);
  const fast=modesOf(s).find(m=>m.title==='Fast').id;
  s=await change({action:'mode-delete',id:fast});
  assert.deepEqual(titles(s),['Smart','Unrestricted']);
  assert.ok(s.characters.some(c=>c.id===fast),'An older job may still use it');
  const free=s.unrestrictedId;s=await change({action:'mode-delete',id:free});
  assert.deepEqual(titles(s),['Smart']);assert.equal(s.unrestrictedId,null);
}));

test('the order is kept, and a wrong list changes nothing',()=>withStore(async({store,change,reopened})=>{
  const ids=modesOf(store.snapshot()).map(m=>m.id).reverse();
  await change({action:'mode-order',ids});
  assert.deepEqual(titles((await reopened()).snapshot()),['Unrestricted','Fast','Smart']);
  await assert.rejects(change({action:'mode-order',ids:ids.slice(1)}),/mode-missing/);
  await assert.rejects(change({action:'mode-order',ids:[ids[0],ids[0],ids[1]]}),/mode-missing/);
  assert.deepEqual(titles(store.snapshot()),['Unrestricted','Fast','Smart']);
}));

test('several modes can be unrestricted, and a refused answer goes to one that is left',()=>withStore(async({store,change})=>{
  const first=store.snapshot().unrestrictedId;
  let s=await change({action:'mode-save',id:null,mode:mode('Raw',{unrestricted:true,route:route('raw','unlid')})});const raw=modesOf(s).at(-1).id;
  assert.equal(s.unrestrictedId,first);assert.ok(isUnrestricted(s,raw));assert.equal(isUnrestricted(s,s.mainId),false);
  s=await change({action:'mode-delete',id:first});assert.equal(s.unrestrictedId,raw);
  s=await change({action:'mode-save',id:raw,mode:mode('Raw')});assert.equal(s.unrestrictedId,null);
}));

test('modes follow the tools of the assistant, and helpers never pick one by themselves',()=>withStore(async({store,change})=>{
  let s=await change({action:'mode-save',id:null,mode:mode('Coder',{route:route('gpt','openai-codex')})});const id=modesOf(s).at(-1).id;
  assert.ok(isMade(s,id));
  const main=s.characters.find(c=>c.id===s.mainId),coder=s.characters.find(c=>c.id===id);
  assert.equal(selectHelperRoute(s,{taskKind:'code'},main).character.id,s.mainId);
  assert.equal(selectHelperRoute(s,{taskKind:'code'},coder).character.id,id,'Its own chat may use it');
  await change({action:'save',character:{...main,tools:{mode:'allow',names:['read']}}});
  s=await change({action:'mode-order',ids:modesOf(store.snapshot()).map(m=>m.id)});
  assert.deepEqual(s.characters.find(c=>c.id===id).tools,{mode:'allow',names:['read']});
}));

test('Siri understands the name of a mode, and the three earlier words',()=>withStore(async({change})=>{
  const s=await change({action:'mode-save',id:null,mode:mode('Study')});const id=modesOf(s).at(-1).id;
  const said=text=>withMode(ruleRoute(text),text,s).modeId;
  assert.equal(said('Explain gravity in study mode'),id);assert.equal(said('Study modunda yerçekimini anlat'),id);
  assert.equal(said('How do I study better?'),undefined);
  assert.equal(said('Answer in fast mode'),s.voiceId);assert.equal(said('sansürsüz olarak cevap ver'),s.unrestrictedId);
  assert.equal(withMode({kind:'ask',request:'x',depth:'quick',by:'model'},'x',s,'Study').modeId,id);
}));
