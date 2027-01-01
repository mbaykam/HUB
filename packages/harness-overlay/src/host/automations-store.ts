import {copyFile,readFile} from "node:fs/promises";
import {join} from "node:path";
import {randomUUID} from "node:crypto";
import {atomicJson,digest} from "./knowledge-store.ts";
import {isQuotaFailure} from "./operation-failure.ts";
import {AUTOMATION_MODELS,MAX_TASK_STEPS,TASK_STEPS} from "../automation-contract.ts";
import type {AutomationInput,AutomationModel,AutomationRoute,AutomationTrigger,HubAutomation,AutomationRun} from "../automation-contract.ts";
import {billingBasis} from "./helper-routing.ts";
import {voiceRouteSchema} from "../voice-profile-contract.ts";
import type {ProviderGate} from "./provider-gate.ts";
import {RUN_SCRIPT_TOOL,SHELL_TOOLS,scriptsFor,undecided} from "./job-scripts.ts";
import {PAGE_LIMIT,changedPart} from "./job-memory.ts";
interface State {revision:number;automations:HubAutomation[];blocked:Record<string,string>;
  /** When a blocked model may be tried again. */
  blockedUntil?:Record<string,number>;migrations?:string[]}
const MINUTE=60000,HOUR=60*MINUTE;
/** How long a used-up model rests when its provider names no reset time. */
export const QUOTA_REST_MS=HOUR;
const REMINDER_RETRY_MS=5*MINUTE,REMINDER_GIVE_UP_MS=24*HOUR,KEPT_RUNS=60;
/** A run that takes longer than this is stuck. */
export const RUN_LIMIT_MS=10*MINUTE;
const MANUAL="Manual test requested by the user";
const isManual=(job:HubAutomation)=>!!job.pendingEvent?.startsWith(MANUAL);
const BIRTHDAY=/birth\s?day|anniversar|do[ğg]um\s?g[üu]n|y[ıi]l\s?d[öo]n[üu]m/iu;
/** A date people mean to hear about again next year. */
export const looksYearly=(text:string)=>BIRTHDAY.test(text)&&!/\b20\d\d\b/.test(text);
const limited=(error:any)=>isQuotaFailure(error)||String(error?.code??"")==="subscription-limit"||/\bhit your .{0,24}limit\b/i.test(String(error?.message??""));
/** `spare`: this run starts on the mode's second model. `maySwitch`: it may go on with that one. */
export interface RunOptions {spare:boolean;maySwitch:boolean}
export interface AutomationPorts {now():number;route(characterId:string,model?:AutomationModel,own?:AutomationRoute):Promise<string>;read(url:string,signal:AbortSignal):Promise<string>;run(job:HubAutomation,run:AutomationRun,signal:AbortSignal,options:RunOptions):Promise<string>;
  /** The second model of the mode this task runs in, when it has one. */
  spare?(characterId:string,model?:AutomationModel,own?:AutomationRoute):Promise<string|undefined>;
  /** Room for one background run; `asked` when the user wants it now. */
  admit?(asked?:boolean):undefined|(()=>void);
  /** A task stopped working and will not fix itself: tell the user once. False
   * when the message could not go out, so the next failure tries again. */
  failed?(job:HubAutomation,message:string,paused:boolean):void|Promise<boolean|void>;
  /** Tests shorten the time one run may take. */
  runLimitMs?:number}
/** HUB-owned durable service, independent of whether any chat is open. Every
 * dispatch has a receipt before native execution. Uncertain runs never replay. */
