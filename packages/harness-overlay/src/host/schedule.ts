import {AUTOMATION_MODELS,TASK_STEPS,defaultAutomation,type AutomationModel,type AutomationRoute,type AutomationStop,type AutomationSwitch,type AutomationTrigger,type HubAutomation} from "../automation-contract.ts";
import type {HubMode} from "../character-contract.ts";
import {plainFailure} from "./job-failure.ts";

/** The simple face of HUB's automation engine, modelled on OpenClaw: a few
 * scheduled jobs (a reminder sent at a time, or a task HUB runs) and one
 * heartbeat that checks a short checklist and stays silent unless something
 * needs the user. Watches, events and goal links stay in the engine; they are
 * listed here read-only. */
export type ScheduleWhen=
  |{kind:"once";at:number}
  |{kind:"every";minutes:number}
  |{kind:"daily";hour:number;minute:number;days:number[];timezone:string}
  /** `summary` is what an older phone app shows for a repeat it does not know. */
  |{kind:"yearly"|"monthly";month?:number;day:number;hour:number;minute:number;timezone:string;summary:string}
  |{kind:"other";summary:string};
export interface ScheduleRun {at:number;status:string;text?:string;
  /** It looked and had nothing to tell. */
  quiet?:boolean;
  /** It went on with the second model of its mode. */
  switched?:AutomationSwitch}
/** What a task runs on: HUB's quick model, one of the user's modes, or one model. */
export interface ScheduleRunner {kind:"automatic"|"mode"|"model";modeId?:string;title?:string;icon?:string;route?:AutomationRoute}
/** A page HUB looks at without a model, until something there changes. */
export interface ScheduleWatch {url:string;minutes:number;rule:string;value?:string}
export interface ScheduleJob {id:string;name:string;kind:"task"|"reminder";text:string;when:ScheduleWhen;enabled:boolean;state:string;status:string;nextAt?:number;last?:ScheduleRun;error?:string;sessionId?:string;
  /** For a reminder: the chat it was set in, so the phone can open it from the reminder. */
  sourceSessionId?:string;
  /** For a task: the chat it was asked for in, so a project can show its own. */
  askedIn?:string;
  /** For a task: the user's choice, and the model it runs on now. */
  model?:AutomationModel;runsOn?:string;runner?:ScheduleRunner;
  /** Belongs under Watching: it looks for something and is silent until then. */
  /** Programs on the PC it runs, each with the user's answer. */
  scripts?:HubAutomation["scripts"];
  watching?:boolean;watch?:ScheduleWatch;checkedAt?:number;tellWhen?:string;stop?:AutomationStop}
export interface ScheduleHeartbeat {id?:string;scripts?:HubAutomation["scripts"];model?:AutomationModel;runsOn?:string;runner?:ScheduleRunner;enabled:boolean;everyMinutes:number;start:string;end:string;timezone:string;checklist:string;nextAt?:number;last?:ScheduleRun;error?:string}
/** `settings`: this HUB can change one setting of a job at a time. */
export interface ScheduleView {revision:number;settings:true;heartbeat:ScheduleHeartbeat;jobs:ScheduleJob[]}
export interface RunnerInfo {model:string;route?:AutomationRoute;modeId?:string;title?:string;icon?:string}
interface Store {snapshot():{revision:number;automations:HubAutomation[]};change(command:any):Promise<{revision:number;automations:HubAutomation[]}>}

