import type {KnowledgeSettings} from "../knowledge-contract.ts";
import type {KnowledgeAssets} from "./knowledge-assets.ts";

/** The model that may see saved photos: none until the owner turns that on,
 * and none while Knowledge does not organize by itself. */
export function photoModel(settings:KnowledgeSettings){
  return settings.describePhotos===true&&settings.enabled&&settings.mode==="automatic"?{provider:settings.provider,model:settings.model}:undefined;
}

/** Reads saved files that have no current text, one by one, only while nobody
 * is talking to HUB. It stops after the file at hand when a chat or call
 * starts, and goes on once it has been quiet for a while. Each text is saved
 * with its file, so a restart goes on where this stopped. */
export async function readFilesWhenQuiet(assets:Pick<KnowledgeAssets,"readWaiting">,busy:()=>boolean,signal:AbortSignal,looks:()=>number,{quietMs=60_000,checkMs=2000,pauseMs=2500}={}){
  const wait=(ms:number)=>new Promise<void>(done=>{const end=()=>{clearTimeout(timer);signal.removeEventListener("abort",end);done();},timer=setTimeout(end,ms);timer.unref?.();signal.addEventListener("abort",end,{once:true});});
  let quietSince=Date.now();
  while(!signal.aborted){
    if(busy())quietSince=Date.now();
    if(Date.now()-quietSince<quietMs){await wait(checkMs);continue;}
    const turn=new AbortController(),stop=()=>turn.abort(),watch=setInterval(()=>{if(busy())stop();},checkMs);watch.unref?.();
    signal.addEventListener("abort",stop,{once:true});
    try{await assets.readWaiting(turn.signal,pauseMs,looks());}finally{clearInterval(watch);signal.removeEventListener("abort",stop);}
    if(!turn.signal.aborted)return;
    quietSince=Date.now();
  }
}
