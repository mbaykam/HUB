// Saving skills written as text, with HUB's own code while HUB is closed.
import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,mkdir,readFile,writeFile,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {KnowledgeStore} from '../packages/harness-overlay/src/host/knowledge-store.ts';
import {KnowledgeSkills} from '../packages/harness-overlay/src/host/knowledge-skills.ts';
import {knowledgeMemoryIndex} from '../packages/harness-overlay/src/host/knowledge-memory-index.ts';
import {checkSkills,readSkillTexts,saveSkills,skillTextsFromLog,textSum} from '../scripts/skills/save-skills.mts';

const when='Use when the user plans a trip.\n- "a weekend away" & <more>\n'+'- another situation\n'.repeat(40).trim(),what='# Trip plan\n\nAt most three things a day.\n\n1. First\n   - with a detail\n\n```\ncode\n```';
const body=`WHEN TO USE IT\n\n${when}\n\n\nWHAT TO DO\n\n${what}`;
const block=(name,extra={},text=body)=>`===== HUB SKILL ${name} =====\n${JSON.stringify({title:'Trip plan',summary:'Plans a trip.',example:'Plan two days',requiredTools:['web_fetch'],sha256:textSum(text),...extra})}\n${text}\n===== END HUB SKILL ${name} =====`;
async function fixture(t){
  const root=await mkdtemp(join(tmpdir(),'hub-save-skills-'));t.after(()=>rm(root,{recursive:true,force:true}));
  const store=new KnowledgeStore(join(root,'vault'),join(root,'state'));await store.initialize();return {root,store,skills:new KnowledgeSkills(store)};
}

test('a skill text is read whole, also with Windows line ends or moved to the right',()=>{
  const text='Please save these.\n'+block('trip-plan')+'\nand\n'+block('learn')+'\nThanks';
  for(const sent of [text,text.replace(/\n/g,'\r\n'),text.split('\n').map(l=>'      '+l).join('\n'),text.split('\n').map(l=>l&&'  '+l).join('\n')]){
    const [first,second,...more]=readSkillTexts(sent,true);assert.deepEqual(more,[]);assert.equal(second.name,'learn');
    assert.deepEqual(first,{name:'trip-plan',title:'Trip plan',summary:'Plans a trip.',example:'Plan two days',requiredTools:['web_fetch'],description:when,content:what});
  }
  assert.throws(()=>readSkillTexts(text.replace('three things','four things')),/not the one that was sent/);
  assert.equal(readSkillTexts(block('trip-plan',{sha256:undefined})).length,1);assert.throws(()=>readSkillTexts(block('trip-plan',{sha256:undefined}),true));
  assert.throws(()=>readSkillTexts(block('trip-plan',{},'WHEN TO USE IT\n\nNever')),/WHAT TO DO/);assert.deepEqual(readSkillTexts('nothing here'),[]);
});

test('the texts are found in the newest session log that holds them unchanged',async t=>{
  const {root}=await fixture(t),log=join(root,'projects','C--Minke');await mkdir(log,{recursive:true});
  const escaped=block('trip-plan').replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;');
  await writeFile(join(log,'a.jsonl'),[JSON.stringify({type:'user',message:{content:[{type:'text',text:'<relay>\n'+escaped+'\n</relay>'}]}}),
    JSON.stringify({type:'assistant',message:{content:[{type:'text',text:block('trip-plan').replace('three','four')}]}}),'{"cut off ===== HUB SKILL '].join('\n'));
  assert.equal((await skillTextsFromLog(join(root,'projects')))[0].description,when);
  await writeFile(join(log,'a.jsonl'),JSON.stringify({text:block('trip-plan').replace('three','four')}));await assert.rejects(skillTextsFromLog(join(root,'projects')),/Save them to a file/);
});

test('saved skills are the user\'s own, keep what was there, and are left alone the second time',async t=>{
  const {store,skills}=await fixture(t),texts=readSkillTexts(block('learn',{title:'Learn'})+'\n'+block('trip-plan')),original=await skills.find('learn');
  assert.deepEqual(await saveSkills(skills,texts),[{name:'learn',saved:'changed'},{name:'trip-plan',saved:'new'}]);
  const learn=await skills.find('learn'),trip=await skills.find('trip-plan');assert.equal(learn.original,false);assert.equal(learn.group,'default');assert.equal(trip.group,'yours');assert.equal(trip.description,when);assert.equal(trip.content,what+'\n');
  const file=await readFile(trip.path,'utf8');assert.deepEqual((await saveSkills(skills,texts)).map(s=>s.saved),['same','same']);assert.equal(await readFile(trip.path,'utf8'),file);
  const index=knowledgeMemoryIndex((await store.organization.state()).domainState,(await skills.library()).skills);
  const report=await checkSkills(skills,index,['learn','trip-plan','gone']);assert.match(report[0],/^learn: on, description \d+ characters, whole/);assert.match(report[1],/whole in/);assert.equal(report[2],'gone: MISSING');assert.match(report[3],/^5 skills in all, 0 need repair/);
  assert.match((await checkSkills(skills,index.replaceAll('another situation','other'),['trip-plan']))[0],/NOT whole/);
  await assert.rejects(saveSkills(skills,[{...texts[1],content:'password: hunter2hunter2'}]),/credentials/);await assert.rejects(saveSkills(skills,[texts[1],texts[1]]),/twice/);
  await skills.reset('learn');assert.equal((await skills.find('learn')).hash,original.hash,'HUB\'s version can be brought back');
});
