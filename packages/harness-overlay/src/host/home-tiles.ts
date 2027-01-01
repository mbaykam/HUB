import type {IncomingMessage,ServerResponse} from "node:http";
import {randomUUID} from "node:crypto";
import {mkdir,readFile,rename,rm,writeFile} from "node:fs/promises";
import {homedir} from "node:os";
import {join} from "node:path";

/** The tiles on the iPhone's Home screen: their order, which are hidden, and
 * the small tiles the assistant made. Kept here so the phone and the assistant
 * change the same Home; an open phone hears of a change at once. */
export const HOME_TILES_TOOLS=["hub_home_tiles"] as const;
export const HOME_TILES_MAX=12,HOME_TILES_REMOVED_MAX=10,HOME_TILES_UNDO_MAX=20,HOME_TILES_WAIT_MS=20_000;
/** In default order, with the names the phone shows. */
const BUILT_IN:Record<string,string>={stocks:"Stocks",coming:"Coming up",todo:"To do",schedule:"Schedule",usage:"Usage",work:"Work",pc:"Mini PC",steps:"Steps",notes:"Notes"};
/** The second list waits in the menu until it is asked for. */
export const HOME_BUILT_IN=Object.keys(BUILT_IN),HOME_HIDDEN_AT_FIRST=["pc","steps","notes"];
const KINDS=["number","countdown","list","progress","chart","shortcut"] as const,TINTS=["warm","lilac","blue","teal","green","red"] as const;
const ICONS=["star","heart","bell","calendar","clock","flag","book","cart","box","hammer","car","plane","house","person","money","chart","bolt","leaf","music","game","link","app","folder","note"];
const KIND_ICON:Record<HomeTileKind,string>={number:"star",countdown:"calendar",list:"note",progress:"flag",chart:"chart",shortcut:"link"};
/** Half a row, a whole row, or a whole row with more in it. */
const SIZES=["small","wide","large"] as const;
const OPENS=["app","project","calendar","notes","link"] as const;
const FIELDS=["kind","title","tint","icon","wide","value","detail","date","items","progress","points","open"] as const;

export type HomeTileKind=typeof KINDS[number];
export interface HomeTileOpen {type:typeof OPENS[number];id?:string;url?:string}
export interface HomeTileContent {kind:HomeTileKind;title:string;tint:typeof TINTS[number];icon:string;wide:boolean;
  value?:string;detail?:string;date?:string;items?:string[];progress?:number;points?:number[];open?:HomeTileOpen}
export interface HomeTile extends HomeTileContent {id:string;by:"user"|"assistant";createdAt:number;updatedAt:number}
export type HomeTileSize=typeof SIZES[number];
interface Layout {order:string[];hidden:string[];tiles:HomeTile[];removed:HomeTile[];
  /** Only the sizes the user chose; every other tile has its own. */
  sizes:Record<string,HomeTileSize>}
interface State extends Layout {revision:number;undo:Layout[]}
export interface HomeTilesView extends Layout {revision:number;canUndo:boolean}

const fail=(message:string,status=400)=>Object.assign(Error(message),{status});
const absent=(value:unknown)=>value===undefined||value===null||value==="";
/** One line of plain text. Half an emoji is replaced, because the phone could
 * not read the whole answer with it. */
