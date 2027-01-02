// A watch must finish with an answer. On 2026-12-28 to 30 a daily check used its
// four steps on opening pages and was cut off before it could answer.
import test from "node:test";
import assert from "node:assert/strict";
import {mkdtemp,readFile,rm,writeFile} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {native} from "../scripts/tests/native-harness-resolver.mjs";
import {AutomationsStore,validateAutomation} from "../packages/harness-overlay/src/host/automations-store.ts";
import {LAST_STEP_NOTE,finalAnswer,installAutomations,ranSince,stepLimit,waitForRun} from "../packages/harness-overlay/src/host/automations.ts";
import {MAX_TASK_STEPS,TASK_STEPS,defaultAutomation} from "../packages/harness-overlay/src/automation-contract.ts";
import {SCHEDULE_TOOL_DESCRIPTION,changeSchedule,scheduleView} from "../packages/harness-overlay/src/host/schedule.ts";
import {INTERNAL_FAILURE,plainFailure} from "../packages/harness-overlay/src/host/job-failure.ts";
import {needsYou} from "../packages/harness-overlay/src/host/needs-you.ts";
import {lightRoute} from "../packages/harness-overlay/src/host/helper-routing.ts";
import {BackgroundAdmission} from "../packages/harness-overlay/src/host/background-admission.ts";
import {NativePushStore} from "../packages/harness-overlay/src/host/native-push.ts";

const MAIN="77c0fa08-5000-4002-9595-132ccc612a4a",start=Date.parse("2026-12-30T07:00:00Z"),DAY=86400000;
const daily={kind:"daily",time:"10:00"},zone={timezone:"Europe/Istanbul"};
async function fixture(t,ports={}){
  const root=await mkdtemp(join(tmpdir(),"hub-watch-"));let now=start;const routes=[];
  const store=new AutomationsStore(root,{now:()=>now,route:async(_id,model)=>{routes.push(model);return model==="light"?"claude-code/haiku":"claude-code/opus";},read:async()=>"",run:async()=>"done",...ports});
  await store.initialize();t.after(async()=>{await store.dispose();await rm(root,{recursive:true,force:true});});
  const save=async(extra={})=>{await store.change({action:"save",revision:store.snapshot().revision,automation:{...defaultAutomation,title:"Watch",prompt:"Read three pages.",characterId:MAIN,trigger:{kind:"interval",seconds:DAY/1000},...extra}});return store.snapshot().automations.at(-1);};
  return {root,store,routes,save,job:()=>store.snapshot().automations[0],pass:async ms=>{now+=ms;await store.tick();}};
}

test("at the limit tools are refused and the model is asked to answer; only then is it stopped",()=>{
  const limit=stepLimit(4);
  for(let i=0;i<4;i++){limit.request();assert.equal(limit.refuse(),undefined,"every allowed round can use tools");}
  limit.request();assert.equal(limit.refuse(),LAST_STEP_NOTE);
  limit.request();assert.equal(limit.calls,6);
  assert.throws(()=>limit.request(),/kept calling tools/);
  assert.match(LAST_STEP_NOTE,/final answer now/);assert.match(LAST_STEP_NOTE,/could not be checked/);
});

test("the answer is what was said last, not the words between tool calls",()=>{
  const said=(...texts)=>({type:"assistant/message",data:{message:{content:texts.map(text=>({type:"text",text}))}}});
  assert.equal(finalAnswer([said("I will open the pages."),said(),said("NO_REPLY")]),"NO_REPLY");
  assert.equal(finalAnswer([said("Found it."),{type:"tool/call"},said()]),"Found it.");
  assert.equal(finalAnswer([]),"");
});