export class AutomationsStore {
  private state:State={revision:0,automations:[],blocked:{}};
  private committed:State=structuredClone(this.state);
  private writes:Promise<unknown>=Promise.resolve();private working?:Promise<void>;private reminding?:Promise<void>;
  private active?:{id:string;abort:AbortController};readonly lifetime=new AbortController();
  constructor(readonly root:string,readonly ports:AutomationPorts,readonly gate?:ProviderGate){}
  private exclusive<T>(fn:()=>Promise<T>){const p=this.writes.then(fn,fn);this.writes=p.catch(()=>{});return p;}
  private async save(){this.state.revision++;const next=structuredClone(this.state);await atomicJson(join(this.root,"automations.json"),next);this.committed=next;}
  async initialize(){
    try{this.state=JSON.parse(await readFile(join(this.root,"automations.json"),"utf8"));}catch(e){if((e as NodeJS.ErrnoException).code!=="ENOENT")throw e;}
    // An older HUB could save a notification destination that no longer exists.
    for(const job of this.state.automations)job.notification="pwa";
    let changed=false;for(const job of this.state.automations){validateAutomation(job);if(["checking","running"].includes(job.status)&&!job.runs.some(r=>r.status==="running")){job.status="scheduled";changed=true;}for(const run of job.runs)if(run.status==="running"){run.status="interrupted";run.error="Host stopped during execution. Inspect the recorded task before retrying; external effects may already have happened.";run.finishedAt=this.ports.now();changed=true;
      // A reminder is sent again under the same receipt, so the phone shows it
      // once; a repeating check only reads, so it simply runs at its next time.
      if(job.kind==="reminder"&&job.state==="active"){run.error="HUB restarted while sending; it is sent again.";job.status="scheduled";}
      else if(repeats(job)&&!job.allowWrites&&!job.goalId&&job.state==="active"){run.error="HUB restarted during this run.";job.status="scheduled";job.nextAt=nextOccurrence(job.trigger,this.ports.now());}
      else{job.status="failed";job.lastError=run.error;job.state="paused";}}}
    if(changed)await this.save();else this.committed=structuredClone(this.state);
  }
  snapshot(){return structuredClone({revision:this.committed.revision,automations:this.committed.automations,hostRunsOnlyWhileOnline:true as const,blockedRoutes:Object.entries(this.committed.blocked).map(([route,message])=>({route,message}))});}
  async change(command:any){return this.exclusive(async()=>{
    // The revision guards edits of existing tasks against stale copies; a new
    // task cannot conflict with anything, so it needs no exact revision.
    const creating=command.action==="save"&&!this.state.automations.some(j=>j.id===command.id);
    if(!creating&&command.revision!==this.state.revision)throw Error(`Automations changed since you last read them; the current revision is ${this.state.revision}. Call list, review the task, and retry with revision ${this.state.revision}.`);
    const now=this.ports.now(),job=this.state.automations.find(j=>j.id===command.id);
    if(command.action==="save"){
      const sent=command.automation;
      // A page that does not know these leaves them as they are.
      if(Array.isArray(sent?.tools)&&sent.tools.some((n:any)=>SHELL_TOOLS.includes(n)))throw Error("Scheduled tasks get no shell. Name each script with its full path in the task; the user says yes to it once on their iPhone, and the task then runs it with "+RUN_SCRIPT_TOOL+".");
      const input=validateAutomation(job&&sent&&typeof sent==="object"?{...Object.fromEntries(["route","tellWhen","stop","watching"].filter(key=>!(key in sent)).map(key=>[key,(job as any)[key]])),...sent}:sent);
      // From the text alone: nobody can send a yes along with the task.
      const scripts=input.kind==="reminder"||input.goalId?[]:scriptsFor(input.prompt,job?.scripts);
      input.tools=[...input.tools.filter(n=>n!==RUN_SCRIPT_TOOL),...(scripts.length?[RUN_SCRIPT_TOOL]:[])];
      await this.usable(input);
      if(job?.status==="running"||job?.status==="checking")throw Error("Pause this task before changing it");
      if(!job&&this.state.automations.filter(j=>j.state==="active"||j.state==="paused").length>=300)throw Error("Automation limit reached; cancel and reuse a task");
      // Saving configuration must not undo a user's pause or interruption review.
      const paused=job?.state==="paused";
      // The same time or page as before: the next look and what was seen last stay.
      const going=job&&job.state!=="completed"&&job.state!=="cancelled"&&JSON.stringify(job.trigger)===JSON.stringify(input.trigger)?job:undefined;
      const next:HubAutomation={...input,id:job?.id??randomUUID(),revision:(job?.revision??0)+1,state:paused?"paused":"active",status:paused?"paused":"scheduled",createdAt:job?.createdAt??now,updatedAt:now,nextAt:paused?undefined:nextOccurrence(input.trigger,now),runs:job?.runs??[],lastError:paused?job.lastError:undefined,
        ...(scripts.length?{scripts}:{}),...(job?.seen&&job.trigger.kind===input.trigger.kind?{seen:job.seen}:{}),
        ...(going?{lastText:going.lastText,lastCheckAt:going.lastCheckAt,lastValue:going.lastValue,lastMatch:going.lastMatch,pendingEvent:going.pendingEvent,...(!paused&&going.nextAt!==undefined?{nextAt:going.nextAt}:{})}:{})};
      if(job)this.state.automations[this.state.automations.indexOf(job)]=next;else this.state.automations.push(next);
    }else if(command.action==="script"){
      // The user's answer, from their phone.
      const script=job?.scripts?.find(s=>s.path===command.path);if(!job||!script)throw Error("This task no longer asks for that script");
      delete script.approved;delete script.denied;script[command.approve===true?"approved":"denied"]=now;
      // The first run was waiting for this answer.
      if(!undecided(job.scripts).length&&!job.runs.length&&job.state==="active"&&job.trigger.kind!=="once"){job.pendingEvent=MANUAL;job.nextAt=now;}
      job.revision++;job.updatedAt=now;
    }else if(command.action==="resume-credit"){
      if(!job)throw Error("Task missing");const route=await this.routeOf(job);this.unblock(route);
      await this.gate?.clear(route.split("/")[0]!);
      for(const j of this.state.automations)if(j.state==="active"&&j.status==="waiting-credit"&&await this.routeOf(j)===route){j.status="scheduled";j.lastError=undefined;}
    }else{
      if(!job)throw Error("Task missing");
      if(command.action==="pause"||command.action==="cancel"){if(this.active?.id===job.id)this.active.abort.abort();job.state=command.action==="pause"?"paused":"cancelled";job.status=job.state;job.failures=undefined;}
      else if(command.action==="resume"){if(job.state==="cancelled")throw Error("Edit a cancelled task to reactivate it");job.state="active";job.status="scheduled";job.failures=undefined;if(job.stop?.at&&job.stop.at<=now)job.stop=undefined;job.alertedAt=undefined;job.nextAt=nextOccurrence(job.trigger,now);}
      else if(command.action==="run-once"){if(job.status==="running"||job.status==="checking")throw Error("Already running");if(job.state==="cancelled")throw Error("Cancelled task");job.state="active";job.status="scheduled";job.pendingEvent=MANUAL;job.nextAt=now;}
      else if(command.action==="delete"){if(this.active?.id===job.id)this.active.abort.abort();this.state.automations.splice(this.state.automations.indexOf(job),1);await this.save();return this.snapshot();}
      else throw Error("Unknown automation command");job.revision++;job.updatedAt=now;
    }
    await this.save();return this.snapshot();
  });}
  async event(type:string,data:unknown){return this.exclusive(async()=>{
    let changed=false;for(const job of this.state.automations)if(job.state==="active"&&job.trigger.kind==="event"&&job.trigger.event===type&&conditionMatches(job.trigger,data)){
      job.pendingEvent=JSON.stringify({event:type,data}).slice(0,8000);job.nextAt=this.ports.now();changed=true;
    }if(changed)await this.save();
  });}
  /** Reminders go out on time whatever else HUB is doing: they use no model, so
   * a busy chat, a long task or a used-up plan never holds them back. */
  tick(){
    if(this.lifetime.signal.aborted)return this.working;
    this.reminding??=this.sendReminders().finally(()=>{this.reminding=undefined;});
    if(!this.working){
      let release=this.ports.admit?.(),asked=false;
      // A test the user asked for does not wait until their chat is idle.
      if(this.ports.admit&&!release&&this.state.automations.some(j=>j.kind!=="reminder"&&j.state==="active"&&isManual(j)&&j.status!=="waiting-credit")){asked=true;release=this.ports.admit(true);}
      if(!this.ports.admit||release)this.working=this.runDue(asked).finally(()=>{release?.();this.working=undefined;});
    }
    return Promise.all([this.reminding,this.working]).then(()=>{});
  }
  private routeOf(job:Pick<HubAutomation,"characterId"|"model"|"route">){return this.ports.route(job.characterId,job.model,job.route);}
  private async spareOf(job:Pick<HubAutomation,"characterId"|"model"|"route">){return this.ports.spare?.(job.characterId,job.model,job.route).catch(()=>undefined);}
  /** A task can be saved when one of its models can be used. */
  private async usable(input:AutomationInput){try{await this.routeOf(input);}catch(e){if(!await this.spareOf(input))throw e;}}
  /** What a run may cost. A plan the user already pays for has no cost per run;
   * the daily number of runs still limits those. */
  private estimate(job:HubAutomation,route:string){
    return job.goalId||billingBasis({provider:route.split("/")[0]})==="subscription"?0:job.maxSteps*((Buffer.byteLength(job.prompt+(job.pendingEvent??""))+32000)*job.inputPrice+job.maxOutputTokens*job.outputPrice)/1e6;
  }
  /** What ran on the day of this PC's clock, which sits with the user. */
  private today(job:HubAutomation,now:number){const midnight=new Date(now);midnight.setHours(0,0,0,0);const runs=job.runs.filter(r=>r.at>=midnight.getTime());return {midnight,count:runs.length,cost:runs.reduce((s,r)=>s+r.estimatedCost,0)};}
  private affords(job:HubAutomation,route:string,now:number){return this.today(job,now).cost+this.estimate(job,route)<=job.dailyBudget;}
  private unblock(route:string){delete this.state.blocked[route];delete this.state.blockedUntil?.[route];}
  /** Why this model cannot run now. A rest that is over is forgotten. */
  private async blockedReason(route:string,now:number){
    if(this.state.blocked[route]&&now>=(this.state.blockedUntil?.[route]??0)){this.unblock(route);await this.gate?.clear(route.split("/")[0]!);}
    return this.state.blocked[route]??await this.gate?.reason(route.split("/")[0]!);
  }
  private async sendReminders(){
    const now=this.ports.now(),due=this.state.automations.filter(j=>j.kind==="reminder"&&j.state==="active"&&j.nextAt!==undefined&&j.nextAt<=now&&j.status!=="running").map(j=>j.id);
    for(const id of due){
      let job:HubAutomation|undefined,run:AutomationRun|undefined;
      await this.exclusive(async()=>{
        const current=this.state.automations.find(j=>j.id===id);if(!current||current.state!=="active"||current.nextAt===undefined||current.nextAt>now)return;
        if(this.skipMissed(current,now)){await this.save();return;}
        // Trying again keeps the first receipt, so the phone never shows it twice.
        const last=current.runs.at(-1);
        if(last&&(last.status==="failed"||last.status==="interrupted")&&last.code!=="GAVE_UP"&&!current.pendingEvent){last.status="running";last.error=undefined;last.code=undefined;last.finishedAt=undefined;run=last;}
        else{const runId=randomUUID();run={id:runId,at:now,dueAt:current.nextAt,sessionId:`hub-automation-${current.id}-${runId}`,status:"running",estimatedCost:0};current.runs.push(run);}
        current.status="running";current.pendingEvent=undefined;job=structuredClone(current);run=structuredClone(run);await this.save();
      });
      if(!job||!run)continue;
      const reminder=job,receiptId=run.id;let result:string|undefined,error:any;
      try{result=await this.ports.run(reminder,run,AbortSignal.any([this.lifetime.signal,AbortSignal.timeout(MINUTE)]),{spare:false,maySwitch:false});}catch(e){error=e;}
      await this.exclusive(async()=>{
        const current=this.state.automations.find(j=>j.id===id),receipt=current?.runs.find(r=>r.id===receiptId);if(!current||!receipt)return;
        const at=this.ports.now();receipt.finishedAt=at;
        if(!error){receipt.status="completed";receipt.result=result?.slice(0,4000);current.lastError=undefined;this.finish(current,at);}
        else{
          receipt.status="failed";receipt.error=current.lastError=String(error.message??"The reminder could not be sent").slice(0,1500);
          if(current.state==="active"){
            current.status="failed";current.nextAt=at+REMINDER_RETRY_MS;
            if(at-receipt.dueAt>REMINDER_GIVE_UP_MS){receipt.code="GAVE_UP";if(repeats(current))current.nextAt=nextOccurrence(current.trigger,at);else current.state="paused";}
          }
        }
        await this.save();
      });
    }
  }
  private skipMissed(job:HubAutomation,now:number){
    if(job.pendingEvent||job.missed!=="skip"||now-job.nextAt!<=60000)return false;
    job.nextAt=nextOccurrence(job.trigger,now);job.status="delayed";if(job.trigger.kind==="once"){job.state="completed";job.status="completed";job.lastError="Missed while host was offline; skipped by your policy.";}
    return true;
  }
  /** After a run: the next time, or the end of a one-time job. Trying a job by
   * hand before its time does not use it up. */
  private finish(job:HubAutomation,now:number,told=false){
    job.failures=undefined;
    // One that works now and then must not tell the same thing several times a day.
    if(job.alertedAt&&now-job.alertedAt>=24*HOUR)job.alertedAt=undefined;
    if(job.runs.length>KEPT_RUNS)job.runs=job.runs.slice(-KEPT_RUNS);
    for(const old of job.runs.slice(0,-5))if(old.result&&old.result.length>1000)old.result=old.result.slice(0,1000)+" …";
    if(job.state!=="active")return;
    // Something new happened while it ran.
    if(job.pendingEvent){job.nextAt=now;job.status="scheduled";return;}
    if(job.trigger.kind==="once"&&job.trigger.at<=now||told&&job.stop?.told){job.nextAt=undefined;job.state="completed";job.status="completed";}
    else{job.nextAt=nextOccurrence(job.trigger,now);job.status="scheduled";}
  }
  /** Birthdays saved as one-time reminders come back every year. Runs once; the
   * list as it was stays next to it. */
  async repeatBirthdays(timezone:string){return this.exclusive(async()=>{
    if(this.state.migrations?.includes("yearly-birthdays"))return 0;
    const once=this.state.automations.filter(j=>j.kind==="reminder"&&j.state!=="cancelled"&&j.trigger.kind==="once"&&looksYearly(j.title+" "+j.prompt));
    const now=this.ports.now(),file=join(this.root,"automations.json");
    if(once.length)await copyFile(file,join(this.root,"automations.before-yearly.json"));
    for(const job of once){
      const p=Object.fromEntries(new Intl.DateTimeFormat("en-US",{timeZone:timezone,month:"numeric",day:"numeric",hour:"numeric",minute:"numeric",hourCycle:"h23"}).formatToParts((job.trigger as {at:number}).at).map(x=>[x.type,Number(x.value)]));
      const overdue=job.state==="active"&&job.nextAt!==undefined&&job.nextAt<=now;
      job.trigger={kind:"date",month:p.month!,day:p.day!,hour:p.hour!,minute:p.minute!,timezone};
      if(job.state==="completed"){job.state="active";job.status="scheduled";}
      // One that is due right now is still sent today.
      if(job.state==="active"&&!overdue)job.nextAt=nextOccurrence(job.trigger,now);
      job.revision++;job.updatedAt=now;
    }
    (this.state.migrations??=[]).push("yearly-birthdays");await this.save();return once.length;
  });}
  /** Tasks saved by an older HUB had four steps, too few to read some pages and
   * answer, and always used the main model. Runs once. */
  async raiseTaskLimits(){return this.exclusive(async()=>{
    if(this.state.migrations?.includes("task-steps"))return 0;
    const old=this.state.automations.filter(j=>j.kind!=="reminder"&&!j.goalId&&(j.maxSteps===3||j.maxSteps===4));
    if(old.length)await copyFile(join(this.root,"automations.json"),join(this.root,"automations.before-steps.json"));
    for(const job of old){job.maxSteps=TASK_STEPS;if(!job.model&&!job.allowWrites&&repeats(job))job.model="light";job.revision++;}
    (this.state.migrations??=[]).push("task-steps");await this.save();return old.length;
  });}
  /** Jobs used to be able to get a whole shell. They keep the scripts their text
   * names, which the user had already let them run, and nothing else. Runs once. */
  async replaceShells(){return this.exclusive(async()=>{
    if(this.state.migrations?.includes("job-scripts"))return 0;
    const old=this.state.automations.filter(j=>j.tools.some(n=>SHELL_TOOLS.includes(n)));
    if(old.length)await copyFile(join(this.root,"automations.json"),join(this.root,"automations.before-scripts.json"));
    for(const job of old){
      job.scripts=scriptsFor(job.prompt).map(s=>({...s,approved:this.ports.now()}));
      job.tools=[...job.tools.filter(n=>!SHELL_TOOLS.includes(n)),...(job.scripts.length?[RUN_SCRIPT_TOOL]:[])];job.revision++;
    }
    (this.state.migrations??=[]).push("job-scripts");await this.save();return old.length;
  });}
  private async runDue(askedOnly=false){
    let selected:HubAutomation|undefined,run:AutomationRun|undefined,options:RunOptions={spare:false,maySwitch:false};
    const now=this.ports.now();
    await this.exclusive(async()=>{
      let over=false;
      for(const job of this.state.automations)if(job.stop?.at&&job.stop.at<=now&&job.state==="active"&&!["running","checking"].includes(job.status)){job.state="completed";job.status="completed";job.nextAt=undefined;over=true;}
      if(over)await this.save();
      const candidates=this.state.automations.filter(j=>j.kind!=="reminder"&&j.state==="active"&&j.nextAt!==undefined&&j.nextAt<=now&&!['running','checking'].includes(j.status)&&!undecided(j.scripts).length&&(!askedOnly||isManual(j))).sort((a,b)=>a.nextAt!-b.nextAt!);
      let due:HubAutomation|undefined,changed=false;
      for(const candidate of candidates){
        let route:string|undefined,broken:string|undefined;try{route=await this.routeOf(candidate);}catch(e){broken=String((e as Error).message);}
        const blocked=route===undefined?broken!:await this.blockedReason(route,now);
        if(blocked!==undefined){
          const second=await this.spareOf(candidate);
          if(second&&second!==route&&!await this.blockedReason(second,now)&&this.affords(candidate,second,now)){due=candidate;options={spare:true,maySwitch:false};break;}
        }
        if(route===undefined){candidate.status="failed";candidate.state="paused";candidate.lastError=broken;changed=true;continue;}
        if(blocked){if(candidate.status!=="waiting-credit"){candidate.status="waiting-credit";candidate.lastError=blocked;changed=true;}continue;}
        due=candidate;break;
      }
      if(changed)await this.save();if(!due)return;
      if(this.skipMissed(due,now)){await this.save();return;}
      due.status=due.trigger.kind==="watch"&&!due.pendingEvent?"checking":"running";selected=structuredClone(due);await this.save();
    });
    if(!selected)return;
    const limitMs=this.ports.runLimitMs??RUN_LIMIT_MS,late=AbortSignal.timeout(limitMs);
    const job=selected,abort=new AbortController();this.active={id:job.id,abort};const signal=AbortSignal.any([this.lifetime.signal,abort.signal,late]);
    try{
      let watchValue:string|undefined,watchText:string|undefined,watchMatch:boolean|undefined,fire=true;
      if(job.trigger.kind==="watch"&&!job.pendingEvent){
        const body=await this.ports.read(job.trigger.url,signal),value=watchValue=watchContent(body,job.trigger.jsonPath);
        watchMatch=job.trigger.rule==="changed"?true:conditionValue(job.trigger.rule,value,job.trigger.value??"");
        fire=job.lastValue===undefined?!!job.trigger.fireOnFirst&&watchMatch:job.trigger.rule==="changed"?job.lastValue!==digest(value):watchMatch&&job.lastMatch!==true;
        job.pendingEvent=fire?`Observed public source: ${job.trigger.url}\n${job.trigger.rule==="changed"?changedPart(job.lastText,value):value.slice(0,16000)}`:undefined;watchText=value.slice(0,PAGE_LIMIT);
      }
      await this.exclusive(async()=>{
        const current=this.state.automations.find(j=>j.id===job.id)!;if(current.state!=="active"||signal.aborted)return;
        if(watchValue!==undefined){current.lastValue=digest(watchValue);current.lastText=watchText;current.lastMatch=watchMatch;current.lastCheckAt=now;}
        if(!fire){current.nextAt=nextOccurrence(job.trigger,now);current.status="scheduled";await this.save();return;}
        // Outside its active hours a recurring check is skipped without a model
        // call or a receipt; a one-time job waits for the next active minute.
        if(job.activeHours&&!isManual(job)&&!withinActiveHours(job.activeHours,now)){
          let next=job.trigger.kind==="once"?now+60000:nextOccurrence(job.trigger,now);
          for(let guard=0;next!==undefined&&guard<2880&&!withinActiveHours(job.activeHours,next);guard++)next=job.trigger.kind==="once"?next+60000:nextOccurrence(job.trigger,next);
          current.nextAt=next;current.status="scheduled";await this.save();return;
        }
        const second=await this.spareOf(current),route=options.spare&&second?second:await this.routeOf(current);
        options={spare:options.spare&&!!second,maySwitch:!options.spare&&!!second&&second!==route&&this.affords(job,second,now)};
        const estimate=this.estimate(job,route),{midnight,count,cost}=this.today(current,now);
        if(count>=job.dailyMaxRuns||cost+estimate>job.dailyBudget){current.status="budget-paused";current.lastError="Daily task budget/run limit reached; original task retained.";midnight.setDate(midnight.getDate()+1);current.nextAt=midnight.getTime();await this.save();return;}
        const id=randomUUID();run={id,at:now,dueAt:current.nextAt??now,sessionId:`hub-automation-${current.id}-${id}`,route,status:"running",estimatedCost:estimate};current.runs.push(run);current.status="running";current.pendingEvent=undefined;await this.save();
      });
      if(!run)return;
      let result:string|undefined,error:any;try{result=await this.ports.run(job,run,signal,options);}catch(e){error=late.aborted&&!abort.signal.aborted&&!this.lifetime.signal.aborted?Error(`Stopped: it was not finished after ${Math.round(limitMs/MINUTE)} minutes.`):e;}
      await this.exclusive(async()=>{
        const current=this.state.automations.find(j=>j.id===job.id)!,requestedState=current.state,receipt=current.runs.find(r=>r.id===run!.id)!;
        receipt.finishedAt=this.ports.now();
        if(receipt.switched&&!options.spare){
          // Its own model is used up: the next task does not try it first.
          const own=receipt.route!,at=this.ports.now();receipt.route=receipt.switched.to;receipt.estimatedCost=this.estimate(job,receipt.route);
          if(["limit","credit"].includes(receipt.switched.why)){const text="This model has reached its limit.";this.state.blocked[own]=text;(this.state.blockedUntil??={})[own]=receipt.switched.until??at+QUOTA_REST_MS;await this.gate?.block(own.split("/")[0]!,text);}
        }
        // The reservation was for every step it may take; keep what it used.
        if(run!.steps){receipt.steps=run!.steps;receipt.estimatedCost*=Math.min(1,run!.steps/job.maxSteps);}
        if(run!.did?.length)receipt.did=run!.did;
        if(error){receipt.code=String(error.code??"AUTOMATION_FAILED").slice(0,80);receipt.error=String(error.message??"Task failed").slice(0,1500);receipt.status=limited(error)?"waiting-credit":"failed";current.lastError=receipt.error;
          if(receipt.status==="waiting-credit"){this.state.blocked[receipt.route!]=receipt.error;(this.state.blockedUntil??={})[receipt.route!]=retryAt(error,this.ports.now());await this.gate?.block(receipt.route!.split("/")[0]!,receipt.error);current.status="waiting-credit";current.pendingEvent=job.pendingEvent;if(current.allowWrites){current.state="paused";current.lastError+=" Inspect prior external actions before manually resuming.";}}
          else{if(current.trigger.kind==="watch")current.pendingEvent??=job.pendingEvent;this.failRun(current,receipt.error,receipt.code==="CANNOT");}
        }else{receipt.status="completed";receipt.result=result?.slice(0,64000);if(run!.seen!==undefined)current.seen=run!.seen;current.lastError=undefined;this.finish(current,this.ports.now(),!receipt.quiet&&!isManual(job));}
        if(requestedState==="paused"||requestedState==="cancelled")current.status=requestedState;
        await this.save();
      });
    }catch(error){await this.exclusive(async()=>{const current=this.state.automations.find(j=>j.id===job.id)!;if(current?.state==="active"){current.lastError=String((error as Error).message).slice(0,1500);this.failRun(current,current.lastError);}await this.save();});}
    finally{this.active=undefined;}
  }
  /** One bad run (a site that is down, a slow answer) must not end a repeating
   * check: it tries again soon, then at its next time, and only stops after
   * failing six times in a row. Anything that may have acted outside HUB stops. */
  private failRun(job:HubAutomation,message:string,certain=false){
    job.status="failed";if(job.state!=="active")return;
    job.failures=(job.failures??0)+1;
    // The heartbeat comes back by itself anyway; one bad round does not switch it off.
    if(!repeats(job)||job.allowWrites&&job.kind!=="heartbeat"||job.goalId||job.failures>=6){job.state="paused";if(!job.alertedAt)this.alert(job,message,true);return;}
    const now=this.ports.now(),next=nextOccurrence(job.trigger,now)!;
    // Something that is missing is still missing in ten minutes: say it at once.
    job.nextAt=job.failures<3&&!certain&&!job.allowWrites?Math.min(next,now+job.failures*10*MINUTE):next;
    if((certain||job.failures>=3)&&!job.alertedAt)this.alert(job,message,false);
  }
  /** Tells the user, and remembers it only when the message really went out. */
  private alert(job:HubAutomation,message:string,paused:boolean){
    if(!this.ports.failed)return;
    const id=job.id;job.alertedAt=this.ports.now();
    void Promise.resolve(this.ports.failed(structuredClone(job),message,paused)).catch(()=>false).then(sent=>sent===false?this.exclusive(async()=>{
      const current=this.state.automations.find(j=>j.id===id);if(current?.alertedAt){current.alertedAt=undefined;await this.save();}
    }):undefined).catch(()=>{});
  }
  async dispose(){this.lifetime.abort();await this.reminding?.catch(()=>{});await this.working;await this.writes;}
}
const repeats=(job:{trigger:AutomationTrigger})=>!["once","event"].includes(job.trigger.kind);
/** When a used-up plan can be tried again. */
function retryAt(error:any,now:number){const at=Number(error?.subscriptionLimit?.resetsAt??error?.resetsAt);return Number.isFinite(at)&&at>now?Math.min(at+MINUTE,now+8*24*HOUR):now+QUOTA_REST_MS;}
export function validateAutomation(value:any):AutomationInput {
  if(!value||typeof value.title!=="string"||!value.title.trim()||value.title.length>160||typeof value.prompt!=="string"||!value.prompt.trim()||value.prompt.length>12000||typeof value.characterId!=="string"||value.characterId.length>100)throw Error("Task needs a title, purpose and configured character");
  if(!["skip","catch-up"].includes(value.missed)||typeof value.allowWrites!=="boolean"||!Array.isArray(value.tools)||value.tools.length>50||value.tools.some((n:any)=>typeof n!=="string"||!n||n.length>160))throw Error("Invalid task permissions");
  // hub_home_tiles lets a job refresh a tile's content, nothing else.
  const readOnly=new Set([RUN_SCRIPT_TOOL,"hub_web_search","hub_web_research","web_search","web_fetch","camofox_search","camofox_open","camofox_snapshot","camofox_close","hub_knowledge_search","hub_knowledge_read","hub_home_tiles"]);
  if(!value.allowWrites&&value.tools.some((n:string)=>!readOnly.has(n)))throw Error("Additional tools require explicit external-action permission");
  for(const [key,min,max]of [["maxOutputTokens",256,8192],["maxSteps",1,MAX_TASK_STEPS],["dailyMaxRuns",1,48]] as const)if(!Number.isInteger(value[key])||value[key]<min||value[key]>max)throw Error("Invalid task limit: "+key);
  for(const key of ["dailyBudget","inputPrice","outputPrice"])if(!Number.isFinite(value[key])||value[key]<=0||value[key]>100)throw Error("Invalid usage estimate");
  if(value.notification!=="pwa")throw Error("Results are saved in HUB; set notification to pwa");
  if(value.goalId!==undefined&&(typeof value.goalId!=="string"||!/^[-a-f0-9]{36}$/.test(value.goalId)))throw Error("Invalid linked goal ID");
  const t=value.trigger;if(!t||!["once","interval","calendar","date","watch","event"].includes(t.kind))throw Error("Set trigger.kind to one of: once {at: epoch milliseconds}, interval {seconds >= 300}, calendar {hour, minute, days 0-6, timezone}, date {day, month 1-12 or none for every month, hour, minute, timezone}, watch {url, rule, seconds}, event {event}.");
  if(t.kind==="once"&&(!Number.isSafeInteger(t.at)||t.at<=0))throw Error("trigger.at must be a time in epoch milliseconds (for example "+(Date.now()+3*86400000)+" is three days from now).");
  if(["interval","watch"].includes(t.kind)&&(!Number.isInteger(t.seconds)||t.seconds<300||t.seconds>31536000))throw Error("Intervals must be at least five minutes");
  if(t.kind==="calendar"){if(!Number.isInteger(t.hour)||t.hour<0||t.hour>23||!Number.isInteger(t.minute)||t.minute<0||t.minute>59||!Array.isArray(t.days)||!t.days.length||t.days.some((d:any)=>!Number.isInteger(d)||d<0||d>6))throw Error("Invalid calendar rule");new Intl.DateTimeFormat("en",{timeZone:t.timezone}).format(0);}
  if(t.kind==="date"){
    const whole=(n:any,min:number,max:number)=>Number.isInteger(n)&&n>=min&&n<=max;
    if(!whole(t.hour,0,23)||!whole(t.minute,0,59)||t.month!==undefined&&!whole(t.month,1,12)||!whole(t.day,1,t.month===undefined?31:monthDays(2028,t.month)))throw Error("Invalid yearly or monthly date");
    new Intl.DateTimeFormat("en",{timeZone:t.timezone}).format(0);
  }
  if(t.kind==="watch"){const url=new URL(t.url);if(url.protocol!=="https:"||url.username||url.password||url.port&&url.port!=="443")throw Error("Watch a public HTTPS source");if(!["changed","contains","not-contains","above","below"].includes(t.rule)||typeof (t.value??"")!=="string"||(t.value??"").length>1000)throw Error("Invalid watch condition");}
  if(t.kind==="event"&&(typeof t.event!=="string"||!/^[a-z][a-z0-9.-]{1,80}$/.test(t.event)||t.operator&&!['equals','contains','above','below'].includes(t.operator)))throw Error("Invalid event condition");
  const comparison=t.kind==="watch"&&t.rule!=="changed"?t.rule:t.kind==="event"?t.operator:undefined;
  if(comparison&&(typeof t.value!=="string"||!t.value.trim()||t.value.length>1000||["above","below"].includes(comparison)&&!Number.isFinite(Number(t.value))))throw Error("Set a nonempty valid comparison value");
  if(t.kind==="event"&&t.operator&&!t.path)throw Error("Choose the event field to compare");
  if(t.jsonPath||t.path)if(typeof (t.jsonPath??t.path)!=="string"||!/^[a-zA-Z0-9_.-]{1,100}$/.test(t.jsonPath??t.path))throw Error("Use a simple JSON field path");
  if(value.kind!==undefined&&!["task","reminder","heartbeat"].includes(value.kind))throw Error("kind is task, reminder or heartbeat");
  if(value.kind==="heartbeat"&&t.kind!=="interval")throw Error("A heartbeat repeats on an interval");
  if(value.model!==undefined&&!AUTOMATION_MODELS.includes(value.model))throw Error("model is light or main");
  if(value.route!==undefined&&!voiceRouteSchema.safeParse(value.route).success)throw Error("Choose a model from the list");
  if(value.tellWhen!==undefined&&(typeof value.tellWhen!=="string"||value.tellWhen.length>1000))throw Error("tellWhen is a short text");
  if(value.watching!==undefined&&typeof value.watching!=="boolean")throw Error("watching is true or false");
  const stop=value.stop;
  if(stop!==undefined&&(!stop||typeof stop!=="object"||Object.keys(stop).some(k=>!["told","at"].includes(k))||stop.told!==undefined&&stop.told!==true||stop.at!==undefined&&(!Number.isSafeInteger(stop.at)||stop.at<=0)))throw Error("stop is told: true, or a time in at");
  const hours=value.activeHours;
  if(hours!==undefined){if(!hours||![hours.start,hours.end].every(m=>Number.isInteger(m)&&m>=0&&m<1440)||hours.start===hours.end||typeof hours.timezone!=="string")throw Error("Active hours need start and end minutes and a timezone");new Intl.DateTimeFormat("en",{timeZone:hours.timezone}).format(0);}
  return structuredClone({title:value.title.trim(),prompt:value.prompt,characterId:value.characterId,trigger:t,missed:value.missed,tools:[...new Set(value.tools)] as string[],allowWrites:value.allowWrites,maxOutputTokens:value.maxOutputTokens,maxSteps:value.maxSteps,dailyMaxRuns:value.dailyMaxRuns,dailyBudget:value.dailyBudget,inputPrice:value.inputPrice,outputPrice:value.outputPrice,notification:value.notification,sourceSessionId:value.sourceSessionId,goalId:value.goalId,
    ...(value.kind&&value.kind!=="task"?{kind:value.kind}:{}),...(value.model?{model:value.model}:{}),...(value.route?{route:value.route}:{}),...(value.tellWhen?.trim()?{tellWhen:value.tellWhen.trim()}:{}),...(stop&&(stop.told||stop.at)?{stop}:{}),...(value.watching!==undefined?{watching:value.watching}:{}),...(hours?{activeHours:{start:hours.start,end:hours.end,timezone:hours.timezone}}:{})});
}
/** Whether `at` falls inside the active hours, in their own timezone. */
export function withinActiveHours(hours:{start:number;end:number;timezone:string},at:number){
  const parts=Object.fromEntries(new Intl.DateTimeFormat("en-US",{timeZone:hours.timezone,hour:"2-digit",minute:"2-digit",hourCycle:"h23"}).formatToParts(at).map(p=>[p.type,p.value]));
  const minute=Number(parts.hour)*60+Number(parts.minute);
  return hours.start<hours.end?minute>=hours.start&&minute<hours.end:minute>=hours.start||minute<hours.end;
}
const monthDays=(year:number,month:number)=>new Date(Date.UTC(year,month,0)).getUTCDate();
/** The moment a local date and time happens in a timezone. A time skipped by a
 * clock change moves by the size of the change. */
