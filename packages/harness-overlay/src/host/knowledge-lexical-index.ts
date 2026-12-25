/**
 * Recall-preserving three-letter candidate filtering adapted from Graphify 0.9.91:
 * graphify/serve.py, _get_trigram_index / _trigram_candidates, commit
 * 10130e79ed9caf8f60d998073e097531eaa1a395.
 * Copyright 2026 Safi Shamsi and the Graphify contributors. Apache-2.0.
 * See resources/licenses/graphify-NOTICE and graphify-LICENSE.
 *
 * HUB changes: TypeScript; title AND complete body; one EN/TR fold; word
 * beginnings instead of every trigram, because whole words are compared;
 * incremental edit/deletion invalidation; bounded memory with full-scan
 * fallback. Candidates are always re-scored; they are never semantic truth.
 */
import {knowledgeWords,rankWords,wordStart,type KnowledgeWords} from "./knowledge-words.ts";
import {setImmediate as yieldImmediate} from "node:timers/promises";

interface RecordText {id:string;title:string;body:string}
/** Different words only, so a long record stays small in memory. */
interface Entry extends RecordText {
  words:{title:KnowledgeWords;body:KnowledgeWords;length:number};
  grams?:Set<string>;
  chars:number;
}
interface IndexLimits {maxChars:number;maxPostings:number;maxRecordChars:number}


/** Derived and process-local. No model call, disk write, or canonical identity. */
export class KnowledgeLexicalIndex {
  private readonly entries=new Map<string,Entry>();
  private readonly postings=new Map<string,Set<string>>();
  private readonly fallback=new Set<string>();
  private chars=0;
  private postingCount=0;
  private generation=0;
  private readonly limits:IndexLimits;
  private rankingTail:Promise<unknown>=Promise.resolve();

  constructor(limits:Partial<IndexLimits>={}){
    this.limits={maxChars:4_000_000,maxPostings:1_000_000,maxRecordChars:128_000,...limits};
  }

  private remove(id:string){
    const entry=this.entries.get(id);
    if(!entry)return;
    for(const gram of entry.grams??[]){
      const bucket=this.postings.get(gram)!;
      if(bucket.delete(id))this.postingCount--;
      if(!bucket.size)this.postings.delete(gram);
    }
    this.chars-=entry.chars;
    this.fallback.delete(id);
    this.entries.delete(id);
  }

  private *syncSteps(notes:readonly RecordText[]){
    const current=new Map(notes.map(note=>[note.id,note]));
    let changed=false;
    for(const [id,entry] of this.entries){
      const note=current.get(id);
      if(!note||entry.title!==note.title||entry.body!==note.body){this.remove(id);changed=true;yield;}
    }
    for(const note of notes){
      if(this.entries.has(note.id))continue;
      const words={title:knowledgeWords(note.title),body:knowledgeWords(note.body),length:note.body.length};
      const entry:Entry={id:note.id,title:note.title,body:note.body,words,chars:0};
      // Huge records remain fully searchable without an unbounded postings set.
      if(note.title.length+note.body.length<=this.limits.maxRecordChars){
        const chars=note.title.length+note.body.length;
        if(this.chars+chars<=this.limits.maxChars){
          const grams=new Set([...words.title.keys(),...words.body.keys()]);
          if(this.postingCount+grams.size<=this.limits.maxPostings){
            Object.assign(entry,{grams,chars});
            this.chars+=chars;
            for(const gram of grams){
              let bucket=this.postings.get(gram);
              if(!bucket)this.postings.set(gram,bucket=new Set());
              bucket.add(note.id);this.postingCount++;
            }
          }
        }
      }
      if(!entry.grams)this.fallback.add(note.id);
      this.entries.set(note.id,entry);changed=true;
      yield;
    }
    if(changed)this.generation++;
  }
  sync(notes:readonly RecordText[]){for(const _ of this.syncSteps(notes)){/* Synchronous compatibility for pure ranking callers. */}}
  /** Host queries build a cold index in cooperative slices. Keep preparation
   * and ranking in one generation so concurrent edits cannot mix snapshots. */
  withSnapshot<T>(notes:readonly RecordText[],rank:()=>T):Promise<T>{
    const next=this.rankingTail.then(async()=>{
      await yieldImmediate();let until=Date.now()+8;
      for(const _ of this.syncSteps(notes))if(Date.now()>=until){await yieldImmediate();until=Date.now()+8;}
      return rank();
    });this.rankingTail=next.catch(()=>{});return next;
  }

  /** undefined means scan all, NOT no hits. Non-indexed records always survive. */
  candidates(tokens:readonly string[]):Set<string>|undefined{
    const result=new Set(this.fallback);
    for(const token of tokens){
      if(token.length<3)return undefined;
      const bucket=this.postings.get(wordStart(token));
      if(!bucket)continue;
      // A common term makes the index no cheaper than the exact scan.
      if(bucket.size>this.entries.size*.10)return undefined;
      for(const id of bucket)result.add(id);
    }
    return result;
  }

  rank(notes:readonly RecordText[],tokens:readonly string[]){
    this.sync(notes);
    const candidates=this.candidates(tokens);
    const texts=notes.filter(note=>!candidates||candidates.has(note.id)).map(note=>({id:note.id,...this.entries.get(note.id)!.words}));
    return rankWords(tokens,texts,notes.length).map(({text,share,score})=>({id:text.id,share,score}));
  }

  get coverage(){return {generation:this.generation,records:this.entries.size,indexed:this.entries.size-this.fallback.size,fallback:this.fallback.size,normalizedChars:this.chars,postings:this.postingCount};}
}
