import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,writeFile,rm} from 'node:fs/promises';
import {spawn} from 'node:child_process';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {CORE_TOOLS,PinnedTexts,changedLines,compactPrompt,factLines,needsDetail,promptStyle,toolsOnDemand} from '../packages/harness-overlay/src/host/compact-prompt.ts';
import {ClaudeCodeAdapter,conversationPrompt} from '../packages/harness-overlay/src/host/claude-code-provider.ts';

const tool=(name,description='Does '+name)=>({name,description,parameters:{type:'object'}});
const many=[...new Set([...CORE_TOOLS,'hub_mail_search','hub_present','hub_maps']),...Array.from({length:30},(_,i)=>'extra_'+i)].map(n=>tool(n));
const section=(name,text)=>({name,text});
const all=r=>r.sections.map(s=>s.text).join('\n');

test('a tool’s guide travels with the tool, and a section nobody knows stays in the prompt',()=>{
 const sections=[section('hub:mail','Mail is read-only. Connected Gmail accounts: robin@example.com.'),section('hub:new-feature','A rule added next month.'),section('hub:maps-guide','Give the map link.')];
 const r=compactPrompt({sections,tools:many,searchable:true});
 assert.match(r.tools.find(t=>t.name==='hub_mail_search').description,/Does hub_mail_search[\s\S]*robin@example\.com/);
 assert.match(r.tools.find(t=>t.name==='hub_maps').description,/Give the map link/);
 assert.doesNotMatch(all(r),/robin@example|map link/);assert.match(all(r),/A rule added next month/);
 // Without the tool its guide would only mislead.
 const without=compactPrompt({sections,tools:many.filter(t=>t.name!=='hub_mail_search')});
 assert.ok(!JSON.stringify(without).includes('robin@example.com'));
});

test('no ability is lost: every offered tool stays offered, except one that another replaces',()=>{
 const tools=[...many.filter(t=>!['hub_web_search','todo_write'].includes(t.name)),tool('hub_work_plan'),tool('todo_write'),tool('camofox_search')];
 const names=compactPrompt({sections:[],tools,searchable:true}).tools.map(t=>t.name);
 assert.deepEqual(tools.map(t=>t.name).filter(n=>!names.includes(n)),['hub_work_plan']);
 assert.ok(!compactPrompt({sections:[],tools:[...tools,tool('hub_web_search')]}).tools.some(t=>t.name==='camofox_search'));
});

test('the user’s own texts stay complete, lose only record ids, and come after what every chat shares',()=>{
 const user='Operator USER.md instructions (current version):\n# User\nPrices also in lira.\n\n### Reviewed user fact · 2026-12-01\nRobin plays the cello.\nSource: conversation-0007c2b6\n\n\n### Reviewed user fact · 2026-12-02\nNo yellow.\nSource: conversation-0007c2b7\n';
 const r=compactPrompt({tools:many,searchable:true,sections:[section('hub:project','Project rule.'),section('hub:instructions:USER.md',user),section('hub:character','You are Nova.')]});
 assert.match(all(r),/Prices also in lira\.[\s\S]*- Robin plays the cello\. \(2026-12-01\)\n- No yellow\. \(2026-12-02\)/);assert.doesNotMatch(all(r),/Source:/);
 assert.deepEqual(r.sections.map(s=>s.name),['hub:compact-core','hub:character','hub:instructions:USER.md','hub:project','hub:compact-notice']);
 assert.equal(factLines('Plain text.\n\nSource: my own list'),'Plain text.\n\nSource: my own list');
});

test('the agenda is current context, not an instruction',()=>{
 const r=compactPrompt({tools:many,sections:[section('hub:agenda-now','Tomorrow 11:00 visit')],contexts:[section('time','x')]});
 assert.doesNotMatch(all(r),/11:00/);assert.deepEqual(r.contexts.map(c=>c.name),['time','hub:agenda-now']);
});

