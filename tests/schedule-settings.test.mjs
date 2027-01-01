// The settings behind the Schedule page: what a task runs on, when it tells the
// user, when it stops, and the second model of its mode.
import test from "node:test";
import assert from "node:assert/strict";
import {mkdtemp,rm} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {AutomationsStore} from "../packages/harness-overlay/src/host/automations-store.ts";
import {quietNote} from "../packages/harness-overlay/src/host/automations.ts";
import {SCHEDULE_TOOL_DESCRIPTION,changeSchedule,isWatching,scheduleView} from "../packages/harness-overlay/src/host/schedule.ts";
import {MailExpectStore,changeMailWait,mailWaits,parseExpect,waitView} from "../packages/harness-overlay/src/host/mail-expect.ts";

const MAIN="77c0fa08-5000-4002-9595-132ccc612a4a",STUDY="17c0fa08-5000-4002-9595-132ccc612a4b",start=Date.parse("2026-12-30T07:00:00Z"),MINUTE=60000,HOUR=60*MINUTE,DAY=24*HOUR;
const modes=()=>[{id:MAIN,title:"Smart",icon:"brain"},{id:STUDY,title:"Study",icon:"book"}],zone={timezone:"Europe/Istanbul",modes};
const daily={kind:"daily",time:"10:00"},hourly={kind:"every",minutes:60};
/** Two modes: Smart on own/big with a second model spare/other, Study on own/study without one. */
async function fixture(t,ports={}){
  const root=await mkdtemp(join(tmpdir(),"hub-settings-"));let now=start;const runs=[];let answer=async()=>"done";
  const store=new AutomationsStore(root,{now:()=>now,
    route:async(id,model,own)=>own?own.provider+"/"+own.model:model==="light"?"own/light":id===STUDY?"own/study":"own/big",
    spare:async(id,model,own)=>own||model==="light"||id===STUDY?undefined:"claude-code/other",
    read:async()=>"page",run:async(job,run,signal,options)=>{runs.push({...options,route:run.route});return answer(job,run,signal,options);},...ports});
  await store.initialize();t.after(async()=>{await store.dispose();await rm(root,{recursive:true,force:true});});
  const change=command=>changeSchedule(store,MAIN,command,zone);
  const view=()=>scheduleView(store.snapshot(),"Europe/Istanbul",now,(id,model,own)=>({model:own?.model??(model==="light"?"light":id===STUDY?"study":"big"),modeId:id,title:id===STUDY?"Study":"Smart",icon:"book",route:own??{provider:"own",model:"big"}}));
  return {store,runs,change,view,job:()=>view().jobs[0],raw:()=>store.snapshot().automations[0],answer:f=>{answer=f;},pass:async ms=>{now+=ms;await store.tick();},
    add:async(extra={})=>{await change({action:"save",job:{name:"Phone price",kind:"task",text:"Look at the price.",when:hourly,...extra}});return view().jobs.at(-1);}};
}

test("each setting changes alone; the next look, what was seen and the rest stay",async t=>{
  const f=await fixture(t),job=await f.add();
  assert.equal(f.view().settings,true);assert.equal(job.runner.kind,"automatic");assert.equal(job.watching,true);
  await f.pass(HOUR);const before=f.raw();
  await f.change({action:"set",id:job.id,set:{runner:{kind:"mode",modeId:STUDY}}});
  assert.deepEqual([f.job().runner.kind,f.job().runner.title,f.job().runsOn],["mode","Study","study"]);
  assert.equal(f.raw().nextAt,before.nextAt);assert.equal(f.raw().runs.length,1);assert.equal(f.raw().prompt,"Look at the price.");
  await f.change({action:"set",id:job.id,set:{runner:{kind:"model",route:{provider:"claude-code",model:"opus"}}}});
  assert.deepEqual([f.job().runner.kind,f.job().runsOn],["model","opus"]);
  await f.change({action:"set",id:job.id,set:{runner:{kind:"automatic"},tellWhen:"under 30,000",stop:{told:true},minutes:30}});
  assert.deepEqual([f.job().runner.kind,f.job().tellWhen,f.job().stop,f.job().when.minutes],["automatic","under 30,000",{told:true},30]);
  assert.equal(f.raw().route,undefined);
  await f.change({action:"set",id:job.id,set:{tellWhen:"",stop:null,name:"New name"}});
  assert.deepEqual([f.job().tellWhen,f.job().stop,f.job().name],[undefined,undefined,"New name"]);
  await assert.rejects(f.change({action:"set",id:job.id,set:{runner:{kind:"mode",modeId:"gone"}}}),/The modes are: Smart, Study/);
  await assert.rejects(f.change({action:"set",id:job.id,set:{minutes:1}}),/5 minutes/);
});

