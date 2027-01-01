import type {IncomingMessage,ServerResponse} from "node:http";
import {createHash,randomUUID} from "node:crypto";
import {createReadStream,createWriteStream} from "node:fs";
import {copyFile,lstat,mkdir,open,readdir,readFile,rename,rm,stat,statfs,writeFile} from "node:fs/promises";
import {homedir} from "node:os";
import {basename,dirname,join} from "node:path";
import {pipeline} from "node:stream/promises";
import {DatabaseSync} from "node:sqlite";
import * as zlib from "node:zlib";
import {AwayBackup,placeIn,type AwayView} from "./hub-backup-away.ts";

/** A copy of everything that cannot be downloaded again: chats, notes, memory,
 * settings, projects, pictures. Once a day, by itself. A file that did not
 * change is kept once and shared by all copies, so a day costs little room.
 * It is on the same disk: it undoes mistakes. For a dead disk there is the
 * locked copy in the owner's cloud folder, see hub-backup-away.ts. */
export interface BackupRoot {name:string;path:string;skip?:readonly string[]}
interface BackupFile {root:string;path:string;sha:string;bytes:number;mtime:number}
interface Snapshot {format:"hub-backup";version:1;id:string;at:number;bytes:number;added:number;skipped:string[];files:BackupFile[]}
export interface BackupEntry {id:string;at:number;files:number;bytes:number;added:number;skipped:number}
export interface BackupView {running:boolean;last:BackupEntry|null;next:number|null;error:string|null;items:BackupEntry[];restored:string|null;away:AwayView;test:BackupTest|null}
/** Once a month a whole copy is put back in a folder of its own, looked at, and removed again. */
export interface BackupTest {at:number;copy:string;ok:boolean;files:number;databases:number;chats:number;problem:string|null}

const DAY=86_400_000,MONTH=30*DAY,SNAPSHOT=/^\d{8}-\d{6}-[0-9a-f]{8}\.json$/,SHA=/^[0-9a-f]{64}$/;
/** Caches, programs and models that HUB makes or downloads again, and older
 * copies. A * at the end stands for any ending. */
const CACHES=["private-rollback","hub-backups","runtimes","tools","hub-camofox","dsh-browser","hub-speech-models","hub-speech-streaming","hub-knowledge-runtime","hub-session-search","hub-chat-search","hub-ui-updates","hub-3d","hub-upgrade-backup-*","hub-memory-backup-*"];
/** Such folders are left out wherever they are. */
const ANYWHERE=new Set(["node_modules","runtime","indexes",".git","__pycache__","Cache","Code Cache","GPUCache","GPUPersistentCache"]);
const MAX_FILE=1_073_741_824,SPARE=5*1_073_741_824;

const leftOut=(name:string,skip:readonly string[]=[])=>skip.some(s=>s.endsWith("*")?name.startsWith(s.slice(0,-1)):s===name);
const fail=(message:string,status=400)=>Object.assign(Error(message),{status});
const pause=()=>new Promise<void>(done=>setImmediate(done));

export function backupRoots(home=process.env.DSH_HOME??join(homedir(),".dsh"),user=homedir()):BackupRoot[]{
  return [{name:"hub",path:home,skip:CACHES},{name:"memory",path:join(user,"Documents","HUB Memory")},{name:"notes",path:join(user,"Documents","HUB Notes")},
    {name:"desktop",path:join(user,".minke","desktop")},{name:"secrets",path:join(user,".minke","secrets")}];
}

/** Which copies stay: the last seven days, then one a week for a month, then
 * one a month for a year. `items` are newest first. */
export function keptBackups(items:{id:string;at:number}[]):Set<string>{
  const kept=new Set<string>(),newest=items[0]?.at??0,seen=new Set<string>();
  for(const item of items){
    const days=Math.floor((newest-item.at)/DAY);
    const slot=days<7?"d"+Math.floor(item.at/DAY):days<35?"w"+Math.floor(item.at/(7*DAY)):days<366?"m"+new Date(item.at).toISOString().slice(0,7):"";
    if(slot&&!seen.has(slot)){seen.add(slot);kept.add(item.id);}
  }
  return kept;
}

async function hashOf(path:string){
  const hash=createHash("sha256");let bytes=0;
  for await(const chunk of createReadStream(path)){hash.update(chunk as Buffer);bytes+=(chunk as Buffer).length;}
  return {sha:hash.digest("hex"),bytes};
}

