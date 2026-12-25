import {spawn,type ChildProcessWithoutNullStreams} from "node:child_process";
import {mkdir,writeFile} from "node:fs/promises";
import {join} from "node:path";
import {knowledgeEmbeddingModel,knowledgeEmbeddingScript} from "./knowledge-embedding-runtime.ts";
import type {KnowledgeSemanticHit,KnowledgeSimilarityCoverage} from "../knowledge-contract.ts";
type Note={id:string;hash:string;title:string;body:string};
export class KnowledgeEmbeddings {
  private child?:ChildProcessWithoutNullStreams;private ready?:Promise<void>;private sequence=0;
  /** Versions whose text the runtime already has; only changed notes are sent again. */
  private sent=new Map<string,string>();
  private pending=new Map<number,{resolve:(value:any)=>void;reject:(error:Error)=>void}>();
  status="starting";fingerprint="unavailable";
  constructor(readonly python:string,readonly root:string,readonly modelCache=join(root,"models")){}
  start(){if(!this.ready)this.ready=this.launch();return this.ready;}
  private async launch(){
    await mkdir(this.root,{recursive:true});const path=join(this.root,"hub_embeddings.py");await writeFile(path,knowledgeEmbeddingScript);
    this.child=spawn(this.python,["-u",path,this.root,this.modelCache],{windowsHide:true,stdio:["pipe","pipe","pipe"],env:{...process.env,PYTHONIOENCODING:"utf-8"}});const child=this.child;let buffer="";
    return new Promise<void>((resolve,reject)=>{
      const timer=setTimeout(()=>{this.status="unavailable";child.kill();reject(Error("Embedding startup timed out"));},60000);
      child.stdout.on("data",chunk=>{buffer+=chunk.toString();if(buffer.length>4_000_000){child.kill();return;}let end;while((end=buffer.indexOf("\n"))>=0){const line=buffer.slice(0,end);buffer=buffer.slice(end+1);try{const response=JSON.parse(line);if(response.ready){clearTimeout(timer);this.status=knowledgeEmbeddingModel;this.fingerprint=response.fingerprint;resolve();}else{const pending=this.pending.get(response.id);this.pending.delete(response.id);if(response.error)pending?.reject(Error("Embedding failed"));else if(response.missing)pending?.reject(Object.assign(Error("Notes must be sent again"),{missing:response.missing}));else pending?.resolve(response.coverage?{edges:response.scores,coverage:response.coverage}:response.scores);}}catch{}}});child.stderr.resume();
      const fail=()=>{clearTimeout(timer);this.status="unavailable";reject(Error("Embedding runtime unavailable"));for(const pending of this.pending.values())pending.reject(Error("Embedding stopped"));this.pending.clear();};child.on("error",fail);child.on("exit",fail);
    });
  }
  private async request<T>(payload:unknown):Promise<T>{
    await this.start();if(this.pending.size>=4)throw Error("Local semantic indexing is busy; lexical search remains available");const id=++this.sequence;
    return new Promise<T>((resolve,reject)=>{const timer=setTimeout(()=>{this.pending.delete(id);reject(Error("Embedding deadline; local indexing may still finish"));},15000);this.pending.set(id,{resolve:value=>{clearTimeout(timer);resolve(value);},reject:error=>{clearTimeout(timer);reject(error);}});this.child!.stdin.write(JSON.stringify({id,...payload as object})+"\n");});
  }
  /** Sends the text of new and changed notes only; the runtime keeps the rest. */
  private async withNotes<T>(payload:object,notes:readonly Note[]):Promise<T>{
    const slim=(n:Note)=>({id:n.id,hash:n.hash,title:n.title,...(this.sent.get(n.id)===n.hash?{}:{body:n.body})});
    const ask=async()=>{const rows=notes.map(slim),result=this.request<T>({...payload,notes:rows});for(const n of notes)this.sent.set(n.id,n.hash);return await result;};
    try{return await ask();}
    catch(error){const missing=(error as {missing?:string[]}).missing;if(!missing){for(const n of notes)this.sent.delete(n.id);throw error;}for(const id of missing)this.sent.delete(id);return ask();}
  }
  /** Answers with what is indexed; new text is indexed right after the answer. */
  rank(query:string,notes:Note[],limit:number){return this.withNotes<KnowledgeSemanticHit[]>({query,limit},notes);}
  /** Domain centers, typical notes, nearest domain of unfiled notes and groups of unfiled notes. */
  digest(notes:Note[],groups:Record<string,string[]>,threshold=0.6){return this.withNotes<{domains:Record<string,{typical:string[];coherence:number}>;nearest:Record<string,{domain:string|null;score:number}>;clusters:string[][]}>({op:"digest",groups,threshold},notes.slice(0,3000));}
  layout(notes:Note[]){return this.withNotes<{edges:{source:string;target:string;score:number}[];coverage:KnowledgeSimilarityCoverage}>({op:"layout",total:notes.length},[...notes].sort((a,b)=>a.id.localeCompare(b.id)).slice(0,1500));}
  dispose(){this.child?.kill();}
}
