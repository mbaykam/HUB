import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {FEW_FACTS,ProfileCore} from '../packages/harness-overlay/src/host/profile-core.ts';

const fact=(text,day=1)=>'\n\n### Reviewed user fact · 2026-11-'+String(day).padStart(2,'0')+'\n'+text+'\nSource: conversation-x\n';
const things=Array.from({length:FEW_FACTS},(_,i)=>'Robin owns gadget number '+i+'.');
const profile='# User\nMy own words stay.'+fact('Robin is allergic to walnuts.')+fact('The bicycle needs 28 inch tyres.')+things.map(t=>fact(t)).join('');
const reader=async(ask,run)=>{const root=await mkdtemp(join(tmpdir(),'hub-profile-core-'));try{await run(new ProfileCore(root,ask),root);}finally{await rm(root,{recursive:true,force:true});}};

test('facts for every chat stay, the others come with a message that touches them',()=>reader(async()=>'{"always":[1]}',async(core,root)=>{
 assert.equal(core.short(profile),profile,'Nothing is left out before it was judged');
 await core.refresh(profile);const short=core.short(profile);
 assert.match(short,/My own words stay/);assert.match(short,/walnuts/);assert.doesNotMatch(short,/tyres|gadget/);assert.match(short,/26 more facts/);
 assert.deepEqual((await core.related(profile,'Which tyres fit my bicycle?')).map(e=>e.text),['The bicycle needs 28 inch tyres.']);
 assert.deepEqual(await core.related(profile,'Good morning!'),[]);
 // The choice outlives a restart, and a fact learned since then goes along until it is judged.
 const later=new ProfileCore(root,async()=>{throw Error('offline');});await later.load();
 const more=profile+fact('Robin moved to the coast.',2);assert.match(later.short(more),/coast/);assert.doesNotMatch(later.short(more),/tyres/);
 await assert.rejects(later.refresh(more));assert.match(later.short(more),/coast/);
}));
test('only new facts are asked about, and nothing is asked for a short profile',()=>{
 const asked=[];return reader(async prompt=>{asked.push(prompt);return '{"always":[]}';},async core=>{
  await core.refresh(fact('One fact.'));assert.equal(asked.length,0);
  await core.refresh(profile);await core.refresh(profile);assert.equal(asked.length,1);
  await core.refresh(profile+fact('Robin moved to the coast.',2));assert.equal(asked.length,2);assert.doesNotMatch(asked[1],/tyres/);
 });
});
test('an unusable answer leaves the whole profile in place',()=>reader(async()=>'{"always":[999]}',async core=>{await assert.rejects(core.refresh(profile));assert.equal(core.short(profile),profile);}));
test('when nearly everything is called important, the newest of it goes along',()=>reader(async()=>JSON.stringify({always:Array.from({length:60},(_,i)=>i+1)}),async core=>{
 const long='# User'+Array.from({length:60},(_,i)=>fact('Fact '+i+' '+'word '.repeat(30),1)).join('');await core.refresh(long);
 const short=core.short(long);assert.match(short,/Fact 59 /);assert.doesNotMatch(short,/Fact 0 /);assert.ok(short.length<5000);
}));
