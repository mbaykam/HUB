import test from 'node:test';import assert from 'node:assert/strict';
import {CamofoxRuntime,installCamofoxTools,externalWebUrl,listeningPids} from '@minke/harness-overlay/host/camofox.ts';
import {mkdtempSync,writeFileSync} from 'node:fs';import {tmpdir} from 'node:os';import {join} from 'node:path';
test('browser accepts public web URLs and rejects script, credential and private-network URLs',()=>{assert.equal(externalWebUrl('https://example.org'),'https://example.org/');for(const url of ['javascript:alert(1)','file:///c:/private','https://name:password@example.org','http://127.0.0.1','http://0x7f000001','http://192.168.1.1','http://[::1]'])assert.throws(()=>externalWebUrl(url));});
test('Camofox tabs are isolated per native task and DELETE carries the required owner body',async()=>{
 const calls=[];const runtime=new CamofoxRuntime({},new AbortController().signal,async(url,options)=>{calls.push({url,method:options.method,body:options.body?JSON.parse(options.body):null});return new Response(JSON.stringify(url.endsWith('/health')?{ok:true,engine:'camoufox'}:url.endsWith('/tabs')?{tabId:'owned-tab'}:{snapshot:'Read page evidence'}));});
 const registered=new Map();const off=installCamofoxTools({register(t){registered.set(t.name,t);return()=>registered.delete(t.name);}},runtime);
 const owner={agent:{id:'one'},signal:new AbortController().signal},other={...owner,agent:{id:'two'}};
 await registered.get('camofox_open').execute({url:'https://example.org'},owner);
 await assert.rejects(registered.get('camofox_snapshot').execute({tabId:'owned-tab'},other),/created by this character/);
 await registered.get('camofox_snapshot').execute({tabId:'owned-tab'},owner);
 await registered.get('camofox_close').execute({tabId:'owned-tab'},owner);
 const request=calls.find(c=>c.method==='DELETE');assert.ok(request.body.userId.startsWith('hub-'));assert.equal(request.url,'http://127.0.0.1:9377/tabs/owned-tab');assert.equal(request.body.userId,calls.find(c=>c.method==='POST').body.userId);
 await assert.rejects(registered.get('camofox_snapshot').execute({tabId:'owned-tab'},owner),/created by this character/);off();assert.equal(registered.size,0);
});

test('startup keeps CMD arguments separate and binds the service to loopback',async()=>{
 const {mkdtemp,writeFile,mkdir,rm}=await import('node:fs/promises');const {tmpdir}=await import('node:os');const {join,dirname,basename}=await import('node:path');const root=await mkdtemp(join(tmpdir(),'hub-camo-start-'));let ready=false,launch;
 try{const launcher=join(root,'HUB Tools','camofox.cmd');await writeFile(join(root,'runtime.json'),JSON.stringify({launcher}));const runtime=new CamofoxRuntime({async resolveExecutable(){return join(root,'cmd.exe')},spawn(spec){launch=spec;ready=true;return {done:Promise.resolve({exitCode:0,signal:null})}}},new AbortController().signal,async()=>new Response(JSON.stringify({ok:ready,engine:'camoufox'})),root);await runtime.ensure();assert.deepEqual(launch.argv.slice(1),['/d','/c',launcher,'server','start']);assert.equal(launch.env.CAMOFOX_HOST,'127.0.0.1');assert.equal(launch.env.CAMOFOX_AUTH_MODE,'auto');for(const output of ['stdout','stderr'])assert.ok(launch.stdio[output].maxBytes>0,output+' is read; an unread pipe freezes the service after a few hundred requests');assert.equal(launch.signal.aborted,false);}
 finally{assert.equal(dirname(root),tmpdir());assert.ok(basename(root).startsWith('hub-camo-start-'));await rm(root,{recursive:true,force:true});}
});

