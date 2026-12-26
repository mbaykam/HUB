import {createCipheriv,createDecipheriv,createHash,hkdfSync,randomBytes,timingSafeEqual} from "node:crypto";
import {createReadStream,createWriteStream} from "node:fs";
import {copyFile,mkdir,readdir,readFile,rename,rm,stat,writeFile} from "node:fs/promises";
import {homedir} from "node:os";
import {dirname,join} from "node:path";
import {Readable} from "node:stream";
import {pipeline} from "node:stream/promises";
import {createGunzip,createGzip} from "node:zlib";

/** A locked copy of the daily backup in the owner's cloud folder, for the day
 * the PC's disk dies. Everything is encrypted here, before the cloud program
 * sees it; the names of the files inside are not visible either. A series
 * starts with everything and goes on with what is new each day. */
export interface AwayFile {root:string;path:string;sha:string;bytes:number}
export interface AwaySnapshot {id:string;at:number;bytes:number;files:AwayFile[]}
export interface AwaySource {newest():Promise<AwaySnapshot|undefined>;object(sha:string):string}
export interface AwayView {found:boolean;on:boolean;running:boolean;last:number|null;bytes:number;error:string|null}
interface Pack {name:string;bytes:number}
interface State {version:1;secret:string;on:boolean;last:number|null;snapshot:string|null;series:{id:string;started:number;packs:Pack[];shas:string[]}|null}

const MAGIC=Buffer.from("HUBAWAY1"),CHUNK=1_048_576,TAG=16,MONTH=30*86_400_000;
const NAME=/^hub-(\d{8})-([0-9a-f]{8})-(\d{4})\.hubaway$/,SHA=/^[0-9a-f]{64}$/;
const LETTERS="0123456789ABCDEFGHJKMNPQRSTVWXYZ";
const fail=(message:string,status=400)=>Object.assign(Error(message),{status});

/** 160 random bits as eight groups of four, without letters that look alike. */
export function newCode(){return [...randomBytes(32)].map(b=>LETTERS[b%32]).join("").replace(/(.{4})(?=.)/g,"$1-");}
export function plainCode(value:unknown){
  const code=String(value??"").toUpperCase().replace(/[\s-]/g,"").replaceAll("O","0").replace(/[IL]/g,"1");
  if(code.length!==32||[...code].some(c=>!LETTERS.includes(c)))throw fail("This is not a recovery code. It has eight groups of four.");
  return code;
}
/** The key, and a value that tells a wrong code from a damaged file without giving the key away. */
const keyOf=(code:string,salt:Buffer)=>{const made=Buffer.from(hkdfSync("sha256",plainCode(code),salt,"hub-backup-away",48));return {key:made.subarray(0,32),check:made.subarray(32)};};
/** Counts the pieces and marks the last one, so none can be moved, repeated or cut off unseen. */
const nonce=(n:number,last:boolean)=>{const b=Buffer.alloc(12);b.writeUInt32BE(n,4);b[11]=last?1:0;return b;};

export async function* seal(code:string,source:AsyncIterable<Buffer>):AsyncGenerator<Buffer>{
  const salt=randomBytes(32),{key,check}=keyOf(code,salt);let rest:Buffer=Buffer.alloc(0),n=0;
  const piece=(data:Buffer,last:boolean)=>{const c=createCipheriv("aes-256-gcm",key,nonce(n++,last));return Buffer.concat([c.update(data),c.final(),c.getAuthTag()]);};
  yield Buffer.concat([MAGIC,salt,check]);
  for await(const chunk of source){rest=Buffer.concat([rest,chunk]);while(rest.length>CHUNK){yield piece(rest.subarray(0,CHUNK),false);rest=rest.subarray(CHUNK);}}
  yield piece(rest,true);
}
export async function* unseal(code:string,source:AsyncIterable<Buffer>):AsyncGenerator<Buffer>{
  const from=new Bytes(source),head=await from.exact(MAGIC.length+48);
  if(!head.subarray(0,MAGIC.length).equals(MAGIC))throw fail("This is not a locked HUB backup.");
  const salt=Buffer.from(head.subarray(MAGIC.length,MAGIC.length+32)),{key,check}=keyOf(code,salt);let n=0;
  if(!timingSafeEqual(check,head.subarray(MAGIC.length+32)))throw fail("The recovery code does not open this backup.");
  for(;;){
    const data=await from.upTo(CHUNK+TAG),last=!await from.any();if(data.length<TAG)throw fail("A locked backup file is damaged.");
    const d=createDecipheriv("aes-256-gcm",key,nonce(n,last));d.setAuthTag(data.subarray(data.length-TAG));
    let plain:Buffer;try{plain=Buffer.concat([d.update(data.subarray(0,data.length-TAG)),d.final()]);}
    catch{throw fail("A locked backup file is damaged.");}
    n++;yield plain;if(last)return;
  }
}

