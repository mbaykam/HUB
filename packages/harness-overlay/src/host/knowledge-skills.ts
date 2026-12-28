import {readFile,writeFile,mkdir,rename,lstat,readdir,rmdir,unlink} from "node:fs/promises";
import {join} from "node:path";
import {randomUUID} from "node:crypto";
import {atomicJson,digest,type KnowledgeStore} from "./knowledge-store.ts";
import {changeKnowledgeDomains} from "./knowledge-domains.ts";
import type {DomainOperation} from "../knowledge-domain-contract.ts";
import {BUILTIN_SKILLS,type BuiltinSkill} from "./builtin-skills/index.ts";

/** requested: the assistant wrote it, but because the user asked for this skill. */
export interface SkillOrigin {kind:"user"|"character";sessionId?:string;characterId?:string;requested?:boolean}
export interface KnowledgeSkill {id:string;name:string;title:string;description:string;requiredTools:string[];content:string;hash:string;path:string;updatedAt:number;summary?:string;example?:string;domainId?:string;source?:SkillOrigin;updatedBy?:SkillOrigin}
/** default: comes with HUB. yours: the user wrote it or asked for it. learned: HUB saved it by itself. */
export type SkillGroup="default"|"yours"|"learned";
/** A skill as the Skills page and the assistant see it. original is there for
 * one that comes with HUB: whether it is still as HUB made it. */
export interface LibrarySkill extends KnowledgeSkill {group:SkillGroup;enabled:boolean;icon?:string;original?:boolean}
/** Room for a description that names every situation a skill is for. */
export const SKILL_DESCRIPTION_MAX=2000;
const SKILL_FILE_MAX=40000;
const validName=(name:unknown):name is string=>typeof name==="string"&&name.length<=80&&/^[a-z0-9]+(?:-[a-z0-9]+)*$/.test(name);

const builtins=new Map(BUILTIN_SKILLS.map(s=>[s.name,s]));
const builtinSkill=({icon:_icon,...s}:BuiltinSkill):KnowledgeSkill=>({...s,id:"builtin-"+s.name,hash:digest(JSON.stringify([s.title,s.summary,s.example,s.description,s.requiredTools,s.content])),path:"",updatedAt:0});
/** The skill a Knowledge note belongs to, if it is one. */
export const skillOfNote=(permalink:string)=>/^Skills\/([^/]+)\/SKILL$/.exec(permalink)?.[1];
const line=(value:unknown,limit:number)=>value===undefined||typeof value==="string"&&value.length<=limit&&!/[\u0000-\u001f]/.test(value);

/** Portable SKILL.md bundles live in the same vault and ordinary domain graph.
 * Their contents are loaded explicitly, never granted executable authority. */