/** The first line of a chat file, packed or not. A file that is still written to may end in the middle. */
async function firstRecord(path:string){
  try{const unpack=(zlib as any).createZstdDecompress;if(path.endsWith(".zstd")&&!unpack)return true;
    const file=createReadStream(path),source:AsyncIterable<Buffer>=path.endsWith(".zstd")?file.pipe(unpack()):file;let text="";
    try{for await(const chunk of source){text+=(chunk as Buffer).toString("utf8");if(text.includes("\n")||text.length>20_000_000)break;}}finally{file.destroy();}
    return typeof JSON.parse(text.split("\n",1)[0]!)==="object";
  }catch{return false;}
}

export class BackupService {
  #running?:Promise<BackupEntry>;#error:string|null=null;#restored:string|null=null;#timer?:NodeJS.Timeout;#closed=false;#testing?:Promise<BackupTest>;
  /** Told when a monthly test finds a copy that cannot be put back. */
  onProblem?:(text:string)=>void;
  readonly away:AwayBackup;
  constructor(readonly base=join(process.env.DSH_HOME??join(homedir(),".dsh"),"hub-backups"),readonly roots=backupRoots(),
    readonly restoreTo=join(homedir(),"Documents"),private readonly now=()=>Date.now(),private readonly spare=SPARE,cloud?:string){
    this.away=new AwayBackup(base,{newest:async()=>(await this.#snapshots())[0],object:sha=>this.#object(sha)},cloud,now);
  }

  #object(sha:string){if(!SHA.test(sha))throw Error("bad object name");return join(this.base,"objects",sha.slice(0,2),sha);}

  async #snapshots():Promise<Snapshot[]>{
    let names:string[];try{names=await readdir(join(this.base,"copies"));}catch(error:any){if(error?.code==="ENOENT")return [];throw error;}
    const out:Snapshot[]=[];
    for(const name of names.filter(n=>SNAPSHOT.test(n)).sort().reverse())try{
      const value=JSON.parse(await readFile(join(this.base,"copies",name),"utf8"));
      if(value?.format==="hub-backup"&&value.version===1&&value.id===name.slice(0,-5)&&Array.isArray(value.files))out.push(value);
    }catch{/* An unreadable list is not offered; it is left where it is. */}
    return out;
  }
  #entry(s:Snapshot):BackupEntry{return {id:s.id,at:s.at,files:s.files.length,bytes:s.bytes,added:s.added,skipped:s.skipped.length};}

  async view():Promise<BackupView>{
    const items=(await this.#snapshots()).map(s=>this.#entry(s)),last=items[0]??null;
    return {running:!!this.#running,last,next:last?last.at+DAY:null,error:this.#error,items,restored:this.#restored,away:await this.away.view(),test:await this.#lastTest()};
  }

  async #lastTest():Promise<BackupTest|null>{
    try{const value=JSON.parse(await readFile(join(this.base,"test.json"),"utf8"));return Number.isFinite(value?.at)&&typeof value.ok==="boolean"?value:null;}catch{return null;}
  }
  /** Puts the newest copy back as on the day it is needed: every file is
   * compared, every database and a few chats are opened. It happens in HUB's
   * own backup folder, so what HUB uses and the user's Documents stay as they are. */
  testRestore():Promise<BackupTest>{return this.#testing??=this.#test().finally(()=>{this.#testing=undefined;});}
  async #test():Promise<BackupTest>{
    const snapshot=(await this.#snapshots())[0];if(!snapshot)throw fail("There is no backup to test yet.",404);
    const free=await statfs(this.base);if(free.bavail*free.bsize<snapshot.bytes+this.spare)throw fail("There is not enough free space on the PC.",507);
    const folder=join(this.base,"test-restore"),result:BackupTest={at:this.now(),copy:snapshot.id,ok:false,files:0,databases:0,chats:0,problem:null};
    await rm(folder,{recursive:true,force:true});
    try{
      const chats:string[]=[];
      for(const file of snapshot.files){
        if(this.#closed)throw Error("HUB is closing");
        const target=placeIn(folder,file);await mkdir(dirname(target),{recursive:true});await copyFile(this.#object(file.sha),target);
        if((await hashOf(target)).sha!==file.sha)throw fail(`"${basename(file.path)}" is not the same as it was.`);
        const head=Buffer.alloc(16),opened=await open(target,"r");try{await opened.read(head,0,16,0);}finally{await opened.close();}
        if(head.toString("latin1")==="SQLite format 3\0"){
          const database=new DatabaseSync(target,{readOnly:true});let good=false;
          try{good=Object.values(database.prepare("PRAGMA quick_check(1)").get()??{})[0]==="ok";}catch{}finally{database.close();}
          if(!good)throw fail(`The database "${basename(file.path)}" does not open.`);result.databases++;
        }else if(/\.jsonl(\.zstd)?$/.test(file.path)&&file.path.startsWith("sessions/"))chats.push(target);
        result.files++;await pause();
      }
      // A few chats from all ages: their first line can be read.
      const some=[...new Set([0,.25,.5,.75,.999].map(part=>chats[Math.floor(chats.length*part)]))].filter((p):p is string=>!!p);
      for(const path of some)if(await firstRecord(path))result.chats++;
      if(some.length&&!result.chats)throw fail("The chats in it cannot be read.");
      result.ok=true;
    }catch(error:any){if(this.#closed)throw error;result.problem=error?.status?String(error.message):"It could not be put back completely.";}
    // Windows holds a file it has just read for a moment; this folder has sign-ins and must go.
    finally{await rm(folder,{recursive:true,force:true,maxRetries:10,retryDelay:200}).catch(()=>{});}
    await writeFile(join(this.base,"test.json.new"),JSON.stringify(result),{mode:0o600});await rename(join(this.base,"test.json.new"),join(this.base,"test.json"));
    if(!result.ok)this.onProblem?.(`The monthly test of your backup failed: ${result.problem} HUB makes a new copy every day and tests again tomorrow.`);
    return result;
  }

  /** One at a time; asking again while it runs waits for the same one. */
  run():Promise<BackupEntry>{
    this.#running??=this.#make().then(entry=>{this.#error=null;this.#sendAway();return entry;},error=>{
      this.#error=error?.code==="ENOSPC"||error?.status===507?"There is not enough free space on the PC.":"The last backup did not finish.";throw error;
    }).finally(()=>{this.#running=undefined;});
    return this.#running;
  }

  #sendAway(){void this.away.send().catch((error:any)=>{console.error("[hub-backup] cloud copy:",error?.code??error?.message);});}

  async #list(root:BackupRoot,skipped:string[]){
    const files:{path:string;full:string;size:number;mtime:number}[]=[];
    const walk=async(folder:string,at:string)=>{
      let entries;try{entries=await readdir(folder,{withFileTypes:true});}
      catch(error:any){if(error?.code!=="ENOENT")skipped.push(`${root.name}/${at}`);return;}
      const names=new Set(entries.map(e=>e.name));
      for(const entry of entries){
        const path=at?at+"/"+entry.name:entry.name,full=join(folder,entry.name);
        if(entry.isSymbolicLink())continue;
        if(entry.isDirectory()){if(ANYWHERE.has(entry.name)||(!at&&leftOut(entry.name,root.skip)))continue;await walk(full,path);continue;}
        // A database's side files are part of the copy of the database itself.
        if(!entry.isFile()||/\.(tmp|lock)$/i.test(entry.name)||(/-(wal|shm|journal)$/.test(entry.name)&&names.has(entry.name.replace(/-(wal|shm|journal)$/,""))))continue;
        try{const info=await stat(full);
          if(info.size>MAX_FILE){skipped.push(`${root.name}/${path}`);continue;}
          let mtime=info.mtimeMs;
          for(const side of ["-wal","-journal"])if(names.has(entry.name+side))mtime=Math.max(mtime,(await stat(full+side)).mtimeMs);
          files.push({path,full,size:info.size,mtime});
        }catch(error:any){if(error?.code!=="ENOENT")skipped.push(`${root.name}/${path}`);}
      }
    };
    await walk(root.path,"");
    return files;
  }

  async #copy(source:string){
    const temporary=join(this.base,"tmp",randomUUID());
    try{
      const head=Buffer.alloc(16),file=await open(source,"r");
      try{await file.read(head,0,16,0);}finally{await file.close();}
      if(head.toString("latin1")==="SQLite format 3\0"){
        // Copying an open database byte by byte can tear it.
        const database=new DatabaseSync(source,{readOnly:true});
        try{database.exec("PRAGMA busy_timeout=5000");database.exec(`VACUUM INTO '${temporary.replaceAll("'","''")}'`);}finally{database.close();}
      }else await pipeline(createReadStream(source),createWriteStream(temporary,{flags:"wx",mode:0o600}));
      const copy=await hashOf(temporary),target=this.#object(copy.sha);
      let known=false;try{known=(await stat(target)).size===copy.bytes;}catch{}
      if(!known){await mkdir(dirname(target),{recursive:true});await rename(temporary,target);}
      return {...copy,added:known?0:copy.bytes};
    }finally{await rm(temporary,{force:true});}
  }

  async #make():Promise<BackupEntry>{
    await mkdir(join(this.base,"copies"),{recursive:true});
    // Left by a copy that a power cut ended.
    await rm(join(this.base,"tmp"),{recursive:true,force:true});await mkdir(join(this.base,"tmp"),{recursive:true});
    const space=await statfs(this.base);if(space.bavail*space.bsize<this.spare)throw fail("There is not enough free space.",507);
    const before=await this.#snapshots(),known=new Map((before[0]?.files??[]).map(f=>[f.root+"/"+f.path,f]));
    const at=this.now(),files:BackupFile[]=[],skipped:string[]=[];let bytes=0,added=0;
    for(const root of this.roots)for(const file of await this.#list(root,skipped)){
      if(this.#closed)throw Error("HUB is closing");
      const old=known.get(root.name+"/"+file.path);let sha="",size=0;
      if(old&&old.mtime===file.mtime)try{if((await stat(this.#object(old.sha))).size===old.bytes){sha=old.sha;size=old.bytes;}}catch{}
      if(!sha)try{const copy=await this.#copy(file.full);sha=copy.sha;size=copy.bytes;added+=copy.added;await pause();}
      catch(error:any){if(error?.code==="ENOSPC")throw error;if(error?.code!=="ENOENT")skipped.push(`${root.name}/${file.path}`);continue;}
      files.push({root:root.name,path:file.path,sha,bytes:size,mtime:file.mtime});bytes+=size;
    }
    if(!files.length)throw Error("Nothing was found to back up");
    const stamp=new Date(at).toISOString().replace(/[-:]/g,"").replace("T","-").slice(0,15);
    const snapshot:Snapshot={format:"hub-backup",version:1,id:`${stamp}-${randomUUID().slice(0,8)}`,at,bytes,added,skipped,files};
    const target=join(this.base,"copies",snapshot.id+".json");
    await writeFile(target+".new",JSON.stringify(snapshot),{mode:0o600});
    await this.#check(snapshot,new Set(files.filter(f=>known.get(f.root+"/"+f.path)?.sha!==f.sha).map(f=>f.sha)));
    await rename(target+".new",target);
    await this.#tidy([snapshot,...before]);
    return this.#entry(snapshot);
  }

  /** Every file of the copy is there; the new ones and a part of the old ones are read again. */
  async #check(snapshot:Snapshot,fresh:Set<string>){
    const seen=new Set<string>(),turn=Math.floor(snapshot.at/DAY)%16;
    for(const file of snapshot.files){
      if(seen.has(file.sha))continue;seen.add(file.sha);
      const path=this.#object(file.sha),again=fresh.has(file.sha)||parseInt(file.sha[0]!,16)===turn;
      const good=again?(await hashOf(path)).sha===file.sha:(await stat(path)).size===file.bytes;
      if(!good){await rm(path,{force:true});throw Error("A copied file is damaged; it will be copied again");}
      if(again)await pause();
    }
  }

  /** Old copies go, and the files only they had. Only inside HUB's backup folder. */
  async #tidy(all:Snapshot[]){
    const kept=keptBackups(all),used=new Set<string>();
    for(const s of all)if(kept.has(s.id))for(const f of s.files)used.add(f.sha);
    for(const s of all)if(!kept.has(s.id))await rm(join(this.base,"copies",s.id+".json"),{force:true});
    // A list that could not be read may still need its files: keep everything then.
    const lists=(await readdir(join(this.base,"copies"))).filter(n=>SNAPSHOT.test(n));
    if(lists.length!==kept.size)return;
    for(const group of await readdir(join(this.base,"objects")))for(const name of await readdir(join(this.base,"objects",group)))
      if(SHA.test(name)&&!used.has(name))await rm(join(this.base,"objects",group,name),{force:true});
  }

  /** Puts a copy in a new folder in Documents, checked file by file. What HUB
   * uses now is not touched. */
  async restore(id:unknown):Promise<{folder:string;files:number}>{
    const snapshot=(await this.#snapshots()).find(s=>s.id===id);if(!snapshot)throw fail("There is no such backup.",404);
    const free=await statfs(this.base);if(free.bavail*free.bsize<snapshot.bytes+this.spare)throw fail("There is not enough free space on the PC.",507);
    const folder=await this.#newFolder("HUB backup "+new Date(snapshot.at).toISOString().slice(0,10));
    for(const file of snapshot.files){
      const target=placeIn(folder,file);await mkdir(dirname(target),{recursive:true});await copyFile(this.#object(file.sha),target);
      if((await hashOf(target)).sha!==file.sha)throw Error("A restored file is not the same");
    }
    this.#restored=basename(folder);
    return {folder,files:snapshot.files.length};
  }

  async #newFolder(name:string){
    let folder=join(this.restoreTo,name);
    for(let i=2;;i++){try{await lstat(folder);}catch{return folder;}folder=join(this.restoreTo,`${name} (${i})`);}
  }
  /** The same from the locked copy in the cloud folder. A new PC needs the recovery code. */
  async restoreAway(code?:string):Promise<{folder:string;files:number}>{
    const folder=await this.#newFolder("HUB backup from iCloud"),files=await this.away.restore(folder,code);
    this.#restored=basename(folder);return {folder,files};
  }

  /** Looks every hour whether a day has passed, first ten minutes after HUB opens. */
  start(first=600_000,every=3_600_000){
    const turn=async()=>{
      try{const last=(await this.view()).last;if(!last||this.now()-last.at>=DAY)await this.run();else this.#sendAway();
        // A failed one is tried again the next day, with that day's copy.
        const test=await this.#lastTest();if(!this.#closed&&(!test||this.now()-test.at>=(test.ok?MONTH:DAY)))await this.testRestore();}
      catch(error:any){console.error("[hub-backup]",error?.code??error?.message);}
      if(!this.#closed){this.#timer=setTimeout(turn,every);this.#timer.unref();}
    };
    this.#timer=setTimeout(turn,first);this.#timer.unref();
    return ()=>{this.#closed=true;clearTimeout(this.#timer);};
  }
}

export function installBackup(ctx:any,service=new BackupService(),tell?:(text:string,at:number)=>void){
  service.onProblem=text=>tell?.(text,Date.now());
  const send=(res:ServerResponse,code:number,value:unknown)=>{res.writeHead(code,{"content-type":"application/json; charset=utf-8","cache-control":"no-store","x-content-type-options":"nosniff"});res.end(JSON.stringify(value));};
  const stop=service.start();
  const off=ctx.webServer.register({kind:"exact",path:"/api/hub/backup",async handler(req:IncomingMessage,res:ServerResponse){
    const reject=ctx.connection.requestRejection(req);
    if(reject||req.headers["sec-fetch-site"]==="cross-site"||req.headers["x-hub-backup"]!=="1"){send(res,reject??403,{error:"unauthorized"});return;}
    try{
      if(req.method==="GET"){send(res,200,await service.view());return;}
      if(req.method!=="POST"){send(res,405,{error:"method-not-allowed"});return;}
      const chunks:Buffer[]=[];let size=0;
      for await(const chunk of req){size+=chunk.length;if(size>2000)throw fail("This is too large.",413);chunks.push(chunk as Buffer);}
      let input:any;try{input=JSON.parse(Buffer.concat(chunks).toString("utf8"));}catch{throw fail("Send one JSON object.");}
      // The phone does not wait for a copy to end; it asks how it is going.
      if(input?.action==="run"){void service.run().catch(()=>{});send(res,200,await service.view());return;}
      if(input?.action==="restore"){await service.restore(input.id);send(res,200,await service.view());return;}
      if(input?.action==="test"){void service.testRestore().catch(()=>{});send(res,200,await service.view());return;}
      if(input?.action==="away"){await service.away.turn(input.on===true);if(input.on===true)void service.away.send().catch(()=>{});send(res,200,await service.view());return;}
      if(input?.action==="away-code"){// Two lines of four groups: the phone would break it inside a group.
        send(res,200,{code:(await service.away.code()).replace(/^((?:\w{4}-){3}\w{4})-/,"$1\n")});return;}
      if(input?.action==="away-restore"){await service.restoreAway(typeof input.code==="string"&&input.code?input.code:undefined);send(res,200,await service.view());return;}
      throw fail("Unknown action.");
    }catch(error:any){if(!res.destroyed)send(res,error?.status??500,{error:error?.status?String(error.message).slice(0,300):"The backup could not be read or made."});}
  }});
  return ()=>{stop();off?.();};
}