function text(value:unknown,max:number,what:string){
  if(typeof value!=="string")throw fail(`${what} must be text.`);
  const clean=Buffer.from(value.replace(/[\t\n\v\f\r\u0085\u2028\u2029]+/g," ").replace(/\p{Cc}/gu,""),"utf8").toString("utf8").trim();
  if([...clean].length>max)throw fail(`${what} can have at most ${max} characters.`);
  return clean;
}
function oneOf<T extends string>(value:unknown,known:readonly T[],what:string):T{
  if(!known.includes(value as T))throw fail(`${what} must be one of: ${known.join(", ")}.`);
  return value as T;
}
function openTarget(value:any):HomeTileOpen{
  const type=oneOf(value?.type,OPENS,"What a tile opens");
  if(type==="app"||type==="project"){
    if(typeof value.id!=="string"||!/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(value.id))throw fail(`Opening ${type==="app"?"an app":"a project"} needs its id.`);
    return {type,id:value.id};
  }
  if(type!=="link")return {type};
  let url:URL;try{url=new URL(text(value.url,2000,"A link"));}catch(error:any){throw error?.status?error:fail("Opening a link needs a full https address.");}
  if(url.protocol!=="https:"||url.username||url.password||url.href.length>2000)throw fail("A link must be an https address without a user name or password.");
  return {type,url:url.href};
}
/** Checks what a custom tile shows and fills in the defaults. */
export function homeTileContent(input:any):HomeTileContent{
  if(!input||typeof input!=="object")throw fail("Describe the tile.");
  const kind=oneOf(input.kind,KINDS,"A tile's kind"),title=text(input.title??"",40,"A title");
  if(!title)throw fail("Give the tile a title.");
  if(!absent(input.wide)&&typeof input.wide!=="boolean")throw fail("wide must be true or false.");
  const tile:HomeTileContent={kind,title,tint:absent(input.tint)?"blue":oneOf(input.tint,TINTS,"A tile's tint"),icon:ICONS.includes(input.icon)?input.icon:KIND_ICON[kind],wide:input.wide===true};
  const value=absent(input.value)?"":text(input.value,16,"A value"),detail=absent(input.detail)?"":text(input.detail,80,"The detail");
  if(value)tile.value=value;
  if(detail)tile.detail=detail;
  if(!absent(input.date)){
    const day=/^\d{4}-\d{2}-\d{2}$/.test(input.date)?new Date(input.date+"T00:00:00Z"):undefined;
    if(!day||Number.isNaN(day.getTime())||day.toISOString().slice(0,10)!==input.date)throw fail("date must be a real day, written like 2027-03-14.");
    tile.date=input.date;
  }
  if(!absent(input.items)){
    if(!Array.isArray(input.items)||!input.items.length||input.items.length>4)throw fail("A list has one to four lines.");
    tile.items=input.items.map((item:unknown)=>{const line=text(item,60,"A line of the list");if(!line)throw fail("A line of the list is empty.");return line;});
  }
  if(!absent(input.progress)){
    if(typeof input.progress!=="number"||!(input.progress>=0&&input.progress<=1))throw fail("progress must be a number from 0 to 1.");
    tile.progress=input.progress;
  }
  if(!absent(input.points)){
    if(!Array.isArray(input.points)||input.points.length<2||input.points.length>40||!input.points.every((n:unknown)=>typeof n==="number"&&Number.isFinite(n)))throw fail("A chart needs 2 to 40 numbers in points.");
    tile.points=[...input.points];
  }
  if(!absent(input.open))tile.open=openTarget(input.open);
  const needs={number:"value",countdown:"date",list:"items",progress:"progress",chart:"points",shortcut:"open"} as const;
  if(tile[needs[kind]]===undefined)throw fail(`A ${kind} tile needs ${needs[kind]}.`);
  return tile;
}

/** Every known tile once: unknown and repeated ids go, missing ones come last.
 * The schedule is newer than most saved Homes: there it goes below the to-dos. */
function arrange(order:unknown[],hidden:unknown[],tiles:HomeTile[]){
  const known=[...HOME_BUILT_IN,...tiles.map(t=>t.id)],only=(ids:unknown[])=>[...new Set(ids)].filter((id):id is string=>known.includes(id as string));
  const listed=only(order),after=listed.indexOf("todo");
  if(after>=0&&!listed.includes("schedule"))listed.splice(after+1,0,"schedule");
  return {order:[...new Set([...listed,...known])],hidden:only(hidden)};
}
const unique=(tiles:HomeTile[],except:HomeTile[]=[])=>tiles.filter((t,i)=>tiles.findIndex(o=>o.id===t.id)===i&&!except.some(o=>o.id===t.id));
const layoutOf=(s:Layout):Layout=>({order:s.order,hidden:s.hidden,tiles:s.tiles,removed:s.removed,sizes:s.sizes});
const knownSizes=(sizes:unknown,tiles:HomeTile[]):Record<string,HomeTileSize>=>Object.fromEntries(Object.entries(sizes&&typeof sizes==="object"?sizes:{})
  .filter(([id,size])=>(HOME_BUILT_IN.includes(id)||tiles.some(t=>t.id===id))&&SIZES.includes(size as HomeTileSize)));
