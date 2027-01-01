import { z } from "zod";
import { localSpeechSchema, voiceRouteSchema, voiceToolPolicySchema } from "./voice-profile-contract.ts";

export const characterSchema = z.object({
  id: z.string().uuid(), name: z.string().trim().min(1).max(60),
  avatar: z.enum(["hub", "voice", "devil", "mint", "rose", "amber"]),
  description: z.string().max(240), instructions: z.string().max(12000),
  route: voiceRouteSchema.nullable(), tools: voiceToolPolicySchema,
  speech: localSpeechSchema.nullable(), delegateTo: z.string().uuid().nullable(),
}).strict();
const modeTitle=z.string().trim().min(1).max(40), modeIcon=z.string().regex(/^[a-z0-9.]{1,60}$/);
/** One way a chat can answer; `id` is the configured model behind it. `fallback`
 * answers when that one cannot (host/model-fallback.ts). */
export const modeSchema = z.object({id:z.string().uuid(),title:modeTitle,icon:modeIcon,unrestricted:z.boolean(),made:z.boolean(),fallback:voiceRouteSchema.optional()}).strict();
export const charactersStateSchema = z.object({
  revision: z.number().int().nonnegative(), mainId: z.string().uuid(), voiceId: z.string().uuid(),
  /** The model a chat switches to when the user unlocks it or retries a refusal. */
  unrestrictedId: z.string().uuid().nullable().optional(),
  /** The user's modes in their order; missing until they change one. See host/modes.ts. */
  modes: z.array(modeSchema).max(21).optional(),
  /** The mode of new chats, when it is not the main one. */
  defaultModeId: z.string().uuid().nullable().optional(),
  /** The model that uses the PC's screen; missing or null: the quick one (host/modes.ts). */
  computerRoute: voiceRouteSchema.nullable().optional(),
  characters: z.array(characterSchema).min(2).max(50),
  bindings: z.record(z.string().max(200), z.string().uuid()),
}).strict().superRefine((s,c) => {
  const ids = new Set(s.characters.map(x=>x.id));
  if(new Set(s.characters.map(x=>x.name.toLowerCase())).size!==s.characters.length)c.addIssue({code:"custom",message:"Character names must be unique"});
  if(ids.size!==s.characters.length || !ids.has(s.mainId) || !ids.has(s.voiceId) || (s.unrestrictedId && !ids.has(s.unrestrictedId))) c.addIssue({code:"custom",message:"Invalid character selection"});
  for(const x of s.characters) if(x.delegateTo && (!ids.has(x.delegateTo) || x.delegateTo===x.id)) c.addIssue({code:"custom",message:"Invalid delegation target"});
  for(const id of Object.values(s.bindings)) if(!ids.has(id)) c.addIssue({code:"custom",message:"Invalid conversation character"});
  if(!s.characters.find(x=>x.id===s.mainId)?.route) c.addIssue({code:"custom",message:"Main character needs a model"});
  const voice=s.characters.find(x=>x.id===s.voiceId);
  if(!voice?.route || !voice.speech) c.addIssue({code:"custom",message:"Voice character needs a model and local speech"});
});
const revision=z.number().int().nonnegative(), id=z.string().uuid();
export const characterCommandSchema=z.discriminatedUnion("action",[
  z.object({action:z.literal("save"),revision,character:characterSchema}).strict(),
  z.object({action:z.literal("create"),revision,character:characterSchema.omit({id:true})}).strict(),
  z.object({action:z.literal("delete"),revision,id}).strict(),
  /** Renames the assistant (the main character) everywhere it introduces itself. */
  z.object({action:z.literal("name"),revision,name:z.string().trim().min(1).max(60)}).strict(),
  z.object({action:z.literal("main"),revision,id}).strict(),
  z.object({action:z.literal("voice"),revision,id}).strict(),
  z.object({action:z.literal("unrestricted"),revision,id}).strict(),
  z.object({action:z.literal("mode-save"),revision,id:id.nullable(),mode:z.object({title:modeTitle,icon:modeIcon,unrestricted:z.boolean(),route:voiceRouteSchema,instructions:z.string().max(12000),
    /** null: none. Missing: as it was, for an app that does not know it. */
    fallback:voiceRouteSchema.nullable().optional()}).strict()}).strict(),
  z.object({action:z.literal("mode-delete"),revision,id}).strict(),
  z.object({action:z.literal("mode-order"),revision,ids:z.array(id).min(1).max(21)}).strict(),
  z.object({action:z.literal("mode-default"),revision,id}).strict(),
  z.object({action:z.literal("mode-calls"),revision,id}).strict(),
  z.object({action:z.literal("computer-model"),revision,route:voiceRouteSchema.nullable()}).strict(),
  z.object({action:z.literal("select"),revision,id,sessionId:z.string().min(1).max(200).regex(/^[A-Za-z0-9][A-Za-z0-9._-]*$/)}).strict(),
]);
export type HubCharacter=z.infer<typeof characterSchema>;
export type HubMode=z.infer<typeof modeSchema>;
export type HubCharactersState=z.infer<typeof charactersStateSchema>;
export type HubCharacterCommand=z.infer<typeof characterCommandSchema>;
