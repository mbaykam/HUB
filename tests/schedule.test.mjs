import {test} from "node:test";
import assert from "node:assert/strict";
import {mkdtemp,rm} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {AutomationsStore,nextOccurrence,withinActiveHours} from "../packages/harness-overlay/src/host/automations-store.ts";
import {scheduleView,changeSchedule,triggerOf} from "../packages/harness-overlay/src/host/schedule.ts";
import {isQuietResult} from "../packages/harness-overlay/src/host/automations.ts";
import {tidyPrompt,hiddenInChat,WEB_SEARCH_GUIDE,assistantIdentity} from "../packages/harness-overlay/src/characters.ts";

const MAIN="77c0fa08-5000-4002-9595-132ccc612a4a";
async function store(run=async()=>"done"){
  const root=await mkdtemp(join(tmpdir(),"hub-schedule-"));
  let now=Date.parse("2026-11-21T07:00:00Z");
  const runs=[];
  const s=new AutomationsStore(root,{now:()=>now,route:async()=>"openrouter/test",read:async()=>"",run:async(job,r)=>{runs.push(job);return run(job,r);}});
  await s.initialize();
  return {s,root,runs,tick:async at=>{now=at;await s.tick();},set:at=>{now=at;}};
}

test("a reminder and a daily task are saved and listed simply", async()=>{
  const {s,root}=await store();
  try{
    await changeSchedule(s,MAIN,{action:"save",job:{name:"Call mom",kind:"reminder",text:"Call mom about Sunday.",when:{kind:"once",at:"2026-11-21T18:00:00+03:00"}}},{timezone:"Europe/Istanbul",sourceSessionId:"session-x"});
    await changeSchedule(s,MAIN,{action:"save",job:{name:"News",kind:"task",text:"Three tech headlines.",when:{kind:"daily",time:"08:30",days:[1,2,3,4,5]}}},{timezone:"Europe/Istanbul"});
    const view=scheduleView(s.snapshot(),"Europe/Istanbul");
    assert.equal(view.jobs.length,2);
    const reminder=view.jobs.find(j=>j.kind==="reminder");
    assert.equal(reminder.when.kind,"once");
    assert.equal(reminder.when.at,Date.parse("2026-11-21T15:00:00Z"));
    // The phone opens the chat a reminder was set in from the reminder itself.
    assert.equal(reminder.sourceSessionId,"session-x");
    const task=view.jobs.find(j=>j.kind==="task");
    assert.deepEqual(task.when,{kind:"daily",hour:8,minute:30,days:[1,2,3,4,5],timezone:"Europe/Istanbul"});
    assert.equal(view.heartbeat.enabled,false);
    // Editing keeps one job, and delete removes it.
    await changeSchedule(s,MAIN,{action:"save",job:{id:task.id,name:"News",kind:"task",text:"Five headlines.",when:{kind:"every",minutes:120}}},{timezone:"Europe/Istanbul"});
    assert.equal(scheduleView(s.snapshot(),"UTC").jobs.find(j=>j.id===task.id).when.minutes,120);
    await changeSchedule(s,MAIN,{action:"delete",id:task.id},{timezone:"UTC"});
    assert.deepEqual(scheduleView(s.snapshot(),"UTC").jobs.map(j=>j.id),[reminder.id]);
  }finally{await s.dispose();await rm(root,{recursive:true,force:true});}
});

