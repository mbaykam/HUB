import {spawn,type ChildProcess} from "node:child_process";
import {mkdir} from "node:fs/promises";
import {homedir} from "node:os";
import {join} from "node:path";
import {findClaude,readClaudeCodeUsage,type ClaudeCodeLimits} from "./claude-code-provider.ts";

/** What the Usage page shows. Claude Code prints its limits on "/usage" without
 * calling a model, so asking costs nothing. These readings are for showing
 * only: whether a chat may use Claude is still decided by the limits that
 * arrive with a reply, because only those say that a limit was reached. */
const FRESH_MS=20_000,WAIT_MS=8_000,GIVE_UP_MS=25_000;
const MONTHS=["jan","feb","mar","apr","may","jun","jul","aug","sep","oct","nov","dec"];

/** "Dec 28, 1:30pm", "Jan 1, 2027, 9am" or "1:30pm", in this computer's time. */
export function resetTime(text:string,now=new Date()):number|undefined{
  const m=text.match(/^(?:([a-z]{3})[a-z]* (\d{1,2})(?:, (\d{4}))?(?:,| at)? )?(\d{1,2})(?::(\d{2}))? ?(am|pm)\b/i);if(!m)return;
  const month=m[1]?MONTHS.indexOf(m[1].toLowerCase()):now.getMonth();if(month<0)return;
  const hour=Number(m[4])%12+(m[6]!.toLowerCase()==="pm"?12:0),at=new Date(m[3]?Number(m[3]):now.getFullYear(),month,m[2]?Number(m[2]):now.getDate(),hour,Number(m[5]??0));
  if(at.getTime()<now.getTime()-60_000){if(!m[1])at.setDate(at.getDate()+1);else if(!m[3])at.setFullYear(at.getFullYear()+1);}
  return Math.floor(at.getTime()/1000);
}

export function parseClaudeUsageText(text:string,now=new Date()):ClaudeCodeLimits|undefined{
  const windows:ClaudeCodeLimits["windows"]=[];
  for(const line of text.split("\n")){
    const m=line.match(/^\s*Current (session|week)(?: \(([^)]*)\))?: (\d+(?:\.\d+)?)% used(?:.*?resets (.+))?$/i);if(!m)continue;
    const part=(m[2]??"").toLowerCase(),id=m[1]!.toLowerCase()==="session"?"five_hour":!part||part==="all models"?"seven_day":part.includes("opus")?"seven_day_opus":part.includes("sonnet")?"seven_day_sonnet":undefined;
    if(!id||windows.some(w=>w.id===id))continue;
    const resetsAt=m[4]?resetTime(m[4],now):undefined;
    windows.push({id,usedPercent:Math.min(100,Number(m[3])),...(resetsAt?{resetsAt}:{})});
  }
  return windows.length?{observedAt:now.toISOString(),windows}:undefined;
}

type Launch=(command:string,args:string[],cwd:string)=>ChildProcess;
const launchClaude:Launch=(command,args,cwd)=>spawn(command,args,{cwd,windowsHide:true,stdio:["ignore","pipe","ignore"],env:{...process.env,CLAUDE_CODE_ENTRYPOINT:"sdk-ts"}});

export async function askClaudeUsage(command:string,launch:Launch=launchClaude):Promise<ClaudeCodeLimits|undefined>{
  const cwd=join(process.env.DSH_HOME??join(homedir(),".dsh"),"hub-claude-code");await mkdir(cwd,{recursive:true});
  return new Promise(resolve=>{
    const proc=launch(command,["-p","/usage","--output-format","json","--no-session-persistence","--strict-mcp-config","--mcp-config",'{"mcpServers":{}}',"--setting-sources",""],cwd);
    let out="";const timer=setTimeout(()=>{proc.kill();},GIVE_UP_MS);
    proc.stdout?.setEncoding("utf8").on("data",chunk=>{if(out.length<262_144)out+=chunk;});
    proc.on("error",()=>{clearTimeout(timer);resolve(undefined);});
    proc.on("close",()=>{clearTimeout(timer);try{const value=JSON.parse(out),last=Array.isArray(value)?value.at(-1):value;resolve(last?.is_error||typeof last?.result!=="string"?undefined:parseClaudeUsageText(last.result));}catch{resolve(undefined);}});
  });
}

/** Newest known limits. A window whose reset time has passed says nothing any more and is left out. */
export function createClaudeUsageReader(input:{saved:()=>Promise<any>;ask:()=>Promise<ClaudeCodeLimits|undefined>;now?:()=>number;waitMs?:number}){
  const now=input.now??Date.now;let asked:ClaudeCodeLimits|undefined,asking:Promise<unknown>|undefined;
  const newest=(saved:any):any=>{
    const own=saved.state==="ready"?saved:undefined;
    if(!asked||own&&Date.parse(asked.observedAt)<=Date.parse(own.observedAt))return own;
    const reached=own?.warning&&own.windows.some((w:any)=>w.status==="rejected"&&w.resetsAt*1000>now());
    return {...asked,...(reached?{warning:own.warning}:{})};
  };
  return async()=>{
    let saved=await input.saved();if(saved.state==="not-configured")return saved;
    const known=newest(saved);
    if(!known||now()-Date.parse(known.observedAt)>FRESH_MS){
      asking??=input.ask().then(value=>{if(value)asked=value;},()=>{}).finally(()=>{asking=undefined;});
      let timer:ReturnType<typeof setTimeout>|undefined;
      await Promise.race([asking,new Promise(done=>{timer=setTimeout(done,input.waitMs??WAIT_MS);})]);clearTimeout(timer);
      saved=await input.saved();
    }
    const value=newest(saved);if(!value)return saved;
    const windows=value.windows.filter((w:any)=>!w.resetsAt||w.resetsAt*1000>now());
    return windows.length?{state:"ready" as const,observedAt:value.observedAt,windows,...(value.warning?{warning:value.warning}:{})}:{state:"error" as const,message:"Claude's limits could not be checked just now."};
  };
}

export const readFreshClaudeCodeUsage=createClaudeUsageReader({saved:()=>readClaudeCodeUsage(),ask:async()=>{const command=findClaude();return command?askClaudeUsage(command):undefined;}});