test("an app that does not know the settings keeps them when it saves",async t=>{
  const f=await fixture(t),job=await f.add({mode:"Study",tellWhen:"news",stop:{told:true},watching:true});
  await f.change({action:"save",job:{id:job.id,name:"Renamed",kind:"task",text:"Look again.",when:hourly}});
  assert.deepEqual([f.job().name,f.job().runner.title,f.job().tellWhen,f.job().stop,f.job().watching],["Renamed","Study","news",{told:true},true]);
  // The older app still sees a watched page as something it shows but cannot edit.
  await f.change({action:"save",job:{name:"Page",kind:"task",text:"Tell me.",when:{kind:"watch",url:"https://example.com/a",rule:"changed",minutes:60}}});
  const page=f.view().jobs.find(j=>j.name==="Page");assert.equal(page.when.kind,"other");assert.deepEqual(page.watch,{url:"https://example.com/a",minutes:60,rule:"changed"});
  await f.change({action:"set",id:page.id,set:{minutes:120,watch:{rule:"contains",value:"Buy"}}});
  assert.deepEqual(f.view().jobs.find(j=>j.name==="Page").watch,{url:"https://example.com/a",minutes:120,rule:"contains",value:"Buy"});
});

test("a watch that should stop after telling ends then, not after a quiet look or a try by hand",async t=>{
  const f=await fixture(t),job=await f.add({stop:{told:true}});
  f.answer(async(_job,run)=>{run.quiet=true;return "Still 32,000";});await f.pass(HOUR);
  assert.equal(f.job().state,"active");assert.deepEqual([f.job().last.quiet,f.job().last.text],[true,"Still 32,000"]);
  f.answer(async()=>"It is 29,000 now.");await f.change({action:"run-once",id:job.id});await f.pass(MINUTE);assert.equal(f.job().state,"active","trying it does not use it up");
  await f.pass(HOUR);assert.equal(f.job().state,"completed");assert.equal(f.job().nextAt,undefined);
});

test("a watch with a last day stops on it, and can be started again without that day",async t=>{
  const f=await fixture(t),job=await f.add({stop:{at:new Date(start+3*HOUR).toISOString()}});
  await f.pass(HOUR);await f.pass(HOUR);await f.pass(HOUR);await f.pass(HOUR);
  assert.equal(f.job().state,"completed");assert.equal(f.runs.length,2);
  await f.change({action:"resume",id:job.id});assert.equal(f.job().state,"active");assert.equal(f.job().stop,undefined);
});

test("a task whose mode is used up runs on the mode's second model and says so",async t=>{
  const f=await fixture(t);await f.add({model:"main",when:daily});
  f.answer(async(_job,run,_signal,options)=>{if(!options.spare)throw Object.assign(Error("You have hit your usage limit."),{code:"subscription-limit",subscriptionLimit:{resetsAt:start+9*DAY}});run.switched={from:"own/big",to:"claude-code/other",why:"limit"};return "Brief.";});
  await f.pass(DAY);await f.pass(MINUTE);
  assert.deepEqual(f.runs.map(r=>[r.spare,r.route]).at(-1),[true,"claude-code/other"]);
  assert.equal(f.job().last.status,"completed");assert.equal(f.job().last.switched.to,"claude-code/other");
  // A mode without a second model waits for its own, as before.
  const study=await fixture(t);await study.add({mode:"Study",when:daily});
  study.answer(async()=>{throw Object.assign(Error("You have hit your usage limit."),{code:"subscription-limit"});});
  await study.pass(DAY);await study.pass(MINUTE);assert.equal(study.runs.length,1);assert.equal(study.job().status,"waiting-credit");
});