const MANAGED=["id","revision","state","status","createdAt","updatedAt","nextAt","lastCheckAt","lastValue","lastMatch","pendingEvent","lastError","runs","failures","alertedAt","scripts","seen","lastText"];
const MONTHS=["January","February","March","April","May","June","July","August","September","October","November","December"];
const hhmm=(m:number)=>String(Math.floor(m/60)).padStart(2,"0")+":"+String(m%60).padStart(2,"0");
function minutes(text:string){
  const m=/^(\d{1,2}):(\d{2})$/.exec(text.trim());
  if(!m||Number(m[1])>23||Number(m[2])>59)throw Error("Times are HH:MM, for example 08:30");
  return Number(m[1])*60+Number(m[2]);
}
function whenOf(t:AutomationTrigger):ScheduleWhen{
  if(t.kind==="once")return {kind:"once",at:t.at};
  if(t.kind==="interval")return {kind:"every",minutes:Math.round(t.seconds/60)};
  if(t.kind==="calendar")return {kind:"daily",hour:t.hour,minute:t.minute,days:t.days,timezone:t.timezone};
  if(t.kind==="date"){
    const {month,day,hour,minute,timezone}=t,time=" at "+hhmm(hour*60+minute);
    return month===undefined?{kind:"monthly",day,hour,minute,timezone,summary:"Every month on day "+day+time}
      :{kind:"yearly",month,day,hour,minute,timezone,summary:"Every year on "+day+" "+MONTHS[month-1]+time};
  }
  if(t.kind==="watch")return {kind:"other",summary:"When "+t.url+" changes"};
  return {kind:"other",summary:"On "+t.event};
}
export function triggerOf(when:any,timezone:string):AutomationTrigger{
  if(when?.kind==="once"){
    const at=typeof when.at==="string"?Date.parse(when.at):Number(when.at);
    if(!Number.isSafeInteger(at)||at<=0)throw Error("when.at must be an ISO date and time with its UTC offset, for example 2026-11-21T09:00:00+03:00");
    return {kind:"once",at};
  }
  if(when?.kind==="every"){
    const m=Math.round(Number(when.minutes));
    if(!(m>=5&&m<=525600))throw Error("Repeat every 5 minutes or more");
    return {kind:"interval",seconds:m*60};
  }
  if(when?.kind==="daily"){
    const time=typeof when.time==="string"?minutes(when.time):Number(when.hour)*60+Number(when.minute);
    if(!Number.isInteger(time)||time<0||time>=1440)throw Error("Give the time as HH:MM");
    const days=Array.isArray(when.days)&&when.days.length?[...new Set(when.days.map(Number))].sort():[0,1,2,3,4,5,6];
    return {kind:"calendar",hour:Math.floor(time/60),minute:time%60,days:days as number[],timezone:typeof when.timezone==="string"&&when.timezone?when.timezone:timezone};
  }
  if(when?.kind==="yearly"||when?.kind==="monthly"){
    const yearly=when.kind==="yearly",time=typeof when.time==="string"?minutes(when.time):Number(when.hour)*60+Number(when.minute);
    if(!Number.isInteger(time)||time<0||time>=1440)throw Error("Give the time as HH:MM");
    const day=Number(when.day),month=Number(when.month);
    if(!Number.isInteger(day)||day<1||day>31||yearly&&(!Number.isInteger(month)||month<1||month>12))throw Error(yearly?"A yearly job needs month (1-12) and day":"A monthly job needs day (1-31)");
    return {kind:"date",...(yearly?{month}:{}),day,hour:Math.floor(time/60),minute:time%60,timezone:typeof when.timezone==="string"&&when.timezone?when.timezone:timezone};
  }
  if(when?.kind==="watch"){
    const every=Math.round(Number(when.minutes??60)),rule=when.rule??"changed";
    if(!(every>=5&&every<=10080))throw Error("Look at the page every 5 minutes or less often");
    if(!["changed","contains","not-contains","above","below"].includes(rule))throw Error("when.rule is changed, contains, not-contains, above or below");
    if(rule!=="changed"&&(when.value===undefined||String(when.value)===""))throw Error("Give when.value: the words or the number to look for");
    return {kind:"watch",url:String(when.url??""),seconds:every*60,rule,...(rule==="changed"?{}:{value:String(when.value)}),...(when.jsonPath?{jsonPath:String(when.jsonPath)}:{})};
  }
  throw Error("when.kind is once, every, daily, monthly, yearly or watch");
}
/** Month and day some days before a yearly date. */
function daysBefore(month:number,day:number,count:number){
  const date=new Date(Date.UTC(2027,month-1,day-count));return {month:date.getUTCMonth()+1,day:date.getUTCDate()};
}
function last(job:HubAutomation):ScheduleRun|undefined{
  const run=job.runs.at(-1);
  return run?{at:run.finishedAt??run.at,status:run.status,text:(run.result??plainFailure(run.error))?.slice(0,600),...(run.quiet?{quiet:true}:{}),...(run.switched?{switched:run.switched}:{})}:undefined;
}
/** The last runs of one job, newest first: what ran, what it did, why it failed. */
export interface ScheduleHistoryRun {id:string;at:number;seconds?:number;status:string;text?:string;error?:string;quiet?:boolean;steps?:number;did?:string[];sessionId?:string}
export function scheduleHistory(automations:readonly HubAutomation[],id:string):ScheduleHistoryRun[]{
  const job=automations.find(j=>j.id===id);if(!job)throw Error("That job no longer exists");
  return job.runs.slice(-30).reverse().map(r=>({id:r.id,at:r.at,status:r.status,...(r.finishedAt?{seconds:Math.max(0,Math.round((r.finishedAt-r.at)/1000))}:{}),
    ...(r.result?{text:r.result.slice(0,600)}:{}),...(r.error?{error:plainFailure(r.error).slice(0,600)}:{}),...(r.quiet?{quiet:true}:{}),...(r.steps?{steps:r.steps}:{}),...(r.did?.length?{did:r.did}:{}),...(job.kind==="reminder"?{}:{sessionId:r.sessionId})}));
}
/** Something HUB looks at again and again, as opposed to work at set times. */
export function isWatching(job:HubAutomation){
  if(job.kind==="reminder"||job.kind==="heartbeat")return false;
  if(job.watching!==undefined)return job.watching;
  if(job.trigger.kind==="watch"||job.trigger.kind==="interval"||job.tellWhen||job.stop?.told)return true;
  const done=job.runs.filter(r=>r.status==="completed"),quiet=done.filter(r=>r.quiet||r.result==="Nothing needed your attention.");
  return done.length>1&&quiet.length*2>=done.length;
}
function strip(value:any){const copy={...value};for(const key of MANAGED)delete copy[key];return copy;}
/** Automatic is the light model; a mode is its character; one model keeps the main instructions. */
function runnerChoice(value:any,mainId:string,modes?:()=>HubMode[]):{characterId:string;model:AutomationModel;route:AutomationRoute|undefined}{
  if(value?.kind==="automatic")return {characterId:mainId,model:"light",route:undefined};
  if(value?.kind==="mode"){
    const wanted=String(value.modeId??value.title??"").trim().toLowerCase(),mode=modes?.().find(m=>m.id===value.modeId||m.title.trim().toLowerCase()===wanted);
    if(!mode)throw Error(`No such mode. The modes are: ${(modes?.()??[]).map(m=>m.title).join(", ")}`);
    return {characterId:mode.id,model:"main",route:undefined};
  }
  if(value?.kind==="model"&&value.route)return {characterId:mainId,model:"main",route:value.route};
  throw Error("Choose automatic, a mode or a model");
}
function stopChoice(value:any):AutomationStop|undefined{
  if(value===null||value===undefined)return;
  const at=value.at===undefined||value.at===null?undefined:typeof value.at==="string"?Date.parse(value.at):Number(value.at);
  if(at!==undefined&&(!Number.isSafeInteger(at)||at<=0))throw Error("stop.at must be an ISO date and time with its UTC offset");
  return value.told||at?{...(value.told?{told:true}:{}),...(at?{at}:{})}:undefined;
}
function modelChoice(value:unknown,saved:HubAutomation|undefined):{model?:AutomationModel}{
  if(value===undefined||value===null)return saved?{}:{model:"light"};
  if(!AUTOMATION_MODELS.includes(value as AutomationModel))throw Error("model is light (watches and simple checks) or main (work that needs real judgement)");
  return {model:value as AutomationModel};
}
const heartbeatOf=(automations:HubAutomation[])=>automations.find(j=>j.kind==="heartbeat"&&j.state!=="cancelled");