test("new tasks get twenty steps and the light model; the user can choose the main one",async t=>{
  const f=await fixture(t);
  await changeSchedule(f.store,MAIN,{action:"save",job:{name:"Price",kind:"task",text:"Look at the price.",when:daily}},zone);
  await changeSchedule(f.store,MAIN,{action:"save",job:{name:"Essay",kind:"task",text:"Write it.",model:"main",when:daily}},zone);
  await changeSchedule(f.store,MAIN,{action:"save",job:{name:"Call",kind:"reminder",text:"Call.",when:daily}},zone);
  const [price,essay,call]=f.store.snapshot().automations;
  assert.deepEqual([price.model,price.maxSteps],["light",TASK_STEPS]);assert.equal(essay.model,"main");assert.deepEqual([call.model,call.maxSteps],[undefined,1]);
  // An iPhone app that does not know the choice keeps it when it saves.
  await changeSchedule(f.store,MAIN,{action:"save",job:{id:essay.id,name:"Essay 2",kind:"task",text:"Write it.",when:daily}},zone);
  assert.equal(f.store.snapshot().automations.find(j=>j.id===essay.id).model,"main");
  await assert.rejects(changeSchedule(f.store,MAIN,{action:"save",job:{name:"x",text:"y",model:"huge",when:daily}},zone),/light .* or main/);
  await changeSchedule(f.store,MAIN,{action:"heartbeat",heartbeat:{enabled:true,checklist:"Mail"}},zone);
  const view=scheduleView(f.store.snapshot(),"UTC",start,(_id,model)=>model==="light"?"haiku":"opus");
  assert.deepEqual(view.jobs.map(j=>[j.name,j.model,j.runsOn]).sort(),[["Call",undefined,undefined],["Essay 2","main","opus"],["Price","light","haiku"]]);
  assert.deepEqual([view.heartbeat.model,view.heartbeat.runsOn],["light","haiku"]);
  assert.match(SCHEDULE_TOOL_DESCRIPTION,/keep light for watches/);assert.match(SCHEDULE_TOOL_DESCRIPTION,/only then say that it is set up/);
});

test("a task runs and is recorded on its own model",async t=>{
  const f=await fixture(t);await f.save({model:"light"});await f.pass(DAY);
  assert.equal(f.job().runs[0].route,"claude-code/haiku");
  assert.throws(()=>validateAutomation({...f.job(),maxSteps:MAX_TASK_STEPS+1}),/maxSteps/);
});

test("light is only a model that a subscription covers",()=>{
  const c=(id,provider,model)=>({id,name:id,route:{provider,model},tools:{mode:"inherit"}}),state=(...characters)=>({revision:0,mainId:"main",voiceId:"voice",unrestrictedId:"free",bindings:{},characters});
  const main=c("main","claude-code","opus"),voice=c("voice","claude-code","haiku");
  assert.equal(lightRoute(state(main,voice)).model,"haiku");
  assert.equal(lightRoute(state(main,c("voice","openrouter","gemini-flash"),c("free","claude-code","haiku"))),undefined,"never one that is paid per use, never the unrestricted one");
  assert.equal(lightRoute(state(main,c("voice","claude-code","opus"))),undefined,"a big model used for voice is not light");
});

test("tasks saved with the old limit are raised once, with a copy of the old list",async t=>{
  const f=await fixture(t);
  await f.save({maxSteps:4});await f.save({maxSteps:6});await f.save({maxSteps:4,trigger:{kind:"once",at:start+DAY}});await f.save({kind:"reminder",maxSteps:1});
  assert.equal(await f.store.raiseTaskLimits(),2);
  assert.deepEqual(f.store.snapshot().automations.map(j=>[j.maxSteps,j.model]),[[TASK_STEPS,"light"],[6,undefined],[TASK_STEPS,undefined],[1,undefined]]);
  assert.equal(JSON.parse(await readFile(join(f.root,"automations.before-steps.json"),"utf8")).automations[0].maxSteps,4);
  await f.save({maxSteps:4});assert.equal(await f.store.raiseTaskLimits(),0);assert.equal(f.store.snapshot().automations.at(-1).maxSteps,4,"a limit chosen later stays");
});

test("more steps do not use up the daily cost of a subscription; a paid model pays for what it used",async t=>{
  const half={trigger:{kind:"interval",seconds:1800},dailyMaxRuns:48,dailyBudget:.5};
  const f=await fixture(t);await f.save(half);for(let i=0;i<20;i++)await f.pass(1800000);
  assert.equal(f.job().runs.length,20);assert.ok(f.job().runs.every(r=>r.estimatedCost===0));
  const paid=await fixture(t,{route:async()=>"openrouter/x",run:async(_job,run)=>{run.steps=2;return "done";}});await paid.save(half);await paid.pass(1800000);
  const run=paid.job().runs[0];assert.equal(run.steps,2);assert.ok(run.estimatedCost>0&&run.estimatedCost<.01);
});

