import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm,readFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {once,EventEmitter} from 'node:events';
import {createServer} from 'node:http';
import {generateKeyPairSync,verify,randomUUID} from 'node:crypto';
import {NativePushStore,createNativePushHandler,createApplePushSender} from '@minke/harness-overlay/host/native-push.ts';
import {installNotificationSources} from '@minke/harness-overlay/host/notification-sources.ts';
import {installNativePush} from '@minke/harness-overlay/host/native-push-install.ts';

const device=()=>({id:randomUUID(),token:'a'.repeat(64),origin:'https://hub.example.com',generation:1,environment:'development'});
// Midday, so the quiet night never decides a test by the clock on the wall.
const NOON=Date.parse('2026-06-01T12:00:00Z'),noon=()=>NOON;
const event=()=>({id:randomUUID(),kind:'task',status:'completed',sessionId:'session-hub-eval-native-push'});

function notificationContext(){
 const listeners=new Set(),tools=new Map();
 return {tools:{register:tool=>{tools.set(tool.name,tool);return()=>tools.delete(tool.name);}},
  on:(name,listener)=>{assert.equal(name,'session/event');listeners.add(listener);return()=>listeners.delete(listener);},
  inject:()=>({dispose:()=>{}}),webServer:{register:()=>()=>{}},connection:{requestRejection:()=>undefined},
  agents:{get:id=>({session:{header:{id,origin:id==='helper'?'subagent':undefined}}})},
  notify:(header,args={title:'Result',body:'Ready'})=>tools.get('hub_notify').execute(args,{agent:{session:{header}}}),
  emit:(header,reason={kind:'completed'})=>{const end={type:'turn/end',time:31000,data:{reason}},events=[{type:'turn/start',time:1000},{type:'assistant/message',data:{content:'Ready'}},end];for(const listener of listeners)listener({header,snapshotEvents:()=>events},end);},
  listeners};
}

test('notification sources reject every helper before publishing or consuming the parent budget',async()=>{
 const ctx=notificationContext(),published=[],automatic=[];let characterChecks=0;
 const off=installNotificationSources(ctx,{}, {publish:async event=>{published.push(event);return true;}},event=>automatic.push(event),()=>{characterChecks++;});
 try{
  for(const parentSession of [undefined,'','root','helper','missing-parent']){
   const header={id:'child-'+String(parentSession),origin:'subagent',...(parentSession===undefined?{}:{parentSession})};
   await assert.rejects(ctx.notify(header),/Helpers cannot notify.*parent assistant/);
   ctx.emit(header);ctx.emit(header,{kind:'error',message:'Failed'});
  }
  assert.equal(characterChecks,0,'helper rejection precedes character lookup');
  assert.deepEqual(published,[]);assert.deepEqual(automatic,[]);
  assert.equal((await ctx.notify({id:'root'})).sent,true,'rejected children leave parent budget untouched');
  assert.equal(published[0].sessionId,'root');
  await assert.rejects(ctx.notify({id:'child',origin:'subagent',parentSession:'root'}),/Helpers cannot notify/,'even a rate-limited parent does not change the helper rejection');
  await assert.rejects(ctx.notify({id:'root'}),/already notified/,'root rate limits still apply');
  assert.equal((await ctx.notify({id:'fork',parentSession:'root'})).sent,true,'a user fork is not a helper');
  assert.equal(published[1].sessionId,'fork','parentSession alone does not reroute a root chat');
  assert.equal(published.length,2);
 }finally{off();}
 assert.equal(ctx.listeners.size,0);
});

test('notification install leaves helper completion and failure to the parent while roots and scheduled events still publish',async t=>{
 const published=[];
 t.mock.method(NativePushStore.prototype,'initialize',async()=>{});
 t.mock.method(NativePushStore.prototype,'publish',async event=>{published.push(event);return true;});
 const ctx=notificationContext(),characters={store:{root:join(tmpdir(),'hub-notification-fixture','characters')}};
 const off=installNativePush(ctx,characters);
 try{
  for(const parentSession of [undefined,'','root','helper','missing-parent'])for(const reason of [{kind:'completed'},{kind:'error',message:'Failed'}]){
   ctx.emit({id:'child',origin:'subagent',parentSession},reason);
  }
  await Promise.resolve();
  assert.deepEqual(published,[],'no automatic task or reply alert for any helper lineage');
  ctx.emit({id:'root'});ctx.emit({id:'failed-root'},{kind:'error',message:'Failed'});
  for(const kind of ['goal','reminder','automation'])characters.nativePush.publish({id:'scheduled:'+kind,sessionId:'hub-'+kind+'-scheduled',kind,status:'completed'});
  await Promise.resolve();
  assert.deepEqual(published.map(({kind,status})=>({kind,status})),[
   {kind:'reply',status:'completed'},{kind:'reply',status:'failed'},
   {kind:'goal',status:'completed'},{kind:'reminder',status:'completed'},{kind:'automation',status:'completed'}]);
 }finally{off();}
 assert.equal(ctx.listeners.size,0);assert.equal(characters.nativePush,undefined);
});

