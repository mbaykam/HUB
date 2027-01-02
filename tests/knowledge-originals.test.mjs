import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,readFile,writeFile,rm,unlink,rename} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {KnowledgeStore,digest,memoryExcerpt,atomicJson} from '../packages/harness-overlay/src/host/knowledge-store.ts';
import {nativeConversation,conversationSources} from '../packages/harness-overlay/src/host/knowledge-archive.ts';
import {KnowledgeCurator} from '../packages/harness-overlay/src/host/knowledge-curator.ts';
import {validateCuration} from '../packages/harness-overlay/src/host/knowledge-organization.ts';
import {previewKnowledgeImport} from '../packages/harness-overlay/src/host/knowledge-import.ts';
import {InstructionFiles} from '../packages/harness-overlay/src/host/instruction-files.ts';
import {Context} from '@deepseek-ai/cordis';
import {applyKnowledge} from '../packages/harness-overlay/src/host/knowledge.ts';
const at=1791900000000;
const message=(seq,role,text)=>({seq,time:at+seq,type:role==='user'?'user/message':'assistant/message',data:role==='user'?{source:{kind:'user'},content:[{type:'text',text}]}:{message:{content:[{type:'text',text}]}}});
const original=(id='real-chat')=>nativeConversation({id},[message(0,'user','I use Mastodon. Türkçe de konuşurum.'),message(1,'assistant','We can connect HUB.')],'pwa');
const proposal=(extra={})=>({version:1,decision:'organize',reason:'Actual relationship',tags:['HUB'],relations:[],reflections:[],profileSuggestions:[],...extra});
async function fixture(t){const root=await mkdtemp(join(tmpdir(),'hub-originals-'));t.after(()=>rm(root,{recursive:true,force:true}));const store=new KnowledgeStore(join(root,'vault'),join(root,'private'));await store.initialize();return {root,store};}

test('failed and interrupted public messages archive without inference, including bilingual original text',async t=>{
 const {store}=await fixture(t);const events=[message(0,'user','Please help. Yardım et.'),{...message(1,'assistant','Partial response'),data:{interrupted:true,message:{content:[{type:'text',text:'Partial response'}]}}},{seq:2,time:at+2,type:'turn/end',data:{reason:{kind:'error',error:{code:'QUOTA',message:'Out of credits'}}}}];
 const c=nativeConversation({id:'real-failed'},events,'voice');await store.archive.put(c);const saved=await store.archive.read(c.id);assert.deepEqual(saved.messages,c.messages);assert.equal(saved.messages[1].interrupted,true);assert.match(saved.messages[2].text,/QUOTA/);assert.equal((await store.scan()).length,1);assert.equal((await store.note(c.id)).protected,true);
 await assert.rejects(store.edit(c.id,(await store.note(c.id)).hash,'Rewrite'),/read-only/);
 assert.equal(nativeConversation({id:'hub-eval-fixture'},events,'pwa'),undefined);
});
test('host capture records a quota-failed chat even though successful episode capture returns nothing',async t=>{
 const {store}=await fixture(t),handlers=new Map(),effects=[];let route;
 const ctx=new Context();Object.assign(ctx,{attachments:undefined,get:()=>undefined,on:(name,fn)=>{handlers.set(name,fn);return ()=>{};},emit:()=>{},agents:{},sessionQuery:{listSessions:async()=>[]},webServer:{register:r=>{route=r;return ()=>{};}},connection:{requestRejection:()=>undefined},effect:fn=>effects.push(fn())});
 applyKnowledge(ctx,{vault:store.vault,knowledgeRoot:store.root,captureSince:0});
 const events=[message(0,'user','A request without credits.'),{seq:1,time:at+1,type:'turn/end',data:{turn:1,reason:{kind:'error',error:{code:'QUOTA',message:'No credits'}}}}],session={header:{id:'actual-failed-chat'},snapshotEvents:()=>events};
 handlers.get('session/event')(session,events[1]);const expected=nativeConversation(session.header,events,'pwa'),until=Date.now()+3000;
 while(true){try{await store.archive.read(expected.id);break;}catch(e){if(e.code!=='ENOENT'||Date.now()>=until)throw e;await new Promise(r=>setTimeout(r,10));}}for(const dispose of effects.reverse())if(typeof dispose==='function')await dispose();
 const c=nativeConversation(session.header,events,'pwa');assert.match((await store.archive.read(c.id)).messages[0].text,/without credits/);assert.equal(route.path,'/api/hub/memory');
});

