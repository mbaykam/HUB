import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,writeFile,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {ClaudeCodeAdapter,findClaude,conversationPrompt,trailingToolResults,CLAUDE_CODE_MODELS,parseClaudeCodeLimits,claudeCodeBlockedUntil} from '../packages/harness-overlay/src/host/claude-code-provider.ts';

// A stand-in for the claude CLI: reads the prompt, optionally calls one tool on
// the MCP server it was given, then reports a result, like the real CLI does.
const FAKE=`
const args=process.argv.slice(2),config=JSON.parse(args[args.indexOf('--mcp-config')+1]).mcpServers.hub;
const out=v=>process.stdout.write(JSON.stringify(v)+'\\n');
let input='';process.stdin.on('data',d=>input+=d);process.stdin.on('end',async()=>{
  const content=JSON.parse(input.trim()).message.content,prompt=content[0].text;
  if(prompt.includes('count images')){out({type:'stream_event',event:{type:'content_block_delta',delta:{type:'text_delta',text:JSON.stringify({prompt,blocks:content.slice(1).map(b=>b.type==='image'?b.source.media_type+':'+b.source.data:b.text)})}}});out({type:'result',subtype:'success',is_error:false,result:'done',usage:{}});return;}
  const rpc=async body=>(await fetch(config.url,{method:'POST',headers:{...config.headers,'content-type':'application/json'},body:JSON.stringify(body)})).json();
  await rpc({jsonrpc:'2.0',id:1,method:'initialize',params:{protocolVersion:'2025-06-18'}});
  const tools=(await rpc({jsonrpc:'2.0',id:2,method:'tools/list'})).result.tools;
  if(prompt.includes('use the tool')){
    out({type:'stream_event',event:{type:'message_start',message:{usage:{input_tokens:10,cache_read_input_tokens:90000,cache_creation_input_tokens:5000,output_tokens:1}}}});
    out({type:'stream_event',event:{type:'content_block_delta',delta:{type:'text_delta',text:'Checking. '}}});
    out({type:'stream_event',event:{type:'message_delta',usage:{output_tokens:40}}});
    const result=await rpc({jsonrpc:'2.0',id:3,method:'tools/call',params:{name:tools[0].name,arguments:{q:1}}});
    out({type:'stream_event',event:{type:'message_start',message:{usage:{input_tokens:20,cache_read_input_tokens:95000,cache_creation_input_tokens:0,output_tokens:1}}}});
    out({type:'stream_event',event:{type:'content_block_delta',delta:{type:'text_delta',text:'Got: '+result.result.content.map(c=>c.type==='image'?'image '+c.mimeType+' '+c.data:c.text).join(' + ')}}});
    out({type:'stream_event',event:{type:'message_delta',usage:{output_tokens:30}}});
  }else if(prompt.includes('hang')){setInterval(()=>{},1000);return;}
  else if(prompt.includes('crash')){process.stderr.write('boom');process.exit(3);}
  else if(prompt.includes('out of quota')){out({type:'rate_limit_event',rate_limit_info:{rateLimitType:'five_hour',utilization:1,resetsAt:Math.floor(Date.now()/1000)+3600,status:'rejected'}});out({type:'result',subtype:'success',is_error:true,result:"You've hit your 5-hour limit · resets 3:30pm",usage:{input_tokens:1,output_tokens:0}});return;}
  else out({type:'stream_event',event:{type:'content_block_delta',delta:{type:'text_delta',text:'Echo: '+prompt+' | args: '+args.filter(a=>a.startsWith('--')).join(',')}}});
  out({type:'result',subtype:'success',is_error:false,result:'done',usage:{input_tokens:5,output_tokens:7,cache_read_input_tokens:100}});
});`;
async function fake(attachments){
  const dir=await mkdtemp(join(tmpdir(),'hub-fake-claude-')),script=join(dir,'claude.mjs');await writeFile(script,FAKE);
  const adapter=new ClaudeCodeAdapter(process.execPath,(command,args,options)=>{
    const {spawn}=globalThis.__spawn;return spawn(command,[script,...args],{...options,stdio:['pipe','pipe','pipe']});},undefined,attachments);
  return {adapter,dir};
}
globalThis.__spawn=await import('node:child_process');
// Do not consult the user's real persisted subscription receipt in unit tests.
const testHome=await mkdtemp(join(tmpdir(),'hub-claude-tests-')),originalHome=process.env.DSH_HOME;
process.env.DSH_HOME=testHome;
test.after(async()=>{if(originalHome===undefined)delete process.env.DSH_HOME;else process.env.DSH_HOME=originalHome;await rm(testHome,{recursive:true,force:true});});
const user=text=>({role:'user',source:{kind:'user'},content:[{type:'text',text}]});
const collect=async iterable=>{const out=[];for await(const c of iterable)out.push(c);return out;};
const text=chunks=>chunks.filter(c=>c.type==='text-delta').map(c=>c.text).join('');