/** Reads exact pieces out of a stream. */
class Bytes {
  #from:AsyncIterator<Buffer>;#rest:Buffer=Buffer.alloc(0);
  constructor(source:AsyncIterable<Buffer>){this.#from=source[Symbol.asyncIterator]();}
  async #more(){const next=await this.#from.next();if(next.done)return false;this.#rest=this.#rest.length?Buffer.concat([this.#rest,next.value]):next.value;return true;}
  async any(){while(!this.#rest.length)if(!await this.#more())return false;return true;}
  async upTo(n:number){while(this.#rest.length<n)if(!await this.#more())break;const out=this.#rest.subarray(0,n);this.#rest=this.#rest.subarray(out.length);return out;}
  async exact(n:number){const out=await this.upTo(n);if(out.length<n)throw fail("A locked backup file is cut off.");return out;}
  async *take(n:number):AsyncGenerator<Buffer>{while(n>0){if(!await this.any())throw fail("A locked backup file is cut off.");const part=this.#rest.subarray(0,n);this.#rest=this.#rest.subarray(part.length);n-=part.length;yield part;}}
}
const through=(source:AsyncIterable<Buffer>,step:ReturnType<typeof createGzip>|ReturnType<typeof createGunzip>):AsyncIterable<Buffer>=>{
  const from=Readable.from(source,{objectMode:false});from.on("error",error=>step.destroy(error));step.on("close",()=>from.destroy());return from.pipe(step);
};
const record=(head:object)=>{const json=Buffer.from(JSON.stringify(head)),size=Buffer.alloc(4);size.writeUInt32BE(json.length);return Buffer.concat([size,json]);};

/** What is in one file of a series: the list of the whole copy, then the files that are new in it. */
async function* packed(snapshot:AwaySnapshot,fresh:Map<string,number>,source:AwaySource):AsyncGenerator<Buffer>{
  yield record({kind:"copy",snapshot});
  for(const [sha,bytes] of fresh){yield record({kind:"file",sha,bytes});yield* createReadStream(source.object(sha)) as AsyncIterable<Buffer>;}
  yield record({kind:"end"});
}
async function unpack(path:string,code:string,each:(sha:string,bytes:number,data:AsyncGenerator<Buffer>)=>Promise<void>,only=false):Promise<AwaySnapshot>{
  const file=createReadStream(path,{highWaterMark:CHUNK}),from=new Bytes(through(unseal(code,file as AsyncIterable<Buffer>),createGunzip()));
  try{
    const next=async()=>{const size=(await from.exact(4)).readUInt32BE();if(size>256*CHUNK)throw fail("A locked backup file is damaged.");return JSON.parse((await from.exact(size)).toString("utf8"));};
    const first=await next();if(first.kind!=="copy"||!Array.isArray(first.snapshot?.files))throw fail("A locked backup file is damaged.");
    while(!only){
      const head=await next();if(head.kind==="end")break;
      if(head.kind!=="file"||!SHA.test(head.sha)||!Number.isSafeInteger(head.bytes)||head.bytes<0)throw fail("A locked backup file is damaged.");
      const hash=createHash("sha256"),data=from.take(head.bytes);
      await each(head.sha,head.bytes,(async function*(){for await(const part of data){hash.update(part);yield part;}})());
      for await(const part of data)hash.update(part);
      if(hash.digest("hex")!==head.sha)throw fail("A file in the locked backup is damaged.");
    }
    return first.snapshot;
  }finally{file.destroy();}
}

/** Where a file of a backup goes; never outside the folder. */
export function placeIn(folder:string,file:{root:string;path:string}){
  const parts=[file.root,...file.path.split("/")];
  if(parts.some(p=>!p||p==="."||p===".."||/[\\:]/.test(p)))throw Error("Unsafe path in a backup");
  return join(folder,...parts);
}

export class AwayBackup {
  #running?:Promise<void>;#error:string|null=null;
  constructor(readonly base:string,readonly source:AwaySource,readonly cloud=join(homedir(),"iCloudDrive"),private readonly now=()=>Date.now()){}
  get folder(){return join(this.cloud,"HUB Backup");}

  async #state():Promise<State>{
    try{const s=JSON.parse(await readFile(join(this.base,"away.json"),"utf8"));if(s?.version===1&&plainCode(s.secret))return s;}
    catch(error:any){if(error?.code!=="ENOENT")throw error;}
    return {version:1,secret:newCode(),on:false,last:null,snapshot:null,series:null};
  }
  async #save(state:State){await mkdir(this.base,{recursive:true});const path=join(this.base,"away.json");await writeFile(path+".new",JSON.stringify(state),{mode:0o600});await rename(path+".new",path);}
  async #found(){try{return (await stat(this.cloud)).isDirectory();}catch{return false;}}

  async view():Promise<AwayView>{
    const state=await this.#state();
    return {found:await this.#found(),on:state.on,running:!!this.#running,last:state.last,bytes:(state.series?.packs??[]).reduce((sum,p)=>sum+p.bytes,0),error:state.on?this.#error:null};
  }
  /** The code is made once and kept; without it nobody can open the copies. */
  async code(){const state=await this.#state();await this.#save(state);return state.secret;}
  async turn(on:boolean){
    if(on&&!await this.#found())throw fail("iCloud is not set up on the PC yet.",409);
    const state=await this.#state();state.on=on;if(!on)this.#error=null;await this.#save(state);
  }

  /** After each daily backup. Does nothing while it is off or has this copy already. */
  send():Promise<void>{
    this.#running??=this.#send().then(()=>{this.#error=null;},error=>{
      this.#error=error?.status?error.message:error?.code==="ENOSPC"?"There is not enough free space.":"The copy for iCloud did not finish. HUB tries again.";throw error;
    }).finally(()=>{this.#running=undefined;});
    return this.#running;
  }

  async #whole(packs:Pack[]){for(const p of packs)try{if((await stat(join(this.folder,p.name))).size!==p.bytes)return false;}catch{return false;}return packs.length>0;}

  async #send(){
    const state=await this.#state();if(!state.on)return;
    if(!await this.#found())throw fail("iCloud is not running on the PC.",409);
    const snapshot=await this.source.newest();if(!snapshot)return;
    let series=state.series;const whole=!!series&&await this.#whole(series.packs);
    if(whole&&state.snapshot===snapshot.id)return;
    const grown=series?series.packs.slice(1).reduce((sum,p)=>sum+p.bytes,0):0;
    // A file missing in the cloud, a month gone by or much that changed: everything once more.
    if(!series||!whole||this.now()-series.started>=MONTH||grown>series.packs[0]!.bytes||series.packs.length>=9999)series={id:randomBytes(4).toString("hex"),started:this.now(),packs:[],shas:[]};
    const has=new Set(series.shas),fresh=new Map<string,number>();
    for(const f of snapshot.files)if(!has.has(f.sha))fresh.set(f.sha,f.bytes);
    const list:AwaySnapshot={id:snapshot.id,at:snapshot.at,bytes:snapshot.bytes,files:snapshot.files.map(({root,path,sha,bytes})=>({root,path,sha,bytes}))};
    const day=new Date(series.started).toISOString().slice(0,10).replaceAll("-",""),name=`hub-${day}-${series.id}-${String(series.packs.length).padStart(4,"0")}.hubaway`;
    const work=join(this.base,"away-tmp"),made=join(work,name);await rm(work,{recursive:true,force:true});await mkdir(work,{recursive:true});
    try{
      await pipeline(seal(state.secret,through(packed(list,fresh,this.source),createGzip({level:6}))),createWriteStream(made,{flags:"wx",mode:0o600}));
      // Opened again with the same code before it counts.
      let read=0;await unpack(made,state.secret,async(sha)=>{if(!fresh.has(sha))throw Error("unexpected file");read++;});if(read!==fresh.size)throw Error("files are missing");
      const bytes=(await stat(made)).size;await mkdir(this.folder,{recursive:true});
      const target=join(this.folder,name);await copyFile(made,target+".part");await rename(target+".part",target);
      if((await stat(target)).size!==bytes)throw Error("the copy is not whole");
      state.series={...series,packs:[...series.packs,{name,bytes}],shas:[...series.shas,...fresh.keys()]};state.last=this.now();state.snapshot=snapshot.id;await this.#save(state);
    }finally{await rm(work,{recursive:true,force:true});}
    await this.#tidy(state.series!.id);
  }

  /** This series and the one before it stay. Only HUB's own files are touched. */
  async #tidy(current:string){
    const all=(await readdir(this.folder)).flatMap(name=>{const m=NAME.exec(name);return m?[{name,day:m[1]!,id:m[2]!}]:[];});
    const before=[...new Map(all.filter(f=>f.id!==current).map(f=>[f.id,f.day])).entries()].sort((a,b)=>b[1].localeCompare(a[1]));
    const gone=new Set(before.slice(1).map(([id])=>id));
    for(const f of all)if(gone.has(f.id))await rm(join(this.folder,f.name),{force:true});
  }

  /** Opens the newest copy in the cloud folder, also on a new PC, where only the code is known. */
  async restore(folder:string,code?:string):Promise<number>{
    const secret=code===undefined?(await this.#state()).secret:plainCode(code);
    let names:string[];try{names=await readdir(this.folder);}catch{throw fail("There is no HUB backup in iCloud on this PC.",404);}
    const series=new Map<string,{day:string;packs:string[]}>();
    for(const name of names.sort()){const m=NAME.exec(name);if(!m)continue;const s=series.get(m[2]!)??{day:m[1]!,packs:[]};if(Number(m[3])===s.packs.length)s.packs.push(name);series.set(m[2]!,s);}
    const usable=[...series.values()].filter(s=>s.packs.length);if(!usable.length)throw fail("There is no HUB backup in iCloud on this PC.",404);
    const lists=await Promise.all(usable.map(async s=>({s,list:await unpack(join(this.folder,s.packs.at(-1)!),secret,async()=>{},true)})));
    const {s,list}=lists.sort((a,b)=>b.list.at-a.list.at)[0]!;
    const places=new Map<string,string[]>();for(const f of list.files){if(!SHA.test(f.sha))throw fail("A locked backup file is damaged.");places.set(f.sha,[...places.get(f.sha)??[],placeIn(folder,f)]);}
    for(const name of s.packs)await unpack(join(this.folder,name),secret,async(sha,_bytes,data)=>{
      const [first,...rest]=places.get(sha)??[];if(!first)return;
      await mkdir(dirname(first),{recursive:true});await pipeline(data,createWriteStream(first,{flags:"wx",mode:0o600}));
      for(const other of rest){await mkdir(dirname(other),{recursive:true});await copyFile(first,other);}
      places.delete(sha);
    });
    if(places.size)throw fail("Some files are missing in the locked backup.");
    return list.files.length;
  }
}