test("a birthday reminder returns every year", async()=>{
  const {s,root,runs,tick}=await store();
  try{
    await changeSchedule(s,MAIN,{action:"save",job:{name:"Birthday",kind:"reminder",text:"Say happy birthday.",when:{kind:"yearly",month:3,day:4,time:"09:00"}}},{timezone:"Europe/Istanbul"});
    const job=()=>scheduleView(s.snapshot(),"UTC").jobs[0];
    assert.equal(job().when.kind,"yearly");
    assert.equal(job().when.summary,"Every year on 4 March at 09:00");
    assert.equal(job().nextAt,Date.parse("2027-03-04T06:00:00Z"));
    await tick(Date.parse("2027-03-04T06:00:05Z"));
    assert.equal(runs.length,1);
    assert.equal(job().state,"active","it does not end after the first birthday");
    assert.equal(job().nextAt,Date.parse("2028-03-04T06:00:00Z"));
    // The saved file is read again when HUB starts.
    const again=new AutomationsStore(root,{now:()=>0,route:async()=>"openrouter/test",read:async()=>"",run:async()=>"done"});
    await again.initialize();assert.equal(again.snapshot().automations[0].trigger.kind,"date");await again.dispose();
    await assert.rejects(changeSchedule(s,MAIN,{action:"save",job:{name:"x",text:"y",when:{kind:"yearly",month:2,day:30,time:"09:00"}}},{timezone:"UTC"}),/Invalid yearly/);
    await assert.rejects(changeSchedule(s,MAIN,{action:"save",job:{name:"x",text:"y",when:{kind:"yearly",day:3,time:"09:00"}}},{timezone:"UTC"}),/month/);
  }finally{await s.dispose();await rm(root,{recursive:true,force:true});}
});

test("one save makes the reminders before a birthday and on the day", async t=>{
  const {s,root}=await store();t.after(()=>rm(root,{recursive:true,force:true}));
  await changeSchedule(s,MAIN,{action:"save",job:{name:"Ada's birthday",kind:"reminder",text:"Ada's birthday",when:{kind:"yearly",month:3,day:3,time:"09:00",daysBefore:[5,1,0]}}},{timezone:"Europe/Istanbul"});
  const jobs=scheduleView(s.snapshot(),"Europe/Istanbul").jobs;
  assert.deepEqual(jobs.map(j=>[j.when.month,j.when.day]).sort((a,b)=>a[0]*100+a[1]-b[0]*100-b[1]),[[2,26],[3,2],[3,3]]);
  assert.ok(jobs.every(j=>j.when.kind==="yearly"&&j.nextAt>0));
  await assert.rejects(changeSchedule(s,MAIN,{action:"save",job:{name:"x",text:"y",when:{kind:"yearly",month:3,day:3,time:"09:00",daysBefore:[-1]}}},{timezone:"UTC"}),/0 to 60/);
});

test("a chat can have a page watched", async t=>{
  const {s,root}=await store();t.after(()=>rm(root,{recursive:true,force:true}));
  await changeSchedule(s,MAIN,{action:"save",job:{name:"Tickets",kind:"task",text:"Tell me when tickets are on sale.",when:{kind:"watch",url:"https://example.com/tickets",rule:"contains",value:"Buy now",minutes:30}}},{timezone:"UTC"});
  const job=s.snapshot().automations[0];
  assert.deepEqual([job.trigger.kind,job.trigger.seconds,job.trigger.value],["watch",1800,"Buy now"]);
  assert.throws(()=>triggerOf({kind:"watch",url:"https://example.com",rule:"contains"},"UTC"),/when.value/);
});

test("dates hold in short months, leap years and around clock changes", ()=>{
  const next=(when,after,zone="UTC")=>new Date(nextOccurrence(triggerOf(when,zone),Date.parse(after))).toISOString();
  assert.equal(next({kind:"monthly",day:31,time:"08:00"},"2027-02-01T00:00:00Z"),"2027-02-28T08:00:00.000Z");
  assert.equal(next({kind:"monthly",day:31,time:"08:00"},"2027-02-28T08:00:00Z"),"2027-03-31T08:00:00.000Z");
  assert.equal(next({kind:"yearly",month:2,day:29,time:"08:00"},"2026-12-23T00:00:00Z"),"2027-02-28T08:00:00.000Z");
  assert.equal(next({kind:"yearly",month:2,day:29,time:"08:00"},"2027-12-23T00:00:00Z"),"2028-02-29T08:00:00.000Z");
  // Already the 1st of January in Auckland while UTC is still in December.
  assert.equal(next({kind:"yearly",month:1,day:1,time:"00:30"},"2026-12-31T11:00:00Z","Pacific/Auckland"),"2026-12-31T11:30:00.000Z");
  assert.equal(next({kind:"yearly",month:7,day:1,time:"09:00"},"2026-12-23T00:00:00Z","Europe/Berlin"),"2027-07-01T07:00:00.000Z");
});