function storedTile(value:any):HomeTile{
  if(typeof value?.id!=="string"||!/^c-[0-9a-f]{8}$/.test(value.id)||!Number.isFinite(value.createdAt)||!Number.isFinite(value.updatedAt))throw Error("bad tile");
  return {id:value.id,...homeTileContent(value),by:value.by==="user"?"user":"assistant",createdAt:value.createdAt,updatedAt:value.updatedAt};
}
function storedLayout(value:any):Layout{
  if(![value?.order,value?.hidden,value?.tiles,value?.removed].every(Array.isArray))throw Error("bad layout");
  const tiles=unique(value.tiles.map(storedTile));
  return {...arrange(value.order,value.hidden,tiles),tiles,removed:unique(value.removed.map(storedTile),tiles).slice(0,HOME_TILES_REMOVED_MAX),sizes:knownSizes(value.sizes,tiles)};
}
function storedState(raw:string):State{
  try{
    const value=JSON.parse(raw);if(!Number.isSafeInteger(value?.revision)||value.revision<0)throw Error("bad revision");
    return {revision:value.revision,...storedLayout(value),undo:(value.undo??[]).map(storedLayout).slice(-HOME_TILES_UNDO_MAX)};
  }catch{throw fail("The saved Home tiles cannot be read. The file was kept as it is and nothing was changed.",500);}
}

export class HomeTilesService {
  #state?:State;#loading?:Promise<State>;#queue:Promise<unknown>=Promise.resolve();readonly #waiting=new Set<()=>void>();
  constructor(readonly root=join(homedir(),".dsh","hub-home-tiles"),readonly now=()=>Date.now(),readonly waitMs=HOME_TILES_WAIT_MS,readonly hiddenAtFirst:readonly string[]=HOME_HIDDEN_AT_FIRST){}