test('form actions require observed references, refresh evidence, and cannot cross task ownership',async()=>{
 const calls=[],registered=new Map(),runtime={request:async(path,method,body)=>{calls.push({path,method,body});if(path==='/tabs')return {tabId:'form'};if(path.includes('/snapshot'))return {snapshot:'- textbox "Query" [e1]\n- button "Find" [e2]'};return {ok:true};}},off=installCamofoxTools({register(tool){registered.set(tool.name,tool);return()=>registered.delete(tool.name);}},runtime),exec={agent:{id:'qa-owner'},signal:AbortSignal.timeout(5000)};
 try{const run=(name,args,e=exec)=>registered.get('camofox_'+name).execute(args,e);await run('open',{url:'https://example.org'});
 await assert.rejects(run('type',{tabId:'form',ref:'e1',text:'synthetic query'}),/snapshot/);await run('snapshot',{tabId:'form'});
 await assert.rejects(run('click',{tabId:'form',ref:'e999'}),/snapshot/);const filled=await run('type',{tabId:'form',ref:'e1',text:'synthetic query'});assert.match(filled.snapshot,/Find/);assert.equal(calls.find(c=>c.path.endsWith('/type')).body.text,'synthetic query');
 await run('click',{tabId:'form',ref:'e2'});await run('scroll',{tabId:'form',direction:'down'});await assert.rejects(run('press',{tabId:'form',key:'Enter'}),/snapshot/);
 await run('snapshot',{tabId:'form'});await assert.rejects(run('press',{tabId:'form',key:'Control+L'}),/supported/);await assert.rejects(run('click',{tabId:'form',ref:'e2'},{...exec,agent:{id:'other'}}),/created by/);
 }finally{off();}
});

test('screenshots use native image attachments rather than a base64 string',async()=>{
 const tools=new Map(),png=Buffer.from([137,80,78,71,13,10,26,10]),saved=[];const off=installCamofoxTools({register(t){tools.set(t.name,t);return()=>{}}},{request:async()=>({tabId:'image-tab'}),screenshot:async()=>png},{saveImage:async a=>{saved.push(a);return {id:'image-proof',mediaType:'image/png'};}}),exec={agent:{id:'qa-image'},signal:AbortSignal.timeout(5000)};
 try{await tools.get('camofox_open').execute({url:'https://example.org'},exec);const tool=tools.get('camofox_screenshot'),value=await tool.execute({tabId:'image-tab'},exec),cloned=structuredClone(value),blocks=tool.finalizeContent(exec,{value:cloned,content:tool.output.render({},cloned),isError:false});assert.equal(saved[0].data,png);assert.equal(blocks[1].type,'image');assert.equal(blocks[1].attachment.id,'image-proof');assert.equal(JSON.stringify(value).includes('base64'),false);const changed=await tool.execute({tabId:'image-tab'},exec);assert.equal(tool.finalizeContent(exec,{value:changed,content:[{type:'text',text:'Policy-filtered result'}],isError:false}),undefined,'Finalization must not bypass a filtered result');}finally{off();}
});

test('browser restart races retry only a refused read/open, never an uncertain form action',async()=>{
 const attempts=new Map();let health=0;
 const runtime=new CamofoxRuntime({},new AbortController().signal,async(url,options)=>{
  if(url.endsWith('/health')){health++;return new Response(JSON.stringify({ok:true,engine:'camoufox'}));}
  const key=options.method+new URL(url).pathname,n=(attempts.get(key)??0)+1;attempts.set(key,n);
  if(n===1)throw Object.assign(new TypeError('fetch failed'),{cause:{code:key.endsWith('/uncertain')?'UND_ERR_SOCKET':'ECONNREFUSED'}});
  return new Response(JSON.stringify({ok:true}));
 });const signal=AbortSignal.timeout(5000);
 assert.deepEqual(await runtime.request('/tabs','POST',{url:'https://example.org'},signal),{ok:true});
 assert.deepEqual(await runtime.request('/tabs/one/snapshot','GET',undefined,signal),{ok:true});
 await assert.rejects(runtime.request('/tabs/one/click','POST',{ref:'e1'},signal),/Check whether the previous action happened/);
 await assert.rejects(runtime.request('/uncertain','GET',undefined,signal),/connection was interrupted/);
 assert.equal(attempts.get('POST/tabs'),2);assert.equal(attempts.get('GET/tabs/one/snapshot'),2);assert.equal(attempts.get('POST/tabs/one/click'),1);assert.equal(attempts.get('GET/uncertain'),1);assert.ok(health>=6);
});