test('resuming historical quota errors never blocks the currently selected provider; new live quota errors still do',async t=>{
 const {store}=await fixture(t),handlers=new Map(),effects=[],blocks=[];
 const ctx=new Context();Object.assign(ctx,{attachments:undefined,get:()=>undefined,on:(name,fn)=>{handlers.set(name,fn);return ()=>{};},emit:()=>{},agents:{},hubCharacters:{quota:{async block(provider,reason){blocks.push({provider,reason})}}},sessionQuery:{listSessions:async()=>[]},webServer:{register:()=>()=>{}},connection:{requestRejection:()=>undefined},effect:fn=>effects.push(fn())});
 applyKnowledge(ctx,{vault:store.vault,knowledgeRoot:store.root,captureSince:0});
 const events=[message(0,'user','The original chat remains available.'),{seq:1,time:at+1,type:'turn/end',data:{turn:1,reason:{kind:'error',error:{code:'QUOTA',message:'Old Codex usage limit reached'}}}}],session={header:{id:'historical-quota'},requestHeader:()=>({config:{provider:'openrouter'}}),snapshotEvents:()=>events};
 handlers.get('agent/session-start')({agent:{session}});
 const expected=nativeConversation(session.header,events,'pwa'),until=Date.now()+3000;while(true){try{await store.archive.read(expected.id);break;}catch(e){if(e.code!=='ENOENT'||Date.now()>=until)throw e;await new Promise(r=>setTimeout(r,10));}}
 assert.deepEqual(blocks,[]);
 const live={seq:2,time:Date.now(),type:'turn/end',data:{turn:2,reason:{kind:'error',error:{code:'QUOTA',message:'Current provider has no credits'}}}};events.push(live);handlers.get('session/event')(session,live);
 await new Promise(resolve=>setImmediate(resolve));assert.deepEqual(blocks,[{provider:'openrouter',reason:'Current provider has no credits'}]);
 handlers.get('agent/session-start')({agent:{session}});for(const dispose of effects.reverse())if(typeof dispose==='function')await dispose();assert.equal(blocks.length,1);
});
test('a long chat that is opened again is filed once, and HUB answers meanwhile',async t=>{
 const {store}=await fixture(t),handlers=new Map(),effects=[];
 const ctx=new Context();Object.assign(ctx,{attachments:undefined,get:()=>undefined,on:(name,fn)=>{handlers.set(name,fn);return ()=>{};},emit:()=>{},agents:{},sessionQuery:{listSessions:async()=>[]},webServer:{register:()=>()=>{}},connection:{requestRejection:()=>undefined},effect:fn=>effects.push(fn())});
 applyKnowledge(ctx,{vault:store.vault,knowledgeRoot:store.root,captureSince:0});
 const events=[];for(let turn=0;turn<400;turn++){const from=events.length,when=at+from;events.push({seq:from,time:when,type:'turn/start',data:{turn}},{...message(from+1,'user','Question '+turn+'. '+'Some words about the garden. '.repeat(20)),time:when},{...message(from+2,'assistant','Answer '+turn+'. '+'Tulips and roses. '.repeat(40)),time:when},{seq:from+3,time:when,type:'turn/end',data:{turn,reason:{kind:'completed'}}});}
 let asked=0,worst=0,last=performance.now();const session={header:{id:'long-chat'},snapshotEvents:()=>{asked++;return events.slice();}};
 const beat=setInterval(()=>{const now=performance.now();worst=Math.max(worst,now-last);last=now;},5);
 const began=performance.now();handlers.get('agent/session-start')({agent:{session}});assert.ok(performance.now()-began<500,'opening does not wait for the filing');
 const id=nativeConversation(session.header,events,'pwa').id,until=Date.now()+20000;
 while(true){try{await store.archive.read(id);break;}catch(e){if(e.code!=='ENOENT'||Date.now()>=until)throw e;await new Promise(r=>setTimeout(r,10));}}
 clearInterval(beat);for(const dispose of effects.reverse())if(typeof dispose==='function')await dispose();
 assert.ok(asked<=3,'the whole chat is read once or twice, not once per message: '+asked);assert.ok(worst<1500,'longest wait '+Math.round(worst)+' ms');
 assert.equal((await store.archive.read(id)).messages.length,800);
});
test('original body and raw messages stay unchanged when real relations are projected for Obsidian',async t=>{
 const {store}=await fixture(t),a=original('first'),b=original('second');await store.archive.put(a);await store.archive.put(b);
 const before=await store.note(a.id),canonical=await readFile(join(store.root,'conversations',a.id+'.json'),'utf8'),source={...conversationSources(a)[0],authorRole:'user'};
 const p=proposal({relations:[{targetId:b.id,label:'Same HUB project',evidence:'I use Mastodon.'}],reflections:[{scope:'user',observation:'Two languages appear in the conversation.',evidence:'Türkçe de konuşurum.'}]});
 const revision=await store.organization.apply(p,source);assert.equal((await store.note(a.id)).content,before.content);assert.equal(await readFile(join(store.root,'conversations',a.id+'.json'),'utf8'),canonical);assert.equal((await store.graph()).edges[0].target,b.id);assert.deepEqual(JSON.parse((await store.scan()).find(n=>n.id===a.id).front.split('hub_related: ')[1].split('\n')[0]),['[[Conversations/'+b.id+']]']);
 assert.equal((await store.scan()).length,2);assert.equal((await store.organization.snapshot()).reflections.length,1);await store.organization.undo(revision);assert.equal((await store.graph()).edges.length,0);assert.equal((await store.note(a.id)).content,before.content);
});
test('continuations preserve original identities, prior messages and relation metadata; external body edits survive',async t=>{
 const {store}=await fixture(t),c=original();await store.archive.put(c);await store.archive.projectRelations(c.id,['Notes/Some actual note']);
 const extended={...c,updatedAt:at+10,messages:[...c.messages,{id:'10',role:'user',at:at+10,text:'A continuation\n---\nwith a divider.'}]};await store.archive.put(extended);await store.archive.put(c);assert.equal((await store.archive.read(c.id)).messages.length,3);assert.equal((await store.scan()).length,1);
 const path=join(store.vault,'Conversations',c.id+'.md');assert.equal((await store.scan()).find(n=>n.id===c.id).front.includes('hub_related:'),true);await writeFile(path,(await readFile(path,'utf8'))+'Human change.');await assert.rejects(store.archive.put({...extended,updatedAt:at+11}),/edited externally/);assert.equal((await store.note(c.id)).content.endsWith('Human change.'),true);
});

