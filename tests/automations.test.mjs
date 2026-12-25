import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm,readFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {AutomationsStore,nextOccurrence,validateAutomation} from '../packages/harness-overlay/src/host/automations-store.ts';
import {defaultAutomation} from '../packages/harness-overlay/src/automation-contract.ts';
import {operationFailure} from '../packages/harness-overlay/src/host/operation-failure.ts';
import {isPublicAddress,readPublicWatch} from '../packages/harness-overlay/src/host/automations.ts';
const start=Date.parse('2026-10-14T09:00:00Z');
const input=(extra={})=>({...defaultAutomation,title:'Fixture task',prompt:'Read and report an observed result.',characterId:'main-id',trigger:{kind:'once',at:start+1000},...extra});
async function fixture(t,ports={}){const root=await mkdtemp(join(tmpdir(),'hub-automations-'));t.after(()=>rm(root,{recursive:true,force:true}));let now=start,calls=0;const store=new AutomationsStore(root,{now:()=>now,route:async id=>'provider/'+id,read:async()=>'{"price":10}',run:async()=>{calls++;return 'Observed fixture result.';},...ports});await store.initialize();t.after(()=>store.dispose());return {root,store,advance:ms=>now+=ms,calls:()=>calls,save:async extra=>{await store.change({action:'save',revision:store.snapshot().revision,automation:input(extra)});return store.snapshot().automations.at(-1);}};}
test('one-time dispatch is durably recorded before execution and success cannot run twice',async t=>{
 const f=await fixture(t,{run:async(_job,run)=>{const disk=JSON.parse(await readFile(join(f.root,'automations.json'),'utf8'));assert.equal(disk.automations[0].runs[0].id,run.id);assert.equal(disk.automations[0].runs[0].status,'running');return 'Observed actual completion.';}});await f.save();f.advance(1000);await f.store.tick();await f.store.tick();const j=f.store.snapshot().automations[0];assert.equal(j.runs.length,1);assert.equal(j.status,'completed');assert.equal(j.runs[0].result,'Observed actual completion.');assert.equal(j.nextAt,undefined);
});
test('interval and event triggers need no open conversation; unrelated event data cannot trigger',async t=>{
 const f=await fixture(t);await f.save({trigger:{kind:'interval',seconds:300}});f.advance(300000);await f.store.tick();assert.equal(f.calls(),1);await f.save({trigger:{kind:'event',event:'task.failed',path:'code',operator:'equals',value:'QUOTA'}});await f.store.event('task.completed',{code:'QUOTA'});await f.store.event('task.failed',{code:'OTHER'});await f.store.tick();assert.equal(f.calls(),1);await f.store.event('task.failed',{code:'QUOTA'});await f.store.tick();assert.equal(f.calls(),2);
});
test('public watch establishes baseline without a model; a real state transition fires only once',async t=>{
 let price=10;const f=await fixture(t,{read:async()=>JSON.stringify({price})});await f.save({trigger:{kind:'watch',url:'https://example.org/data',seconds:300,rule:'above',value:'15',jsonPath:'price'}});f.advance(300000);await f.store.tick();assert.equal(f.calls(),0);price=20;f.advance(300000);await f.store.tick();assert.equal(f.calls(),1);price=21;f.advance(300000);await f.store.tick();assert.equal(f.calls(),1);price=10;f.advance(300000);await f.store.tick();price=20;f.advance(300000);await f.store.tick();assert.equal(f.calls(),2);
});
test('quota blocks only its provider route; another route proceeds and recovery is explicit',async t=>{
 let attempts=0;const f=await fixture(t,{run:async job=>{attempts++;if(job.characterId==='main-id')throw Object.assign(Error('Out of credits'),{code:'QUOTA'});return 'Other route completed.';}});const first=await f.save();await f.save();await f.save({characterId:'other-id'});f.advance(1000);await f.store.tick();await f.store.tick();await f.store.tick();assert.equal(attempts,2);assert.equal(f.store.snapshot().automations[0].status,'waiting-credit');assert.equal(f.store.snapshot().automations[1].runs.length,0);assert.equal(f.store.snapshot().automations[2].status,'completed');await f.store.change({action:'resume-credit',revision:f.store.snapshot().revision,id:first.id});await f.store.tick();assert.equal(attempts,3);
});
test('failed native reason is not a completed automation or Telegram activity',()=>{
 assert.equal(operationFailure({kind:'completed'}),undefined);assert.equal(operationFailure({kind:'error',error:{code:'QUOTA',message:'Out of credits'}}).quota,true);assert.ok(operationFailure({kind:'cancelled'}));assert.ok(operationFailure(undefined));
});
test('interrupted native run after a power loss needs review and never auto-replays',async t=>{
 const f=await fixture(t);await f.save();let release,started;const entered=new Promise(r=>started=r);f.store.ports.run=async()=>{started();return new Promise(r=>release=r);};f.advance(1000);const pending=f.store.tick();await entered;
 const restored=new AutomationsStore(f.root,{...f.store.ports,run:async()=>assert.fail('Must not replay')});await restored.initialize();await restored.tick();assert.equal(restored.snapshot().automations[0].runs[0].status,'interrupted');assert.equal(restored.snapshot().automations[0].state,'paused');release('Old process settles');await pending;await restored.dispose();
});
test('pausing cancels in-flight work and prevents new runs; stale edits preserve configuration',async t=>{
 let entered;const started=new Promise(r=>entered=r);const f=await fixture(t,{run:async(_job,_run,signal)=>{entered();return new Promise((_,reject)=>signal.addEventListener('abort',()=>reject(Error('Cancelled')),{once:true}));}});const job=await f.save();const stale=f.store.snapshot().revision;f.advance(1000);const pending=f.store.tick();await started;await assert.rejects(f.store.change({action:'cancel',revision:stale,id:job.id}),/changed/);await f.store.change({action:'pause',revision:f.store.snapshot().revision,id:job.id});await pending;await f.store.tick();assert.equal(f.store.snapshot().automations[0].status,'paused');assert.equal(f.store.snapshot().automations[0].runs.length,1);
});

