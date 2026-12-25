import {open,type FileHandle} from "node:fs/promises";
import {createInflateRaw} from "node:zlib";
import {Readable} from "node:stream";

/** Reads a ChatGPT or Gemini export one conversation at a time, so memory
 * stays the same for a 10 MB and a 3 GB file. Nothing is unpacked to disk and
 * no path inside the archive is ever used as a path on this PC. */

export const HISTORY_FILE=/(?:conversations(?:-\d+)?\.json|MyActivity\.json|MyActivity\.html|Gemini[^/]*\.(?:json|html))$/i;
const MEDIA_FILE=/\.(png|jpe?g|webp|gif|pdf|docx|xlsx|csv|txt|mp3|wav|ogg|mp4)$/i;
/** One picture or file from an export; larger ones stay in the kept upload. */
export const IMPORT_MEDIA_LIMIT=25_000_000;
/** The largest single conversation; real ones are far below this. */
const CONVERSATION_LIMIT=64_000_000;
interface Entry {name:string;method:number;encrypted:boolean;compressed:number;size:number;offset:number}

async function exactly(file:FileHandle,position:number,length:number){
  const buffer=Buffer.alloc(length);let done=0;
  while(done<length){const {bytesRead}=await file.read(buffer,done,length-done,position+done);if(!bytesRead)throw Error("Invalid ZIP archive");done+=bytesRead;}
  return buffer;
}
async function directory(file:FileHandle,bytes:number):Promise<Entry[]>{
  const tailSize=Math.min(bytes,66_000),tail=await exactly(file,bytes-tailSize,tailSize),end=tail.lastIndexOf(Buffer.from([0x50,0x4b,0x05,0x06]));
  if(end<0||end+22>tail.length)throw Error("Invalid ZIP archive");
  const count=tail.readUInt16LE(end+10),size=tail.readUInt32LE(end+12),start=tail.readUInt32LE(end+16);
  if(count===0xffff||start===0xffffffff)throw Error("This archive is larger than HUB can open (4 GB or 65,000 files)");
  if(size>64_000_000||start+size>bytes)throw Error("Invalid ZIP archive");
  const list=await exactly(file,start,size),entries:Entry[]=[];let at=0;
  for(let i=0;i<count;i++){
    if(at+46>list.length||list.readUInt32LE(at)!==0x02014b50)throw Error("Invalid ZIP directory");
    const nameLength=list.readUInt16LE(at+28);
    entries.push({name:list.subarray(at+46,at+46+nameLength).toString("utf8"),encrypted:!!(list.readUInt16LE(at+8)&1),method:list.readUInt16LE(at+10),compressed:list.readUInt32LE(at+20),size:list.readUInt32LE(at+24),offset:list.readUInt32LE(at+42)});
    at+=46+nameLength+list.readUInt16LE(at+30)+list.readUInt16LE(at+32);
  }
  return entries;
}
/** A stretch of the file in small pieces. */
async function *stretch(file:FileHandle,start:number,length:number){
  for(let at=0;at<length;){const {bytesRead,buffer}=await file.read(Buffer.alloc(Math.min(256*1024,length-at)),0,undefined,start+at);if(!bytesRead)throw Error("The archive ends too early");at+=bytesRead;yield buffer.subarray(0,bytesRead);}
}
async function *member(file:FileHandle,bytes:number,entry:Entry):AsyncGenerator<Buffer>{
  if(entry.encrypted||![0,8].includes(entry.method))throw Error("This archive is protected or packed in a way HUB cannot read");
  const head=await exactly(file,entry.offset,30);if(head.readUInt32LE(0)!==0x04034b50)throw Error("Invalid ZIP member");
  const start=entry.offset+30+head.readUInt16LE(26)+head.readUInt16LE(28);if(start+entry.compressed>bytes)throw Error("The archive ends too early");
  const packed=stretch(file,start,entry.compressed);let size=0;
  for await(const chunk of entry.method===0?packed:Readable.from(packed).pipe(createInflateRaw())){
    size+=chunk.length;if(size>entry.size)throw Error("ZIP size mismatch");yield chunk as Buffer;
  }
  if(size!==entry.size)throw Error("ZIP size mismatch");
}
async function *texts(chunks:AsyncIterable<Buffer>){
  const decoder=new TextDecoder();let first=true;
  for await(const chunk of chunks){let text=decoder.decode(chunk,{stream:true});if(first&&text){text=text.replace(/^\uFEFF/,"");first=false;}if(text)yield text;}
  const rest=decoder.decode();if(rest)yield rest;
}
/** The top-level items of a JSON list, as text, without reading the whole list. */
export async function *jsonItems(source:AsyncIterable<string>):AsyncGenerator<string>{
  let started=false,ended=false,depth=0,quoted=false,escaped=false,item="";
  for await(const text of source){
    let from=0;
    for(let i=0;i<text.length;i++){
      const c=text.charCodeAt(i);
      if(quoted){if(escaped)escaped=false;else if(c===92)escaped=true;else if(c===34)quoted=false;continue;}
      if(c===32||c===9||c===10||c===13)continue;
      if(ended)throw Error("Invalid history JSON");
      if(!started){if(c!==91)throw Error(c===123?"History JSON must contain a conversation/activity list":"Invalid history JSON");started=true;from=i+1;continue;}
      if(c===34)quoted=true;
      else if(c===91||c===123)depth++;
      else if((c===93||c===125)&&depth)depth--;
      else if(!depth&&(c===44||c===93)){item+=text.slice(from,i);from=i+1;if(item.trim())yield item;item="";if(c===93)ended=true;}
    }
    if(started&&!ended)item+=text.slice(from);
    if(item.length>CONVERSATION_LIMIT)throw Error("One conversation in this history is larger than HUB can read");
  }
  if(!ended)throw Error("Invalid history JSON");
}
/** The activity cards of a Google Takeout page, one by one. */
export async function *htmlCards(source:AsyncIterable<string>):AsyncGenerator<string>{
  const card=/<div[^>]+class="[^"]*outer-cell/ig;let rest="",inside=false;
  for await(const text of source){
    rest+=text;card.lastIndex=inside?1:0;
    for(let next=card.exec(rest);next;next=card.exec(rest)){if(inside)yield rest.slice(0,next.index);rest=rest.slice(next.index);inside=true;card.lastIndex=1;}
    // Outside a card only a tag cut in half still matters.
    if(!inside)rest=rest.slice(-4000);
    if(rest.length>CONVERSATION_LIMIT)throw Error("One activity in this history is larger than HUB can read");
  }
  if(inside)yield rest;
}

