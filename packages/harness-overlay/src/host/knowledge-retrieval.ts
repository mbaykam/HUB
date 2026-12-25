import type {KnowledgeSemanticHit} from "../knowledge-contract.ts";
import type {KnowledgeDomainState} from "../knowledge-domain-contract.ts";
import {knowledgeTextForms} from "./knowledge-recall.ts";
import {knowledgeQueryWords,knowledgeWords,rankWords} from "./knowledge-words.ts";
import type {KnowledgeLexicalIndex} from "./knowledge-lexical-index.ts";
/** The question's own spelling of its subject words, for finding a passage. */
export const terms=(query:string)=>[...new Set(knowledgeTextForms(query).flatMap(q=>q.match(/[\p{L}\p{N}]{2,40}/gu)??[]))].filter(t=>knowledgeQueryWords(t).length).slice(0,80);
const words=(text:string)=>" "+text.replace(/[^\p{L}\p{N}]+/gu," ").trim()+" ";
/** share: how much of the question its words cover; similarity: closeness in meaning. Both 0 to 1. */
export interface RankedKnowledge {kind:"lexical"|"semantic"|"domain-navigation"|"linked";score:number;share?:number;similarity?:number;chunk?:KnowledgeSemanticHit["chunk"];via?:string}

/** Adds the notes the top three hits are linked to (one hop, at most three),
 * scored at half their parent's score, then keeps the best `limit`. */
export function expandKnowledgeLinks<T extends {id:string;modifiedAt:number;retrieval:RankedKnowledge}>(ranked:T[],notes:readonly Omit<T,"retrieval">[],relations:readonly {source:string;target:string}[],limit:number):T[]{
  if(!ranked.length||!relations.length)return ranked;
  const have=new Set(ranked.map(n=>n.id)),byId=new Map(notes.map(n=>[n.id,n])),added:T[]=[];
  for(const hit of ranked.slice(0,3)){
    for(const r of relations){
      const other=r.source===hit.id?r.target:r.target===hit.id?r.source:undefined;
      const note=other?byId.get(other):undefined;
      if(!note||have.has(note.id)||added.length>=3)continue;
      have.add(note.id);added.push({...note,retrieval:{kind:"linked",score:hit.retrieval.score*.5,via:hit.id}} as T);
    }
  }
  return [...ranked,...added].sort((a,b)=>b.retrieval.score-a.retrieval.score||b.modifiedAt-a.modifiedAt||a.id.localeCompare(b.id)).slice(0,limit);
}
export function fuseKnowledgeRanks<T extends {id:string;title:string;body:string;modifiedAt:number}>(notes:T[],query:string,registry:KnowledgeDomainState,semantic:KnowledgeSemanticHit[],limit:number,index?:KnowledgeLexicalIndex){
  const asked=knowledgeQueryWords(query),queries=knowledgeTextForms(query).map(words),requested=new Set(registry.domains.filter(d=>[d.title,...d.aliases].some(alias=>knowledgeTextForms(alias).some(a=>a.length>=2&&queries.some(q=>q.includes(words(a)))))).map(d=>d.id));
  const domains=new Map(registry.domains.map(d=>[d.id,d])),memberships=new Map<string,Set<string>>();
  for(const m of registry.memberships){if(!memberships.has(m.nodeId))memberships.set(m.nodeId,new Set());const seen=new Set<string>();let d=domains.get(m.domainId);while(d&&!seen.has(d.id)){seen.add(d.id);memberships.get(m.nodeId)!.add(d.id);d=domains.get(d.parentId??d.mergedInto??"");}}
  const lexical=index?index.rank(notes,asked):rankWords(asked,notes.map(n=>({id:n.id,title:knowledgeWords(n.title),body:knowledgeWords(n.body),length:n.body.length})),notes.length).map(({text,share,score})=>({id:text.id,share,score}));
  const known=new Set(notes.map(n=>n.id)),lex=new Map(lexical.filter(n=>n.score>0).map(n=>[n.id,n])),sem=new Map(semantic.filter(h=>known.has(h.id)&&Number.isFinite(h.score)&&h.score>=SIMILAR.shown).map(h=>[h.id,h]));
  // Close in meaning counts for more when a note stands out from the rest.
  const usual=semantic.filter(h=>known.has(h.id)).map(h=>h.score).sort((a,b)=>b-a)[3]??1;
  return notes.map(note=>{
    const ids=memberships.get(note.id)??new Set<string>(),l=lex.get(note.id),s=sem.get(note.id),share=l?.share??0,similarity=s?s.score+Math.min(.1,Math.max(0,s.score-usual)/2):0;
    let score=(l?Math.min(1,l.score)*.5:0)+(s?(s.score-SIMILAR.shown)/(1-SIMILAR.shown)+.05:0);
    if([...ids].some(id=>requested.has(id)))score+=.05;
    if(score>0&&[...ids].some(id=>domains.get(id)?.status==="active"))score+=.001;
    const chunk=s?.chunk&&s.chunk.kind==="body"&&Number.isInteger(s.chunk.start)&&s.chunk.start>=0&&s.chunk.end>s.chunk.start&&s.chunk.end<=note.body.length?s.chunk:undefined;
    return {...note,retrieval:{kind:s?"semantic":l?"lexical":"domain-navigation",score,share,similarity,...(chunk?{chunk}:{})} as RankedKnowledge};
  }).filter(n=>n.retrieval.score>0).sort((a,b)=>b.retrieval.score-a.retrieval.score||b.modifiedAt-a.modifiedAt||a.id.localeCompare(b.id)).slice(0,limit);
}
/** Below this, two texts are close only by chance. */
const SIMILAR={shown:.35};
/** Whether a hit is about what was asked, or only the nearest thing there is:
 * enough of the subject words, or close in meaning, or some of both. */
