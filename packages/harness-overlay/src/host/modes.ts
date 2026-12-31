import {randomUUID} from "node:crypto";
import type {HubCharacter,HubCharactersState,HubCharacterCommand,HubMode} from "../character-contract.ts";

/**
 * Modes: the ways a chat can answer, made and named by the user in Settings.
 * Each is one configured model with its own instructions; the name, memory and
 * personality stay those of the one assistant. The main mode also runs
 * reminders, scheduled tasks and check-ins, so there is always one.
 */
export type ModeCommand=Extract<HubCharacterCommand,{action:`mode-${string}`}>;
export class ModeError extends Error{}

/** The list to show. Before the user changed anything: the three earlier ones. */
export function modesOf(s:HubCharactersState):HubMode[]{
  const known=new Set(s.characters.map(c=>c.id));
  if(s.modes){
    const kept=s.modes.filter(m=>known.has(m.id));
    return kept.some(m=>m.id===s.mainId)?kept:[{id:s.mainId,title:freeTitle(kept,"Smart"),icon:"sparkles",unrestricted:false,made:false},...kept];
  }
  const list:HubMode[]=[{id:s.mainId,title:"Smart",icon:"sparkles",unrestricted:false,made:false}];
  if(s.voiceId!==s.mainId)list.push({id:s.voiceId,title:"Fast",icon:"bolt",unrestricted:false,made:false});
  if(s.unrestrictedId&&!list.some(m=>m.id===s.unrestrictedId))list.push({id:s.unrestrictedId,title:"Unrestricted",icon:"lock.open.fill",unrestricted:true,made:false});
  return list;
}
export function modeTitle(s:HubCharactersState,id:string){return modesOf(s).find(m=>m.id===id)?.title;}
/** An uncensored model the user chose on purpose. */
export function isUnrestricted(s:HubCharactersState,id:string){return id===s.unrestrictedId||!!s.modes?.some(m=>m.id===id&&m.unrestricted);}
/** A mode the user made, as opposed to the ones HUB came with. */
export function isMade(s:HubCharactersState,id:string){return !!s.modes?.some(m=>m.id===id&&m.made);}
/** The mode of a chat in which none was chosen. Jobs keep the main one. */
export function startingMode(s:HubCharactersState,sessionId?:string){
  return sessionId&&s.defaultModeId&&!/^hub-/.test(sessionId)&&s.characters.some(c=>c.id===s.defaultModeId&&c.route)?s.defaultModeId:s.mainId;
}
/** The model that works on the PC's screen: the one the user chose, or the quick
 * one. Never an uncensored one unless it was chosen for this. */
export function computerRouteOf(s:HubCharactersState){
  const quick=s.characters.find(c=>c.id===s.voiceId);
  return s.computerRoute??(quick?.route&&!isUnrestricted(s,quick.id)?quick.route:s.characters.find(c=>c.id===s.mainId)?.route);
}
/** What the phone gets next to the saved state. `fallbacks`: a mode can have a second model. */
export function modeView(s:HubCharactersState){const route=computerRouteOf(s);return {modes:modesOf(s),defaultId:startingMode(s,"chat"),computer:route?{route,chosen:!!s.computerRoute}:null,fallbacks:true};}

const sameModel=(a:{provider:string;model:string},b:{provider:string;model:string})=>a.provider===b.provider&&a.model===b.model;
const same=(a:string,b:string)=>a.trim().toLowerCase()===b.trim().toLowerCase();
function freeTitle(modes:HubMode[],title:string){let next=title,n=2;while(modes.some(m=>same(m.title,next)))next=`${title} ${n++}`;return next;}
/** Names inside HUB stay unique, also against the assistant's own name. */
function freeName(s:HubCharactersState,title:string,except?:string){
  let next=title,n=1;
  while(s.characters.some(c=>c.id!==except&&same(c.name,next)))next=`${title} (mode${n===1?"":" "+n})`,n++;
  return next;
}
/** The uncensored mode a refused answer is tried in again: the first of them. */
function settleUnrestricted(s:HubCharactersState){
  const open=s.modes!.filter(m=>m.unrestricted);
  if(!open.some(m=>m.id===s.unrestrictedId))s.unrestrictedId=open[0]?.id??null;
}
/** Calls need a voice; every call uses the one chosen in Speech. */
function useForCalls(s:HubCharactersState,character:HubCharacter){
  character.speech??=structuredClone(s.characters.find(c=>c.id===s.voiceId)!.speech);
  s.voiceId=character.id;
}