test('Windows line endings preserve original body bytes during link projection and survive continuation',async t=>{
 const {store}=await fixture(t),c=original('windows-chat');await store.archive.put(c);
 const path=join(store.vault,'Conversations',c.id+'.md'),canonical=await readFile(join(store.root,'conversations',c.id+'.json'),'utf8');
 const windows=(await readFile(path,'utf8')).replace(/\r?\n/g,'\r\n').replace('\r\n---\r\n','\r\n---\r\n\r\n').replace(/\r\n$/,'');await writeFile(path,windows);
 const body=windows.slice(windows.match(/^---\r\n[\s\S]*?\r\n---\r\n/)[0].length);
 await store.archive.projectRelations(c.id,['Notes/Related source']);
 const linked=await readFile(path,'utf8');assert.equal(linked.slice(linked.match(/^---\r\n[\s\S]*?\r\n---\r\n/)[0].length),body);assert.deepEqual(JSON.parse(linked.split('hub_related: ')[1].split('\r\n')[0]),['[[Notes/Related source]]']);
 await store.archive.projectRelations(c.id,['Notes/Related source']);assert.equal(await readFile(path,'utf8'),linked);assert.equal(await readFile(join(store.root,'conversations',c.id+'.json'),'utf8'),canonical);
 await store.archive.put({...c,updatedAt:at+12,messages:[...c.messages,{id:'12',role:'user',text:'A later original message.',at:at+12}]});
 const continued=await readFile(path,'utf8');assert.ok(continued.includes(body.replace(/^\r\n/,'')));assert.equal((continued.match(/^hub_related:/gm)??[]).length,1);assert.ok((await store.note(c.id)).content.includes('A later original message.'));
 await writeFile(path,continued+'Actual human edit.');await assert.rejects(store.archive.projectRelations(c.id,['Notes/Other']),/edited externally/);assert.equal(await readFile(path,'utf8'),continued+'Actual human edit.');
});
test('long imported chats with regeneration branches stay a single source; full export and late text survive',async t=>{
 const {store}=await fixture(t),long='Start. '+('x'.repeat(600000))+' LATE_UNIQUE_FACT';const raw={id:'one-export',title:'Bilingual project',create_time:1700000000,mapping:{u:{parent:null,children:['a','b'],message:{id:'u',author:{role:'user'},content:{parts:[long]}}},a:{parent:'u',children:[],message:{id:'a',author:{role:'assistant'},content:{parts:['Türkçe yanıt']}}},b:{parent:'u',children:[],message:{id:'b',author:{role:'assistant'},content:{parts:['English response']}}}}};
 const preview=previewKnowledgeImport([{name:'conversations.json',body:JSON.stringify([raw])}]);assert.equal(preview.records.length,1);await store.archive.put(preview.records[0]);assert.equal((await store.scan()).length,1);assert.equal((await store.archive.read(preview.records[0].id)).raw.mapping.u.message.content.parts[0],long);assert.equal(preview.records[0].messages.length,3);assert.ok(conversationSources(preview.records[0]).every(s=>s.content.length<16000));assert.match(memoryExcerpt(long,'LATE_UNIQUE_FACT'),/LATE_UNIQUE_FACT/);
});
test('continuing a forgotten conversation cannot merge retired messages back into searchable memory',async t=>{
 const {store}=await fixture(t),c=original();await store.archive.put(c);await unlink(join(store.vault,'Conversations',c.id+'.md'));
 const next=nativeConversation({id:'real-chat'},[message(0,'user','Retired information.'),{...message(10,'user','New information only.'),time:at+10}],'pwa',0,at+2);await store.archive.put(next);assert.deepEqual((await store.archive.read(c.id)).messages.map(m=>m.text),['New information only.']);assert.equal((await store.note(c.id)).content.includes('Retired information.'),false);
});
test('Obsidian renames retain the original identity, continuation and real relation projection',async t=>{
 const {store}=await fixture(t),c=original();await store.archive.put(c);await rename(join(store.vault,'Conversations',c.id+'.md'),join(store.vault,'Conversations','Readable conversation.md'));
 await store.archive.put({...c,updatedAt:at+12,messages:[...c.messages,{id:'12',role:'user',text:'Continuation after renaming.',at:at+12}]});await store.archive.projectRelations(c.id,['Notes/Existing']);assert.equal((await store.scan()).length,1);assert.equal((await store.note(c.id)).permalink,'Conversations/Readable conversation');assert.match((await store.note(c.id)).content,/Continuation after renaming/);
});
test('profile suggestions require current genuine user evidence and never write shared SOUL or another character',async t=>{
 const {store}=await fixture(t),c=original();await store.archive.put(c);const source={...conversationSources(c)[0],characterId:'mira-id'};
 for(const extra of [{profileSuggestions:[{target:'USER.md',text:'Invented preference',evidence:'We can connect HUB.'}]},{profileSuggestions:[{target:'SOUL.md',text:'Rewrite everybody',evidence:'I use Mastodon.'}]},{reflections:[{scope:'character',characterId:'hub-id',observation:'Wrong character',evidence:'I use Mastodon.'}]}])assert.throws(()=>validateCuration(proposal(extra),source,[c.id]));
 const p=proposal({profileSuggestions:[{target:'USER.md',text:'Uses Mastodon.',evidence:'I use Mastodon.'}]});await store.organization.apply(p,source);
 const files=new InstructionFiles(join(store.root,'instructions'));await files.load();await files.save('USER.md',digest(''),'Operator content stays.');const ports={read:async id=>({content:files.text(id),hash:digest(files.text(id))}),save:(id,hash,content)=>files.save(id,hash,content)};
 const s=(await store.organization.snapshot()).suggestions[0];assert.equal(files.text('USER.md'),'Operator content stays.');await store.organization.decideProfile(s.id,'approve',ports);assert.ok(files.text('USER.md').startsWith('Operator content stays.'));assert.equal(files.text('SOUL.md'),'');await store.organization.decideProfile(s.id,'undo',ports);assert.equal(files.text('USER.md'),'Operator content stays.');
});
test('prepared profile receipt recovers exactly once; undo removes only its own lines and refuses a hand-edited one',async t=>{
 const {store}=await fixture(t),c=original();await store.archive.put(c);await store.organization.apply(proposal({profileSuggestions:[{target:'USER.md',text:'Uses Mastodon.',evidence:'I use Mastodon.'}]}),conversationSources(c)[0]);
 const state=await store.organization.state(),s=state.suggestions[0];s.before='Human';s.after='Human\nAlready added';await atomicJson(join(store.root,'organization.json'),state);let text=s.after,writes=0;
 const ports={read:async()=>({content:text,hash:digest(text)}),save:async(_target,_hash,next)=>{writes++;text=next;}};await store.organization.decideProfile(s.id,'approve',ports);assert.equal(writes,0);
 // Newer lines after this change are kept; only its own lines come out.
 text+='\nHuman edited';await store.organization.decideProfile(s.id,'undo',ports);assert.equal(text,'Human\nHuman edited');assert.equal(writes,1);
 const again=await store.organization.state(),r=again.suggestions[0];r.status='applied';await atomicJson(join(store.root,'organization.json'),again);
 text='Human\nAlready changed by hand';await assert.rejects(store.organization.decideProfile(s.id,'undo',ports),/edited by hand/);
});
test('QUOTA holds the entire curator route without repeated calls; sources survive restart and explicit recovery',async t=>{
 const {store}=await fixture(t);let calls=0;const c=new KnowledgeCurator(store,async()=>{calls++;throw Object.assign(Error('Out of credits'),{code:'QUOTA'});});await c.initialize();const source={id:'quota-one',channel:'pwa',completedAt:at,content:'Original evidence.'};await c.enqueue(source);await c.enqueue({...source,id:'quota-two'});await c.tick(true);await c.tick(true);assert.equal(calls,1);assert.equal(c.jobs.get('quota-one').status,'waiting-credit');assert.equal(c.jobs.get('quota-two').status,'queued');await c.dispose();
 const resumed=new KnowledgeCurator(store,async()=>{calls++;return JSON.stringify({decision:'skip',reason:'Probe',changes:[]});});await resumed.initialize();await resumed.tick(true);assert.equal(calls,1);assert.equal(resumed.jobs.get('quota-one').source.content,source.content);await resumed.retryFailed();await resumed.tick(true);assert.equal(resumed.jobs.get('quota-one').status,'done');await resumed.dispose();
});