test('a plain turn streams text, usage and a stop, with built-in tools off and only HUB tools allowed',async()=>{
 const {adapter,dir}=await fake();
 try{
  const chunks=await collect(adapter.stream({model:'sonnet',reasoningEffort:'high',sessionId:'s1',messages:[user('hello')],system:'Be brief.'}));
  assert.match(text(chunks),/^Echo: hello/);
  assert.match(text(chunks),/--tools/);assert.match(text(chunks),/--strict-mcp-config/);assert.match(text(chunks),/--effort/);assert.match(text(chunks),/--system-prompt-file/);
  assert.deepEqual(chunks.find(c=>c.type==='usage').usage,{inputTokens:105,outputTokens:7,cacheReadTokens:100});
  assert.equal(chunks.at(-1).reason.kind,'stop');
  assert.deepEqual(chunks.filter(c=>c.type==='block-start').map(c=>c.blockType),['text']);
  assert.ok(chunks.some(c=>c.type==='block-end'&&c.block.type==='text'));
 }finally{adapter.dispose();await rm(dir,{recursive:true,force:true});}
});

test('the saved "opus" choice runs Opus 5.6, and other models pass through unchanged',async()=>{
 const {spawn}=await import('node:child_process');
 for(const [saved,sent]of [['opus','claude-opus-5-6'],['sonnet','claude-sonnet-5-6'],['haiku','claude-haiku-5-5'],['claude-opus-5-5','claude-opus-5-5']]){
  const {dir}=await fake();let args;
  const adapter=new ClaudeCodeAdapter(process.execPath,(command,list,options)=>{args=list;return spawn(command,[join(dir,'claude.mjs'),...list],{...options,stdio:['pipe','pipe','pipe']});});
  try{await collect(adapter.stream({model:saved,sessionId:'m-'+saved,messages:[user('hello')]}));assert.equal(args[args.indexOf('--model')+1],sent);}
  finally{adapter.dispose();await rm(dir,{recursive:true,force:true});}
 }
});

test('a CLI that produces nothing ends the turn with a clear error instead of running forever',async()=>{
 const {adapter,dir}=await fake();
 adapter.stallMs=300;
 try{
  const started=Date.now();
  const chunks=await collect(adapter.stream({model:'sonnet',sessionId:'s-hang',messages:[user('please hang')]}));
  assert.ok(Date.now()-started<10000);
  assert.equal(chunks.at(-1).reason.kind,'error');
  assert.equal(chunks.at(-1).reason.failure.code,'claude-code-stalled');
 }finally{adapter.dispose();await rm(dir,{recursive:true,force:true});}
});