test("a run that hangs is stopped in plain words",async t=>{
  const f=await fixture(t,{runLimitMs:30,run:(_job,_run,signal)=>new Promise((_,reject)=>signal.addEventListener("abort",()=>reject(signal.reason),{once:true}))});
  await f.save();await f.pass(DAY);assert.match(f.job().lastError,/^Stopped: it was not finished after/);assert.equal(f.job().state,"active");
});

test("the alert reaches the iPhone's queue, and one that could not go out is tried again",async t=>{
  const sent=[],root=await mkdtemp(join(tmpdir(),"hub-watch-push-"));t.after(()=>rm(root,{recursive:true,force:true}));
  const push=new NativePushStore(root,async(_device,delivery)=>{sent.push(delivery.event);return "sent";},()=>Date.parse("2026-12-30T09:00:00Z"),"UTC");await push.initialize();
  const f=await fixture(t,{run:async()=>{throw Error("Page is down");},failed:async(job,message,paused)=>["queued","already"].includes(await push.deliver({id:`automation:${job.id}:stopped:${job.runs.at(-1).id}`,sessionId:job.runs.at(-1).sessionId,kind:"automation",status:"failed",title:"Not working · "+job.title,body:(paused?"Paused: ":"Keeps trying: ")+message,category:"reply"}))});
  await f.save();const next=async()=>{await f.pass(DAY);await new Promise(r=>setTimeout(r,60));};
  await next();await next();await next();assert.equal(sent.length,0);assert.equal(f.job().alertedAt,undefined,"no iPhone yet, so nobody was told");
  await push.register({id:"a48fbd31-6d1c-4c8f-95ea-29b6d46cb8a4",token:"ab".repeat(32),origin:"https://hub.example",generation:1,environment:"production"});
  await next();assert.equal(sent.length,1);assert.match(sent[0].title,/^Not working/);assert.ok(f.job().alertedAt);
  await next();assert.equal(sent.length,1,"told once");await next();assert.equal(sent.length,1,"also when it is paused; it then stands under Needs you");assert.equal(f.job().state,"paused");
});

test("a test the user asks for runs while their chat is busy, and nothing else does",async t=>{
  let busy=true;const gate=new BackgroundAdmission(()=>busy),ran=[];
  const f=await fixture(t,{now:()=>Date.now(),admit:asked=>gate.acquire("automations",asked),run:async job=>{ran.push(job.title);return "Nothing needed your attention.";}});
  await f.save({title:"due",trigger:{kind:"once",at:Date.now()}});const asked=await f.save({title:"asked"});
  await f.store.tick();assert.deepEqual(ran,[],"background work waits for the chat");
  await f.store.change({action:"run-once",id:asked.id,revision:f.store.snapshot().revision});
  const since=Date.now();await waitForRun(f.store,asked.id,since,undefined,5000,10);
  assert.deepEqual(ran,["asked"]);assert.equal(ranSince(f.store,asked.id,since),true);
  busy=false;await f.store.tick();assert.ok(ran.includes("due"));
});