  async #load():Promise<State>{
    if(this.#state)return this.#state;
    this.#loading??=readFile(join(this.root,"tiles.json"),"utf8").then(storedState,(error:any)=>{
      if(error?.code!=="ENOENT")throw error;
      return {revision:0,order:[...HOME_BUILT_IN],hidden:[...this.hiddenAtFirst],tiles:[],removed:[],sizes:{},undo:[]};
    }).then(state=>this.#state=state).finally(()=>{this.#loading=undefined;});
    return this.#loading;
  }
  /** One change at a time. A layout change remembers what was there before it;
   * new content and the phone's first import do not. */
  #change<T>(kind:"layout"|"content"|"import"|"undo",work:(state:State)=>T){
    const next=this.#queue.then(async()=>{
      const before=await this.#load(),state=structuredClone(before),result=work(state);
      if(!(kind==="import"&&!before.revision)&&JSON.stringify(state)===JSON.stringify(before))return {result,changed:false,view:this.#view()};
      if(kind==="layout")state.undo=[...state.undo,structuredClone(layoutOf(before))].slice(-HOME_TILES_UNDO_MAX);
      state.revision=before.revision+1;
      const temp=join(this.root,randomUUID()+".tmp");await mkdir(this.root,{recursive:true});
      try{await writeFile(temp,JSON.stringify(state,null,2)+"\n",{mode:0o600});await rename(temp,join(this.root,"tiles.json"));}finally{await rm(temp,{force:true});}
      this.#state=state;for(const wake of [...this.#waiting])wake();
      return {result,changed:true,view:this.#view()};
    });
    this.#queue=next.catch(()=>{});return next;
  }
  #view():HomeTilesView{const s=this.#state!;return structuredClone({revision:s.revision,...layoutOf(s),canUndo:s.undo.length>0});}
  async view(){await this.#load();return this.#view();}
  /** The view as soon as it is not `after` any more, or when the wait is over. */
  async wait(after:number,signal?:AbortSignal):Promise<HomeTilesView>{
    const state=await this.#load();
    if(state.revision!==after||signal?.aborted)return this.#view();
    await new Promise<void>(done=>{
      const finish=()=>{clearTimeout(timer);this.#waiting.delete(finish);signal?.removeEventListener("abort",finish);done();};
      const timer=setTimeout(finish,this.waitMs);this.#waiting.add(finish);signal?.addEventListener("abort",finish,{once:true});
    });
    return this.#view();
  }
  get waiting(){return this.#waiting.size;}

  #need(state:State,id:unknown){
    if(typeof id!=="string"||!state.order.includes(id))throw fail(state.removed.some(t=>t.id===id)?"That tile was removed. Restore it first.":"There is no tile with that id.",404);
    return id;
  }
  #room(state:State){if(state.tiles.length>=HOME_TILES_MAX)throw fail(`Home holds at most ${HOME_TILES_MAX} custom tiles. Remove one first.`);}
  #drop(state:State,id:string){
    const at=state.tiles.findIndex(t=>t.id===id);
    if(at<0){if(!state.hidden.includes(id))state.hidden.push(id);return;}
    state.removed=[...state.tiles.splice(at,1),...state.removed].slice(0,HOME_TILES_REMOVED_MAX);
    state.order=state.order.filter(o=>o!==id);state.hidden=state.hidden.filter(o=>o!==id);delete state.sizes[id];
  }
  hide(id:unknown){return this.#change("layout",s=>{const known=this.#need(s,id);if(!s.hidden.includes(known))s.hidden.push(known);return known;});}
  show(id:unknown){return this.#change("layout",s=>{const known=this.#need(s,id);s.hidden=s.hidden.filter(o=>o!==known);return known;});}
  remove(id:unknown){return this.#change("layout",s=>{const known=this.#need(s,id);this.#drop(s,known);return known;});}
  restore(id:unknown){return this.#change("layout",s=>{
    const at=s.removed.findIndex(t=>t.id===id);if(at<0)throw fail("There is no removed tile with that id.",404);
    this.#room(s);const [tile]=s.removed.splice(at,1);s.tiles.push(tile!);s.order.push(tile!.id);return tile!.id;
  });}
  resize(id:unknown,size:unknown){return this.#change("layout",s=>{const known=this.#need(s,id);s.sizes[known]=oneOf(size,SIZES,"A tile's size");return known;});}
  /** `to` is the place in the whole order after the move, hidden tiles counted. */
  move(id:unknown,to:unknown){return this.#change("layout",s=>{
    const known=this.#need(s,id);if(typeof to!=="number"||!Number.isInteger(to))throw fail("Say where the tile goes, as a whole number.");
    const rest=s.order.filter(o=>o!==known);rest.splice(Math.max(0,Math.min(rest.length,to)),0,known);s.order=rest;return known;
  });}
  /** The assistant's way to move: top, bottom, before:<id> or after:<id>, as
   * the user sees Home. A tile that already looks right stays where it is. */
  place(id:unknown,to:unknown){return this.#change("layout",s=>{
    const known=this.#need(s,id),rest=s.order.filter(o=>o!==known),seen=(ids:string[])=>ids.filter(o=>o===known||!s.hidden.includes(o)),others=seen(rest);
    const near=/^(before|after):(.+)$/.exec(String(to??""));let at:number;
    if(near){
      const target=this.#need(s,near[2]);if(target===known)throw fail("A tile cannot be placed next to itself.");
      if(s.hidden.includes(target))throw fail("That tile is hidden. Name one that is shown.");
      at=rest.indexOf(target)+(near[1]==="after"?1:0);
    }else if(to==="top")at=others.length?rest.indexOf(others[0]!):0;
    else if(to==="bottom")at=others.length?rest.indexOf(others.at(-1)!)+1:rest.length;
    else throw fail("Say where: top, bottom, before:<id> or after:<id>.");
    rest.splice(at,0,known);if(seen(rest).join()!==seen(s.order).join())s.order=rest;return known;
  });}
  /** `replace` puts the new tile where that one was, as one step to undo. */
  add(input:any,by:"user"|"assistant",replace?:unknown){return this.#change("layout",s=>{
    const content=homeTileContent(input),old=absent(replace)?undefined:this.#need(s,replace);
    const at=old===undefined?s.order.length:s.order.indexOf(old);if(old!==undefined)this.#drop(s,old);
    this.#room(s);
    const used=new Set([s,...s.undo].flatMap(l=>[...l.tiles,...l.removed]).map(t=>t.id));let id:string;do id="c-"+randomUUID().slice(0,8);while(used.has(id));
    const now=this.now(),tile:HomeTile={id,...content,by,createdAt:now,updatedAt:now};
    s.tiles.push(tile);s.order.splice(at,0,id);return id;
  });}
  /** New content for a custom tile. Only the given fields change. */
  update(id:unknown,input:any){return this.#change("content",s=>{
    const known=this.#need(s,id),at=s.tiles.findIndex(t=>t.id===known);if(at<0)throw fail("Only a custom tile's content can be changed.");
    const old=s.tiles[at]!,given=FIELDS.filter(key=>input?.[key]!==undefined);
    if(input?.kind!==undefined&&input.kind!==old.kind)throw fail("A tile keeps its kind. Add a new tile with replace instead.");
    if(!given.some(key=>key!=="kind"))throw fail("Say what to change on the tile.");
    const tile:HomeTile={id:old.id,...homeTileContent({...old,...Object.fromEntries(given.map(key=>[key,input[key]]))}),by:old.by,createdAt:old.createdAt,updatedAt:old.updatedAt};
    if(JSON.stringify(tile)!==JSON.stringify(old))s.tiles[at]={...tile,updatedAt:this.now()};
    return known;
  });}
  /** Back to before the last layout change. Tiles keep their newest content,
   * and a tile that goes away with the undo can still be restored. */
  undo(){return this.#change("undo",s=>{
    const back=s.undo.pop();if(!back)throw fail("There is nothing to undo.",409);
    const newest=[...s.tiles,...s.removed],tiles=back.tiles.map(t=>newest.find(o=>o.id===t.id)??t);
    s.removed=unique([...s.tiles,...s.removed,...back.removed],tiles).slice(0,HOME_TILES_REMOVED_MAX);
    Object.assign(s,{tiles,...arrange(back.order,back.hidden,tiles),sizes:knownSizes(back.sizes,tiles)});
  });}
  /** The layout the phone kept before the PC did; ignored once anything is saved. */
  import(order:unknown,hidden:unknown){return this.#change("import",s=>{
    if(s.revision>0)return;
    if(!Array.isArray(order)||!absent(hidden)&&!Array.isArray(hidden))throw fail("Send the order and the hidden tiles as lists.");
    Object.assign(s,arrange(order,(hidden??[]) as unknown[],s.tiles));
  });}
}
async function body(req:IncomingMessage){
  const chunks:Buffer[]=[];let size=0;
  for await(const chunk of req){size+=chunk.length;if(size>4000)throw fail("This is too large.",413);chunks.push(chunk as Buffer);}
  try{const value=JSON.parse(Buffer.concat(chunks).toString("utf8")||"{}");if(value&&typeof value==="object")return value;}catch{}
  throw fail("Send one JSON object.");
}

