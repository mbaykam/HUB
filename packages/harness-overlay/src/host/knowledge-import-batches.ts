import {mkdir,readFile,readdir,lstat,open,rename,rm} from "node:fs/promises";
import {createReadStream} from "node:fs";
import type {IncomingMessage,Server} from "node:http";
import {join,basename} from "node:path";
import {createHash,randomUUID} from "node:crypto";
import type {KnowledgeConversation,KnowledgeSource,KnowledgeAsset} from "../knowledge-contract.ts";
import {atomicJson,digest,type KnowledgeStore} from "./knowledge-store.ts";
import {previewKnowledgeImport} from "./knowledge-import.ts";
import {ImportedHistory} from "./knowledge-import-stream.ts";
import {conversationSources} from "./knowledge-archive.ts";

interface ImportOperation {id:string;at:number;state:"prepared"|"committed"|"conflict";recordIds:string[];queued?:boolean;archiveOnly?:true;error?:string}
interface ImportManifest {
  version:1;parserVersion:1;id:string;filename:string;sha256:string;bytes:number;at:number;
  state:"previewed"|"archived"|"failed";recordsHash?:string;conversations:number;messages:number;
  warnings:string[];error?:string;operations:ImportOperation[];
  /** Conversations are kept line by line with a small index, so a large export
   * is never read whole. Batches from before this have one records.json. */
  indexed?:true;
}
interface ImportRow {id:string;title:string;channel:string;createdAt:number;updatedAt:number;messages:number;estimatedCalls:number;inputBytes:number;contentHash:string;offset:number;length:number;hash:string}
/** What a phone or a disk can still handle in one go; larger ZIPs need another format anyway. */
export const IMPORT_LIMIT=4_000_000_000;
const patient=new Map<Server,{uploads:number;limit:number}>();
/** Node ends a request that takes more than five minutes to arrive, and a big
 * archive over a phone's connection does. That limit rests while one arrives. */
export async function withoutTimeLimit<T>(request:IncomingMessage,task:()=>Promise<T>):Promise<T>{
  const server=(request.socket as {server?:Server}|undefined)?.server;if(!server)return task();
  const now=patient.get(server)??{uploads:0,limit:server.requestTimeout};patient.set(server,now);
  now.uploads++;server.requestTimeout=0;
  try{return await task();}finally{if(!--now.uploads){server.requestTimeout=now.limit;patient.delete(server);}}
}
const validId=(id:unknown):id is string=>typeof id==="string"&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(id);
const bytesHash=(bytes:Uint8Array)=>createHash("sha256").update(bytes).digest("hex");
/** Comparison excludes an export envelope and resolved local file paths, while
 * retaining every message, branch, date, role and explicit attachment pointer. */
export function importedContentHash(record:KnowledgeConversation){return digest(JSON.stringify({id:record.id,externalId:record.externalId,title:record.title,channel:record.channel,messages:record.messages.map(m=>({id:m.id,role:m.role,text:m.text,at:m.at,parent:m.parent??null,branch:m.branch??null,interrupted:m.interrupted??false,refs:[...(m.importRefs??[])].sort(),media:[...(m.importMediaHashes??[])].sort()}))}));}
/** Bind only explicit pointers on THIS message. Ambiguous basenames/IDs are
 * retained in the exact ZIP, never guessed onto a conversation or all messages. */