export class KnowledgeSkills {
  constructor(readonly store:KnowledgeStore){}
  /** Finish a two-file save after power loss, only if neither file was
   * independently edited. A conflict preserves both originals for review. */
  async recover(){return this.store.exclusive(()=>this.recoverPending());}
  private async recoverPending(){
    const receipt=join(this.store.root,"skills-pending.json");
    const raw=await readFile(receipt,"utf8").catch(e=>{if(e.code!=="ENOENT")throw e;return null;});if(raw===null)return;
    const pending=JSON.parse(raw);
    if(pending.version!==1||!validName(pending.name)||typeof pending.after!=="string"||pending.before!==null&&typeof pending.before!=="string"||!pending.registryBefore||!pending.registryAfter)throw Error("Invalid interrupted skill receipt; preserve it for review");
    const path=await this.store.skillPath(pending.name),current=await readFile(path,"utf8").catch(e=>{if(e.code!=="ENOENT")throw e;return null;}),state=await this.store.organization.state();
    const stateHash=digest(JSON.stringify(state));
    if(current!==pending.before&&current!==pending.after||![digest(JSON.stringify(pending.registryBefore)),digest(JSON.stringify(pending.registryAfter))].includes(stateHash))throw Error("Interrupted skill save conflicts with a newer edit; preserve both files and review skills-pending.json");
    await mkdir(join(this.store.vault,"Skills",pending.name),{recursive:true});await this.store.skillPath(pending.name);
    if(current!==pending.after){const temp=path+`.${randomUUID()}.tmp`;await writeFile(temp,pending.after,{flag:"wx",mode:0o600});await rename(temp,path);}
    if(stateHash!==digest(JSON.stringify(pending.registryAfter)))await atomicJson(join(this.store.root,"organization.json"),pending.registryAfter);
    await unlink(receipt);
  }
  async list():Promise<KnowledgeSkill[]>{return (await this.catalog()).skills;}
  async catalog():Promise<{skills:KnowledgeSkill[];issues:{name:string;reason:string}[]}>{
    const directory=await this.store.skillPath();
    const entries=await readdir(directory,{withFileTypes:true}).catch(e=>{if(e.code!=="ENOENT")throw e;return [];});
    const skills:KnowledgeSkill[]=[],issues:{name:string;reason:string}[]=[];
    for(const entry of entries){
      if(!entry.isDirectory()||entry.isSymbolicLink()||!validName(entry.name))continue;
      try{const skill=await this.read(entry.name);if(skill)skills.push(skill);}catch{issues.push({name:entry.name,reason:"Skill metadata or file needs repair; original file was left untouched."});}
    }
    return {skills:skills.sort((a,b)=>a.name.localeCompare(b.name)),issues};
  }
  async read(name:string):Promise<KnowledgeSkill|undefined>{
    if(!validName(name))throw Error("Use a lowercase hyphen-separated skill name");
    const path=await this.store.skillPath(name),info=await lstat(path).catch(e=>{if(e.code!=="ENOENT")throw e;return undefined;});
    if(!info)return undefined;if(info.isSymbolicLink()||!info.isFile()||info.size>SKILL_FILE_MAX)throw Error("Skill must be a regular Markdown file under 40 KB");
    const raw=await readFile(path,"utf8"),front=raw.match(/^---\r?\n[\s\S]*?\r?\n---\r?\n/)?.[0];if(!front)throw Error("Skill metadata is missing");
    // HUB writes one JSON value per line; Obsidian and other editors rewrite
    // the header as YAML (bare strings, "- item" lists, nested keys). Read both.
    const field=(key:string)=>{
      const line=new RegExp(`^${key}:[ \\t]*(.*)$`,"m").exec(front);if(!line)return undefined;
      let value=line[1]!.trim();const unquote=(v:string)=>v.trim().replace(/^'(.*)'$/s,(_m,inner)=>inner.replace(/''/g,"'")).replace(/^"(.*)"$/s,"$1");
      // YAML folds long values onto indented lines that follow.
      const rest=front.slice(line.index+line[0].length).split(/\r?\n/).slice(1);
      if(value){
        const quote=/^["']/.test(value)?value[0]!:"";
        for(const l of rest){
          if(quote&&value.length>1&&value.endsWith(quote))break;
          if(!/^\s+\S/.test(l)||!quote&&/^\s*-\s/.test(l))break;
          value+=" "+l.trim();
        }
        try{return JSON.parse(value);}catch{return unquote(value);}
      }
      const block:string[]=[];
      for(const l of front.slice(line.index+line[0].length).split(/\r?\n/).slice(1)){if(/^(\s+\S|-\s)/.test(l))block.push(l);else break;}
      if(!block.length)return undefined;
      if(block.every(l=>/^\s*-\s/.test(l)))return block.map(l=>unquote(l.replace(/^\s*-\s+/,"")));
      return Object.fromEntries(block.map(l=>{const [k,...v]=l.trim().split(/:\s*/);return [k,unquote(v.join(": "))];}));
    };
    const id=field("hub_id"),title=field("title"),description=field("description"),requiredTools=field("required_tools")??[];
    if(typeof id!=="string"||typeof title!=="string"||typeof description!=="string"||!Array.isArray(requiredTools)||!requiredTools.every(t=>typeof t==="string"))throw Error("Skill metadata is invalid");
    if((await this.store.admission.blocked()).has(id))return undefined;
    const text=(key:string)=>{const value=field(key);return typeof value==="string"&&value.trim()?{[key]:value.trim()}:{};};
    return {id,name,title,description,...text("summary"),...text("example"),requiredTools,content:raw.slice(front.length),hash:digest(raw),path,updatedAt:info.mtimeMs,domainId:field("hub_skill_domain"),source:field("hub_skill_source"),updatedBy:field("hub_skill_updated_by")};
  }
  private get offFile(){return join(this.store.root,"skills-off.json");}
  /** The names the user switched off. Kept beside the skills, never in them, so
   * a file stays exactly as it was. */
  async switchedOff():Promise<Set<string>>{
    try{const value=JSON.parse(await readFile(this.offFile,"utf8"));return new Set(Array.isArray(value?.off)?value.off.filter(validName):[]);}catch{return new Set();}
  }
  private see(skill:KnowledgeSkill,off:ReadonlySet<string>):LibrarySkill{
    const builtin=builtins.get(skill.name),{source}=skill;
    return {...skill,enabled:!off.has(skill.name),group:builtin?"default":source?.kind==="character"&&source.requested!==true?"learned":"yours",...(builtin?{icon:builtin.icon,original:skill.id.startsWith("builtin-")}:{})};
  }
  /** Everything there is: saved skills first, then those that come with HUB and
   * that the user has no version of their own of. */
  async library():Promise<{skills:LibrarySkill[];issues:{name:string;reason:string}[]}>{
    const {skills,issues}=await this.catalog(),off=await this.switchedOff(),taken=new Set([...skills,...issues].map(s=>s.name));
    return {skills:[...skills,...BUILTIN_SKILLS.filter(s=>!taken.has(s.name)).map(builtinSkill)].map(s=>this.see(s,off)),issues};
  }
  /** One skill with its text, also when it is switched off. */
  async find(name:string):Promise<LibrarySkill|undefined>{
    const saved=await this.read(name),builtin=builtins.get(name),skill=saved??(builtin&&builtinSkill(builtin));
    return skill&&this.see(skill,await this.switchedOff());
  }
  /** Off hides a skill from the assistant and changes nothing else. */
  async setEnabled(name:string,enabled:boolean){
    if(typeof enabled!=="boolean")throw Error("Choose on or off");
    if(!await this.find(name))throw Error("This skill no longer exists; refresh the list");
    await this.store.exclusive(async()=>{
      const off=await this.switchedOff();if(off.has(name)===!enabled)return;
      if(enabled)off.delete(name);else off.add(name);
      await atomicJson(this.offFile,{version:1,off:[...off].sort()});
    });
  }
  async save(input:{name:string;title:string;description:string;content:string;summary?:string;example?:string;requiredTools?:string[];expectedHash:string|null},origin:SkillOrigin={kind:"user"}){
    if(typeof input.description==="string"&&input.description.length>SKILL_DESCRIPTION_MAX)throw Error(`The description, when to use the skill, has ${input.description.length} characters. Keep it under ${SKILL_DESCRIPTION_MAX}`);
    if(!validName(input.name)||typeof input.title!=="string"||!input.title.trim()||input.title.length>100||/[\u0000-\u001f]/.test(input.title)||typeof input.description!=="string"||!input.description.trim()||/[\u0000-\u0008\u000b\u000c\u000e-\u001f]/.test(input.description)||typeof input.content!=="string"||!input.content.trim()||Buffer.byteLength(input.content)>30000||!Array.isArray(input.requiredTools??[])||(input.requiredTools??[]).length>32||(input.requiredTools??[]).some(t=>typeof t!=="string"||!/^[-\w.]+$/.test(t))||!line(input.summary,200)||!line(input.example,200))throw Error("Provide a title, a description, reusable instructions and valid required tool names");
    return this.store.exclusive(async()=>{
      await this.recoverPending();
      // Changing a skill that comes with HUB saves the user's own version of it.
      const before=await this.read(input.name),builtin=builtins.get(input.name),base=before??(builtin&&builtinSkill(builtin));if((base?.hash??null)!==input.expectedHash)throw Error("Skill changed; read its current version before saving");
      const path=await this.store.skillPath(input.name),id=before?.id??randomUUID(),state=await this.store.organization.state();
      if(!before&&await lstat(path).then(()=>true,e=>{if(e.code!=="ENOENT")throw e;return false;}))throw Error("An unavailable skill already occupies this name; choose another name");
      let domain=before?.domainId?state.domainState.domains.find(d=>d.id===before.domainId):undefined;
      if(domain?.status==="merged")domain=state.domainState.domains.find(d=>d.id===domain!.mergedInto);
      domain??=state.domainState.domains.find(d=>!d.parentId&&d.status!=="merged"&&(d.title.toLowerCase()==="skills"||d.aliases.some(a=>a.toLowerCase()==="skills")));
      if(domain&&domain.status!=="active")throw Error("Activate the Skills domain in Knowledge before adding skills");
      const operations:DomainOperation[]=[];
      if(!domain)operations.push({type:"create",ref:"new-skills",title:"Skills",aliases:["Reusable workflows"]});
      operations.push({type:"assign",nodeId:id,domainId:domain?.id??"new-skills"});
      const registry=changeKnowledgeDomains(state.domainState,operations,{expectedRevision:state.domainState.revision,actor:"user",knownNodeIds:[...(await this.store.scan()).filter(n=>n.kind!=="conversation").map(n=>n.id),id],revisionId:randomUUID()});
      const domainId=domain?.id??registry.memberships.find(m=>m.nodeId===id)!.domainId;
      // An older app does not know these two lines, so what it leaves out stays.
      const plain=(key:"summary"|"example")=>{const value=(input[key]??base?.[key])?.trim();return value?`\n${key}: ${JSON.stringify(value)}`:"";};
      const raw=`---\nhub_id: ${JSON.stringify(id)}\ntitle: ${JSON.stringify(input.title.trim())}\nname: ${JSON.stringify(input.name)}\ndescription: ${JSON.stringify(input.description.trim())}${plain("summary")}${plain("example")}\nrequired_tools: ${JSON.stringify([...new Set(input.requiredTools??[])])}\nhub_skill_domain: ${JSON.stringify(domainId)}\nhub_skill_source: ${JSON.stringify(before?.source??origin)}\nhub_skill_updated_by: ${JSON.stringify(origin)}\ntype: hub_skill\n---\n${input.content.trim()}\n`;
      if(Buffer.byteLength(raw)>SKILL_FILE_MAX)throw Error("This skill is over 40 KB with its description. Make the instructions shorter");
      await mkdir(join(this.store.vault,"Skills",input.name),{recursive:true});await this.store.skillPath(input.name);
      const previous=before?await readFile(path,"utf8"):null;
      if(before){const history=join(this.store.root,"skills-history",id);await mkdir(history,{recursive:true});await writeFile(join(history,before.hash+".md"),previous!,{mode:0o600});}
      await atomicJson(join(this.store.root,"skills-pending.json"),{version:1,name:input.name,before:previous,after:raw,registryBefore:state,registryAfter:{...state,domainState:registry}});
      await this.recoverPending();
      // A new skill starts switched on, also under a name that was off before.
      if(!base){const off=await this.switchedOff();if(off.delete(input.name))await atomicJson(this.offFile,{version:1,off:[...off].sort()});}
      const saved=(await this.read(input.name))!,undo=await this.undoable();
      undo[input.name]={id,hash:saved.hash,before:before?.hash??null};await atomicJson(this.undoFile,undo);
      return saved;
    });
  }
  private get undoFile(){return join(this.store.root,"skills-undo.json");}
  private async undoable():Promise<Record<string,{id:string;hash:string;before:string|null}>>{
    return Object.assign(Object.create(null),JSON.parse(await readFile(this.undoFile,"utf8").catch(e=>{if(e.code!=="ENOENT")throw e;return "{}";})));
  }
  /** Take back the last save of a skill: its earlier version returns, or a new
   * skill leaves the list. The version taken back stays in skills-history. */
  async undo(name:string):Promise<{restored:boolean}>{
    if(!validName(name))throw Error("Use a lowercase hyphen-separated skill name");
    const last=await this.store.exclusive(async()=>{
      await this.recoverPending();
      const undo=await this.undoable(),last=undo[name],current=await this.read(name);
      if(!last||!current||current.id!==last.id||current.hash!==last.hash)throw Error("Nothing to undo: this skill has no saved step back, or it changed since");
      const path=await this.store.skillPath(name),history=join(this.store.root,"skills-history",last.id);
      const earlier=last.before===null?null:await readFile(join(history,last.before+".md"),"utf8");
      if(earlier!==null&&digest(earlier)!==last.before)throw Error("The earlier version of this skill was changed; it was not restored");
      await mkdir(history,{recursive:true});await writeFile(join(history,current.hash+".md"),await readFile(path,"utf8"),{mode:0o600});
      if(earlier===null)await this.leave(name,path);
      else{const temp=path+`.${randomUUID()}.tmp`;await writeFile(temp,earlier,{flag:"wx",mode:0o600});await rename(temp,path);}
      delete undo[name];await atomicJson(this.undoFile,undo);
      return last;
    });
    if(last.before!==null)return {restored:true};
    await this.forget(last.id);
    return {restored:builtins.has(name)};
  }
  /** Bring back a skill as it comes with HUB. The user's version of it stays in
   * skills-history. */
  async reset(name:string){
    if(!validName(name)||!builtins.has(name))throw Error("Only a skill that comes with HUB has an original to bring back");
    const id=await this.store.exclusive(async()=>{
      await this.recoverPending();
      const current=await this.read(name);if(!current)return undefined;
      const path=await this.store.skillPath(name),history=join(this.store.root,"skills-history",current.id),undo=await this.undoable();
      await mkdir(history,{recursive:true});await writeFile(join(history,current.hash+".md"),await readFile(path,"utf8"),{mode:0o600});
      await this.leave(name,path);delete undo[name];await atomicJson(this.undoFile,undo);
      return current.id;
    });
    if(id)await this.forget(id);
  }
  private async leave(name:string,path:string){await unlink(path);await rmdir(join(this.store.vault,"Skills",name)).catch(()=>{});}
  /** Take a skill that is gone out of its domain. */
  private async forget(id:string){
    const {domainState}=await this.store.organization.state(),operations:DomainOperation[]=domainState.memberships.filter(m=>m.nodeId===id).map(m=>({type:"unassign",nodeId:m.nodeId,domainId:m.domainId}));
    if(operations.length)await this.store.organization.changeDomains(domainState.revision,operations);
  }
}