test('native registration requires existing authentication and CSRF marker; tokens and keys are never returned',async()=>{
 const root=await mkdtemp(join(tmpdir(),'hub-eval-native-push-')),store=new NativePushStore(root,async()=> 'sent'),ready=store.initialize();
 const handler=createNativePushHandler({store,ready,configured:async()=>false,reject:req=>req.headers.cookie==='fixture=1'?undefined:401});
 const server=createServer((req,res)=>void handler(req,res));server.listen(0,'127.0.0.1');await once(server,'listening');
 const url=`http://127.0.0.1:${server.address().port}/api/hub/notifications`,headers={cookie:'fixture=1','x-hub-native-push':'1','content-type':'application/json',origin:'https://hub.example.com'},registered=device();
 try{
  assert.equal((await fetch(url)).status,401);
  assert.equal((await fetch(url,{headers:{cookie:'fixture=1'}})).status,403);
  assert.equal((await fetch(url,{headers:{...headers,'sec-fetch-site':'cross-site'}})).status,403);
  const response=await fetch(url,{method:'POST',headers,body:JSON.stringify({action:'register',device:registered})});
  assert.equal(response.status,200);const body=await response.text();assert.equal(body.includes(registered.token),false);const {preferences,...status}=JSON.parse(body);assert.deepEqual(status,{version:1,configured:false,devices:1,pending:0});assert.equal(preferences.kinds.reply,true);
  assert.ok(body.length<4096,'Installed apps refuse a larger status');
  assert.deepEqual(await (await fetch(url,{method:'POST',headers,body:JSON.stringify({action:'recent'})})).json(),{version:1,recent:[]});
  await fetch(url,{method:'POST',headers,body:JSON.stringify({action:'revoke',deviceId:registered.id,generation:2})});assert.equal(store.snapshot().devices,0);
 }finally{server.closeAllConnections();await new Promise(resolve=>server.close(resolve));await rm(root,{recursive:true,force:true});}
});

test('delivery survives restart with the same Apple ID, deduplicates and retries without any model call',async()=>{
 const root=await mkdtemp(join(tmpdir(),'hub-eval-native-push-'));let now=NOON,sends=[];
 try{
  const store=new NativePushStore(root,async(_d,delivery)=>{sends.push(delivery.id);return 'retry';},()=>now,'UTC');await store.initialize();await store.register(device());const update=event();
  await store.publish(update);assert.equal(sends.length,1);assert.equal(store.snapshot().pending,1);
  const resumed=new NativePushStore(root,async(_d,delivery)=>{sends.push(delivery.id);return 'sent';},()=>now,'UTC');await resumed.initialize();
  now+=120000;await Promise.all([resumed.tick(),resumed.tick()]);assert.equal(sends.length,2);assert.equal(new Set(sends).size,1);assert.equal(resumed.snapshot().pending,0);
  await resumed.publish(update);assert.equal(sends.length,2);
 }finally{await rm(root,{recursive:true,force:true});}
});

test('revoked/invalid devices stop delivery and changing a token does not duplicate one phone',async()=>{
 const root=await mkdtemp(join(tmpdir(),'hub-eval-native-push-'));let sends=0;
 try{
  const store=new NativePushStore(root,async()=>{sends++;return 'invalid-device';},noon,'UTC');await store.initialize();const phone=device();await store.register(phone);await store.register({...phone,token:'b'.repeat(64),generation:2});assert.equal(store.snapshot().devices,1);
  await store.publish(event());assert.equal(sends,1);assert.equal(store.snapshot().devices,0);
  await store.publish(event());assert.equal(sends,1);
  await store.register({...phone,generation:3});await store.revoke(phone.id,4,phone.origin);await store.publish(event());assert.equal(sends,1);
  await assert.rejects(store.register({...phone,token:'../foreign-host'}));
  const saved=JSON.parse(await readFile(join(root,'native-push.json'),'utf8'));assert.equal(saved.devices.some(d=>d.enabled),false);assert.equal(saved.devices[0].token,'');
 }finally{await rm(root,{recursive:true,force:true});}
});