export const isRelevant=(hit:Pick<RankedKnowledge,"share"|"similarity">,needed=1)=>(hit.share??0)/.34+Math.max(0,(hit.similarity??0)-.25)/.25>=needed;
export function knowledgeExcerptSpans(body:string,query:string,budget=1200,chunk?:KnowledgeSemanticHit["chunk"]){
  if(body.length<=budget)return [{start:0,end:body.length,text:body}];
  const positions=chunk?.kind==="body"&&chunk.start>=0&&chunk.end<=body.length?[chunk.start]:terms(query).map(t=>body.toLocaleLowerCase("tr").lastIndexOf(t)).filter(p=>p>=0).sort((a,b)=>b-a);
  let start=Math.max(0,(positions[0]??0)-Math.min(200,Math.floor(budget/4)));if(start>0&&/[\uDC00-\uDFFF]/.test(body[start]!))start--;let end=Math.min(body.length,start+budget);if(end<body.length&&/[\uDC00-\uDFFF]/.test(body[end]!))end--;
  return [{start,end,text:body.slice(start,end)}];
}
/** The runtime has no exposed tokenizer here; estimate explicitly and enforce
 * an independent hard UTF-8 ceiling. Sparse results retain a read action. */
export function boundKnowledgePayload<T extends {id:string;title:string;reason:string}>(records:T[],maxTokens=2000,maxBytes=12800){const kept:(T|{id:string;title:string;reason:string;readRequired:true})[]=[];for(const record of records.slice(0,7)){const candidates=[record,{id:record.id,title:record.title,reason:record.reason,readRequired:true as const}];for(const candidate of candidates){const bytes=Buffer.byteLength(JSON.stringify([...kept,candidate]));if(bytes<=maxBytes&&Math.ceil(bytes/3)<=maxTokens){kept.push(candidate);break;}}}const bytes=Buffer.byteLength(JSON.stringify(kept));return {records:kept,bytes,tokens:Math.ceil(bytes/3),measurement:"estimated-from-utf8" as const};}