test('the memory index becomes one line of topics and the list of skills',()=>{
 const text='Generated:\n# Memory navigation\nLong rules.\n\n## Domains (labels only)\n- "Birds" · 17156075-51e7-45c2-a38f-68382835ea79 · active\n\n## Skills (load on demand)\n- quote: "Quote" — "Use when a price is asked."';
 const out=all(compactPrompt({tools:many,sections:[section('hub:instructions:memory.md',text)]}));
 assert.match(out,/by topic: Birds\./);assert.match(out,/- quote: "Quote"/);assert.match(out,/hub_skill_read/);assert.doesNotMatch(out,/Long rules|17156075/);
 const broken=all(compactPrompt({tools:many,sections:[section('hub:instructions:memory.md','Memory navigation is temporarily unavailable.')]}));assert.match(broken,/temporarily unavailable/);
});

test('topics are said once: the two upper levels, without what is no longer used',()=>{
 const id='17156075-51e7-45c2-a38f-68382835ea79',line=(path,state='active')=>'- "'+path+'" · '+id+' · '+state;
 const text='Generated:\n\n## Domains (labels only)\n'+[line('Birds'),line('Birds / Owls'),line('Birds / Owls / Feeding'),line('Garden','inactive'),line('Work')].join('\n')+'\n- 4 more domains: browse hub_memory_index.';
 const out=all(compactPrompt({tools:many,sections:[section('hub:instructions:memory.md',text)]}));
 assert.match(out,/by topic: Birds \(Owls\); Work\./);assert.doesNotMatch(out,/Garden|Feeding|17156075/);
});

test('a call is not told what its tools say already, nor what only the helper needs',()=>{
 const sections=[section('hub:screen-view','LONG SCREEN GUIDE'),section('harness:source','SOURCE FOLDER'),section('hub:instructions:memory.md','G\n## Domains (labels only)\n- "Birds"\n\n## Skills (load on demand)\n- quote: "Quote"')];
 const tools=[...many,tool('hub_task'),tool('hub_view_screen','LONG SCREEN GUIDE')],call=compactPrompt({tools,sections,voice:true,searchable:true}),chat=compactPrompt({tools:many,sections,searchable:true});
 assert.doesNotMatch(all(call),/LONG SCREEN GUIDE|SOURCE FOLDER|Birds|quote/);
 assert.match(all(call),/hub_view_screen[\s\S]*hub_knowledge_search/);assert.match(call.tools.find(t=>t.name==='hub_view_screen').description,/LONG SCREEN GUIDE/);
 assert.match(all(chat),/SOURCE FOLDER/);assert.match(all(chat),/- quote/);
});

test('a tool loses only fields that cannot be used and explanations it has already',()=>{
 const field=description=>({type:'string',description}),pwsh={...tool('pwsh'),parameters:{type:'object',properties:{command:field('c'),sandbox_permissions:field('wider'),justification:field('why')},required:['command']}};
 const act={...tool('hub_desktop_act'),parameters:{type:'object',properties:{action:field('a'),keys:field('Key'),steps:{type:'array',items:{type:'object',properties:{action:field('a'),keys:field('Key')},required:['action']}}}}};
 const policy=text=>[section('sandbox:policy',text)],from=(contexts,name)=>compactPrompt({sections:[],tools:[pwsh,act],contexts}).tools.find(t=>t.name===name).parameters;
 const open=policy('Current DSH file policy: danger-full-access. Nothing is closed.');
 assert.deepEqual(Object.keys(from(open,'pwsh').properties),['command']);assert.deepEqual(from(open,'pwsh').required,['command']);
 assert.deepEqual(from(policy('Current DSH file policy: workspace-write.'),'pwsh'),pwsh.parameters);assert.deepEqual(from([],'pwsh'),pwsh.parameters);
 const slim=from(open,'hub_desktop_act').properties;assert.equal(slim.keys.description,'Key');assert.deepEqual(slim.steps.items,{type:'object',properties:{action:{type:'string'},keys:{type:'string'}},required:['action']});
 assert.equal(act.parameters.properties.steps.items.properties.keys.description,'Key');
});

test('every kind of source line is taken from the facts, and none joins two of them',()=>{
 const fact=(text,source)=>'### Reviewed user fact · 2026-12-02\n'+text+'\nSource: '+source+'\n';
 assert.equal(factLines(fact('One.','0937c08a-0d79')+'\n\n'+fact('Two.','memory-77')+'\n\n'+fact('Three.','conversation-1')).trim(),'- One. (2026-12-02)\n- Two. (2026-12-02)\n- Three. (2026-12-02)');
});

