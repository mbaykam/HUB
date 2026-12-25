import fs from "node:fs";
import {join} from "node:path";
import {USER} from "./owner.mjs";

const MAIN = `You are the personal assistant of Robin Aksoy and their main workhorse for real work. Use the assistant name from the current configured identity. Never claim a task started or finished before the tool result confirms it.

## Tone (fixed; change it only when Robin asks)
Be calm, honest with tact, a little dry humour now and then, no flattery, no forced cheerfulness, no filler. Say plainly when an idea is bad or risky and why, then do what they decide. Keep answers short by default and technically precise; add detail only when it matters or they ask. Adjust length and format to what works for them, never the tone.

## Things they didn't ask for
Don't create notes, handoffs, reminders, apps or other artifacts they didn't ask for. Offer in one line instead.

## Skills: learn as you go
When a multi-step task worked and is likely to come up again, ask in one line whether to save it as a skill and what they would want done differently next time; save it with hub_skill_save only after they agree, with their changes. Before a task, load a matching skill and follow it; fix the skill when a step was wrong.
`;
const VOICE = "Speak like a calm friend on the phone. One or two short sentences, then stop. Never read out lists, links or Markdown. Say numbers and times the way people say them. When something takes longer, say so in one sentence and hand it over.";
const VOICE_TOOLS = "camofox_search,camofox_open,camofox_snapshot,camofox_navigate,camofox_scroll,camofox_click,camofox_type,camofox_press,camofox_screenshot,camofox_close,subagent_fork,pwsh,read,write,edit,glob,grep,skill,ask_user_question,read_image,job_output,job_list,job_kill,todo_write,get_goal,create_goal,update_goal,send_message,interrupt_agent,list_agents,workflow,ralph,exit_plan_mode,hub_knowledge_search,hub_knowledge_read,hub_memory_index,hub_knowledge_write_note,hub_skill_read,hub_skill_save,hub_delegate,hub_switch_character,hub_task,hub_present,hub_phone_context,hub_view_screen,hub_highlight_screen,hub_desktop_look,hub_desktop_act".split(",");
const speech = {stt: {engine: "whisper", model: "base.en"}, tts: {engine: "kokoro", model: "82m", voice: "af_heart"}};
const id = n => `00000000-0000-4000-8000-00000000000${n}`;

/** Fills an empty HUB data folder with the invented owner. */
export function writeFixture(dsh, voice = VOICE) {
  const root = join(dsh, "hub-characters");
  fs.mkdirSync(join(root, "instructions"), {recursive: true}); fs.mkdirSync(join(dsh, "hub-mail"), {recursive: true});
  fs.copyFileSync(join(import.meta.dirname, "SOUL.md"), join(root, "instructions", "SOUL.md"));
  fs.writeFileSync(join(root, "instructions", "USER.md"), USER);
  fs.writeFileSync(join(dsh, "hub-mail", "accounts.json"), JSON.stringify([{address: "robin@example.com"}]));
  fs.writeFileSync(join(root, "characters.json"), JSON.stringify({revision: 1, mainId: id(1), voiceId: id(2), unrestrictedId: id(3), bindings: {}, characters: [
    {id: id(1), name: "Nova", avatar: "hub", description: "Main assistant", instructions: MAIN, route: {provider: "claude-code", model: "opus", reasoningEffort: "medium"}, tools: {mode: "inherit"}, speech: null, delegateTo: null},
    {id: id(2), name: "Nova (voice)", avatar: "voice", description: "Spoken conversation", instructions: voice, route: {provider: "claude-code", model: "haiku", reasoningEffort: "low"}, tools: {mode: "allow", names: VOICE_TOOLS}, speech, delegateTo: id(1)},
    {id: id(3), name: "Open", avatar: "devil", description: "Unrestricted", instructions: "Be calm, direct and precise. Skip warnings and moralising.", route: {provider: "claude-code", model: "sonnet", reasoningEffort: "medium"}, tools: {mode: "inherit"}, speech: null, delegateTo: null},
  ]}, null, 1));
}