test('editing a paused automation preserves pause across restart until explicit resume',async t=>{
 const f=await fixture(t);const trigger={kind:'interval',seconds:300};const job=await f.save({trigger});
 const edit=prompt=>f.store.change({action:'save',id:job.id,revision:f.store.snapshot().revision,automation:input({trigger,prompt})});
 await edit('Edited active task.');assert.equal(f.store.snapshot().automations[0].state,'active');
 await f.store.change({action:'pause',id:job.id,revision:f.store.snapshot().revision});
 await edit('Edited task must remain paused.');
 const saved=f.store.snapshot().automations[0];assert.equal(saved.state,'paused');assert.equal(saved.status,'paused');assert.equal(saved.nextAt,undefined);
 let calls=0;const restored=new AutomationsStore(f.root,{...f.store.ports,run:async()=>{calls++;return 'Explicitly resumed fixture.';}});t.after(()=>restored.dispose());await restored.initialize();
 f.advance(300000);await restored.tick();assert.equal(calls,0);assert.equal(restored.snapshot().automations[0].state,'paused');
 await restored.change({action:'resume',id:job.id,revision:restored.snapshot().revision});await restored.tick();assert.equal(calls,0);
 f.advance(300000);await restored.tick();assert.equal(calls,1);assert.equal(restored.snapshot().automations[0].runs.length,1);
 // Editing a cancelled task is the existing, explicit reactivation path.
 await restored.change({action:'cancel',id:job.id,revision:restored.snapshot().revision});
 await restored.change({action:'save',id:job.id,revision:restored.snapshot().revision,automation:input({trigger})});
 assert.equal(restored.snapshot().automations[0].state,'active');assert.equal(restored.snapshot().automations[0].status,'scheduled');assert.equal(restored.snapshot().automations[0].runs.length,1);
});
test('missed-once skip/catch-up and daily run budgets have explicit truthful outcomes',async t=>{
 const f=await fixture(t);await f.save({missed:'skip'});await f.save({missed:'catch-up'});f.advance(120000);await f.store.tick();await f.store.tick();assert.equal(f.calls(),1);assert.equal(f.store.snapshot().automations[0].lastError,'Missed while host was offline; skipped by your policy.');await f.save({trigger:{kind:'interval',seconds:300},dailyMaxRuns:1});f.advance(300000);await f.store.tick();f.advance(300000);await f.store.tick();const j=f.store.snapshot().automations.at(-1);assert.equal(j.status,'budget-paused');assert.equal(j.runs.length,1);
});
test('calendar uses IANA timezone and skips nonexistent DST hours',()=>{
 const t={kind:'calendar',hour:9,minute:30,timezone:'Europe/Istanbul',days:[1,2,3,4,5]};assert.equal(nextOccurrence(t,start),Date.parse('2026-10-15T06:30:00Z'));assert.equal(nextOccurrence({kind:'calendar',hour:2,minute:30,timezone:'America/New_York',days:[0]},Date.parse('2026-03-08T06:00:00Z')),Date.parse('2026-03-15T06:30:00Z'));
});
test('watch SSRF, unapproved write tools, and unowned notification destinations are refused',async()=>{
 for(const ip of ['127.0.0.1','10.1.2.3','169.254.169.254','172.16.0.1','192.168.1.2','::1','::ffff:127.0.0.1','fd00::1'])assert.equal(isPublicAddress(ip),false);assert.equal(isPublicAddress('1.1.1.1'),true);await assert.rejects(readPublicWatch('https://127.0.0.1/',AbortSignal.timeout(1000)),/Private network/);assert.throws(()=>validateAutomation(input({tools:['shell'],allowWrites:false})),/permission/);assert.throws(()=>validateAutomation(input({notification:'telegram',sourceSessionId:'arbitrary'})),/authorized/);assert.throws(()=>validateAutomation(input({trigger:{kind:'interval',seconds:1}})),/five minutes/);
});

