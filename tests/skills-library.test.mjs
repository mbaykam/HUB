// The Skills page: skills that come with HUB, the user's own and learned ones,
// each switched on or off, and what a chat shows when one was used.
import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,mkdir,readFile,writeFile,rm} from 'node:fs/promises';
import {Readable} from 'node:stream';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {KnowledgeStore} from '../packages/harness-overlay/src/host/knowledge-store.ts';
import {KnowledgeSkills,skillOfNote,SKILL_DESCRIPTION_MAX} from '../packages/harness-overlay/src/host/knowledge-skills.ts';
import {BUILTIN_SKILLS} from '../packages/harness-overlay/src/host/builtin-skills/index.ts';
import {skillLines,SKILL_LIST_BYTES} from '../packages/harness-overlay/src/host/knowledge-memory-index.ts';
import {installKnowledgeSkills,usedSkill} from '../packages/harness-overlay/src/host/knowledge-skill-tools.ts';
import {InstructionFiles} from '../packages/harness-overlay/src/host/instruction-files.ts';
import {compactEvent} from '../packages/harness-overlay/src/host/chat-history.ts';
import {compactPrompt,CORE_TOOLS,CALL_TOOLS} from '../packages/harness-overlay/src/host/compact-prompt.ts';

const input={name:'trip-plan',title:'Trip plan',description:'Use when the user plans a trip',content:'At most three things a day.',expectedHash:null};
async function fixture(t){
  const root=await mkdtemp(join(tmpdir(),'hub-skills-library-'));t.after(()=>rm(root,{recursive:true,force:true}));
  const store=new KnowledgeStore(join(root,'vault'),join(root,'state'));await store.initialize();
  return {root,store,skills:new KnowledgeSkills(store)};
}
/** The tools and the route of the running host, with the memory page a chat gets. */
async function host(t){
  const {root,store,skills}=await fixture(t),files=new InstructionFiles(join(root,'instructions'));await files.load();
  const tools=new Map();let route,created;
  const ctx={hubCharacters:{instructions:files,effectiveCharacter:()=>({id:'hub',tools:{mode:'inherit'}})},on:(name,fn)=>{if(name==='agent/created')created=fn;return()=>{};},webServer:{register:r=>{route=r;return()=>{};}},connection:{requestRejection:()=>undefined}};
  t.after(installKnowledgeSkills(ctx,store,Promise.resolve()));
  created({agent:{id:'chat',session:{header:{id:'chat'}},ctx:{tools:{register:tool=>{tools.set(tool.name,tool);return()=>{};}}}}});
  const call=async(name,args)=>JSON.parse(await tools.get(name).execute(args));
  const web=(command,query='')=>new Promise((resolve,reject)=>{
    const req=Object.assign(Readable.from(command?[Buffer.from(JSON.stringify(command))]:[]),{method:command?'POST':'GET',url:'/api/hub/skills'+query,headers:{'x-hub-skills':'1','content-type':'application/json'}});let code;
    Promise.resolve(route.handler(req,{writeHead:c=>{code=c;},end:text=>resolve({code,...JSON.parse(text)})})).catch(reject);
  });
  await files.refresh();
  return {root,store,skills,files,tools,call,web};
}
const byName=(list,name)=>list.find(s=>s.name===name);