test('Apple sender pins endpoints, signs valid ES256 JWT and sends a generic private notification with a typed session link',async()=>{
 const {privateKey,publicKey}=generateKeyPairSync('ec',{namedCurve:'prime256v1'});let host,headers,payload;
 const open=url=>{host=url;const client=new EventEmitter();client.destroy=()=>{};client.request=value=>{headers=value;const request=new EventEmitter();request.end=body=>{payload=JSON.parse(body);queueMicrotask(()=>{request.emit('response',{':status':200});request.emit('end');});};return request;};return client;};
 const sender=createApplePushSender(async()=>({teamId:'ABCDEFGHIJ',keyId:'1234567890',topic:'com.example.hub',privateKey:privateKey.export({type:'pkcs8',format:'pem'})}),open);
 const update=event(),delivery={id:randomUUID(),event:update,deviceId:randomUUID(),attempts:1,nextAt:0,createdAt:0,state:'pending'};
 assert.equal(await sender(device(),delivery),'sent');assert.equal(host,'https://api.sandbox.push.apple.com');assert.equal(headers['apns-topic'],'com.example.hub');assert.equal(headers['apns-push-type'],'alert');
 const [head,body,sig]=headers.authorization.slice(7).split('.');assert.equal(JSON.parse(Buffer.from(head,'base64url')).alg,'ES256');assert.equal(JSON.parse(Buffer.from(body,'base64url')).iss,'ABCDEFGHIJ');
 assert.equal(verify('sha256',Buffer.from(head+'.'+body),{key:publicKey,dsaEncoding:'ieee-p1363'},Buffer.from(sig,'base64url')),true);
 assert.deepEqual(payload.hub,{version:1,kind:'session',sessionId:update.sessionId,origin:'https://hub.example.com'});assert.equal(payload.aps.alert.body,'Your task is ready in HUB.');assert.equal(JSON.stringify(payload).includes('fixture-private-result'),false);
});

test('late registration cannot undo logout, and an old revoke cannot disable a newly enabled phone',async()=>{
 const root=await mkdtemp(join(tmpdir(),'hub-eval-native-push-'));
 try{const store=new NativePushStore(root,async()=> 'sent');await store.initialize();const phone=device();
  await store.revoke(phone.id,2,phone.origin);await store.register(phone);assert.equal(store.snapshot().devices,0);
  await store.register({...phone,generation:3});assert.equal(store.snapshot().devices,1);
  await store.revoke(phone.id,2,phone.origin);assert.equal(store.snapshot().devices,1);
 }finally{await rm(root,{recursive:true,force:true});}
});

test('the night is quiet for what can wait, not for reminders, urgent alerts or a user who is up',async()=>{
 const root=await mkdtemp(join(tmpdir(),'hub-eval-native-push-'));let now=Date.parse('2026-06-01T23:30:00Z');const sent=[];
 try{
  const store=new NativePushStore(root,async(_d,delivery)=>{sent.push(delivery.event.id);return 'sent';},()=>now,'UTC');await store.initialize();await store.register(device());
  const push=(id,extra)=>store.publish({id,sessionId:'session-a',kind:'automation',status:'completed',...extra});
  await push('job');await push('answer',{kind:'reply'});await push('reminder',{kind:'reminder',level:'active'});await push('urgent',{kind:'assistant',level:'time-sensitive'});await push('approve',{kind:'approval'});
  assert.deepEqual(sent,['reminder','urgent','approve']);assert.equal(store.preferences().quiet.enabled,false,'the setting itself stays off');
  store.noteUser();await push('they are here',{kind:'reply'});assert.equal(sent.at(-1),'they are here');
  now=Date.parse('2026-06-02T07:29:00Z');await store.tick();assert.equal(sent.length,4);
  now=Date.parse('2026-06-02T07:31:00Z');await store.tick();assert.equal(sent.length,4,'it waits for the morning summary at 08:00');
  now=Date.parse('2026-06-02T08:02:00Z');await store.tick();assert.equal(sent.length,5,'nothing is lost, and it comes as one');assert.match(sent.at(-1),/^night:/);
  const states=Object.fromEntries(store.recent().map(r=>[r.id,r.state]));assert.equal(states.job,'summary');assert.equal(states.answer,'summary');
  // Quiet hours of the user's own replace the night, and are kept while they are up.
  await store.setPreferences({...store.preferences(),quiet:{enabled:true,start:'12:00',end:'14:00'}});
  now=Date.parse('2026-06-02T12:30:00Z');store.noteUser();await push('lunch');await push('lunch reminder',{kind:'reminder'});assert.equal(sent.at(-1),'lunch reminder');
  now=Date.parse('2026-06-02T23:30:00Z');await push('late');assert.equal(sent.at(-1),'late');
 }finally{await rm(root,{recursive:true,force:true});}
});