test('Stop ends a turn that is waiting on a silent CLI',async()=>{
 const {adapter,dir}=await fake();
 try{
  const controller=new AbortController();setTimeout(()=>controller.abort(),300);
  const started=Date.now();
  const chunks=await collect(adapter.stream({model:'sonnet',sessionId:'s-stop',messages:[user('please hang')],signal:controller.signal}));
  assert.ok(Date.now()-started<10000);
  assert.equal(chunks.at(-1).reason.kind,'aborted');
 }finally{adapter.dispose();await rm(dir,{recursive:true,force:true});}
});
test('a tool call goes to HUB, and its result goes back to the waiting CLI',async()=>{
 const {adapter,dir}=await fake();
 try{
  const tools=[{name:'hub_phone_context',description:'Phone',parameters:{type:'object'}}];
  const ask=[user('please use the tool')];
  const first=await collect(adapter.stream({model:'haiku',sessionId:'s2',messages:ask,tools}));
  assert.equal(first.at(-1).reason.kind,'tool-calls');
  const call=first.find(c=>c.type==='block-end'&&c.block.type==='tool-call').block;
  assert.equal(call.name,'hub_phone_context');assert.equal(call.arguments,'{"q":1}');
  assert.equal(text(first),'Checking. ');
  const history=[...ask,{role:'assistant',source:{kind:'model'},content:[{type:'tool-call',...call}]},
   {role:'user',source:{kind:'tool',callId:call.id},content:[{type:'tool-result',toolCallId:call.id,content:[{type:'text',text:'Moda'}]}]}];
  const second=await collect(adapter.stream({model:'haiku',sessionId:'s2',messages:history,tools}));
  assert.equal(text(second),'Got: Moda');assert.equal(second.at(-1).reason.kind,'stop');
  // Each step reports its own model call, not the CLI's running total for the run.
  assert.deepEqual(first.find(c=>c.type==='usage').usage,{inputTokens:95010,outputTokens:40,cacheReadTokens:90000,cacheWriteTokens:5000});
  assert.deepEqual(second.find(c=>c.type==='usage').usage,{inputTokens:95020,outputTokens:30,cacheReadTokens:95000});
 }finally{adapter.dispose();await rm(dir,{recursive:true,force:true});}
});

test('project rules that arrive with a tool result reach the waiting CLI beside it',async()=>{
 const {adapter,dir}=await fake();
 try{
  const tools=[{name:'hub_phone_context',description:'Phone',parameters:{type:'object'}}];
  const ask=[user('please use the tool')];
  const first=await collect(adapter.stream({model:'haiku',sessionId:'s-rules',messages:ask,tools}));
  const call=first.find(c=>c.type==='block-end'&&c.block.type==='tool-call').block;
  const result={type:'tool-result',toolCallId:call.id,content:[{type:'text',text:'Moda'}]};
  const history=[...ask,{role:'assistant',source:{kind:'model'},content:[{type:'tool-call',...call}]},{role:'user',source:{kind:'tool',callId:call.id},content:[result]},
   {role:'user',source:{kind:'plugin',plugin:'hub-project-rules',form:'instructions'},content:[{type:'text',text:'Use tabs.'}]}];
  const second=await collect(adapter.stream({model:'haiku',sessionId:'s-rules',messages:history,tools}));
  assert.equal(text(second),'Got: Moda + <hub-note>\nUse tabs.\n</hub-note>');assert.equal(second.at(-1).reason.kind,'stop');
  assert.equal(result.content.length,1,'the saved result itself is not changed');
 }finally{adapter.dispose();await rm(dir,{recursive:true,force:true});}
});

// Stands in for HUB's attachment service: returns the attachment id as image bytes.
const reader={async readImageRequest(ref,policy){assert.ok(policy.maxPixels>0&&policy.maxBytes>0);if(ref.attachmentId==='broken')throw new Error('gone');return {data:Buffer.from(ref.attachmentId),mediaType:'image/png'};}};
const b64=s=>Buffer.from(s).toString('base64');

test('Claude models declare image input',async()=>{
 const adapter=new ClaudeCodeAdapter('claude');
 assert.ok((await adapter.resolveModel('claude-code','opus')).inputModalities.includes('image'));
 assert.ok((await adapter.listModels('claude-code')).every(m=>m.inputModalities.includes('image')));
 adapter.dispose();
});