test('every skill that comes with HUB is complete, fits the same limits as a saved one and names real tools',async()=>{
  const tools=new Set([...CORE_TOOLS,...CALL_TOOLS]);
  assert.deepEqual(BUILTIN_SKILLS.map(s=>s.name),['learn','deep-research','canvas-design','skill-creator']);
  for(const skill of BUILTIN_SKILLS){
    assert.match(skill.description,/^Use when /,skill.name);assert.ok(skill.description.length>200&&skill.description.length<=SKILL_DESCRIPTION_MAX,skill.name);
    assert.ok(skill.summary.length>30&&skill.summary.length<=200&&skill.example.length<=200&&skill.title.length<=30&&skill.icon,skill.name);
    assert.doesNotMatch(skill.summary+skill.example,/hub_|—/,'What the user reads names no tools');
    assert.ok(Buffer.byteLength(skill.content)>4000&&Buffer.byteLength(skill.content)<30000,skill.name);
    for(const part of [/^# /,/^## Example/m,/goes wrong/])assert.match(skill.content,part,skill.name);
    for(const tool of new Set([...skill.requiredTools,...skill.content.match(/hub_[a-z_]+/g)??[]]))assert.ok(tools.has(tool),skill.name+' names '+tool);
  }
});

test('skills are grouped by where they come from, and an old file without the new lines loads unchanged',async t=>{
  const {store,skills}=await fixture(t);
  // Written by HUB 1.10.74 and earlier: no summary, no example.
  const old='---\nhub_id: "11111111-2222-4333-8444-555555555555"\ntitle: "3D modeling"\nname: "3d-modeling"\ndescription: "Use when the user wants a part to print"\nrequired_tools: ["pwsh"]\nhub_skill_domain: "d"\nhub_skill_source: {"kind":"character","sessionId":"s"}\nhub_skill_updated_by: {"kind":"character","sessionId":"s"}\ntype: hub_skill\n---\nMeasure first.\n';
  await mkdir(join(store.vault,'Skills','3d-modeling'),{recursive:true});const path=join(store.vault,'Skills','3d-modeling','SKILL.md');await writeFile(path,old);
  await skills.save(input);await skills.save({...input,name:'by-request',title:'By request'},{kind:'character',sessionId:'s',requested:true});
  const {skills:all,issues}=await skills.library();assert.deepEqual(issues,[]);
  assert.deepEqual(all.map(s=>[s.name,s.group,s.enabled]),[['3d-modeling','learned',true],['by-request','yours',true],['trip-plan','yours',true],['learn','default',true],['deep-research','default',true],['canvas-design','default',true],['skill-creator','default',true]]);
  const loaded=byName(all,'3d-modeling');assert.equal(loaded.summary,undefined);assert.equal(loaded.content,'Measure first.\n');assert.equal(loaded.original,undefined);
  for(const skill of all){assert.match(skill.hash,/^[a-f0-9]{64}$/);assert.ok(skill.id);}assert.equal(new Set(all.map(s=>s.id)).size,all.length);
  await skills.setEnabled('3d-modeling',false);assert.equal(await readFile(path,'utf8'),old,'A switch never touches the file');
  assert.equal((await skills.list()).length,3,'Saved skills alone are listed as before');
});

test('a skill that is off is out of the prompt, the tools and Knowledge, and comes back whole',async t=>{
  const {store,skills,files,call,web,tools}=await host(t);await call('hub_skill_save',input);
  const prompt=()=>compactPrompt({tools:[{name:'hub_skill_read',description:''}],sections:[{name:'hub:instructions:memory.md',text:files.text('memory.md')}]}).sections.map(s=>s.text).join('\n');
  assert.match(prompt(),/- trip-plan: "Trip plan" — "Use when the user plans a trip"[\s\S]*- learn: "Learn" — "Use when/,'The user\'s own skills come first');
  for(const name of ['trip-plan','learn']){
    const off=await web({action:'set',name,enabled:false});assert.equal(off.code,200);assert.equal(byName(off.skills,name).enabled,false);
    assert.ok(!prompt().includes('- '+name+':'));
    await assert.rejects(call('hub_skill_read',{name}),/switched this skill off/);
    assert.ok(!byName((await call('hub_skill_read',{query:''})).skills,name));assert.ok(!byName((await call('hub_memory_index',{collection:'skills'})).records,name));
    await assert.rejects(call('hub_skill_save',{...input,name}),/switched a skill with this name off/);
  }
  assert.ok(!(await call('hub_memory_index',{collection:'brain'})).records.some(r=>r.title==='Trip plan'),'Not as a note either');
  assert.equal(skillOfNote((await store.scan()).find(n=>n.title==='Trip plan').permalink),'trip-plan');assert.equal(skillOfNote('Notes/Trip plan'),undefined);
  assert.equal((await web(undefined,'?name=trip-plan')).skill.content,input.content+'\n','The user still reads it');
  assert.deepEqual([...await new KnowledgeSkills(new KnowledgeStore(store.vault,store.root)).switchedOff()].sort(),['learn','trip-plan'],'Also after a restart');
  const on=await web({action:'set',name:'trip-plan',enabled:true});assert.equal(byName(on.skills,'trip-plan').enabled,true);assert.match(prompt(),/- trip-plan:/);assert.equal((await call('hub_skill_read',{name:'trip-plan'})).content,input.content+'\n');
  assert.equal((await web({action:'set',name:'nothing-here',enabled:false})).code,409);assert.equal((await web({action:'set',name:'learn',enabled:'no'})).code,409);
  await writeFile(join(store.root,'skills-off.json'),'broken');assert.ok(byName((await skills.library()).skills,'learn').enabled,'An unreadable switch file hides nothing');
});

test('a skill added by hand is the user\'s, and an app from before keeps what it does not know',async t=>{
  const {web,call}=await host(t);
  const added=byName((await web({...input,summary:'Plans a trip day by day.',example:'Plan two days in Antakya'})).skills,'trip-plan');
  assert.equal(added.group,'yours');assert.equal(added.summary,'Plans a trip day by day.');assert.equal(added.content,undefined);
  // 1.10.74 on the phone sends neither summary nor example.
  const changed=byName((await web({...input,content:'Two things a day.',expectedHash:added.hash})).skills,'trip-plan');
  assert.equal(changed.summary,'Plans a trip day by day.');assert.equal(changed.example,'Plan two days in Antakya');
  assert.equal(byName((await web({...input,summary:'',content:'Two.',expectedHash:changed.hash})).skills,'trip-plan').summary,undefined,'Emptied on purpose');
  assert.equal((await web({...input,name:'two-lines',summary:'One\nTwo'})).code,409);assert.equal((await web({...input,expectedHash:null})).code,409,'Never over a skill it did not read');
  await call('hub_skill_save',{...input,name:'asked-for',requested:true});await call('hub_skill_save',{...input,name:'picked-up'});
  const {skills}=await web();assert.equal(byName(skills,'asked-for').group,'yours');assert.equal(byName(skills,'picked-up').group,'learned');
});

test('a skill that comes with HUB can be changed, and the original brought back',async t=>{
  const {store,web,call}=await host(t),{skill:learn}=await web(undefined,'?name=learn');
  assert.equal(learn.original,true);assert.equal(learn.group,'default');
  const own={name:'learn',title:'Learn',description:learn.description,content:'Only with examples from motorcycles.',requiredTools:[]};
  assert.equal((await web({...own,expectedHash:null})).code,409);
  const mine=byName((await web({...own,expectedHash:learn.hash})).skills,'learn');
  assert.equal(mine.original,false);assert.equal(mine.group,'default');assert.equal(mine.summary,learn.summary);assert.equal(mine.icon,learn.icon);
  assert.equal((await call('hub_skill_read',{name:'learn'})).content,own.content+'\n');assert.equal((await web()).skills.filter(s=>s.name==='learn').length,1);
  const back=byName((await web({action:'reset',name:'learn'})).skills,'learn');assert.equal(back.hash,learn.hash);assert.equal(back.original,true);
  assert.equal((await readFile(join(store.root,'skills-history',mine.id,mine.hash+'.md'),'utf8')).includes('motorcycles'),true,'The own version is kept');
  assert.ok(!(await store.organization.domains()).memberships.some(m=>m.nodeId===mine.id));
  assert.equal((await web({action:'reset',name:'learn'})).code,200,'Nothing to bring back is fine');assert.equal((await web({action:'reset',name:'trip-plan'})).code,409);
  await web({...own,expectedHash:learn.hash});assert.match((await call('hub_skill_save',{name:'learn',undo:true})).now,/earlier version/);assert.equal((await web(undefined,'?name=learn')).skill.hash,learn.hash);
});

test('a new skill starts switched on, also under a name that was off before',async t=>{
  const {skills,store}=await fixture(t);await skills.save(input);await skills.setEnabled('trip-plan',false);
  await skills.save({...input,content:'Changed while off.',expectedHash:(await skills.read('trip-plan')).hash});assert.equal((await skills.find('trip-plan')).enabled,false);
  await rm(join(store.vault,'Skills','trip-plan'),{recursive:true});await skills.save(input);assert.equal((await skills.find('trip-plan')).enabled,true);
});

test('loading a skill leaves a mark for the chat, looking through the list does not, and older messages keep it',async t=>{
  const {tools}=await host(t),tool=tools.get('hub_skill_read'),args={name:'learn'},value=await tool.execute(args);
  const meta=tool.output.presentationMeta(args,value);assert.deepEqual(meta,{kind:'hub-skill',name:'learn',title:'Learn'});
  const list={query:'learn'};assert.equal(tool.output.presentationMeta(list,await tool.execute(list)),undefined);assert.equal(usedSkill(args,'no json'),undefined);
  assert.equal(tool.output.render(args,value)[0].text,value,'The assistant reads the whole skill');
  const event=compactEvent({type:'tool/result',seq:3,data:{turn:1,name:'hub_skill_read',meta,message:{content:[{type:'tool-result',toolCallId:'c',isError:false,content:[{type:'text',text:value}]}]}}});
  assert.deepEqual(event.data.meta,meta);
});

/** As long as the descriptions people copy from elsewhere: line breaks, quotes and lists. */
const long='Use when the user wants to understand something.\n\nTrigger for:\n- "teach me", "çalışalım"\n- a \\ in a path\n'+'- one more situation that matters\n'.repeat(40)+'Not for a quick fact.';
const shown=text=>JSON.stringify(text.replace(/\s+/g,' ').trim());

test('a long description is saved whole, with its line breaks, and the assistant sees all of it',async t=>{
  const {store,web,call,files}=await host(t);assert.ok(long.length>1300&&long.length<SKILL_DESCRIPTION_MAX);
  const added=await web({...input,description:long});assert.equal(added.code,200,added.detail);
  assert.equal(byName(added.skills,'trip-plan').description,long,'The phone gets it as it was written');assert.equal((await web(undefined,'?name=trip-plan')).skill.description,long);
  assert.equal((await new KnowledgeSkills(new KnowledgeStore(store.vault,store.root)).read('trip-plan')).description,long,'Also after a restart');
  const prompt=compactPrompt({tools:[{name:'hub_skill_read',description:''}],sections:[{name:'hub:instructions:memory.md',text:files.text('memory.md')}]}).sections.map(s=>s.text).join('\n');
  assert.ok(prompt.includes('- trip-plan: "Trip plan" — '+shown(long)+'\n'),'On one line of the list in the instructions');
  assert.equal((await call('hub_skill_read',{name:'trip-plan'})).description,long);
  // What the app from before does with it: a switch, and an edit that leaves the description alone.
  assert.equal(byName((await web({action:'set',name:'trip-plan',enabled:false})).skills,'trip-plan').enabled,false);await web({action:'set',name:'trip-plan',enabled:true});
  const most=await web({...input,description:'x'.repeat(SKILL_DESCRIPTION_MAX),expectedHash:byName(added.skills,'trip-plan').hash});assert.equal(most.code,200);
  const over=await web({...input,description:'x'.repeat(SKILL_DESCRIPTION_MAX+1),expectedHash:byName(most.skills,'trip-plan').hash});assert.equal(over.code,409);assert.match(over.detail,/has 2001 characters/);
  assert.equal((await web({...input,name:'odd',description:'Use when\u0000'})).code,409);
});

test('the largest skill that can be saved can also be read back',async t=>{
  const {skills}=await fixture(t),most={...input,description:'界'.repeat(SKILL_DESCRIPTION_MAX),content:'界'.repeat(10000),summary:'界'.repeat(200),example:'界'.repeat(200)};
  const saved=await skills.save(most);assert.equal(saved.description,most.description);
  await assert.rejects(skills.save({...most,name:'too-much',requiredTools:Array.from({length:32},(_,i)=>'t'.repeat(200)+i)}),/40 KB/);
  assert.equal(await skills.read('too-much'),undefined);assert.deepEqual((await skills.library()).issues,[]);
});

test('when the list is full the longest descriptions get shorter and no skill is left out',()=>{
  const size=lines=>Buffer.byteLength(lines.join('\n')+'\n'),skill=(name,description)=>({name,title:name,description});
  const few=[skill('short','Use when it rains.'),...Array.from({length:9},(_,i)=>skill('long-'+i,('word'+i+' ').repeat(150)))];
  assert.deepEqual(skillLines(few).filter(l=>l.includes('…')),[],'Ten long ones fit whole');assert.ok(size(skillLines(few))<=SKILL_LIST_BYTES);
  const many=[skill('short','Use when it rains.'),...Array.from({length:60},(_,i)=>skill('long-'+i,i%2?'👩‍🌾çş'.repeat(200):('word'+i+' ').repeat(250)))],lines=skillLines(many);
  assert.ok(size(lines)<=SKILL_LIST_BYTES);for(const s of many)assert.ok(lines.some(l=>l.startsWith('- '+s.name+': ')),s.name);
  assert.ok(lines.includes('- short: "short" — "Use when it rains."'),'A short one stays whole');assert.match(lines.at(-1),/are shortened/);assert.ok(size(lines)>SKILL_LIST_BYTES*.9,'The room is used');
  assert.ok(!lines.join('').includes('\\ud83d'),'No half characters');
  const crowd=skillLines(Array.from({length:250},(_,i)=>skill('a-skill-with-a-name-'+i,'x'.repeat(2000))));assert.ok(size(crowd)<=SKILL_LIST_BYTES);assert.equal(crowd.length,250,'Names alone when there is no room for more');
  const names=skillLines(Array.from({length:2000},(_,i)=>skill('a-skill-'+i,'')));assert.ok(size(names)<=SKILL_LIST_BYTES);assert.match(names.at(-1),/more skills: search with hub_skill_read/);
  assert.deepEqual(skillLines([]),[]);
});