test('the morning summary carries the night and what was lost, and the phone says what arrived',async()=>{
 const root=await mkdtemp(join(tmpdir(),'hub-eval-native-push-'));let now=Date.parse('2026-06-01T10:00:00Z'),online=false;const sent=[];
 try{
  const store=new NativePushStore(root,async(_d,delivery)=>{if(!online)return 'retry';sent.push(structuredClone(delivery));return 'sent';},()=>now,'UTC');await store.initialize();await store.register(device());
  const push=(id,extra)=>store.publish({id,sessionId:'session-'+id,kind:'automation',status:'completed',...extra});
  await push('lost',{title:'Price dropped'});for(let i=0;i<50;i++){now+=600000;await store.tick();}
  assert.equal(store.recent()[0].state,'failed');online=true;
  now=Date.parse('2026-06-02T01:00:00Z');await push('night',{title:'Watch: tickets'});assert.equal(store.recent()[0].state,'waiting');
  now=Date.parse('2026-06-02T08:00:30Z');await store.publish({id:'brief:2026-06-02',sessionId:'hub-agenda',kind:'brief',status:'info',title:'Your day',body:'No events today',category:'open',level:'active'});
  assert.equal(sent.length,1);assert.equal(sent[0].event.body,'No events today\nWatch: tickets\nPrice dropped');assert.equal(sent[0].event.data.night,2);
  now+=300000;await store.tick();assert.equal(sent.length,1,'each thing is told once');
  assert.equal(store.recent().find(r=>r.id.startsWith('brief')).state,'sent','Apple took it, which is not yet the phone');
  await store.arrived([sent[0].id,randomUUID()]);assert.equal(store.recent().find(r=>r.id.startsWith('brief')).state,'arrived');
  await assert.rejects(store.arrived(['x']));
  // One thing alone stays itself, with its own chat behind it.
  await store.setPreferences({...store.preferences(),kinds:{brief:false}});now=Date.parse('2026-06-03T01:00:00Z');await push('alone');now=Date.parse('2026-06-03T07:31:00Z');await store.tick();
  assert.equal(sent.at(-1).event.id,'alone');
 }finally{await rm(root,{recursive:true,force:true});}
});

test('until the phone saves its settings the clock is this PC\'s, and delivery says why nothing went out',async()=>{
 const root=await mkdtemp(join(tmpdir(),'hub-eval-native-push-'));
 try{
  const store=new NativePushStore(root,async()=>'sent',noon,'Europe/Istanbul');await store.initialize();
  assert.equal(store.preferences().timeZone,'Europe/Istanbul');
  assert.equal(await store.deliver(event()),'no-device');
  await store.register(device());const update=event();
  assert.equal(await store.deliver(update),'queued');assert.equal(await store.deliver(update),'already');
  await store.setPreferences({...store.preferences(),kinds:{task:false}});assert.equal(await store.deliver(event()),'off');
 }finally{await rm(root,{recursive:true,force:true});}
});

test('a phone or network that is away for an hour still gets the message, once',async()=>{
 const root=await mkdtemp(join(tmpdir(),'hub-eval-native-push-'));let now=NOON,online=false,sent=0;
 try{
  const store=new NativePushStore(root,async()=>{if(!online)return 'retry';sent++;return 'sent';},()=>now,'UTC');await store.initialize();await store.register(device());
  await store.publish(event());for(let i=0;i<120;i++){now+=30000;await store.tick();}
  online=true;for(let i=0;i<30;i++){now+=30000;await store.tick();}
  assert.equal(sent,1);
 }finally{await rm(root,{recursive:true,force:true});}
});