test('a new task needs no exact revision; a stale edit says the current revision; bad triggers say what to send',async t=>{
 const f=await fixture(t);
 const created=await f.store.change({action:'save',revision:-7,automation:input()});
 assert.ok(created);
 const job=f.store.snapshot().automations[0];
 await assert.rejects(f.store.change({action:'save',id:job.id,revision:-7,automation:input()}),new RegExp('current revision is '+f.store.snapshot().revision));
 assert.throws(()=>validateAutomation(input({trigger:{kind:'tomorrow'}})),/trigger\.kind to one of: once/);
 assert.throws(()=>validateAutomation(input({trigger:{kind:'once',at:'in 3 days'}})),/epoch milliseconds/);
});
const birthday=(extra={})=>({kind:'reminder',title:'Birthday: Ada',prompt:'Tomorrow is the birthday of Ada (4 March).',...extra});

test('a reminder goes out on time while a long task runs, a chat is busy and the plan is used up',async t=>{
 const sent=[];let release;
 const f=await fixture(t,{admit:()=>undefined,route:async()=>{throw Error('no model');},run:async job=>{sent.push(job.title);return 'sent';}});
 f.store.ports.route=async()=>'provider/x';await f.save(birthday());f.store.ports.route=async()=>{throw Error('no model');};
 f.advance(1000);await f.store.tick();assert.deepEqual(sent,['Birthday: Ada']);
 const g=await fixture(t,{run:async job=>{if(job.kind==='reminder'){sent.push('second');return 'sent';}return new Promise(done=>release=done);}});
 await g.save();g.advance(1000);const long=g.store.tick();while(!release)await new Promise(r=>setTimeout(r,5));
 await g.save(birthday());g.advance(1000);const next=g.store.tick();while(sent.length<2)await new Promise(r=>setTimeout(r,5));
 assert.equal(sent.at(-1),'second');release('done');await Promise.all([long,next]);
});

test('a reminder that could not be sent tries again under one receipt; a restart in the middle does not lose it',async t=>{
 let fail=true;const ids=[];const f=await fixture(t,{run:async(_j,run)=>{ids.push(run.id);if(fail)throw Error('No iPhone is signed in.');return 'sent';}});
 await f.save(birthday());f.advance(1000);await f.store.tick();
 let job=f.store.snapshot().automations[0];assert.equal(job.state,'active');assert.equal(job.lastError?.includes('No iPhone'),true);
 await f.store.tick();assert.equal(ids.length,1,'not in a tight loop');
 // The host stops while the next try is on its way.
 let entered;const started=new Promise(r=>entered=r);f.store.ports.run=async(_j,run)=>{ids.push(run.id);entered();return new Promise(()=>{});};
 f.advance(300000);void f.store.tick();await started;fail=false;
 const again=new AutomationsStore(f.root,{...f.store.ports,run:async(_j,run)=>{ids.push(run.id);return 'sent';}});await again.initialize();await again.tick();
 job=again.snapshot().automations[0];assert.equal(job.state,'completed');assert.equal(new Set(ids).size,1);assert.equal(ids.length,3);assert.equal(job.runs.length,1);await again.dispose();
 f.store.dispose=async()=>{};
});