export class ImportedHistory {
  private constructor(private readonly file:FileHandle,readonly bytes:number,private readonly filename:string,private readonly histories:Entry[]|undefined,private readonly mediaEntries:Entry[]){}
  static async open(path:string,filename:string){
    const file=await open(path,"r");
    try{
      const {size}=await file.stat();if(!/\.zip$/i.test(filename))return new ImportedHistory(file,size,filename,undefined,[]);
      const entries=await directory(file,size),histories=entries.filter(e=>HISTORY_FILE.test(e.name));
      if(!histories.length)throw Error("No supported ChatGPT or Gemini conversation history in archive");
      return new ImportedHistory(file,size,filename,histories,entries.filter(e=>MEDIA_FILE.test(e.name)&&!HISTORY_FILE.test(e.name)));
    }catch(error){await file.close();throw error;}
  }
  /** One conversation or activity at a time, in the form previewKnowledgeImport reads. */
  async *items():AsyncGenerator<{name:string;body:string}>{
    for(const entry of this.histories??[undefined]){
      const name=entry?.name??this.filename,source=texts(entry?member(this.file,this.bytes,entry):stretch(this.file,0,this.bytes));
      if(/\.html$/i.test(name))for await(const card of htmlCards(source))yield {name,body:" "+card};
      else for await(const item of jsonItems(source))yield {name,body:"["+item+"]"};
    }
  }
  get media(){return this.mediaEntries.map(e=>e.name);}
  /** One attached file's bytes, or undefined when it is too large to file. */
  async mediaBytes(index:number){
    const entry=this.mediaEntries[index]!;if(entry.size>IMPORT_MEDIA_LIMIT)return undefined;
    const chunks:Buffer[]=[];for await(const chunk of member(this.file,this.bytes,entry))chunks.push(chunk);return Buffer.concat(chunks);
  }
  close(){return this.file.close();}
}