export function installHomeTiles(ctx:any,service=new HomeTilesService()){
  const send=(res:ServerResponse,code:number,value:unknown)=>{res.writeHead(code,{"content-type":"application/json; charset=utf-8","cache-control":"no-store","x-content-type-options":"nosniff"});res.end(JSON.stringify(value));};
  const open=new Set<AbortController>();let closed=false;
  const offRoute=ctx.webServer.register({kind:"exact",path:"/api/hub/home-tiles",async handler(req:IncomingMessage,res:ServerResponse){
    const reject=ctx.connection.requestRejection(req);
    if(reject||req.headers["sec-fetch-site"]==="cross-site"||req.headers["x-hub-home-tiles"]!=="1"){send(res,reject??403,{error:"unauthorized"});return;}
    try{
      if(req.method==="GET"){
        const after=new URL(req.url??"/","http://hub.invalid").searchParams.get("after");
        if(after===null||closed){send(res,200,await service.view());return;}
        if(!/^\d{1,15}$/.test(after))throw fail("after must be a revision number.");
        // Ends when the phone goes away or HUB closes, not only on time.
        const gone=new AbortController(),leave=()=>gone.abort();open.add(gone);res.once("close",leave);
        try{const view=await service.wait(Number(after),gone.signal);if(!res.destroyed)send(res,200,view);}
        finally{open.delete(gone);res.off("close",leave);}
        return;
      }
      if(req.method!=="POST"){send(res,405,{error:"method-not-allowed"});return;}
      const input=await body(req);
      switch(input.action){
        case "hide":await service.hide(input.id);break;
        case "show":await service.show(input.id);break;
        case "move":await service.move(input.id,input.to);break;
        case "size":await service.resize(input.id,input.size);break;
        case "remove":await service.remove(input.id);break;
        case "restore":await service.restore(input.id);break;
        case "undo":await service.undo();break;
        case "import":await service.import(input.order,input.hidden);break;
        default:send(res,400,{error:"unknown-action"});return;
      }
      send(res,200,await service.view());
    }catch(error:any){if(!res.destroyed)send(res,error?.status??500,{error:error?.status?String(error.message).slice(0,300):"The Home tiles could not be read or saved."});}
  }});
  const string={type:"string"};
  const offTool=ctx.tools?.register?.({name:"hub_home_tiles",
    description:"The tiles on the user's iPhone Home screen; they see changes live. Add, remove, move, resize, hide or show only when the user asks (suggesting is fine). Updating the content of an existing custom tile, for example from a scheduled job (put the tile's id in the job), needs no asking. Start with list for ids. Built-in tiles can only be hidden, shown, moved and resized; Work appears only while something runs, failed or just finished. add makes a custom tile: number (value), countdown (date), list (items), progress (progress 0-1), chart (points) or shortcut (open); replace puts it in another tile's place. update changes only the given fields. resize takes size: small (half a row), wide (a row) or large (a row with more in it). move takes to: top, bottom, before:<id> or after:<id>. restore brings back a removed tile; undo reverts the last layout change. open: app id from hub_app_list, project id from hub_projects list, an https url for link; calendar and notes need nothing. Show only real data.",
    parameters:{type:"object",properties:{action:{type:"string",enum:["list","add","update","remove","show","hide","move","resize","restore","undo"]},id:string,to:string,size:{type:"string",enum:[...SIZES]},replace:{type:"string",description:"add: id of the tile to replace"},
      kind:{type:"string",enum:[...KINDS]},title:{type:"string",maxLength:40},value:{type:"string",maxLength:16},detail:{type:"string",maxLength:80},date:{type:"string",description:"YYYY-MM-DD"},
      items:{type:"array",items:{type:"string",maxLength:60},maxItems:4},progress:{type:"number"},points:{type:"array",items:{type:"number"},maxItems:40},
      open:{type:"object",properties:{type:{type:"string",enum:[...OPENS]},id:string,url:string},required:["type"],additionalProperties:false},
      tint:{type:"string",enum:[...TINTS]},icon:{type:"string",description:ICONS.join(", ")},wide:{type:"boolean"}},required:["action"],additionalProperties:false},
    output:{schema:{type:"string"},render:(_a:any,v:any)=>[{type:"text",text:String(v)}]},
    async execute(args:any,exec?:any){
      // A saved job reads web pages, so it may only refresh what a tile says.
      if(/^hub-automation-/.test(String(exec?.agent?.id??""))&&(!["list","update"].includes(args.action)||args.open!==undefined))throw fail("A scheduled job can only update the content of an existing tile, not the layout or what it opens.",403);
      const label=(view:HomeTilesView,id:string)=>{const tile=view.tiles.find(t=>t.id===id);const size=view.sizes[id]?{size:view.sizes[id]}:{};return tile?{id,title:tile.title,kind:tile.kind,...size}:{id,title:BUILT_IN[id],...size};};
      const shown=(view:HomeTilesView)=>view.order.filter(id=>!view.hidden.includes(id));
      if(args.action==="list"){
        const view=await service.view();
        return JSON.stringify({shown:shown(view).map(id=>label(view,id)),hidden:view.hidden.map(id=>label(view,id)),canRestore:view.removed.map(t=>({id:t.id,title:t.title})),canUndo:view.canUndo});
      }
      const run=()=>{switch(args.action){
        case "add":return service.add(args,"assistant",args.replace);
        case "update":return service.update(args.id,args);
        case "remove":return service.remove(args.id);
        case "show":return service.show(args.id);
        case "hide":return service.hide(args.id);
        case "move":return service.place(args.id,args.to);
        case "resize":return service.resize(args.id,args.size);
        case "restore":return service.restore(args.id);
        case "undo":return service.undo();
        default:throw fail("Unknown action.");
      }};
      const {result:id,changed,view}=await run();
      return JSON.stringify({done:args.action,...(id?{id}:{}),...(changed?{}:{unchanged:true}),...(id&&view.hidden.includes(id)?{hidden:true}:{}),...(args.action==="update"?{}:{shown:shown(view)})});
    }});
  return ()=>{closed=true;offRoute();if(typeof offTool==="function")offTool();for(const request of [...open])request.abort();};
}