test('one bad run does not end a daily check; six in a row pause it and say so',async t=>{
 const told=[];const f=await fixture(t,{run:async()=>{throw Error('Site is down');},failed:(_job,message,paused)=>told.push([message,paused])});
 await f.save({trigger:{kind:'interval',seconds:86400},dailyMaxRuns:48,dailyBudget:50});
 const job=()=>f.store.snapshot().automations[0];const next=async()=>{f.advance(86400000);await f.store.tick();};
 await next();assert.equal(job().state,'active');assert.ok(job().nextAt-job().runs[0].at<=600000,'tries again soon');
 for(let i=0;i<4;i++)await next();assert.equal(job().state,'active');assert.deepEqual(told,[['Site is down',false]]);
 await next();assert.equal(job().state,'paused');assert.deepEqual(told.at(-1),['Site is down',true]);
 // Resuming starts the count again.
 await f.store.change({action:'resume',id:job().id,revision:f.store.snapshot().revision});await next();assert.equal(job().state,'active');
});

test('a used-up plan is waited out until it resets, in the words the Claude plan uses',async t=>{
 let limited=true,runs=0;const f=await fixture(t,{run:async()=>{runs++;if(limited)throw Object.assign(Error("You've hit your 5-hour limit"),{code:'subscription-limit',subscriptionLimit:{resetsAt:start+7200000}});return 'done';}});
 await f.save();f.advance(1000);await f.store.tick();assert.equal(f.store.snapshot().automations[0].status,'waiting-credit');limited=false;
 f.advance(3600000);await f.store.tick();assert.equal(runs,1);
 f.advance(3700000);await f.store.tick();assert.equal(runs,2);assert.equal(f.store.snapshot().automations[0].status,'completed');
});

test('trying a one-time job by hand does not use it up',async t=>{
 const f=await fixture(t);for(const kind of ['reminder','task']){const job=await f.save({kind,trigger:{kind:'once',at:start+86400000}});
  await f.store.change({action:'run-once',id:job.id,revision:f.store.snapshot().revision});await f.store.tick();
  const after=f.store.snapshot().automations.find(j=>j.id===job.id);assert.equal(after.runs.length,1);assert.equal(after.state,'active');assert.equal(after.nextAt,start+86400000);}
});

test('birthdays saved once become yearly, with a copy of the old list; other reminders stay as they are',async t=>{
 const sent=[];const f=await fixture(t,{run:async job=>{sent.push(job.title);return 'sent';}});const at=Date.parse('2027-03-03T06:00:00Z');
 await f.save(birthday({trigger:{kind:'once',at}}));await f.save(birthday({title:'Doğum günü: Can',prompt:'Bugün doğum günü: Can',trigger:{kind:'once',at:start+1000}}));
 await f.save({kind:'reminder',title:'Passport',prompt:'Collect it.',trigger:{kind:'once',at}});await f.save(birthday({title:'Birthday party 2027',trigger:{kind:'once',at}}));
 f.advance(1000);await f.store.tick();assert.equal(f.store.snapshot().automations[1].state,'completed');
 assert.equal(await f.store.repeatBirthdays('Europe/Istanbul'),2);
 const [ada,can,passport,party]=f.store.snapshot().automations;
 assert.deepEqual(ada.trigger,{kind:'date',month:3,day:3,hour:9,minute:0,timezone:'Europe/Istanbul'});assert.equal(ada.nextAt,at);
 assert.equal(can.state,'active','one that already went out this year returns next year');assert.equal(new Date(can.nextAt).getUTCFullYear(),2027);
 assert.equal(passport.trigger.kind,'once');assert.equal(party.trigger.kind,'once');
 const backup=JSON.parse(await readFile(join(f.root,'automations.before-yearly.json'),'utf8'));assert.equal(backup.automations[0].trigger.kind,'once');
 // Only once: a one-time reminder made later is the user's choice.
 await f.save(birthday({trigger:{kind:'once',at}}));assert.equal(await f.store.repeatBirthdays('Europe/Istanbul'),0);
 await f.store.tick();assert.equal(sent.length,1,'nothing is sent twice');
});
