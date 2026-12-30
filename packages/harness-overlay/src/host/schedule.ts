import {AUTOMATION_MODELS,TASK_STEPS,defaultAutomation,type AutomationModel,type AutomationTrigger,type HubAutomation} from "../automation-contract.ts";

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
export interface ScheduleRun {at:number;status:string;text?:string}
export interface ScheduleJob {id:string;name:string;kind:"task"|"reminder";text:string;when:ScheduleWhen;enabled:boolean;state:string;status:string;nextAt?:number;last?:ScheduleRun;error?:string;sessionId?:string;
  /** For a reminder: the chat it was set in, so the phone can open it from the reminder. */
  sourceSessionId?:string;
  /** For a task: the user's choice, and the model it runs on now. */
  model?:AutomationModel;runsOn?:string}
export interface ScheduleHeartbeat {model?:AutomationModel;runsOn?:string;enabled:boolean;everyMinutes:number;start:string;end:string;timezone:string;checklist:string;nextAt?:number;last?:ScheduleRun;error?:string}
export interface ScheduleView {revision:number;heartbeat:ScheduleHeartbeat;jobs:ScheduleJob[]}
interface Store {snapshot():{revision:number;automations:HubAutomation[]};change(command:any):Promise<{revision:number;automations:HubAutomation[]}>}

const MANAGED=["id","revision","state","status","createdAt","updatedAt","nextAt","lastCheckAt","lastValue","lastMatch","pendingEvent","lastError","runs","failures","alertedAt"];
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
  return run?{at:run.finishedAt??run.at,status:run.status,text:(run.result??run.error)?.slice(0,600)}:undefined;
}
function strip(value:any){const copy={...value};for(const key of MANAGED)delete copy[key];return copy;}
function modelChoice(value:unknown,saved:HubAutomation|undefined):{model?:AutomationModel}{
  if(value===undefined||value===null)return saved?{}:{model:"light"};
  if(!AUTOMATION_MODELS.includes(value as AutomationModel))throw Error("model is light (watches and simple checks) or main (work that needs real judgement)");
  return {model:value as AutomationModel};
}
const heartbeatOf=(automations:HubAutomation[])=>automations.find(j=>j.kind==="heartbeat"&&j.state!=="cancelled");

export function scheduleView(snapshot:{revision:number;automations:HubAutomation[]},timezone:string,now=Date.now(),modelOf?:(characterId:string,model?:AutomationModel)=>string|undefined):ScheduleView{
  const model=(j:HubAutomation)=>{const runsOn=modelOf?.(j.characterId,j.model);return {model:j.model??"main" as const,...(runsOn?{runsOn}:{})};};
  const beat=heartbeatOf(snapshot.automations);
  const heartbeat:ScheduleHeartbeat=beat
    ?{enabled:beat.state==="active",everyMinutes:Math.round((beat.trigger as {seconds:number}).seconds/60),start:hhmm(beat.activeHours?.start??480),end:hhmm(beat.activeHours?.end??1380),
      timezone:beat.activeHours?.timezone??timezone,checklist:beat.prompt,nextAt:beat.state==="active"?beat.nextAt:undefined,last:last(beat),error:beat.lastError,...model(beat)}
    :{enabled:false,everyMinutes:30,start:"08:00",end:"23:00",timezone,checklist:""};
  const jobs=snapshot.automations
    .filter(j=>j.kind!=="heartbeat"&&j.state!=="cancelled"&&!j.goalId&&!(j.state==="completed"&&now-j.updatedAt>3*86400000))
    .map(j=>({id:j.id,name:j.title,kind:j.kind==="reminder"?"reminder" as const:"task" as const,text:j.prompt,when:whenOf(j.trigger),
      enabled:j.state==="active",state:j.state,status:j.status,nextAt:j.state==="active"?j.nextAt:undefined,last:last(j),error:j.lastError,
      sessionId:j.kind==="reminder"?undefined:j.runs.at(-1)?.sessionId,
      ...(j.kind==="reminder"?{}:model(j)),
      ...(j.kind==="reminder"&&j.sourceSessionId?{sourceSessionId:j.sourceSessionId}:{})}))
    .sort((a,b)=>(a.nextAt??Number.MAX_SAFE_INTEGER)-(b.nextAt??Number.MAX_SAFE_INTEGER));
  return {revision:snapshot.revision,heartbeat,jobs};
}

/** One simple command against the engine. Store revisions are handled here,
 * so a phone or a chat never has to carry them. */
export async function changeSchedule(store:Store,mainId:string,command:any,options:{timezone:string;sourceSessionId?:string}){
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
    const automation={...strip(base),title:name.slice(0,160),prompt:text.slice(0,12000),characterId:existing?.characterId??mainId,
      trigger:triggerOf(input.when,options.timezone),kind,tools:kind==="reminder"?base.tools:[...new Set([...base.tools,"hub_home_tiles"])],maxSteps:kind==="reminder"?1:existing?.kind==="reminder"?TASK_STEPS:base.maxSteps,
      ...(kind==="reminder"?{model:undefined}:modelChoice(input.model,existing?.kind==="reminder"?undefined:existing)),
      notification:"pwa",sourceSessionId:existing?.sourceSessionId??options.sourceSessionId};
    return store.change({action:"save",id:existing?.id,revision,automation});
  }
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
  "kind task: at the time HUB runs the text as an instruction in a fresh background session with read-only web and Knowledge tools, and notifies the user only if something needs them. "+
  "when: {kind:\"once\",at:\"2026-11-21T09:00:00+03:00\"} (always include the user's UTC offset), {kind:\"every\",minutes:120}, {kind:\"daily\",time:\"08:30\",days:[1,2,3,4,5]} (0 is Sunday; omit days for every day), {kind:\"monthly\",day:1,time:\"09:00\"} {kind:\"yearly\",month:3,day:4,time:\"09:00\"} or, for a task, {kind:\"watch\",url:\"https://…\",rule:\"changed\",minutes:60} to act when a public page changes (rule contains, not-contains, above or below needs value). "+
  "Use yearly for birthdays and other dates that return each year, never once; daysBefore:[5,1,0] makes the reminders 5 days before, the day before and on the day in one save. "+
  "A task or the heartbeat runs on model light, a quick cheaper model, unless you set model main: keep light for watches, price or news checks and everything that only looks something up, and use main only when the job needs real judgement or good writing. The list shows the model in runsOn. "+
  "Write the task so that a model without this chat can do it: the pages to read, what counts as new, what is already known. Do not put a step limit in it. After you save a new task, try it once with run, which waits for the result, and only then say that it is set up; if it failed, fix it and try again. "+
  "The heartbeat is one periodic check, every 30 or more minutes within active hours, of a short checklist; it stays silent unless something needs the user. Change it only when the user asks. "+
  "Actions: list; save (job: name, kind, text, when, model; include id to edit); pause, resume, delete or run (now) with id; heartbeat (heartbeat: enabled, everyMinutes, start, end as HH:MM, checklist, model). "+
  "Personal to-dos and calendar entries belong in hub_planner instead; a planner entry does not notify by itself, so add a reminder job when the user wants to be told at a time.";
