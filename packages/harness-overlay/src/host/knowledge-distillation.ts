import type {KnowledgeCuration,KnowledgeSettings,KnowledgeSource} from "../knowledge-contract.ts";
import {KNOWLEDGE_MESSAGE_LABEL,genuineUserText} from "./knowledge-evidence.ts";
import {digest,validatePlan,type KnowledgeStore} from "./knowledge-store.ts";
import {redactKnowledgeSecrets} from "./knowledge-secrets.ts";

function userEvidence(source:KnowledgeSource):string[]{
  if(source.channel==="hub-worker-result"||source.authorRole==="assistant")return [];
  if(source.spans)return source.spans.filter(s=>s.role==="user").map(s=>s.userText??genuineUserText(s.text));
  const at=source.content.indexOf(KNOWLEDGE_MESSAGE_LABEL);
  if(at>=0)try{return JSON.parse(source.content.slice(at+KNOWLEDGE_MESSAGE_LABEL.length)).filter((m:any)=>m.role==="user"&&typeof m.text==="string").map((m:any)=>genuineUserText(m.text));}catch{return [];}
  return source.authorRole==="user"?[genuineUserText(source.content)]:[];
}
/** A guard against a runaway answer, not a target: the librarian is not told this number. */
export const MOST_MEMORIES=20;
export function validateMemories(value:unknown,source:KnowledgeSource){
  if(value===undefined)return;
  const quotes=userEvidence(source);
  if(!Array.isArray(value)||value.length>MOST_MEMORIES)throw Error("Too many memory excerpts in one pass");
  for(const m of value){
    const fromAsset=m?.assetId!==undefined;
    const validAsset=fromAsset&&typeof m.assetId==="string"&&source.assets?.some(a=>a.id===m.assetId)&&source.assetExcerpts?.some(e=>e.assetId===m.assetId&&e.text.includes(m.evidence))&&["learning","projects"].includes(m.category);
    if(m?.supersedes!==undefined&&(typeof m.supersedes!=="string"||!/^memory-[a-f0-9]{32}$/.test(m.supersedes)))throw Error("A replaced memory must be an earlier extracted memory note");
    if(!m||Object.keys(m).some(k=>!["title","category","evidence","assetId","supersedes"].includes(k))||typeof m.title!=="string"||m.title.trim().length<3||m.title.length>120||/[\[\]<>\r\n]/.test(m.title)||!["preferences","decisions","projects","learning","people","life"].includes(m.category)||typeof m.evidence!=="string"||m.evidence.trim().length<12||m.evidence.length>1200||(fromAsset?!validAsset:!quotes.some(q=>q.includes(m.evidence))))throw Error("Memory must quote a genuine user passage or a verified attachment excerpt; document claims and assistant guesses are not user facts");
    if(redactKnowledgeSecrets(m.evidence)!==m.evidence||redactKnowledgeSecrets(m.title)!==m.title||/\[REDACTED[_A-Z]*\]/.test(m.evidence))throw Error("Credentials do not belong in extracted memory notes");
  }
}
const normalized=(text:string)=>text.normalize("NFKC").toLocaleLowerCase().replace(/[\p{P}\p{S}\s]+/gu," ").trim();
/** New, extractive notes only. The host writes the exact user quote, never a
 * model-authored replacement for an existing note. Existing journal admission,
 * recovery, provenance, original protection and undo own all writes. */
export async function distillMemories(store:KnowledgeStore,plan:KnowledgeCuration,source:KnowledgeSource,settings:KnowledgeSettings,passId=source.id){
  validateMemories(plan.memories,source);
  if(!plan.memories?.length)return {count:0};
  if(settings.extractMemories===false)throw Error("Memory extraction is disabled");
  if(plan.decision!=="organize")throw Error("Skipped sources cannot create memories");
  await store.admission.assert(source);
  if((await store.retiredEvidence()).some(t=>t.recordId===source.conversationId&&source.completedAt<=t.at))throw Error("Retired conversation evidence cannot create new memories");
  const notes=(await store.scan()).filter(n=>n.kind!=="conversation"),titles=new Set(notes.map(n=>normalized(n.title))),quotes=notes.map(n=>normalized(n.body));
  const dates=await store.noteDates();
  const changes=[],replaced:{oldId:string;newId:string}[]=[],known=new Set(notes.map(n=>n.id));
  for(const m of plan.memories){
    if(!settings.categories.includes(m.category))throw Error("Memory category is disabled");
    const body=m.evidence.trim(),quote=normalized(body),title=normalized(m.title);
    if(quotes.some(q=>q.includes(quote)))continue;
    // The same subject with new words is news ("Kira" went up), not a copy;
    // skipping it by title lost every changed fact. The date tells them apart.
    let name=m.title.trim();
    if(titles.has(title)){name=`${name.slice(0,100)} (${new Date(source.completedAt).toISOString().slice(0,10)})`;if(titles.has(normalized(name)))continue;}
    titles.add(normalized(name));quotes.push(quote);
    const id="memory-"+digest(passId+"\0"+quote).slice(0,32);
    // A newer statement of the same fact (moved, changed job, new preference):
    // the older memory stays, marked outdated from today, never rewritten.
    if(m.supersedes&&known.has(m.supersedes)&&m.supersedes!==id&&(dates[m.supersedes]??0)<=source.completedAt)replaced.push({oldId:m.supersedes,newId:id});
    changes.push({id,title:name,body,expectedHash:null,category:m.category,links:[],...(m.assetId?{media:[{id:m.assetId,caption:source.assets!.find(a=>a.id===m.assetId)!.name}]}:{})});
  }
  const derived={...source,id:"distill-"+digest(passId)};
  // Recovery checks the durable receipt before deduplication, including undo;
  // replay never recreates a deleted or operator-reverted memory.
  const receipt=await store.revisionForSource(derived.id);
  if(receipt)return {revision:receipt.state==="committed"?receipt.id:undefined,count:receipt.state==="committed"?receipt.count:0};
  if(!changes.length)return {count:0};
  const notePlan={decision:"update-knowledge" as const,reason:plan.reason,changes};validatePlan(notePlan);
  const revision=await store.apply(notePlan,derived);
  if(revision&&replaced.length)await store.recordSupersessions(replaced.map(r=>({...r,revision,at:Date.now()})));
  return {revision:revision??undefined,count:changes.length};
}