/** Changes `s` in place; the store checks and saves the result. */
export async function changeModes(s:HubCharactersState,command:ModeCommand,validate:(character:HubCharacter)=>Promise<void>){
  const modes=s.modes=modesOf(s);
  if(command.action==="mode-save"){
    const {title,icon,unrestricted,route,instructions}=command.mode,id=command.id;
    const chosen=command.mode.fallback,kept=modes.find(m=>m.id===id)?.fallback;
    // The same model again would fail the same way.
    const wanted=chosen===undefined?kept:chosen??undefined,fallback=wanted&&!sameModel(wanted,route)?wanted:undefined;
    if(modes.some(m=>m.id!==id&&same(m.title,title)))throw new ModeError("mode-title-taken");
    if(id){
      const mode=modes.find(m=>m.id===id),character=s.characters.find(c=>c.id===id);
      if(!mode||!character)throw new ModeError("mode-missing");
      const next={...character,route,instructions};
      await validate(next);if(chosen&&fallback)await validate({...next,route:fallback});
      if(mode.made)next.name=freeName(s,title,id);
      s.characters=s.characters.map(c=>c.id===id?next:c);
      Object.assign(mode,{title,icon,unrestricted});
      if(fallback)mode.fallback=fallback;else delete mode.fallback;
    }else{
      if(modes.length>=20||s.characters.length>=50)throw new ModeError("too-many-modes");
      const main=s.characters.find(c=>c.id===s.mainId)!;
      const character:HubCharacter={id:randomUUID(),name:freeName(s,title),avatar:"mint",description:"",instructions,route,speech:null,tools:structuredClone(main.tools),delegateTo:s.mainId};
      await validate(character);if(fallback)await validate({...character,route:fallback});
      s.characters.push(character);
      modes.push({id:character.id,title,icon,unrestricted,made:true,...(fallback?{fallback}:{})});
    }
  }else if(command.action==="mode-order"){
    const ids=command.ids;
    if(ids.length!==modes.length||new Set(ids).size!==modes.length||!ids.every(id=>modes.some(m=>m.id===id)))throw new ModeError("mode-missing");
    s.modes=ids.map(id=>modes.find(m=>m.id===id)!);
  }else{
    const id=command.id,mode=modes.find(m=>m.id===id),character=s.characters.find(c=>c.id===id);
    if(!mode||!character)throw new ModeError("mode-missing");
    if(command.action==="mode-delete"){
      if(id===s.mainId)throw new ModeError("main-mode-stays");
      if(id===s.voiceId)useForCalls(s,s.characters.find(c=>c.id===s.mainId)!);
      if(id===s.defaultModeId)s.defaultModeId=null;
      s.modes=modes.filter(m=>m.id!==id);
      for(const key of Object.keys(s.bindings))if(s.bindings[key]===id)delete s.bindings[key];
      // One HUB came with only leaves the list: older jobs may still name it.
      if(mode.made){
        s.characters=s.characters.filter(c=>c.id!==id);
        for(const c of s.characters)if(c.delegateTo===id)c.delegateTo=null;
      }
    }else{
      if(!character.route)throw new ModeError("mode-needs-model");
      if(command.action==="mode-default")s.defaultModeId=id===s.mainId?null:id;
      else useForCalls(s,character);
    }
  }
  settleUnrestricted(s);
  const main=s.characters.find(c=>c.id===s.mainId)!;
  for(const mode of s.modes)if(mode.made)s.characters.find(c=>c.id===mode.id)!.tools=structuredClone(main.tools);
}