test("the heartbeat needs a checklist, and an empty one turns it off", async()=>{
  const {s,root}=await store();
  try{
    await assert.rejects(changeSchedule(s,MAIN,{action:"heartbeat",heartbeat:{enabled:true,checklist:""}},{timezone:"UTC"}),/at least one thing/);
    await assert.rejects(changeSchedule(s,MAIN,{action:"heartbeat",heartbeat:{enabled:true,everyMinutes:10,checklist:"x"}},{timezone:"UTC"}),/30 to 1440/);
    await changeSchedule(s,MAIN,{action:"heartbeat",heartbeat:{enabled:true,everyMinutes:60,start:"08:00",end:"23:00",checklist:"Planner items due today"}},{timezone:"Europe/Istanbul"});
    let view=scheduleView(s.snapshot(),"UTC");
    assert.equal(view.heartbeat.enabled,true);
    assert.equal(view.heartbeat.everyMinutes,60);
    assert.equal(view.heartbeat.start,"08:00");
    assert.equal(view.jobs.length,0,"the heartbeat is not listed as a job");
    await changeSchedule(s,MAIN,{action:"heartbeat",heartbeat:{enabled:false}},{timezone:"UTC"});
    view=scheduleView(s.snapshot(),"UTC");
    assert.equal(view.heartbeat.enabled,false);
    assert.equal(view.heartbeat.checklist,"Planner items due today");
    await changeSchedule(s,MAIN,{action:"heartbeat",heartbeat:{enabled:true}},{timezone:"UTC"});
    assert.equal(scheduleView(s.snapshot(),"UTC").heartbeat.enabled,true);
    assert.equal(s.snapshot().automations.filter(j=>j.kind==="heartbeat").length,1,"one heartbeat, never two");
  }finally{await s.dispose();await rm(root,{recursive:true,force:true});}
});

test("outside active hours a heartbeat is skipped without running", async()=>{
  const {s,root,runs,tick,set}=await store();
  try{
    set(Date.parse("2026-11-21T22:30:00Z"));// 01:30 in Istanbul
    await changeSchedule(s,MAIN,{action:"heartbeat",heartbeat:{enabled:true,everyMinutes:30,start:"08:00",end:"23:00",checklist:"Mail"}},{timezone:"Europe/Istanbul"});
    await tick(Date.parse("2026-11-21T23:00:10Z"));
    assert.equal(runs.length,0);
    const beat=s.snapshot().automations.find(j=>j.kind==="heartbeat");
    assert.ok(withinActiveHours(beat.activeHours,beat.nextAt),"the next check is inside the active hours");
    await tick(beat.nextAt+1000);
    assert.equal(runs.length,1);
  }finally{await s.dispose();await rm(root,{recursive:true,force:true});}
});

test("active hours work across midnight", ()=>{
  const night={start:22*60,end:7*60,timezone:"UTC"};
  assert.equal(withinActiveHours(night,Date.parse("2026-11-21T23:00:00Z")),true);
  assert.equal(withinActiveHours(night,Date.parse("2026-11-21T06:59:00Z")),true);
  assert.equal(withinActiveHours(night,Date.parse("2026-11-21T12:00:00Z")),false);
});

test("times are parsed the way a chat writes them", ()=>{
  assert.deepEqual(triggerOf({kind:"every",minutes:90},"UTC"),{kind:"interval",seconds:5400});
  assert.throws(()=>triggerOf({kind:"every",minutes:2},"UTC"),/5 minutes/);
  assert.throws(()=>triggerOf({kind:"once",at:"tomorrow"},"UTC"),/ISO/);
  assert.deepEqual(triggerOf({kind:"daily",time:"7:05"},"Europe/Istanbul"),{kind:"calendar",hour:7,minute:5,days:[0,1,2,3,4,5,6],timezone:"Europe/Istanbul"});
});