function localMoment(year:number,month:number,day:number,hour:number,minute:number,timeZone:string){
  const format=new Intl.DateTimeFormat("en-US",{timeZone,year:"numeric",month:"numeric",day:"numeric",hour:"numeric",minute:"numeric",hourCycle:"h23"});
  const wanted=Date.UTC(year,month-1,day,hour,minute);let at=wanted;
  for(let pass=0;pass<2;pass++){const p=Object.fromEntries(format.formatToParts(at).map(x=>[x.type,Number(x.value)]));at=wanted-(Date.UTC(p.year!,p.month!-1,p.day!,p.hour!,p.minute!)-at);}
  return at;
}
export function nextOccurrence(trigger:AutomationTrigger,after:number):number|undefined{
  if(trigger.kind==="date"){
    // Starting a month early covers timezones ahead of or behind UTC. The 29th
    // to 31st fall on the last day of a shorter month, so none is skipped.
    const start=new Date(after);
    for(let step=-1;step<=13;step++){
      const month=new Date(Date.UTC(start.getUTCFullYear(),start.getUTCMonth()+step,1)),y=month.getUTCFullYear(),m=month.getUTCMonth()+1;
      if(trigger.month!==undefined&&trigger.month!==m)continue;
      const at=localMoment(y,m,Math.min(trigger.day,monthDays(y,m)),trigger.hour,trigger.minute,trigger.timezone);
      if(at>after)return at;
    }
    throw Error("Date rule has no next occurrence");
  }
  if(trigger.kind==="once")return trigger.at;
  if(trigger.kind==="interval"||trigger.kind==="watch")return after+trigger.seconds*1000;
  if(trigger.kind==="event")return;
  const fmt=new Intl.DateTimeFormat("en-US",{timeZone:trigger.timezone,weekday:"short",hour:"2-digit",minute:"2-digit",hourCycle:"h23"}),days=["Sun","Mon","Tue","Wed","Thu","Fri","Sat"];
  // UTC scan handles nonexistent/repeated local hours without inventing dates.
  for(let at=Math.floor(after/60000)*60000+60000;at<=after+8*86400000;at+=60000){const parts=Object.fromEntries(fmt.formatToParts(at).map(p=>[p.type,p.value]));if(trigger.days.includes(days.indexOf(parts.weekday!))&&Number(parts.hour)===trigger.hour&&Number(parts.minute)===trigger.minute)return at;}
  throw Error("Calendar rule has no next occurrence");
}
function pathValue(value:any,path?:string){for(const key of path?.split(".")??[])value=value?.[key];return value;}
export function conditionValue(operator:string,actual:unknown,expected:string){if(operator==="contains")return String(actual).includes(expected);if(operator==="not-contains")return !String(actual).includes(expected);if(operator==="above"||operator==="below"){const n=Number(actual),v=Number(expected);return Number.isFinite(n)&&Number.isFinite(v)&&(operator==="above"?n>v:n<v);}return String(actual)===expected;}
export function conditionMatches(trigger:Extract<AutomationTrigger,{kind:"event"}>,data:unknown){return !trigger.operator||conditionValue(trigger.operator,pathValue(data,trigger.path),trigger.value??"");}
export function watchContent(text:string,path?:string){if(path){const value=pathValue(JSON.parse(text),path);if(value===undefined)throw Error("Watch field missing");return typeof value==="object"?JSON.stringify(value):String(value);}return text.replace(/<script\b[\s\S]*?<\/script>/gi,"").replace(/<style\b[\s\S]*?<\/style>/gi,"").replace(/<[^>]+>/g," ").replace(/\s+/g," ").trim();}