export function importedMediaMatches(refs:readonly string[],names:readonly string[]){
  const normalized=names.map(name=>name.replace(/\\/g,"/").normalize("NFC")),indices=new Set<number>(),unresolved:string[]=[];
  for(const raw of refs){
    const ref=raw.replace(/^(?:sediment|file-service):\/\//,"").trim().replace(/\\/g,"/").normalize("NFC");
    let matches=normalized.flatMap((name,i)=>name===ref?[i]:[]);
    if(!matches.length){const file=basename(ref);matches=normalized.flatMap((name,i)=>basename(name)===file?[i]:[]);}
    if(!matches.length&&/^file[-_][a-zA-Z0-9-]+$/.test(ref))matches=normalized.flatMap((name,i)=>{const file=basename(name);return file.startsWith(ref)&&/^[._-]/.test(file.slice(ref.length))?[i]:[];});
    if(matches.length===1)indices.add(matches[0]!);else unresolved.push(raw);
  }
  return {indices:[...indices],unresolved};
}

const importRow=(r:KnowledgeConversation,offset:number,length:number,hash:string):ImportRow=>({id:r.id,title:r.title,channel:r.channel,createdAt:r.createdAt,updatedAt:r.updatedAt,messages:r.messages.length,estimatedCalls:r.messages.reduce((n,m)=>n+Math.ceil(m.text.length/14000),0),inputBytes:r.messages.reduce((n,m)=>n+Buffer.byteLength(m.text),0),contentHash:importedContentHash(r),offset,length,hash});
/** Persistent, private quarantine. Upload bytes and parser output stay outside
 * the vault and all retrieval until the operator admits a selected pilot. */
export class KnowledgeImportBatches {
  constructor(readonly store:KnowledgeStore,readonly enqueue:(source:KnowledgeSource)=>Promise<boolean>,readonly prices?:()=>{inputPrice:number;outputPrice:number}){}
  private directory(id:string){if(!validId(id))throw Error("Invalid import batch");return join(this.store.root,"import-batches",id);}
  private async manifest(id:string):Promise<ImportManifest>{
    const directory=this.directory(id);if((await lstat(directory)).isSymbolicLink())throw Error("Linked import batch");
    const value=JSON.parse(await readFile(join(directory,"manifest.json"),"utf8"));
    if(value?.version!==1||value.parserVersion!==1||value.id!==id||!/^[a-f0-9]{64}$/.test(value.sha256)||!["previewed","archived","failed"].includes(value.state)||!Array.isArray(value.operations)||!Array.isArray(value.warnings))throw Error("Invalid import manifest; preserve the original upload");return value;
  }
  private save(manifest:ImportManifest){return atomicJson(join(this.directory(manifest.id),"manifest.json"),manifest);}
  private async rows(manifest:ImportManifest):Promise<ImportRow[]>{
    if(!manifest.recordsHash)return [];
    const raw=await readFile(join(this.directory(manifest.id),manifest.indexed?"index.json":"records.json"),"utf8");if(digest(raw)!==manifest.recordsHash)throw Error("Import preview changed; preserve the upload and review the batch");
    const value=JSON.parse(raw);if(!Array.isArray(value)||value.some(r=>!/^conversation-[a-f0-9]{32}$/.test(r?.id)||!manifest.indexed&&!Array.isArray(r.messages))||new Set(value.map(r=>r.id)).size!==value.length)throw Error("Invalid parsed import records");
    return manifest.indexed?value:value.map((r:KnowledgeConversation)=>importRow(r,0,0,""));
  }
  private async one(manifest:ImportManifest,row:ImportRow):Promise<KnowledgeConversation>{
    if(!manifest.indexed)return JSON.parse(await readFile(join(this.directory(manifest.id),"records.json"),"utf8")).find((r:KnowledgeConversation)=>r.id===row.id);
    const file=await open(join(this.directory(manifest.id),"records.jsonl"),"r");
    try{const buffer=Buffer.alloc(row.length);await file.read(buffer,0,row.length,row.offset);if(bytesHash(buffer)!==row.hash)throw Error("Import preview changed; preserve the upload and review the batch");return JSON.parse(buffer.toString("utf8"));}finally{await file.close();}
  }
  private async verifyUpload(manifest:ImportManifest){
    const path=join(this.directory(manifest.id),"upload.bin"),hash=createHash("sha256");let bytes=0;
    for await(const chunk of createReadStream(path)){hash.update(chunk);bytes+=chunk.length;}
    if(bytes!==manifest.bytes||hash.digest("hex")!==manifest.sha256)throw Error("Original upload integrity check failed");
    return path;
  }
  private receiving=new Set<string>();
  /** Takes in the upload before anything else: a slow phone must not hold up a
   * backup, and an upload that stops halfway leaves nothing behind. */
  private async receive(upload:Buffer|AsyncIterable<Uint8Array>){
    const folder=join(this.store.root,"cache","incoming-imports"),name=randomUUID()+".bin",path=join(folder,name),hash=createHash("sha256");let bytes=0;
    this.receiving.add(name);
    try{
      await mkdir(folder,{recursive:true});
      // Parts from before a restart belong to nobody.
      for(const old of await readdir(folder))if(!this.receiving.has(old))await rm(join(folder,old),{force:true});
      const file=await open(path,"wx",0o600);
      try{for await(const chunk of Buffer.isBuffer(upload)?[upload]:upload){bytes+=chunk.length;if(bytes>IMPORT_LIMIT)throw Error("This history is larger than 4 GB");hash.update(chunk);await file.writeFile(chunk);}}finally{await file.close();}
      if(!bytes)throw Error("Choose a JSON, HTML or ZIP history");
      return {path,bytes,sha256:hash.digest("hex"),done:async()=>{this.receiving.delete(name);await rm(path,{force:true});}};
    }catch(error){this.receiving.delete(name);await rm(path,{force:true});throw error;}
  }
  /** Keeps the exact upload and lists its conversations. The upload may be a
   * stream; neither it nor its conversations are ever held in memory whole. */
  async stage(upload:Buffer|AsyncIterable<Uint8Array>,filename:string){
    if(! /\.(zip|json|html)$/i.test(filename))throw Error("Choose a JSON, HTML or ZIP history");
    const received=await this.receive(upload);
    try{return await this.keep(received,filename);}finally{await received.done();}
  }
  private keep(received:{path:string;bytes:number;sha256:string},filename:string){return this.store.mutations.run(async()=>{
    const id=randomUUID(),directory=this.directory(id),manifest:ImportManifest={version:1,parserVersion:1,id,filename:basename(filename.replace(/\\/g,"/")).slice(0,200),sha256:received.sha256,bytes:received.bytes,at:Date.now(),state:"failed",conversations:0,messages:0,warnings:[],operations:[],indexed:true};
    await mkdir(join(this.store.root,"import-batches"),{recursive:true});if((await lstat(join(this.store.root,"import-batches"))).isSymbolicLink())throw Error("Import quarantine must be a real directory");
    await mkdir(directory);
    const path=join(directory,"upload.bin");await rename(received.path,path);await this.save(manifest);
    try{await this.parse(manifest,path);manifest.state="previewed";}catch(e){manifest.error=String((e as Error).message).slice(0,500);}
    await this.save(manifest);return this.preview(id);
  });}
  private async parse(manifest:ImportManifest,path:string){
    const directory=this.directory(manifest.id),history=await ImportedHistory.open(path,manifest.filename),lines=await open(join(directory,"records.jsonl"),"wx",0o600);
    const rows=new Map<string,ImportRow>(),warnings=new Set<string>(),hashes=new Map<number,string|undefined>();let offset=0;
    try{
      for await(const item of history.items()){
        const preview=previewKnowledgeImport([item]);for(const warning of preview.warnings)warnings.add(warning);
        for(const record of preview.records){
          for(const message of record.messages){
            const found:string[]=[];
            for(const i of importedMediaMatches(message.importRefs??[],history.media).indices){
              if(!hashes.has(i)){const data=await history.mediaBytes(i);if(!data)warnings.add("Attachments larger than 25 MB stay in the kept archive.");hashes.set(i,data&&bytesHash(data));}
              if(hashes.get(i))found.push(hashes.get(i)!);
            }
            if(found.length)message.importMediaHashes=found;
          }
          const line=Buffer.from(JSON.stringify(record)),row=importRow(record,offset,line.length,bytesHash(line)),old=rows.get(record.id);
          if(old){if(old.contentHash!==row.contentHash)throw Error("This archive contains conflicting versions of the same conversation; exact upload retained for review");continue;}
          await lines.writeFile(line);await lines.writeFile("\n");offset+=line.length+1;rows.set(record.id,row);
        }
      }
    }finally{await lines.close();await history.close();}
    const list=[...rows.values()];await atomicJson(join(directory,"index.json"),list);
    manifest.recordsHash=digest(JSON.stringify(list));manifest.conversations=list.length;manifest.messages=list.reduce((n,r)=>n+r.messages,0);manifest.warnings=[...warnings];
  }  async list(offset=0){
    if(!Number.isSafeInteger(offset)||offset<0)throw Error("Invalid import page");
    const directory=join(this.store.root,"import-batches"),files=await readdir(directory,{withFileTypes:true}).catch((e:any)=>{if(e.code!=="ENOENT")throw e;return [];});
    const records=await Promise.all(files.filter(f=>f.isDirectory()&&!f.isSymbolicLink()&&validId(f.name)).map(f=>this.manifest(f.name)));
    records.sort((a,b)=>b.at-a.at);return {batches:records.slice(offset,offset+20).map(({recordsHash,operations,...m})=>({...m,unfinished:operations.filter(o=>o.state==="prepared"||o.state==="conflict").length})),total:records.length,nextOffset:offset+20<records.length?offset+20:null};
  }
  private async status(record:ImportRow,batchId:string,cutoff:number,ledger?:Awaited<ReturnType<KnowledgeStore["admission"]["read"]>>){
    const entry=(ledger??await this.store.admission.read()).records[record.id];let old:KnowledgeConversation|undefined;
    try{old=await this.store.archive.read(record.id);}catch(e){if((e as NodeJS.ErrnoException).code!=="ENOENT")throw e;}
    if(old&&importedContentHash(old)!==record.contentHash)return "conflict" as const;
    if(entry&&entry.batchId!==batchId&&entry.state!=="admitted")return "conflict" as const;
    if(entry?.batchId===batchId&&entry.state!=="admitted")return entry.state==="prepared"?"interrupted" as const:"withdrawn" as const;
    if(old)return entry?.batchId===batchId?"admitted" as const:"duplicate" as const;
    if(entry&&entry.batchId!==batchId)return "conflict" as const;
    if(record.createdAt<=cutoff)return "held-by-forget-policy" as const;
    return "new" as const;
  }
  async preview(id:string,offset=0){
    if(!Number.isSafeInteger(offset)||offset<0)throw Error("Invalid import record page");const manifest=await this.manifest(id),records=await this.rows(manifest),admission=await this.store.admission.read(),cutoff=await this.store.cutoff();
    const page=await Promise.all(records.slice(offset,offset+50).map(async r=>({id:r.id,title:r.title,channel:r.channel,createdAt:r.createdAt,updatedAt:r.updatedAt,messages:r.messages,estimatedCalls:r.estimatedCalls,inputBytes:r.inputBytes,status:await this.status(r,id,cutoff,admission)})));
    const owned=Object.values(admission.records).filter(e=>e.batchId===id&&e.state==="admitted").length;
    return {...manifest,operations:manifest.operations.map(({recordIds,...o})=>({...o,records:recordIds.length})),admitted:owned,previewHash:digest(JSON.stringify([manifest.sha256,manifest.recordsHash,admission.revision,cutoff])),records:page,offset,nextOffset:offset+50<records.length?offset+50:null,...(this.prices?{prices:{inputPrice:this.prices().inputPrice,outputPrice:this.prices().outputPrice}}:{}),recommendation:"Keep the complete archive private; admit 20–50 selected conversations as a pilot. Staging and archiving make no model calls."};
  }
  async record(id:string,recordId:string,offset=0){
    if(!Number.isSafeInteger(offset)||offset<0)throw Error("Invalid message page");const manifest=await this.manifest(id),row=(await this.rows(manifest)).find(r=>r.id===recordId);if(!row)throw Error("Import record missing");const record=await this.one(manifest,row);return {id:record.id,title:record.title,messages:record.messages.slice(offset,offset+8).map(m=>({...m,text:m.text.slice(0,2000),originalChars:m.text.length,truncated:m.text.length>2000})),total:record.messages.length,nextOffset:offset+8<record.messages.length?offset+8:null,source:"private-quarantine",searchable:false};
  }
  archive(id:string){return this.store.exclusive(async()=>{const manifest=await this.manifest(id);await this.verifyUpload(manifest);if(manifest.state==="failed")throw Error("This upload could not be parsed; the original bytes are retained for review");manifest.state="archived";await this.save(manifest);return this.preview(id);});}
  /** Everything new in the batch, fifty at a time, so a whole export needs one
   * yes. The chats become searchable; learning from thousands of old messages
   * costs model calls, so it only happens when asked for. */
  async admitAll(id:string,previewHash:string,learn=false){
    const first=await this.preview(id);if(previewHash!==first.previewHash)throw Error("Admission or forget policy changed; refresh this preview before admitting");
    if(first.state==="failed")throw Error("Resolve the import parse error first");
    const total={admitted:0,duplicates:0,skipped:0,queued:0,warnings:[] as string[]},cutoff=await this.store.cutoff(),ready:string[]=[];
    for(const row of await this.rows(await this.manifest(id))){
      const status=await this.status(row,id,cutoff);
      if(["new","interrupted","withdrawn"].includes(status))ready.push(row.id);else if(status==="duplicate"||status==="admitted")total.duplicates++;else total.skipped++;
    }
    for(let at=0;at<ready.length;at+=50){
      const part=await this.admit(id,ready.slice(at,at+50),(await this.preview(id)).previewHash,learn);
      total.admitted+=part.admitted;total.queued+=part.queued;total.warnings.push(...part.warnings);
    }
    total.warnings=[...new Set(total.warnings)].slice(0,200);return total;
  }
  async admit(id:string,ids:string[],previewHash:string,learn=true){
    if(!Array.isArray(ids)||!ids.length||ids.length>50||ids.some(x=>typeof x!=="string")||new Set(ids).size!==ids.length)throw Error("Select between 1 and 50 conversations for this admission");
    await this.finishWithdrawals(id);
    const result=await this.store.exclusive(async()=>{
      const preview=await this.preview(id);if(previewHash!==preview.previewHash)throw Error("Admission or forget policy changed; refresh this preview before admitting");
      const manifest=await this.manifest(id);if(manifest.state==="failed")throw Error("Resolve the import parse error first");
      const all=new Map((await this.rows(manifest)).map(r=>[r.id,r])),selected=ids.map(recordId=>{const r=all.get(recordId);if(!r)throw Error("Select original records from this batch");return r;}),cutoff=await this.store.cutoff(),ledger=await this.store.admission.read(),notes=await this.store.scan(undefined,true);
      let duplicates=0;const chosen:KnowledgeConversation[]=[];
      for(const record of selected){const status=await this.status(record,id,cutoff);if(status==="duplicate"||status==="admitted"){duplicates++;continue;}if(status==="conflict")throw Error("An original with this identity has different content or ownership; preserve both versions and review the conflict");if(status==="held-by-forget-policy"||record.createdAt<=cutoff)throw Error("This history contains messages excluded by the current forget policy; the private archive remains available for review");
        if(notes.some(n=>n.id===record.id)&&!ledger.records[record.id])throw Error("An existing vault source owns this identity; preserve it and review the conflict");chosen.push(await this.one(manifest,record));}
      if(!chosen.length)return {admitted:0,duplicates,queued:0,warnings:[] as string[]};
      const receipt:ImportOperation={id:randomUUID(),at:Date.now(),state:"prepared",recordIds:chosen.map(r=>r.id),...(learn?{}:{archiveOnly:true as const})};
      manifest.operations.push(receipt);await this.save(manifest);
      for(const record of chosen)ledger.records[record.id]={batchId:id,receiptId:receipt.id,contentHash:importedContentHash(record),state:"prepared",at:receipt.at};ledger.revision++;await this.store.admission.save(ledger);
      const warnings:string[]=[];
      try{
        const history=await ImportedHistory.open(await this.verifyUpload(manifest),manifest.filename),saved=new Map<number,KnowledgeAsset>();
        try{
        for(const record of chosen){
          for(const message of record.messages){const match=importedMediaMatches(message.importRefs??[],history.media);if(match.unresolved.length)warnings.push(`${record.title}: ${match.unresolved.length} missing or ambiguous attachment references retained in the upload`);const assets:KnowledgeAsset[]=[];
            for(const index of match.indices){let asset=saved.get(index);if(!asset){const data=await history.mediaBytes(index);if(!data)continue;asset=await this.store.assets.save(data,history.media[index]!);saved.set(index,asset);}if(!assets.some(a=>a.id===asset!.id))assets.push(asset);}if(assets.length)message.assets=assets;
          }
          await this.store.archive.put(record);
          if(importedContentHash(await this.store.archive.read(record.id))!==importedContentHash(record))throw Error("Original source changed during admission; preserve and review it");
        }
        }finally{await history.close();}
        for(const record of chosen)ledger.records[record.id]!.state="admitted";ledger.revision++;await this.store.admission.save(ledger);
        receipt.state="committed";manifest.state="archived";manifest.warnings=[...new Set([...manifest.warnings,...warnings])].slice(0,200);await this.save(manifest);
        return {admitted:chosen.length,duplicates,queued:0,warnings};
      }catch(e){receipt.state="conflict";receipt.error=String((e as Error).message).slice(0,500);await this.save(manifest);throw e;}
    });
    result.queued=await this.resumePendingQueue(id);return result;
  }
  resumePendingQueue(onlyId?:string){return this.store.exclusive(async()=>{
    const ids=onlyId?[onlyId]:(await readdir(join(this.store.root,"import-batches"),{withFileTypes:true}).catch((e:any)=>{if(e.code!=="ENOENT")throw e;return [];})).filter(f=>f.isDirectory()&&!f.isSymbolicLink()&&validId(f.name)).map(f=>f.name);let queued=0;
    for(const id of ids){const manifest=await this.manifest(id),ledger=await this.store.admission.read();
      // The ledger commits only after every original projection is complete;
      // a power loss before the manifest save must not lose authorized jobs.
      for(const operation of manifest.operations.filter(o=>!o.queued)){
        if(!operation.recordIds.every(recordId=>{const e=ledger.records[recordId];return e?.batchId===id&&e.receiptId===operation.id&&e.state==="admitted";}))continue;
        operation.state="committed";
        if(!operation.archiveOnly)for(const recordId of operation.recordIds)for(const source of conversationSources(await this.store.archive.read(recordId)))if(await this.enqueue({...source,id:source.id+"-admission-"+operation.id,importBatchId:id,importAdmissionId:operation.id}))queued++;
        operation.queued=true;await this.save(manifest);
      }
    }return queued;
  });}
  async finishWithdrawals(id:string){const ids=Object.entries((await this.store.admission.read()).records).filter(([,entry])=>entry.batchId===id&&entry.state==="withdrawn").map(([recordId])=>recordId);return ids.length?this.store.organization.withdrawImported(ids):{domainReviewRequired:[] as string[]};}
  async recover(onProjectionDeferred?:()=>void){
    for(const id of new Set(Object.values((await this.store.admission.read()).records).filter(e=>e.state==="withdrawn").map(e=>e.batchId)))try{await this.finishWithdrawals(id);}catch(e){
      // Withdrawal's canonical changes are already saved; only its readable
      // metadata may be deferred. Startup must still resume other batches.
      if(!onProjectionDeferred||(e as NodeJS.ErrnoException).code!=="KNOWLEDGE_PROJECTION_DEFERRED")throw e;
      onProjectionDeferred();
    }
    return this.resumePendingQueue();
  }
  async withdraw(id:string){
    const records=await this.store.exclusive(async()=>{
      await this.manifest(id);const ledger=await this.store.admission.read(),ids=Object.entries(ledger.records).filter(([,e])=>e.batchId===id&&e.state!=="withdrawn").map(([recordId])=>recordId),state=await this.store.organization.state();
      if(state.suggestions.some(s=>ids.includes(s.conversationId??"")&&s.status==="applied"))throw Error("Undo this batch's applied profile changes before withdrawing its sources");
      for(const recordId of ids){ledger.records[recordId]!.state="withdrawn";ledger.records[recordId]!.at=Date.now();}if(ids.length){ledger.revision++;await this.store.admission.save(ledger);}return ids;
    });
    const cleanup=await this.finishWithdrawals(id);return {withdrawn:records.length,originals:"retained",sharedAssets:"retained",...cleanup};
  }
}