test("a check with nothing to report stays silent", ()=>{
  assert.equal(isQuietResult("NO_REPLY"),true);
  assert.equal(isQuietResult(" HEARTBEAT_OK. "),true);
  assert.equal(isQuietResult("Checked the planner. NO_REPLY"),true);
  assert.equal(isQuietResult("Your exam form is due today at 17:00."),false);
  assert.equal(isQuietResult("NO_REPLY "+"x".repeat(400)),false);
});

test("assistant identity follows the current name setting without renaming HUB", ()=>{
  for(const name of ["Vera","Nova","Mete's assistant"]){
    const text=assistantIdentity(name);
    assert.ok(text.startsWith(`You are ${name},`));
    assert.match(text,/HUB is the name of the whole system: the app, host PC and supporting services/);
    assert.ok(text.includes(`current setting, ${name}`));
    assert.match(text,/follow future user renames/);
    if(name!=="Vera")assert.doesNotMatch(text,/Vera/);
  }
});

test("chat prompts lose contradictions and tools the chat does not have", ()=>{
  const hidden=new Set(["web_search","minke_web_search","browser_open","create_goal","subagent","hub_character_abc123","workflow"]);
  const text=["You are an AI agent powered by DeepSeek Harness.",
    "The DeepSeek Harness implementation checkout is at C:\\HUB\\host\\. The checkout location and current working directory are separate values.",
    "You are interacting with the user through the DeepSeek Harness Web GUI at http://127.0.0.1:5000. When the user refers to \"this app\" they mean this GUI.",
    "You are a coding agent powered by the opus model. Your working directory is C:\\Users\\Mete\\.dsh.",
    "Agent Browser capabilities are staged. Use browser_open for a new page.",
    "Use the native web_search and web_fetch tools first.",
    "Use the web_search tool to discover current information.",
    "Use the web_fetch tool to retrieve the content of a URL.",
    "Use subagent in the background by default.",
    "Use hub_character_abc123 in the background by default.",
    "Use goal tools for one long-running completion objective.",
    "Use the workflow tool ONLY when the user explicitly asks."].join("\n\n");
  const out=tidyPrompt(text,hidden,"C:\\Minke\\hub");
  assert.match(out,/source code is the git repository at C:\\Minke\\hub: make and commit changes/);
  assert.match(out,/installed copy at C:\\HUB\\host\\ is read-only: never edit it/);
  assert.match(tidyPrompt(text,hidden,null),/ask the user where its source repository is/);
  assert.doesNotMatch(out,/AI agent powered|coding agent|this GUI|browser_open|subagent|hub_character_abc123|goal tools|workflow tool|Use the web_search tool/);
  assert.match(out,/HUB iPhone app/);
  assert.match(out,/Working directory: C:\\Users\\Mete\\\.dsh\./);
  assert.doesNotMatch(out,/Use the native web_search/);
  assert.match(WEB_SEARCH_GUIDE,/call hub_web_research first/);
  assert.match(WEB_SEARCH_GUIDE,/For a quick single lookup use hub_web_search and web_fetch/);
  assert.match(WEB_SEARCH_GUIDE,/only when the user is watching the PC screen, or regular web_fetch has failed/);
  assert.doesNotMatch(WEB_SEARCH_GUIDE,/When available, use camofox|For substantial research use hub_research/);
  assert.match(WEB_SEARCH_GUIDE,/Research is normally done directly in this conversation with its selected model/);
  assert.match(out,/Use the web_fetch tool/);
  for(const name of ["ask_user_question","hub_switch_character","web_search","browser_click","mcp__windows__Shell","hub_character_77c0fa08500040029595132ccc612a4a","hub_automation_manage"])assert.equal(hiddenInChat(name),true,name);
  for(const name of ["hub_delegate","camofox_search","web_fetch","hub_schedule","hub_planner","pwsh","hub_request_share"])assert.equal(hiddenInChat(name),false,name);
});