export function scheduleView(snapshot:{revision:number;automations:HubAutomation[]},timezone:string,now=Date.now(),runnerOf?:(characterId:string,model?:AutomationModel,own?:AutomationRoute)=>RunnerInfo|string|undefined):ScheduleView{
  const model=(j:HubAutomation)=>{
    const found=runnerOf?.(j.characterId,j.model,j.route),info=typeof found==="string"?{model:found}:found;
    const kind=j.route?"model" as const:j.model==="light"?"automatic" as const:"mode" as const,mode:RunnerInfo|undefined=kind==="mode"?info:undefined;
    return {model:j.model??"main" as const,...(info?{runsOn:info.model}:{}),
      runner:{kind,...(mode?.modeId?{modeId:mode.modeId}:{}),...(mode?.title?{title:mode.title}:{}),...(mode?.icon?{icon:mode.icon}:{}),...((info as RunnerInfo|undefined)?.route?{route:(info as RunnerInfo).route}:{})}};
  };
  const extra=(j:HubAutomation)=>({...(isWatching(j)?{watching:true}:{}),
    ...(j.trigger.kind==="watch"?{watch:{url:j.trigger.url,minutes:Math.round(j.trigger.seconds/60),rule:j.trigger.rule,...(j.trigger.value!==undefined?{value:j.trigger.value}:{})}}:{}),
    ...(j.lastCheckAt?{checkedAt:j.lastCheckAt}:{}),...(j.tellWhen?{tellWhen:j.tellWhen}:{}),...(j.stop?{stop:j.stop}:{}),...(j.scripts?.length?{scripts:j.scripts}:{})});
  const beat=heartbeatOf(snapshot.automations);
  const heartbeat:ScheduleHeartbeat=beat
    ?{id:beat.id,...(beat.scripts?.length?{scripts:beat.scripts}:{}),enabled:beat.state==="active",everyMinutes:Math.round((beat.trigger as {seconds:number}).seconds/60),start:hhmm(beat.activeHours?.start??480),end:hhmm(beat.activeHours?.end??1380),
      timezone:beat.activeHours?.timezone??timezone,checklist:beat.prompt,nextAt:beat.state==="active"?beat.nextAt:undefined,last:last(beat),error:plainFailure(beat.lastError),...model(beat)}
    :{enabled:false,everyMinutes:30,start:"08:00",end:"23:00",timezone,checklist:""};
  const jobs=snapshot.automations
    .filter(j=>j.kind!=="heartbeat"&&j.state!=="cancelled"&&!j.goalId&&!(j.state==="completed"&&now-j.updatedAt>3*86400000))
    .map(j=>({id:j.id,name:j.title,kind:j.kind==="reminder"?"reminder" as const:"task" as const,text:j.prompt,when:whenOf(j.trigger),
      enabled:j.state==="active",state:j.state,status:j.status,nextAt:j.state==="active"?j.nextAt:undefined,last:last(j),error:plainFailure(j.lastError),
      sessionId:j.kind==="reminder"?undefined:j.runs.at(-1)?.sessionId,
      ...(j.kind==="reminder"?{}:{...model(j),...extra(j),...(j.sourceSessionId?{askedIn:j.sourceSessionId}:{})}),
      ...(j.kind==="reminder"&&j.sourceSessionId?{sourceSessionId:j.sourceSessionId}:{})}))
    .sort((a,b)=>(a.nextAt??Number.MAX_SAFE_INTEGER)-(b.nextAt??Number.MAX_SAFE_INTEGER));
  return {revision:snapshot.revision,settings:true,heartbeat,jobs};
}

