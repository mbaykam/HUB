import type { ToolGuard } from "@deepseek-ai/dsh-tools";
import { permitted } from "./pc-tools.ts";
import { voiceProfileSchema, type VoiceProfile } from "../voice-profile-contract.ts";

/** The user's saved list decides what a call may use; hub_research has its own check. */
export function allowedInCall(profile: VoiceProfile, name: string): boolean {
  return profile.tools.mode === "inherit" || name === "hub_research" || permitted(profile.tools.names, name);
}

interface ProfileAgent {
  ctx: {
    tools?: { guard?: (guard: ToolGuard) => () => void };
    systemPrompt: { section(section: { name: string; order: number; text: string }): () => void };
    on?: Function;
  };
}

/** A call owns a detached policy snapshot. Editing a saved profile cannot change
 * an in-flight turn. Native children keep their original delegation policy.
 * The native monotonic guard also covers scope-local tools and nested dispatch;
 * it never overrides another permission guard or grants a new capability. */
export function attachVoiceProfilePolicy(agent: ProfileAgent, value: VoiceProfile,allowNested?: (execution:Parameters<ToolGuard>[0])=>boolean,currentProfile?:()=>VoiceProfile): () => void {
  const profile = voiceProfileSchema.parse(value);
  const current=()=>currentProfile?voiceProfileSchema.parse(currentProfile()):profile;
  let offGuard: (() => void) | undefined;
  if (profile.tools.mode === "allow" || currentProfile) {
    if (!agent.ctx.tools?.guard) throw new Error("Native voice tool permissions are unavailable");
    offGuard = agent.ctx.tools.guard(execution => {
      if(allowNested?.(execution))return;
      return allowedInCall(current(),execution.name)?undefined:"This tool is disabled in calls.";
    });
  }
  try {
    const text=(profile:VoiceProfile)=>{
    const speech = profile.speech.tts;
    const outputLanguage = speech.engine === "bilingual" || speech.engine === "supertonic" ? speech.language ?? "auto" : speech.engine === "piper" && speech.voice.startsWith("tr_") ? "tr" : "en";
    const languageInstruction = outputLanguage === "en" ? "The user selected English speech output. Reply in English even when the user speaks Turkish, unless they explicitly request a language change." : outputLanguage === "tr" ? "The user selected Turkish speech output. Reply in Turkish even when the user speaks English, unless they explicitly request a language change." : "The user selected automatic bilingual speech output. Follow their current English or Turkish language.";
    return `Speaking style (your name is the one set above, whatever this says):\n${profile.instructions}\n${languageInstruction}\n` +
        "Talk like a person: answer the point directly, without emoji, repeated introductions, standard offers of help or remarks about the language. If you did not catch something, ask briefly instead of guessing.";
    };
    const offPrompt = agent.ctx.systemPrompt.section({ name: "hub:voice-personality", order: 999,
      text: text(profile),
    });
    let offAssembly:(()=>void)|undefined;
    try{
      if(currentProfile){
        if(!agent.ctx.on)throw new Error("Live voice character assembly is unavailable");
        offAssembly=agent.ctx.on("system-prompt/assemble",async(_assembly:unknown,_context:unknown,next:()=>Promise<any>)=>{
          const pinned=current(),assembly=await next();
          return {...assembly,sections:assembly.sections.map((section:any)=>section.name==="hub:voice-personality"?{...section,text:text(pinned)}:section)};
        },{prepend:true});
      }
    }catch(error){offPrompt();throw error;}
    let closed = false;
    return () => { if (!closed) { closed = true; try { offAssembly?.();offPrompt(); } finally { offGuard?.(); } } };
  } catch (error) { offGuard?.(); throw error; }
}
