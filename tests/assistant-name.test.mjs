import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';

test('renaming the assistant renames the main character and moves a clashing hidden character aside',async()=>{
  const {CharacterStore:Store}=await import('../packages/harness-overlay/src/host/characters-store.ts');
  const root=await mkdtemp(join(tmpdir(),'hub-name-'));
  try{
    const {randomUUID}=await import('node:crypto');
    const mainId=randomUUID(),voiceId=randomUUID(),route={provider:'p',model:'m'};
    const speech={stt:{engine:'whisper',model:'base.en'},tts:{engine:'kokoro',model:'82m',voice:'af_heart'}};
    const base={avatar:'hub',description:'',tools:{mode:'inherit'},delegateTo:null};
    const store=new Store(root);
    await store.load(async()=>({revision:0,mainId,voiceId,bindings:{},characters:[
      {...base,id:mainId,name:'HUB',instructions:'You are HUB, the user\'s main personal assistant.',route,speech:null},
      {...base,id:voiceId,name:'Vera',avatar:'voice',instructions:'Be warm.',route,speech}]}));
    const state=await store.change({action:'name',revision:0,name:'Vera'},async()=>{});
    const main=state.characters.find(c=>c.id===mainId),voice=state.characters.find(c=>c.id===voiceId);
    assert.equal(main.name,'Vera');assert.match(main.instructions,/^You are Vera, the user/);
    assert.equal(voice.name,'Vera (voice)');
    await assert.rejects(store.change({action:'name',revision:state.revision,name:'  '},async()=>{}));
  }finally{await rm(root,{recursive:true,force:true});}
});