/** One simple command against the engine. Store revisions are handled here,
 * so a phone or a chat never has to carry them. */
export async function changeSchedule(store:Store,mainId:string,command:any,options:{timezone:string;sourceSessionId?:string;modes?:()=>HubMode[]}):Promise<{revision:number;automations:HubAutomation[]}>{
  const state=store.snapshot(),revision=state.revision;
  const find=(id:unknown)=>state.automations.find(j=>j.id===id&&j.kind!=="heartbeat"&&j.state!=="cancelled");
  if(command?.action==="save"){
    const input=command.job??{},kind=input.kind==="reminder"?"reminder":"task";
    const name=String(input.name??"").trim(),text=String(input.text??"").trim();
    if(!name||!text)throw Error(kind==="reminder"?"A reminder needs a name and the text to send":"A job needs a name and what HUB should do");
    // "Remind me 5 days before, the day before and on the day": one yearly job each.
    if(!input.id&&input.when?.kind==="yearly"&&Array.isArray(input.when.daysBefore)&&input.when.daysBefore.length){
      const counts=[...new Set<number>(input.when.daysBefore.map(Number))].sort((a,b)=>b-a),{daysBefore:_days,...when}=input.when;
      if(counts.length>5||counts.some(n=>!Number.isInteger(n)||n<0||n>60))throw Error("daysBefore holds up to five whole numbers from 0 to 60");
      triggerOf(when,options.timezone);let snapshot:any;
      for(const n of counts){
        const note=n===0?"today":n===1?"tomorrow":`in ${n} days`;
        snapshot=await changeSchedule(store,mainId,{action:"save",job:{...input,name:`${name} (${note})`.slice(0,160),text:n===0?text:`${text} (${note})`,when:{...when,...daysBefore(Number(when.month),Number(when.day),n)}}},options);
      }
      return snapshot;
    }
    const existing=input.id?find(input.id):undefined;
    if(input.id&&!existing)throw Error("That job no longer exists; list the jobs first");
    if(existing&&(existing.status==="running"||existing.status==="checking"))throw Error("This job is running now; try again when it finishes");
    const base=existing??{...defaultAutomation,dailyMaxRuns:24,dailyBudget:.5};
    // A chat names a mode by its title; the plain words light and main end a choice of one model.
    const choice=input.mode?runnerChoice({kind:"mode",title:input.mode},mainId,options.modes):input.runner?runnerChoice(input.runner,mainId,options.modes)
      :input.model!==undefined&&input.model!==null?{characterId:mainId,...modelChoice(input.model,undefined),route:undefined}:undefined;
    const automation={...strip(base),title:name.slice(0,160),prompt:text.slice(0,12000),characterId:existing?.characterId??mainId,
      trigger:triggerOf(input.when,options.timezone),kind,tools:kind==="reminder"?base.tools:[...new Set([...base.tools,"hub_home_tiles"])],maxSteps:kind==="reminder"?1:existing?.kind==="reminder"?TASK_STEPS:base.maxSteps,
      ...(kind==="reminder"?{model:undefined,route:undefined,tellWhen:undefined,stop:undefined,watching:undefined}:{
        ...(choice??modelChoice(undefined,existing?.kind==="reminder"?undefined:existing)),
        ...(input.tellWhen!==undefined?{tellWhen:String(input.tellWhen??"").trim().slice(0,1000)||undefined}:{}),
        ...(input.stop!==undefined?{stop:stopChoice(input.stop)}:{}),...(typeof input.watching==="boolean"?{watching:input.watching}:{})}),
      notification:"pwa",sourceSessionId:existing?.sourceSessionId??options.sourceSessionId};
    return store.change({action:"save",id:existing?.id,revision,automation});
  }
  // One setting of a job, from its page in the app. Everything else stays.
  if(command?.action==="set"){
    const job=find(command.id),set=command.set??{};if(!job)throw Error("That job no longer exists; list the jobs first");
    if(job.status==="running"||job.status==="checking")throw Error("This job is running now; try again when it finishes");
    const next:any=strip(job),reminder=job.kind==="reminder";
    if(set.name!==undefined){next.title=String(set.name).trim().slice(0,160);if(!next.title)throw Error("Give it a name");}
    if(set.text!==undefined){next.prompt=String(set.text).trim().slice(0,12000);if(!next.prompt)throw Error(reminder?"A reminder needs a text":"Say what HUB should do");}
    if(!reminder){
      if(set.runner!==undefined)Object.assign(next,runnerChoice(set.runner,mainId,options.modes));
      if(set.tellWhen!==undefined)next.tellWhen=String(set.tellWhen??"").trim().slice(0,1000)||undefined;
      if(set.stop!==undefined)next.stop=stopChoice(set.stop);
    }
    if(set.when!==undefined)next.trigger=triggerOf(set.when,options.timezone);
    if(set.minutes!==undefined){
      const minutes=Math.round(Number(set.minutes));
      if(!["interval","watch"].includes(job.trigger.kind))throw Error("This job does not run every so often");
      if(!(minutes>=5&&minutes<=10080))throw Error("Check every 5 minutes or less often");
      next.trigger={...job.trigger,seconds:minutes*60};
    }
    if(set.watch!==undefined){
      if(job.trigger.kind!=="watch")throw Error("This job does not look at one page");
      const {value:_old,...trigger}=job.trigger,rule=set.watch.rule;
      next.trigger={...trigger,...next.trigger.seconds?{seconds:next.trigger.seconds}:{},rule,...(rule==="changed"?{}:{value:String(set.watch.value??"")})};
    }
    return store.change({action:"save",id:job.id,revision,automation:next});
  }
  // Only the phone sends this; the chat tool refuses it.
  if(command?.action==="script")return store.change({action:"script",id:String(command.id??""),path:String(command.path??""),approve:command.approve===true,revision});
  if(["pause","resume","delete","run-once"].includes(command?.action)){
    const job=find(command.id);if(!job)throw Error("That job no longer exists; list the jobs first");
    if(command.action==="resume"&&job.state==="completed"&&job.trigger.kind==="once"&&(job.nextAt??0)<Date.now())throw Error("This one-time job already ran; change its time to use it again");
    return store.change({action:command.action,id:job.id,revision});
  }
  if(command?.action==="heartbeat"){
    const h=command.heartbeat??{},beat=heartbeatOf(state.automations);
    const every=Math.round(Number(h.everyMinutes??(beat?(beat.trigger as {seconds:number}).seconds/60:30)));
    if(!(every>=30&&every<=1440))throw Error("The heartbeat runs every 30 to 1440 minutes");
    const checklist=String(h.checklist??beat?.prompt??"").trim().slice(0,4000);
    const enabled=h.enabled===undefined?beat?.state==="active":h.enabled===true;
    if(enabled&&!checklist)throw Error("Add at least one thing to check before turning the heartbeat on");
    if(!checklist){
      // Nothing to check: no model call is ever made; just make sure it is off.
      if(beat?.state==="active")return store.change({action:"pause",id:beat.id,revision});
      return store.snapshot();
    }
    const hours={start:minutes(String(h.start??hhmm(beat?.activeHours?.start??480))),end:minutes(String(h.end??hhmm(beat?.activeHours?.end??1380))),
      timezone:String(h.timezone??beat?.activeHours?.timezone??options.timezone)};
    const base=beat??{...defaultAutomation,dailyMaxRuns:48,dailyBudget:1,missed:"skip" as const};
    const automation={...strip(base),title:"Heartbeat",prompt:checklist,characterId:beat?.characterId??mainId,trigger:{kind:"interval",seconds:every*60},
      ...modelChoice(h.model,beat),kind:"heartbeat",activeHours:hours,missed:"skip",notification:"pwa"};
    if(beat&&(beat.status==="running"||beat.status==="checking"))throw Error("The heartbeat is checking right now; try again in a moment");
    let snap=await store.change({action:"save",id:beat?.id,revision,automation});
    const saved=heartbeatOf(snap.automations);
    if(saved&&enabled&&saved.state!=="active")snap=await store.change({action:"resume",id:saved.id,revision:snap.revision});
    if(saved&&!enabled&&saved.state==="active")snap=await store.change({action:"pause",id:saved.id,revision:snap.revision});
    return snap;
  }
  throw Error("Unknown action: use list, save, pause, resume, delete, run or heartbeat");
}