test("a run that went over to the second model part way keeps the first one resting",async t=>{
  const f=await fixture(t);await f.add({model:"main",when:daily});
  f.answer(async(_job,run,_signal,options)=>{if(options.maySwitch)run.switched={from:"own/big",to:"claude-code/other",why:"limit",until:start+3*DAY};return "Brief.";});
  await f.pass(DAY);assert.deepEqual([f.runs[0].spare,f.runs[0].maySwitch],[false,true]);
  await f.pass(DAY);assert.deepEqual([f.runs[1].spare,f.runs[1].route],[true,"claude-code/other"]);
  await f.pass(2*DAY);assert.equal(f.runs[2].spare,false,"and is asked again once it rested");
});

test("what belongs under Watching",()=>{
  const job=extra=>({kind:"task",trigger:{kind:"calendar",hour:8,minute:30,days:[1],timezone:"UTC"},runs:[],...extra}),quiet={status:"completed",result:"Nothing needed your attention."};
  assert.equal(isWatching(job()),false);assert.equal(isWatching(job({kind:"reminder",trigger:{kind:"interval",seconds:3600}})),false);
  assert.equal(isWatching(job({trigger:{kind:"interval",seconds:3600}})),true);assert.equal(isWatching(job({runs:[quiet,quiet,{status:"completed",result:"News!"}]})),true);
  assert.equal(isWatching(job({runs:[quiet,quiet],watching:false})),false);
});

test("a quiet check says what it saw, in a few words",()=>{
  assert.equal(quietNote("NO_REPLY"),"Nothing needed your attention.");assert.equal(quietNote("Still 32,499 TL. NO_REPLY"),"Still 32,499 TL.");
  assert.equal(quietNote("NO_REPLY - no new mail"),"no new mail");assert.equal(quietNote("x".repeat(300)+" NO_REPLY"),"Nothing needed your attention.");
  assert.match(SCHEDULE_TOOL_DESCRIPTION,/tellWhen/);
});

test("awaited emails are listed without their search, and can be ended or given more time",async t=>{
  const root=await mkdtemp(join(tmpdir(),"hub-waits-"));t.after(()=>rm(root,{recursive:true,force:true}));
  let now=start;const store=new MailExpectStore(root,()=>now);await store.load();
  await store.add(parseExpect({action:"watch",query:"from:shop.example subject:order",what:"Order confirmation"},"chat-1",now));
  const waits=mailWaits(store,Promise.resolve(),()=>now),[wait]=waits.list();
  assert.equal(wait.what,"Order confirmation");assert.equal(wait.sessionId,"chat-1");assert.doesNotMatch(JSON.stringify(wait),/shop\.example/);
  await changeMailWait(waits,{action:"mail-until",id:wait.id,at:now+10*DAY});assert.equal(waits.list()[0].until,now+10*DAY);
  await assert.rejects(changeMailWait(waits,{action:"mail-until",id:wait.id,at:now+30*DAY}),/two weeks/);
  await changeMailWait(waits,{action:"mail-cancel",id:wait.id});assert.deepEqual(waits.list(),[]);
  await assert.rejects(changeMailWait(undefined,{action:"mail-cancel",id:wait.id}),/not ready/);
  now+=20*DAY;assert.deepEqual(waitView([{...store.waits[0],status:"expired",until:now-5*DAY}],now),[]);
});