test('netstat parsing finds only the process listening on the Camofox port',()=>{
 const out=['  Proto  Local Address          Foreign Address        State           PID','  TCP    127.0.0.1:9377         0.0.0.0:0              LISTENING       10948','  TCP    127.0.0.1:9377         127.0.0.1:51000        ESTABLISHED     10948','  TCP    127.0.0.1:93770        0.0.0.0:0              LISTENING       222','  TCP    0.0.0.0:9377           0.0.0.0:0              LISTENING       4'].join('\r\n');
 assert.deepEqual(listeningPids(out,9377),[10948]);
});
test('opening a tab retries the brief newPage failure after the last tab closed (1.10.57)',async()=>{
 let opens=0;const runtime=new CamofoxRuntime({},new AbortController().signal,async(url,options)=>{if(url.endsWith('/health'))return new Response(JSON.stringify({ok:true,engine:'camoufox'}));if(url.endsWith('/tabs')&&options.method==='POST'){opens++;return opens<3?new Response(JSON.stringify({error:'browserContext.newPage: Protocol error'}),{status:500}):new Response(JSON.stringify({tabId:'t1'}));}return new Response('{}');});
 assert.deepEqual(await runtime.request('/tabs','POST',{userId:'u',url:'https://example.org/'},new AbortController().signal),{tabId:'t1'});
 assert.equal(opens,3);
 // Other requests are never repeated: a 500 on an element action stays an error.
 const actions=new CamofoxRuntime({},new AbortController().signal,async(url)=>url.endsWith('/health')?new Response(JSON.stringify({ok:true,engine:'camoufox'})):new Response('{}',{status:500}));
 await assert.rejects(actions.request('/tabs/t1/click','POST',{ref:'e1'},new AbortController().signal),/500/);
});
test('a frozen Camofox is stopped and started again instead of failing every browser task (1.10.57)',{skip:process.platform!=='win32'},async()=>{
 const root=mkdtempSync(join(tmpdir(),'camofox-'));writeFileSync(join(root,'runtime.json'),JSON.stringify({launcher:'C:\\hub\\camofox.cmd'}));
 let frozen=true,stopped=0,spawned=0;const timeout=()=>{throw new DOMException('timed out','TimeoutError');};
 const subprocess={resolveExecutable:async()=>'C:/Windows/System32/cmd.exe',spawn(){spawned++;frozen=false;return {done:new Promise(()=>{}),terminate(){},waitForExit:async()=>true};}};
 const runtime=new CamofoxRuntime(subprocess,new AbortController().signal,async(url)=>{if(url.endsWith('/health')){if(frozen||stopped===0)return timeout();return new Response(JSON.stringify({ok:true,engine:'camoufox'}));}return new Response(JSON.stringify({tabId:'t2'}));},root);
 runtime.stopFrozen=async()=>{stopped++;return true;};
 assert.deepEqual(await runtime.request('/tabs','POST',{userId:'u'},new AbortController().signal),{tabId:'t2'});
 assert.equal(stopped,1);assert.equal(spawned,1);
});