export const SCHEDULE_TOOL_DESCRIPTION="Scheduled jobs and the heartbeat (like cron), for things that must happen or notify the user at a time. "+
  "kind reminder: at the time the text goes to the user's phone as a notification, with no AI run; use it for \"remind me…\". "+
  "kind task: at the time HUB runs the text as an instruction in a fresh background session with read-only web and Knowledge tools, and with the programs on this PC that the text names, and notifies the user only if something needs them. "+
  "when: {kind:\"once\",at:\"2026-11-21T09:00:00+03:00\"} (always include the user's UTC offset), {kind:\"every\",minutes:120}, {kind:\"daily\",time:\"08:30\",days:[1,2,3,4,5]} (0 is Sunday; omit days for every day), {kind:\"monthly\",day:1,time:\"09:00\"} {kind:\"yearly\",month:3,day:4,time:\"09:00\"} or, for a task, {kind:\"watch\",url:\"https://…\",rule:\"changed\",minutes:60} to act when a public page changes (rule contains, not-contains, above or below needs value). "+
  "Use yearly for birthdays and other dates that return each year, never once; daysBefore:[5,1,0] makes the reminders 5 days before, the day before and on the day in one save. "+
  "A task or the heartbeat runs on model light, a quick cheaper model, unless you set model main: keep light for watches, price or news checks and everything that only looks something up, and use main only when the job needs real judgement or good writing. The list shows the model in runsOn. "+
  "The user can also have a task run on one of their modes: set mode to its title, only when they ask for it. "+
  "For something to look out for (a price, an answer, a change), set watching true, tellWhen to what is worth a message in the user's words, and stop {told:true} when one message is enough or stop {at:\"2026-12-01T00:00:00+03:00\"} when it ends on a day; without stop it goes on. "+
  "Write the task so that a model without this chat can do it: the pages to read, what counts as new, what is already known. Do not put a step limit in it. It remembers by itself what it saw and told before. It gets no shell: to run a script, write its full path (.ps1, .cmd, .bat or .py) in the text; the user says yes to each once on their iPhone. "+
  "A new task is tried out at once and save answers with the result: only then say that it is set up, and only when the result is good; if it failed, fix it with its id and try again with run. Then tell the user in one line what it will report and what it will stay silent about, and put the important steps on the way to what they wait for (an announcement, a date, a delay) in tellWhen too. "+
  "The heartbeat is one periodic check, every 30 or more minutes within active hours, of a short checklist; it stays silent unless something needs the user. Change it only when the user asks. "+
  "Actions: list; save (job: name, kind, text, when, model, mode, watching, tellWhen, stop; include id to edit); pause, resume, delete or run (now) with id; heartbeat (heartbeat: enabled, everyMinutes, start, end as HH:MM, checklist, model). "+
  "Personal to-dos and calendar entries belong in hub_planner instead; a planner entry does not notify by itself, so add a reminder job when the user wants to be told at a time.";