test("the real agent loop: a model that keeps opening pages still ends with an answer",{timeout:25000},async t=>{
  const {mountAgentLoopTestDependencies}=await import("../vendor/deepseek-harness/packages/test-support/agent-loop-testkit/src/index.ts");
  const {MockAdapter,textResponse,toolCallResponse}=await import("../vendor/deepseek-harness/packages/core/agent-loop/tests/mock-adapter.ts");
  const {Context}=await native("@deepseek-ai/cordis"),{default:AgentLoop}=await native("@deepseek-ai/dsh-agent-loop"),{default:Persistence}=await native("@deepseek-ai/dsh-session-persistence-jsonl"),{default:Projections}=await native("@deepseek-ai/dsh-session-projection");
  const root=await mkdtemp(join(tmpdir(),"hub-watch-native-")),ctx=new Context();
  t.after(async()=>{await ctx.fiber.dispose();await rm(root,{recursive:true,force:true});});
  await mountAgentLoopTestDependencies(ctx);await ctx.plugin(Projections);await ctx.plugin(Persistence,{root:join(root,"sessions")});await ctx.plugin(AgentLoop,{agents:[]});
  let opened=0;ctx.tools.register({name:"web_fetch",description:"Read a page",parameters:{type:"object",properties:{}},output:{schema:{type:"string"},render:(_a,v)=>[{type:"text",text:String(v)}]},execute:async()=>{opened++;return "page";}});
  const open=n=>()=>toolCallResponse("call-"+n,"web_fetch",{});
  const light=new MockAdapter([open(1),open(2),open(3),textResponse("A new post says the workflow is out.")]),main=new MockAdapter([textResponse("Wrong model")]);
  ctx.llm.registerAdapter(["claude-code"],light);ctx.llm.registerAdapter(["openai-codex"],main);
  const told=[],routes=new Map();
  Object.defineProperty(ctx,"webServer",{value:{register:r=>{routes.set(r.path,r);return ()=>{};}},configurable:true});
  Object.defineProperty(ctx,"connection",{value:{requestRejection:()=>undefined},configurable:true});
  const state={revision:0,mainId:MAIN,voiceId:"voice",unrestrictedId:"free",bindings:{},characters:[
    {id:MAIN,name:"Main",instructions:"",route:{provider:"openai-codex",model:"big"},tools:{mode:"inherit"}},{id:"voice",name:"Voice",instructions:"",route:{provider:"claude-code",model:"haiku"},tools:{mode:"inherit"}}]};
  const characters={ready:Promise.resolve(),validate:async()=>{},store:{root:join(root,"hub-characters"),snapshot:()=>state},nativePush:{publish:async e=>{told.push(e);return true;}}};
  const seeded=new AutomationsStore(join(root,"hub-automations"),{now:()=>Date.now(),route:async()=>"claude-code/haiku",read:async()=>"",run:async()=>""});
  await seeded.initialize();await seeded.raiseTaskLimits();
  await seeded.change({action:"save",revision:-1,automation:{...defaultAutomation,title:"Engine",prompt:"Watch.",characterId:MAIN,model:"light",maxSteps:2,tools:["web_fetch"],trigger:{kind:"interval",seconds:DAY/1000}}});
  await seeded.change({action:"run-once",id:seeded.snapshot().automations[0].id,revision:seeded.snapshot().revision});await seeded.dispose();
  const dispose=installAutomations(ctx,characters);t.after(dispose);
  const until=Date.now()+20000;let saved; // Asked from HUB itself, as below.
  do{assert.ok(Date.now()<until,"the task did not finish");await new Promise(r=>setTimeout(r,100));saved=characters.automationJobs()[0]?.runs[0];}while(!saved||saved.status==="running");
  assert.deepEqual([saved.status,saved.error,saved.result],["completed",undefined,"A new post says the workflow is out."]);
  assert.equal(opened,2,"the third call is refused, not run");assert.equal(saved.steps,4);assert.equal(saved.route,"claude-code/haiku");
  assert.equal(main.requests.length,0);assert.match(JSON.stringify(light.requests[3].messages),/used all its tool calls/);assert.match(JSON.stringify(light.requests[0].messages),/at most 2 rounds/);
  assert.equal(told.find(e=>e.status==="completed").body,"A new post says the workflow is out.");
});