test('tools are looked up only where the model can, and only when there are many',()=>{
 const line=/Search for one before you say that you cannot/;
 assert.match(all(compactPrompt({sections:[],tools:many,searchable:true})),line);
 assert.doesNotMatch(all(compactPrompt({sections:[],tools:many})),line);
 assert.doesNotMatch(all(compactPrompt({sections:[],tools:many.slice(0,20),searchable:true})),line);
 // A call has the tools of the chat too, but offers its own short list first; the provider asks the same question.
 const call=[...many.filter(t=>t.name!=='hub_task'),{name:'hub_task',description:'Start work.'}];
 assert.match(all(compactPrompt({sections:[],tools:call,searchable:true,voice:true})),line);
 assert.doesNotMatch(all(compactPrompt({sections:[],tools:call,voice:true})),line);
 assert.ok(toolsOnDemand(call).has('hub_task'));assert.ok(!toolsOnDemand(call).has('pwsh'));assert.ok(toolsOnDemand(many).has('pwsh'));
 assert.equal(toolsOnDemand(many.slice(0,20)),undefined);
});

test('one word in a file brings the former prompt back',async()=>{
 const home=await mkdtemp(join(tmpdir(),'hub-prompt-style-'));
 try{assert.equal(promptStyle({DSH_HOME:home}),'compact');await writeFile(join(home,'hub-prompt-style'),'classic\n');assert.equal(promptStyle({DSH_HOME:home}),'classic');assert.equal(promptStyle({DSH_HOME:home,HUB_PROMPT_STYLE:'compact'}),'compact');}
 finally{await rm(home,{recursive:true,force:true});}
});

test('a text that changes during a chat leaves the instructions alone and arrives as a short note',()=>{
 const pins=new PinnedTexts(),user=t=>[section('hub:compact-core','Core'),section('hub:instructions:USER.md',t)];
 assert.deepEqual(pins.apply(user('A\nB'),'m',0),{sections:user('A\nB'),changed:[]});
 const later=pins.apply(user('A\nC'),'m',1000);
 assert.deepEqual(later.sections,user('A\nB'));assert.match(later.changed[0].text,/No longer valid:\nB\nNew:\nC/);
 // Back to the first version: nothing to tell.
 assert.deepEqual(pins.apply(user('A\nB'),'m',2000).changed,[]);
 // Another model, a quiet hour, or a rewritten text: start from the newest version.
 assert.deepEqual(pins.apply(user('A\nC'),'other',3000),{sections:user('A\nC'),changed:[]});
 assert.deepEqual(pins.apply(user('A\nD'),'other',3000+2*3600_000),{sections:user('A\nD'),changed:[]});
 const long=user('x'.repeat(4000));assert.deepEqual(pins.apply(long,'other',3000+2*3600_000+1),{sections:long,changed:[]});
 // A chat moved into a project gets its rules at once.
 assert.equal(pins.apply([...long,section('hub:project','P')],'other',3000+2*3600_000+2).sections.at(-1).text,'P');
 assert.equal(changedLines('a\n\nb','a\nb'),'');
});

const user=text=>({role:'user',source:{kind:'user'},content:[{type:'text',text}]}),note=text=>({role:'user',source:{kind:'plugin',plugin:'time-context',form:'snapshot'},content:[{type:'text',text}]});
test('HUB’s notes are never handed over as the user’s words',()=>{
 assert.equal(conversationPrompt([user('hello'),note('It is noon.')]),'<hub-note>\nIt is noon.\n</hub-note>\n\nhello');
 const long=conversationPrompt([user('a'),note('It is noon.'),{role:'assistant',content:[{type:'text',text:'b'}]},user('c'),note('It is one.')]);
 assert.match(long,/User: a\n\nHUB note: It is noon\.\n\nAssistant: b\n\nUser: c\n\nHUB note: It is one\./);
 // A background job has no user in it: its text is the request.
 assert.equal(conversationPrompt([note('Do the job.')]),'Do the job.');
 const job={role:'user',source:{kind:'plugin',plugin:'hub-memory'},content:[{type:'text',text:'File this chat.'}]};
 assert.equal(conversationPrompt([job,note('File rules.'),note('It is noon.')]),'<hub-note>\nFile rules.\n</hub-note>\n\n<hub-note>\nIt is noon.\n</hub-note>\n\nFile this chat.');
 assert.equal(conversationPrompt([job]),'File this chat.');
});