test('attached and tool-result images reach the CLI as numbered image blocks; unreadable ones stay text',async()=>{
 const {adapter,dir}=await fake(()=>reader);
 try{
  const messages=[{role:'user',source:{kind:'user'},content:[{type:'text',text:'count images'},{type:'image',attachment:{attachmentId:'photo-a'}},{type:'image',attachment:{attachmentId:'broken'}}]},
   {role:'assistant',content:[{type:'tool-call',name:'read_image',arguments:'{}'}]},
   {role:'user',source:{kind:'tool'},content:[{type:'tool-result',toolCallId:'x',content:[{type:'image',attachment:{attachmentId:'desk-b'}}]}]},
   user('count images please')];
  const out=JSON.parse(text(await collect(adapter.stream({model:'opus',sessionId:'img1',messages}))));
  assert.deepEqual(out.blocks,['Image #1:','image/png:'+b64('photo-a'),'Image #2:','image/png:'+b64('desk-b')]);
  assert.match(out.prompt,/User: \[image #1, attached below\][\s\S]*User: \[an image was attached\][\s\S]*Tool result: \[image #2, attached below\]/);
 }finally{adapter.dispose();await rm(dir,{recursive:true,force:true});}
});

test('a tool result image goes back to the waiting CLI as an MCP image',async()=>{
 const {adapter,dir}=await fake(()=>reader);
 try{
  const tools=[{name:'read_image',description:'Read',parameters:{type:'object'}}];
  const ask=[user('please use the tool')];
  const first=await collect(adapter.stream({model:'opus',sessionId:'img2',messages:ask,tools}));
  const call=first.find(c=>c.type==='block-end'&&c.block.type==='tool-call').block;
  const history=[...ask,{role:'assistant',source:{kind:'model'},content:[{type:'tool-call',...call}]},
   {role:'user',source:{kind:'tool',callId:call.id},content:[{type:'tool-result',toolCallId:call.id,content:[{type:'text',text:'icon.png'},{type:'image',attachment:{attachmentId:'icon'}}]}]}];
  const second=await collect(adapter.stream({model:'opus',sessionId:'img2',messages:history,tools}));
  assert.equal(text(second),'Got: icon.png + image image/png '+b64('icon'));
 }finally{adapter.dispose();await rm(dir,{recursive:true,force:true});}
});

test('a crashing CLI ends the turn with a readable error',async()=>{
 const {adapter,dir}=await fake();
 try{
  const chunks=await collect(adapter.stream({model:'haiku',sessionId:'s3',messages:[user('crash now')]}));
  const finish=chunks.at(-1).reason;assert.equal(finish.kind,'error');assert.match(finish.failure.message,/boom/);
 }finally{adapter.dispose();await rm(dir,{recursive:true,force:true});}
});

test('models and reasoning levels',async()=>{
 const adapter=new ClaudeCodeAdapter('claude');
 assert.deepEqual((await adapter.listModels('claude-code')).map(m=>m.id),CLAUDE_CODE_MODELS.map(m=>m.id));
 assert.ok(CLAUDE_CODE_MODELS.every(m=>/ \d+\.\d+ /.test(m.name)),'each name says its version');
 const info=await adapter.resolveModel('claude-code','opus');
 assert.equal(info.context.contextWindow,200000);assert.ok(info.reasoning.efforts.some(e=>e.id==='max'));
 adapter.dispose();
});

// Windows paths are joined and split by the system the code runs on.
test('the CLI is found on Windows',{skip:process.platform!=='win32'&&'needs Windows paths'},()=>{
 assert.equal(findClaude({USERPROFILE:'C:\\Users\\x',PATH:''},p=>p==='C:\\Users\\x\\.local\\bin\\claude.exe','win32'),'C:\\Users\\x\\.local\\bin\\claude.exe');
 assert.equal(findClaude({USERPROFILE:'C:\\Users\\x',PATH:'C:\\tools'},p=>p==='C:\\tools\\claude.exe','win32'),'C:\\tools\\claude.exe');
 assert.equal(findClaude({USERPROFILE:'C:\\Users\\x',PATH:''},()=>false,'win32'),undefined);
});

test('earlier turns become one prompt; trailing tool results are found',()=>{
 assert.equal(conversationPrompt([user('just this')]),'just this');
 const prompt=conversationPrompt([user('a'),{role:'assistant',content:[{type:'text',text:'b'},{type:'tool-call',name:'t',arguments:'{}'}]},
  {role:'user',source:{kind:'tool'},content:[{type:'tool-result',toolCallId:'x',content:[{type:'text',text:'r'}]}]},user('c')]);
 assert.match(prompt,/User: a[\s\S]*Assistant: b[\s\S]*Assistant called t\(\{\}\)[\s\S]*Tool result: r[\s\S]*User: c/);
 assert.deepEqual(trailingToolResults([user('q'),{role:'user',source:{kind:'tool'},content:[{type:'tool-result',toolCallId:'1'}]}]).map(r=>r.toolCallId),['1']);
 assert.deepEqual(trailingToolResults([user('q')]),[]);
});

test('subscription limits come from the CLI rate-limit event and fit the usage contract',async()=>{
 const {parseClaudeCodeUsage}=await import('../packages/harness-overlay/src/usage-contract.ts');
 // As printed by Claude Code 2.1 for a Pro account.
 const info={status:"allowed_warning",resetsAt:1795154400,rateLimitType:"seven_day",utilization:0.86,overageStatus:"rejected",isUsingOverage:false,
  unifiedWindows:{five_hour:{utilization:0.86,resetsAt:1795010400,status:"allowed"},seven_day:{utilization:0.86,resetsAt:1795154400,status:"allowed_warning",surpassedThreshold:0.75}}};
 const limits=parseClaudeCodeLimits(info,new Date("2026-11-18T12:00:00Z"));
 assert.deepEqual(limits.windows,[{id:"five_hour",usedPercent:86,resetsAt:1795010400,status:"allowed"},{id:"seven_day",usedPercent:86,resetsAt:1795154400,status:"allowed_warning"}]);
 assert.equal(limits.warning,undefined);
 assert.deepEqual(parseClaudeCodeUsage({state:"ready",...limits}).windows.length,2);
 assert.match(parseClaudeCodeLimits({unifiedWindows:{five_hour:{utilization:1,status:"rejected"}}}).warning,/reached this limit/);
 assert.equal(parseClaudeCodeLimits({status:"allowed"}),undefined);
 assert.deepEqual(parseClaudeCodeUsage({state:"waiting"}),{state:"waiting"});
});

// Like the real CLI with its input left open: one answer per line, until closed.
const OPEN_FAKE=`
import {createInterface} from 'node:readline';
const out=v=>process.stdout.write(JSON.stringify(v)+'\\n');let n=0;
createInterface({input:process.stdin}).on('line',line=>{n++;
 const prompt=JSON.parse(line).message.content[0].text;
 out({type:'stream_event',event:{type:'message_start',message:{usage:{input_tokens:5}}}});
 out({type:'stream_event',event:{type:'content_block_delta',delta:{type:'text_delta',text:process.pid+'/'+n+' '+prompt}}});
 out({type:'result',subtype:'success',is_error:false,result:'done',usage:{}});
}).on('close',()=>process.exit(0));`;

test('a chat keeps its CLI open and sends it only what is new; any other change starts over with the whole chat',async()=>{
 const dir=await mkdtemp(join(tmpdir(),'hub-fake-claude-')),script=join(dir,'claude.mjs');await writeFile(script,OPEN_FAKE);const procs=[];
 const adapter=new ClaudeCodeAdapter(process.execPath,(command,args,options)=>{const p=globalThis.__spawn.spawn(command,[script,...args],{...options,stdio:['pipe','pipe','pipe']});procs.push(p);return p;});
 adapter.keepReady=id=>id!=='helper';
 const chats=new Map(),ask=async(sessionId,words,setup={})=>{
  const chat=chats.get(sessionId)??[];chats.set(sessionId,chat);chat.push(user(words));
  const said=text(await collect(adapter.stream({model:'opus',system:'S',sessionId,messages:chat,...setup})));
  chat.push({role:'assistant',source:{kind:'model'},content:[{type:'reasoning',text:'hm'},{type:'text',text:said}]});
  const [,pid,n,prompt]=/^(\d+)\/(\d+) ([\s\S]*)$/.exec(said);return {pid,n:Number(n),prompt};};
 try{
  const one=await ask('chat','first'),two=await ask('chat','second',{reasoningEffort:'medium'}),three=await ask('chat','third');
  assert.deepEqual([one.n,two.n,three.n],[1,2,3]);assert.equal(three.pid,one.pid);assert.equal(three.prompt,'third');assert.equal(procs.length,1);
  // The instructions changed: a new CLI, and it is told the whole chat.
  const four=await ask('chat','fourth',{system:'Changed'});assert.notEqual(four.pid,one.pid);assert.match(four.prompt,/first[\s\S]*third[\s\S]*fourth/);
  // HUB shortened the chat.
  chats.get('chat').splice(0,4);const five=await ask('chat','fifth',{system:'Changed'});assert.notEqual(five.pid,four.pid);assert.match(five.prompt,/^<conversation>\nUser: third[\s\S]*User: fifth/);
  // One that died while waiting is not used.
  const open=procs.at(-1),closed=new Promise(r=>open.on('close',r));open.kill();await closed;
  assert.match((await ask('chat','sixth',{system:'Changed'})).prompt,/fifth[\s\S]*sixth/);
  // Started ahead, when a chat is opened.
  const before=procs.length;await adapter.warm('new',{model:'opus',system:'S'});assert.equal(procs.length,before+1);
  assert.deepEqual(await ask('new','hello'),{pid:String(procs.at(-1).pid),n:1,prompt:'hello'});assert.equal(procs.length,before+1);
  // Helpers close theirs.
  await ask('helper','x');const last=procs.at(-1);if(last.exitCode===null&&last.signalCode===null)await new Promise(r=>last.on('close',r));
  // At most two stay open.
  await adapter.warm('third',{model:'opus',system:'S'});await new Promise(r=>setTimeout(r,300));
  assert.equal(procs.filter(p=>p.exitCode===null&&p.signalCode===null).length,2);
 }finally{adapter.dispose();await rm(dir,{recursive:true,force:true}).catch(()=>{});}
});

test('a chat whose CLI was closed for others carries on its saved conversation, and starts over when something else changed',async()=>{
 const dir=await mkdtemp(join(tmpdir(),'hub-fake-claude-')),script=join(dir,'claude.mjs');await writeFile(script,OPEN_FAKE);const runs=[];
 const adapter=new ClaudeCodeAdapter(process.execPath,(command,args,options)=>{const at=args.findIndex(a=>a==='--resume'||a==='--session-id');runs.push({how:args[at],id:args[at+1],cwd:options.cwd});return globalThis.__spawn.spawn(command,[script,...args],{...options,stdio:['pipe','pipe','pipe']});});
 adapter.keepReady=()=>true;
 const chats=new Map(),ask=async(sessionId,words,system='S')=>{const chat=chats.get(sessionId)??[];chats.set(sessionId,chat);chat.push(user(words));
  const said=text(await collect(adapter.stream({model:'opus',system,sessionId,messages:chat})));chat.push({role:'assistant',source:{kind:'model'},content:[{type:'text',text:said}]});return said.replace(/^\d+\/\d+ /,'');};
 try{
  for(const id of ['a','b','c','d'])await ask(id,'first '+id);
  assert.equal(await ask('a','second a'),'second a');const back=runs.at(-1);
  assert.equal(back.how,'--resume');assert.equal(back.id,runs[0].id);assert.equal(back.cwd,runs[0].cwd,'the CLI finds a conversation by its folder');
  // New instructions: the saved conversation belongs to the old ones.
  assert.match(await ask('b','second b','Changed'),/first b[\s\S]*second b/);assert.equal(runs.at(-1).how,'--session-id');
  // HUB shortened this chat in the meantime.
  chats.get('c').splice(0,1,user('summary'));assert.match(await ask('c','second c'),/summary[\s\S]*second c/);assert.equal(runs.at(-1).how,'--session-id');
 }finally{adapter.dispose();await rm(dir,{recursive:true,force:true}).catch(()=>{});}
});

test('the longest reply the user set ends a reply with its text and a note, not with an error',async()=>{
 const dir=await mkdtemp(join(tmpdir(),'hub-fake-claude-')),script=join(dir,'claude.mjs');
 // As Claude Code 2.1.327 does: it reports the stop, then goes on by itself and fails in the end.
 await writeFile(script,`const out=v=>process.stdout.write(JSON.stringify(v)+'\\n'),max=process.env.CLAUDE_CODE_MAX_OUTPUT_TOKENS;
process.stdin.on('data',()=>{out({type:'stream_event',event:{type:'content_block_delta',delta:{type:'text_delta',text:'Part one, limit '+max+'.'}}});
 out({type:'stream_event',event:{type:'message_delta',delta:{stop_reason:'max_tokens'},usage:{output_tokens:9}}});
 setTimeout(()=>{out({type:'stream_event',event:{type:'content_block_delta',delta:{type:'text_delta',text:' Part two.'}}});out({type:'result',is_error:true,result:'API Error: exceeded the output token maximum'});},50);});`);
 const adapter=new ClaudeCodeAdapter(process.execPath,(command,args,options)=>globalThis.__spawn.spawn(command,[script,...args],{...options,stdio:['pipe','pipe','pipe']}));
 try{
  for(const [set,used]of [[6000,6000],[50,4000]]){
   adapter.replyLimit=()=>set;const chunks=await collect(adapter.stream({model:'opus',sessionId:'l'+set,messages:[user('go')]}));
   assert.equal(chunks.at(-1).reason.kind,'stop');assert.match(text(chunks),new RegExp('^Part one, limit '+used+'\\.\\n\\n_The reply stopped'));assert.doesNotMatch(text(chunks),/Part two/);
  }
  adapter.replyLimit=()=>undefined;assert.match(text(await collect(adapter.stream({model:'opus',sessionId:'free',maxTokens:8192,messages:[user('go')]}))),/limit undefined\. Part two/);
 }finally{adapter.dispose();await rm(dir,{recursive:true,force:true}).catch(()=>{});}
});

test('subscription limit emits typed reset metadata, never invokes configured fallback, and blocks early model probes',async()=>{
 const home=await mkdtemp(join(tmpdir(),'hub-cc-limit-'));const saved=process.env.DSH_HOME;process.env.DSH_HOME=home;
 const dir=await mkdtemp(join(tmpdir(),'hub-fake-claude-')),script=join(dir,'claude.mjs');await writeFile(script,FAKE);
 let launches=0;const asked=[];
 const fallback={route:()=>({provider:'openrouter',model:'z-ai/glm-5.3-flash',reasoningEffort:'low'}),
  async *stream(options){asked.push(options);yield {type:'block-start',index:0,blockType:'text'};yield {type:'text-delta',index:0,text:'Fast answer'};yield {type:'finish',reason:{kind:'stop'}};}};
 const adapter=new ClaudeCodeAdapter(process.execPath,(command,args,options)=>{launches++;return globalThis.__spawn.spawn(command,[script,...args],{...options,stdio:['pipe','pipe','pipe']});},fallback);
 try{
  const first=await collect(adapter.stream({model:'opus',sessionId:'limit',messages:[user('we are out of quota')],system:'Be HUB.'}));
  assert.equal(text(first),'');assert.equal(first.at(-1).reason.kind,'error');
   assert.equal(first.at(-1).reason.failure.code,'subscription-limit');
   assert.equal(first.at(-1).reason.failure.subscriptionLimit.model,'opus');
   assert.ok(first.at(-1).reason.failure.subscriptionLimit.resetsAt>Date.now());
  assert.deepEqual(asked,[],'no paid or alternate subscription route is called');
  assert.equal(first.at(-1).reason.failure.subscriptionLimit.provider,'claude-code');
  assert.ok(claudeCodeBlockedUntil()>Date.now());
  const second=await collect(adapter.stream({model:'opus',sessionId:'limit-2',messages:[user('hello again')]}));
  assert.equal(text(second),'');assert.equal(second.at(-1).reason.failure.code,'subscription-limit');assert.equal(launches,1,'no model probe before the actual reset');
 }finally{adapter.dispose();if(saved===undefined)delete process.env.DSH_HOME;else process.env.DSH_HOME=saved;await rm(dir,{recursive:true,force:true});await rm(home,{recursive:true,force:true});}
});