test("an automation joins the agent preset so its task tools are offered", {timeout:25000}, async t => {
  const {mountAgentLoopTestDependencies} = await import("../vendor/deepseek-harness/packages/test-support/agent-loop-testkit/src/index.ts");
  const {MockAdapter, textResponse} = await import("../vendor/deepseek-harness/packages/core/agent-loop/tests/mock-adapter.ts");
  const {Context} = await native("@deepseek-ai/cordis"), {default:AgentLoop} = await native("@deepseek-ai/dsh-agent-loop"), {default:Persistence} = await native("@deepseek-ai/dsh-session-persistence-jsonl"), {default:Projections} = await native("@deepseek-ai/dsh-session-projection");
  const {createScope} = await import("../vendor/deepseek-harness/packages/core/scope/src/index.ts");
  const root = await mkdtemp(join(tmpdir(), "hub-watch-preset-")), ctx = new Context();
  t.after(async () => { await ctx.fiber.dispose(); await rm(root, {recursive: true, force: true}); });
  await mountAgentLoopTestDependencies(ctx); await ctx.plugin(Projections); await ctx.plugin(Persistence, {root: join(root, "sessions")}); await ctx.plugin(AgentLoop, {agents: []});
  // The chat agent preset: a standing scope that owns the shell tool; the root registry alone does not know it.
  const standing = createScope(ctx, {preset: "standard"});
  const tool = (name) => ({name, description: name, parameters: {type: "object", properties: {}}, output: {schema: {type: "string"}, render: (_a, v) => [{type: "text", text: String(v)}]}, execute: async () => name});
  standing.ctx.get("tools").register(tool("read"));
  ctx.tools.register(tool("hub_home_tiles"));
  const mounted = [];
  Object.defineProperty(ctx, "agentPresets", {value: {mount: async agentCtx => { mounted.push(agentCtx); return {id: "standard"}; }, standingKeyFor: async () => standing.key, composedPreset: () => "standard"}, configurable: true});
  const light = new MockAdapter([textResponse("Shell is ready.")]);
  ctx.llm.registerAdapter(["claude-code"], light);
  const told = [], routes = new Map();
  Object.defineProperty(ctx, "webServer", {value: {register: r => { routes.set(r.path, r); return () => {}; }}, configurable: true});
  Object.defineProperty(ctx, "connection", {value: {requestRejection: () => undefined}, configurable: true});
  const state = {revision: 0, mainId: MAIN, voiceId: "voice", unrestrictedId: "free", bindings: {}, characters: [{id: MAIN, name: "Main", instructions: "", route: {provider: "claude-code", model: "haiku"}, tools: {mode: "inherit"}}]};
  const characters = {ready: Promise.resolve(), validate: async () => {}, store: {root: join(root, "hub-characters"), snapshot: () => state}, nativePush: {publish: async e => { told.push(e); return true; }}};
  const seeded = new AutomationsStore(join(root, "hub-automations"), {now: () => Date.now(), route: async () => "claude-code/haiku", read: async () => "", run: async () => ""});
  await seeded.initialize(); await seeded.raiseTaskLimits();
  await seeded.change({action: "save", revision: -1, automation: {...defaultAutomation, title: "Shell", prompt: "Check the watch.", characterId: MAIN, model: "light", maxSteps: 2, tools: ["read", "hub_home_tiles"], allowWrites: true, trigger: {kind: "interval", seconds: DAY / 1000}}});
  await seeded.change({action: "run-once", id: seeded.snapshot().automations[0].id, revision: seeded.snapshot().revision}); await seeded.dispose();
  const dispose = installAutomations(ctx, characters); t.after(dispose);
  const until = Date.now() + 20000; let saved;
  // Asked from HUB itself: reading the file again and again can hold up its saving.
  do { assert.ok(Date.now() < until, "the task did not finish"); await new Promise(r => setTimeout(r, 100)); saved = characters.automationJobs()[0]?.runs[0]; } while (!saved || saved.status === "running");
  assert.equal(saved.status, "completed", saved.error);
  assert.equal(mounted.length, 1, "the run joins the agent preset, whose layer holds the chat tools");
  assert.deepEqual((light.requests[0].tools ?? []).map(tool => tool.name).sort(), ["hub_home_tiles", "read"], "the task lists its own tools, including the preset's file tool");
  assert.doesNotMatch(JSON.stringify(light.requests[0].messages), /Not available now/, "read is not reported missing");
});