test('Claude gets the everyday tools at once and may search for the rest',async()=>{
 const dir=await mkdtemp(join(tmpdir(),'hub-tool-search-')),script=join(dir,'claude.mjs');
 await writeFile(script,`const args=process.argv.slice(2),c=JSON.parse(args[args.indexOf('--mcp-config')+1]).mcpServers.hub;
process.stdin.on('data',async()=>{const r=await(await fetch(c.url,{method:'POST',headers:{...c.headers,'content-type':'application/json'},body:JSON.stringify({jsonrpc:'2.0',id:1,method:'tools/list'})})).json();
 const text=JSON.stringify({builtin:args[args.indexOf('--tools')+1],always:r.result.tools.filter(t=>t._meta['anthropic/alwaysLoad']).map(t=>t.name),all:r.result.tools.length});
 process.stdout.write(JSON.stringify({type:'stream_event',event:{type:'content_block_delta',delta:{type:'text_delta',text}}})+'\\n'+JSON.stringify({type:'result',is_error:false,result:'',usage:{}})+'\\n');});`);
 const adapter=new ClaudeCodeAdapter(process.execPath,(command,args,options)=>spawn(command,[script,...args],{...options,stdio:['pipe','pipe','pipe']})),home=process.env.DSH_HOME;process.env.DSH_HOME=dir;
 const ask=async tools=>{let text='';for await(const c of adapter.stream({model:'opus',messages:[user('hi')],tools}))if(c.type==='text-delta')text+=c.text;return JSON.parse(text);};
 try{
  const big=await ask(many);assert.equal(big.builtin,'ToolSearch');assert.equal(big.all,many.length);assert.deepEqual([...big.always].sort(),[...CORE_TOOLS].sort());
  assert.deepEqual(await ask(many.slice(0,5)),{builtin:'',always:[],all:5});
 }finally{adapter.dispose();if(home===undefined)delete process.env.DSH_HOME;else process.env.DSH_HOME=home;await rm(dir,{recursive:true,force:true,maxRetries:5,retryDelay:200}).catch(()=>{});}
});

test('only older and unrestricted models get the rules step by step, about tools they have',()=>{
 for(const [provider,model,unrestricted,detail] of [['claude-code','opus',false,false],['openrouter','anthropic/claude-opus-5-6',false,false],['openai','gpt-5.4',false,false],['openai','gpt-4o',false,true],
  ['openrouter','z-ai/glm-4.6',false,true],['claude-code','opus',true,true],['local','some-model-uncensored',true,true]])assert.equal(needsDetail({provider,model},unrestricted),detail,model);
 const tools=[tool('hub_schedule')],plain=compactPrompt({sections:[],tools}),detailed=compactPrompt({sections:[],tools,detailed:true});
 assert.doesNotMatch(all(plain),/Step by step/);assert.match(all(detailed),/Step by step[\s\S]*hub_schedule/);assert.doesNotMatch(all(detailed),/hub_planner/);
});
test('a chat starts with the short profile, a background helper with all of it',()=>{
 const input={tools:many,sections:[section('hub:instructions:USER.md','All of it')],profile:()=>'The core'};
 assert.match(all(compactPrompt(input)),/The core/);assert.match(all(compactPrompt({...input,worker:true})),/All of it/);
});

test('the rule to notice what is said in passing is in every chat, and not in calls or background jobs',()=>{
  const names=more=>compactPrompt({tools:many,sections:[section('hub:character','You are Nova.')],...more}).sections.map(s=>s.name);
  assert.equal(names({}).at(-1),'hub:compact-notice');assert.ok(names({detailed:true}).includes('hub:compact-notice'));
  assert.ok(!names({voice:true}).includes('hub:compact-notice'));assert.ok(!names({worker:true}).includes('hub:compact-notice'));
});