test('a long conversation organization excerpt retains exact message provenance and rejects wrapper evidence',async t=>{
 const {store}=await fixture(t),text='Earlier bilingual conversation content. '.repeat(1000)+'Kedilere karşı alerjim var.',c=nativeConversation({id:'long-excerpt'},[message(0,'user',text),message(1,'assistant','An assistant suggestion only.')],'pwa'),target=original('another-source');await store.archive.put(c);await store.archive.put(target);const note=await store.note(c.id),window=await store.organizationSource(c.id,note.content.indexOf('Kedilere')-100);const curator=new KnowledgeCurator(store,async()=>JSON.stringify(proposal({relations:[{targetId:target.id,label:'Source relation',evidence:'Kedilere karşı alerjim var.'}],profileSuggestions:[{target:'USER.md',text:'Cat allergy from an exact human message.',evidence:'Kedilere karşı alerjim var.'}]})));await curator.initialize();await curator.configure({...curator.settings,mode:'manual'});const pass=await curator.reorganize([c.id],[{nodeId:c.id,hash:window.hash,start:window.start,end:window.end}]),source=curator.jobs.get(pass.jobIds[0]).source;assert.ok(source.spans.some(s=>s.messageId==='0'&&s.text.includes('Kedilere')));assert.throws(()=>validateCuration(proposal({reflections:[{scope:'user',observation:'False wrapper evidence',evidence:'## user'}]}),{...source,content:'## user\n'+source.content},[c.id,target.id]),/Invalid sourced/);await curator.tick(true);assert.equal(curator.jobs.get(pass.jobIds[0]).outcome,'organized');const citation=(await store.organization.canonicalRelations())[0].evidence[0];assert.equal(citation.messageId,'0');assert.equal(citation.start,text.indexOf('Kedilere'));assert.equal(citation.contentHash,digest(text));assert.equal((await store.organization.snapshot()).suggestions.length,1);await curator.dispose();
});
test('a newer fact replaces the old line in one write; undo brings the old one back and keeps later additions',async t=>{
 const {store}=await fixture(t),c=original();await store.archive.put(c);const source=conversationSources(c)[0];
 const teach=async text=>{await store.organization.apply(proposal({profileSuggestions:[{target:'USER.md',text,evidence:'I use Mastodon.'}]}),{...source,id:source.id+text});return (await store.organization.snapshot()).suggestions.find(s=>s.text===text).id;};
 let text='Human line.\n\n### Reviewed user fact · 2026-01-02\nLikes tea.\nSource: x\n',writes=0;const ports={read:async()=>({content:text,hash:digest(text)}),save:async(_target,_hash,next)=>{writes++;text=next;}};
 const block=words=>text.match(new RegExp('\\n\\n### \\w+ user fact · \\S+\\n'+words+'\\nSource: \\S+\\n'))[0];
 const izmir=await teach('Lives in Izmir.'),ankara=await teach('Lives in Ankara.'),oud=await teach('Plays the oud.');
 await store.organization.decideProfile(izmir,'approve',ports);writes=0;await store.organization.decideProfile(ankara,'approve',ports,[block('Lives in Izmir\\.')]);
 assert.equal(writes,1);assert.ok(text.startsWith('Human line.')&&text.includes('Likes tea.')&&text.includes('Lives in Ankara.')&&!text.includes('Izmir')&&!text.includes('Reviewed user fact'));
 await assert.rejects(store.organization.decideProfile(izmir,'undo',ports),/newer fact replaced/);
 await store.organization.decideProfile(oud,'approve',ports);await store.organization.decideProfile(ankara,'undo',ports);
 assert.ok(text.includes('Lives in Izmir.')&&text.includes('Plays the oud.')&&text.includes('Likes tea.')&&!text.includes('Ankara'));
 await store.organization.decideProfile(izmir,'undo',ports);assert.ok(!text.includes('Izmir')&&text.includes('Plays the oud.'));
});