// On 2027-01-02 every Heartbeat failed before it began: the job's own script tool
// was named in the list that limits the shared tools, and the tool service refuses that.
test("a heartbeat with an approved script starts, runs it and can use nothing else", {timeout:25000}, async t => {
  const {mountAgentLoopTestDependencies} = await import("../vendor/deepseek-harness/packages/test-support/agent-loop-testkit/src/index.ts");
  const {MockAdapter, textResponse, toolCallResponse} = await import("../vendor/deepseek-harness/packages/core/agent-loop/tests/mock-adapter.ts");
  const {Context} = await native("@deepseek-ai/cordis"), {default:AgentLoop} = await native("@deepseek-ai/dsh-agent-loop"), {default:Persistence} = await native("@deepseek-ai/dsh-session-persistence-jsonl"), {default:Projections} = await native("@deepseek-ai/dsh-session-projection");
  const root = await mkdtemp(join(tmpdir(), "hub-beat-script-")), ctx = new Context(), windows = process.platform === "win32" && !process.env.HUB_TEST_NO_SCRIPT, script = windows ? join(root, "look.cmd") : "C:\\HubTestMissing\\look.cmd";
  // Scripts are Windows files. Elsewhere the run still starts and may ask for it; only its answer is missing.
  if (windows) await writeFile(script, "@echo The disk has room.\r\n");
  t.after(async () => { await ctx.fiber.dispose(); await rm(root, {recursive: true, force: true}); });
  await mountAgentLoopTestDependencies(ctx); await ctx.plugin(Projections); await ctx.plugin(Persistence, {root: join(root, "sessions")}); await ctx.plugin(AgentLoop, {agents: []});
  const tool = name => ({name, description: name, parameters: {type: "object", properties: {}}, output: {schema: {type: "string"}, render: (_a, v) => [{type: "text", text: String(v)}]}, execute: async () => name});
  ctx.tools.register(tool("web_fetch")); ctx.tools.register(tool("pwsh"));
  const light = new MockAdapter([() => toolCallResponse("call-1", "hub_run_script", {script}), textResponse("NO_REPLY")]);
  ctx.llm.registerAdapter(["claude-code"], light);
  Object.defineProperty(ctx, "webServer", {value: {register: () => () => {}}, configurable: true});
  Object.defineProperty(ctx, "connection", {value: {requestRejection: () => undefined}, configurable: true});
  const state = {revision: 0, mainId: MAIN, voiceId: "voice", unrestrictedId: "free", bindings: {}, characters: [{id: MAIN, name: "Main", instructions: "", route: {provider: "claude-code", model: "haiku"}, tools: {mode: "inherit"}}]};
  const characters = {ready: Promise.resolve(), validate: async () => {}, store: {root: join(root, "hub-characters"), snapshot: () => state}, nativePush: {publish: async () => true}};
  const seeded = new AutomationsStore(join(root, "hub-automations"), {now: () => Date.now(), route: async () => "claude-code/haiku", read: async () => "", run: async () => ""});
  await seeded.initialize(); await seeded.raiseTaskLimits();
  await seeded.change({action: "save", revision: -1, automation: {...defaultAutomation, title: "Heartbeat", kind: "heartbeat", prompt: `Run ${script} and look at the answer.`, characterId: MAIN, model: "light", maxSteps: 3, tools: ["web_fetch"], trigger: {kind: "interval", seconds: DAY / 1000}}});
  await seeded.change({action: "script", id: seeded.snapshot().automations[0].id, revision: seeded.snapshot().revision, path: script, approve: true}); await seeded.dispose();
  const dispose = installAutomations(ctx, characters); t.after(dispose);
  const until = Date.now() + 20000; let saved;
  // Asked from HUB itself: reading the file again and again can hold up its saving.
  do { assert.ok(Date.now() < until, "the heartbeat did not finish"); await new Promise(r => setTimeout(r, 50)); saved = characters.automationJobs()[0]?.runs[0]; } while (!saved || saved.status === "running");
  assert.equal(saved.status, "completed", saved.error);
  assert.deepEqual((light.requests[0].tools ?? []).map(t => t.name).sort(), ["hub_run_script", "web_fetch"], "the script tool is offered, a shell is not");
  assert.match(JSON.stringify(light.requests[1].messages), windows ? /The disk has room/ : /no longer there/, "the script was really asked for");
});

test("the phone gets plain words for a fault in HUB, and the real reason for anything else", async t => {
  const fault = 'tools.restrict() names unknown global tool "hub_run_script"; known global tools: ask_user_question, browser_click';
  assert.equal(plainFailure(fault), INTERNAL_FAILURE); assert.equal(plainFailure("Cannot read properties of undefined (reading 'x')"), INTERNAL_FAILURE);
  for (const said of ["Page is down", "CANNOT: the sign-in page is missing", "This script is no longer there: C:\\Tools\\look.ps1", undefined]) assert.equal(plainFailure(said), said);
  const f = await fixture(t, {run: async () => { throw Error(fault); }});
  await changeSchedule(f.store, MAIN, {action: "heartbeat", heartbeat: {enabled: true, checklist: "Mail"}}, zone);
  for (let i = 0; i < 2; i++) await f.pass(1_800_000);
  const jobs = f.store.snapshot().automations, beat = scheduleView(f.store.snapshot(), "UTC", start).heartbeat;
  assert.equal(beat.error, INTERNAL_FAILURE); assert.equal(beat.last.text, INTERNAL_FAILURE);
  assert.equal(jobs[0].runs[0].error, fault, "the record keeps the real reason");
  assert.equal(needsYou({threads: [], projects: [], goals: [], drafts: [], jobs})[0].detail, INTERNAL_FAILURE);
});