function shop(snapshot,answers={}){
 const calls=[],tools=new Map(),events=[],runtime={request:async(path,method,body)=>{calls.push({path,method,body});if(path==='/tabs')return {tabId:'t'};if(path.includes('/snapshot'))return {url:'https://shop.example/cart',snapshot,truncated:answers.truncated===true};if(path.endsWith('/evaluate'))return {ok:true,result:body.expression.includes('activeElement')?answers.focus:answers.away??''};return {ok:true};}};
 const off=installCamofoxTools({register(t){tools.set(t.name,t);return()=>{};}},runtime),user=text=>events.push({type:'user/message',seq:events.length+1,data:{source:{kind:'user'},content:[{type:'text',text}]}});user('please do it');
 const exec={agent:{id:'shop',session:{snapshotEvents:()=>events}},signal:AbortSignal.timeout(5000)},run=(name,args={})=>tools.get('camofox_'+name).execute({tabId:'t',...args},exec),acted=()=>calls.filter(c=>c.method==='POST'&&/\/(click|type|press|navigate)$|^\/act$/.test(c.path));
 return {calls,run,user,acted,off,open:async()=>{await tools.get('camofox_open').execute({url:'https://shop.example/cart'},exec);return run('snapshot');}};
}
test('Buy, Delete and a yes in a delete question wait for the user; other buttons do not',async()=>{
 const s=shop('- button "Buy now" [e1]\n- button "Details" [e2]\n- dialog [e3]:\n  - heading "Delete this list?" [level=2]\n  - button "OK" [e4]\n- button "OK" [e5]');
 try{await s.open();await assert.rejects(s.run('click',{ref:'e1'}),/user has to agree.*approved: true/s);await assert.rejects(s.run('click',{ref:'e1',approved:true}),/user has to agree/,'Not on the assistant\'s own word');await assert.rejects(s.run('click',{ref:'e4'}),/user has to agree/);assert.deepEqual(s.acted(),[]);
 await s.run('click',{ref:'e5'});await s.run('click',{ref:'e2'});assert.equal(s.acted().length,2);
 s.user('yes, buy it');await s.run('click',{ref:'e1',approved:true});assert.equal(s.acted().length,3);await assert.rejects(s.run('click',{ref:'e1',approved:true}),/user has to agree/,'One yes, one time');
 s.user('no, stop');await assert.rejects(s.run('click',{ref:'e1',approved:true}),/reads as a no/);assert.equal(s.acted().length,3);}finally{s.off();}
});
test('Enter waits only where it signs in, buys or sends',async()=>{
 for(const [focus,asks] of [[{kind:'edit',name:'',submit:'Log in',title:'Mail'},true],[{kind:'edit',name:'',submit:'',title:'WhatsApp'},true],[{kind:'button',name:'Place order',submit:'',title:'Cart'},true],[{kind:'edit',name:'',submit:'Search',title:'Shop'},false],[{kind:'document',name:'',submit:'',title:'News'},false]]){
  const s=shop('- textbox "Field" [e1]',{focus});try{await s.open();if(asks)await assert.rejects(s.run('press',{key:'Enter'}),/user has to agree/);else await s.run('press',{key:'Enter'});assert.equal(s.acted().length,asks?0:1,focus.title);await s.run('press',{key:'Tab'});}finally{s.off();}
 }
});
test('reading never asks, waits or makes an extra request, even while the owner has the PC',async()=>{
 const {desktopLock}=await import('@minke/harness-overlay/host/desktop-lock.ts'),s=shop('- button "Buy now" [e1]\n- button "Update" ');
 desktopLock.take(60000);try{await s.open();await s.run('scroll',{direction:'down'});await s.run('snapshot');assert.deepEqual(s.calls.map(c=>c.method+' '+c.path.replace(/\?.*/,'')).filter(c=>!c.includes('display')),['POST /tabs','GET /tabs/t/snapshot','POST /tabs/t/scroll','GET /tabs/t/snapshot']);
 let page;const click=s.run('click',{ref:'e1'}).then(v=>{page=v;});await new Promise(r=>setTimeout(r,30));assert.equal(page,undefined,'Waits');desktopLock.giveBack();await click;
 assert.equal(page.done,false);assert.match(page.snapshot,/Buy now/);assert.deepEqual(s.acted(),[],'What was planned before is not done');}finally{desktopLock.giveBack();s.off();}
});
test('buttons that Camofox mixes up or cannot address get an exact address',async()=>{
 const s=shop('- button "Preview order" [e1]\n- button "Order" [e2]\n- button [e3]\n- button "Update"\n- \'button "Total: 5"\'\n- button "Say \\" [e4]hi\\""\n- button "Details" [e5]\n- combobox "Colour" [e6]:\n  - option "Red" [e7] [selected]\n  - option "Blue" [e8]\n- link "More" [e9]:\n  - /url: /more',{away:'https://shop.example/more'});
 try{const page=await s.open();assert.match(page.snapshot,/button "Update" \[d1\]/);assert.match(page.snapshot,/\[d2\] 'button "Total: 5"'/);
 const sent=async(name,args)=>{await s.run(name,args);const {userId,...body}=s.acted().at(-1).body;return body;};
 assert.deepEqual(await sent('click',{ref:'e2'}),{selector:'role=button[name="Order"] >> nth=0'});assert.deepEqual(await sent('click',{ref:'e3'}),{selector:'role=button[name=""] >> nth=0'});
 assert.deepEqual(await sent('click',{ref:'d1'}),{selector:'role=button[name="Update"] >> nth=0'});assert.deepEqual(await sent('click',{ref:'d2'}),{selector:'role=button[name="Total: 5"] >> nth=0'});
 assert.deepEqual(await sent('click',{ref:'e4'}),{selector:'role=button[name="Say \\"hi\\""] >> nth=0'});assert.deepEqual(await sent('click',{ref:'e5'}),{ref:'e5'},'A clear one as before');
 assert.deepEqual(await sent('type',{ref:'e6',text:'blue'}),{targetId:'t',kind:'select',ref:'e6',value:'Blue'});await assert.rejects(s.run('type',{ref:'e6',text:'Pink'}),/It offers: Red, Blue/);
 assert.deepEqual(await sent('click',{ref:'e9'}),{url:'https://shop.example/more'},'A link to a new tab opens here');}finally{s.off();}
 const long=shop('- button "Update"\n- button "Order" [e1]',{truncated:true});try{const page=await long.open();assert.ok(!page.snapshot.includes('[d'),'Half a page cannot be counted');}finally{long.off();}
});
