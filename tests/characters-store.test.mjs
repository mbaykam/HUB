import test from 'node:test';import assert from 'node:assert/strict';import {mkdtemp,rm} from 'node:fs/promises';import {tmpdir} from 'node:os';import {join,dirname,basename} from 'node:path';import {randomUUID} from 'node:crypto';
import {characterSchema} from '@minke/harness-overlay/character-contract.ts';
import {CharacterStore,CharacterConflict} from '@minke/harness-overlay/host/characters-store.ts';
const seed=()=>{const mainId=randomUUID(),voiceId=randomUUID();const character=(id,name)=>({id,name,avatar:'hub',description:'',instructions:'',route:{provider:'test',model:'model'},tools:{mode:'inherit'},speech:null,delegateTo:null});return {revision:0,mainId,voiceId,bindings:{},characters:[character(mainId,'HUB'),{...character(voiceId,'Conversation'),avatar:'voice',speech:{stt:{engine:'whisper',model:'base.en'},tts:{engine:'kokoro',model:'82m',voice:'af_heart'}},delegateTo:mainId},{...character(randomUUID(),'Devil'),avatar:'devil',route:null}]};};
test('calls follow the chat tools, and the old call list is kept as a copy once',async()=>{
 const {readFile,writeFile}=await import('node:fs/promises');
 const root=await mkdtemp(join(tmpdir(),'hub-character-store-'));try{
  const old=seed();old.characters[1].tools={mode:'allow',names:['read','hub_task']};
  await writeFile(join(root,'characters.json'),JSON.stringify(old));
  const store=new CharacterStore(root);await store.load(async()=>{throw Error('Must load saved state')});
  assert.deepEqual(store.snapshot().characters[1].tools,{mode:'inherit'});
  const copy=()=>readFile(join(root,'call-tools-before.json'),'utf8');const kept=await copy();
  assert.deepEqual(JSON.parse(kept).tools,{mode:'allow',names:['read','hub_task']});
  assert.deepEqual(JSON.parse(await readFile(join(root,'characters.json'),'utf8')).characters[1].tools,{mode:'inherit'});
  // A later limit on the assistant limits calls too, in the same save.
  const s=store.snapshot();await store.change({action:'save',revision:s.revision,character:{...s.characters[0],tools:{mode:'allow',names:['read']}}},async()=>{});
  assert.deepEqual(store.snapshot().characters[1].tools,{mode:'allow',names:['read']});
  const again=new CharacterStore(root);await again.load(async()=>{throw Error('Must load saved state')});
  assert.equal(again.snapshot().revision,store.snapshot().revision,'Nothing left to change');assert.equal(await copy(),kept);
 }finally{await rm(root,{recursive:true,force:true});}
});
test('character edits are durable, preserve the unconfigured character and fence concurrent revisions',async()=>{
 const root=await mkdtemp(join(tmpdir(),'hub-character-store-'));try{const store=new CharacterStore(root);await store.load(async()=>seed());const state=store.snapshot();const main=state.characters[0];
 const values=await Promise.allSettled([store.change({action:'save',revision:0,character:{...main,name:'My HUB'}},async()=>{}),store.change({action:'save',revision:0,character:{...main,name:'Stale edit'}},async()=>{})]);assert.equal(values.filter(v=>v.status==='fulfilled').length,1);assert.ok(values.find(v=>v.status==='rejected').reason instanceof CharacterConflict);
 const copy=new CharacterStore(root);await copy.load(async()=>{throw new Error('Must reuse saved state')});assert.equal(copy.snapshot().characters[0].name,'My HUB');assert.equal(copy.snapshot().characters.find(c=>c.name==='Devil').route,null);
 await assert.rejects(store.change({action:'main',revision:1,id:state.characters[2].id},async()=>{}),/Choose a model/);assert.equal(store.snapshot().revision,1);
 await assert.rejects(store.change({action:'delete',revision:1,id:state.mainId},async()=>{}),/Choose another/);assert.equal(store.snapshot().characters.length,3);
 }finally{assert.equal(dirname(root),tmpdir());assert.ok(basename(root).startsWith('hub-character-store-'));await rm(root,{recursive:true,force:true});}
});
test('text conversation character does not change the Telegram main assistant',async()=>{
 const root=await mkdtemp(join(tmpdir(),'hub-character-store-'));try{const store=new CharacterStore(root);await store.load(async()=>seed());const s=store.snapshot();await store.change({action:'select',revision:0,id:s.voiceId,sessionId:'text-chat'},async()=>{});assert.equal(store.selected('text-chat').id,s.voiceId);assert.equal(store.selected('minke-im-telegram-'+ 'a'.repeat(32)).id,s.mainId);assert.equal(store.selected().id,s.mainId);assert.equal(store.selected('constructor').id,s.mainId);
 }finally{assert.equal(dirname(root),tmpdir());assert.ok(basename(root).startsWith('hub-character-store-'));await rm(root,{recursive:true,force:true});}
});

test("OpenRouter aliases can be assigned to characters without interpreting them as paths",()=>{const c=seed().characters[0];assert.equal(characterSchema.parse({...c,route:{provider:"openrouter",model:"vendor/model:free"}}).route.model,"vendor/model:free");assert.throws(()=>characterSchema.parse({...c,route:{provider:"openrouter",model:"model with spaces"}}));});

test('an explicit Telegram handoff is durable and isolated to that conversation',async()=>{
 const root=await mkdtemp(join(tmpdir(),'hub-character-store-'));
 try{const store=new CharacterStore(root);await store.load(async()=>seed());const s=store.snapshot();
 await store.change({action:'select',revision:s.revision,id:s.voiceId,sessionId:'minke-im-telegram-one'},async()=>{});
 const copy=new CharacterStore(root);await copy.load(async()=>{throw Error('Must load saved binding')});
 assert.equal(copy.selected('minke-im-telegram-one').id,s.voiceId);
 assert.equal(copy.selected('minke-im-telegram-two').id,s.mainId);
 assert.equal(copy.selected('new-text-chat').id,s.mainId);
 }finally{assert.equal(dirname(root),tmpdir());assert.ok(basename(root).startsWith('hub-character-store-'));await rm(root,{recursive:true,force:true});}
});

test('an existing uncensored character becomes the unrestricted model on load, and a chat can switch to it and back',async()=>{
 const root=await mkdtemp(join(tmpdir(),'hub-character-store-'));
 try{const state=seed();const devil=state.characters[2];devil.route={provider:'unlid',model:'glm-5.3-flash-uncensored'};
 const first=new CharacterStore(root);await first.load(async()=>state);
 const store=new CharacterStore(root);await store.load(async()=>{throw Error('Must load saved state')});
 const s=store.snapshot();assert.equal(s.unrestrictedId,devil.id);
 await store.change({action:'select',revision:s.revision,id:devil.id,sessionId:'chat-1'},async()=>{});
 assert.equal(store.selected('chat-1').id,devil.id);
 await store.change({action:'select',revision:store.snapshot().revision,id:s.mainId,sessionId:'chat-1'},async()=>{});
 assert.equal(store.selected('chat-1').id,s.mainId);
 await store.change({action:'delete',revision:store.snapshot().revision,id:devil.id},async()=>{});
 assert.equal(store.snapshot().unrestrictedId,null);
 }finally{await rm(root,{recursive:true,force:true});}
});