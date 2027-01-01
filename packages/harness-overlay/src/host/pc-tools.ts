import {DESKTOP_GUIDANCE} from "./desktop-guidance.ts";

/**
 * The PC as the assistant uses it: hub_pc for one plain step, and hub_use_pc
 * for a longer job, done by a helper on the model chosen for computer use. The
 * helper knows only the PC, so every step of it is quick and costs little.
 */
export const QUICK_TOOL = "hub_pc", USE_PC_TOOL = "hub_use_pc", LEARN_TOOL = "hub_pc_learned";
export const LOOK_TOOL = "hub_desktop_look", ACT_TOOL = "hub_desktop_act";
export const PC_HELPER_TOOLS: readonly string[] = [QUICK_TOOL, LOOK_TOOL, ACT_TOOL, LEARN_TOOL];
/** The native delegation tool behind hub_use_pc; hidden like those of the characters. */
export const PC_HELPER = "hub_character_" + "0".repeat(32);

/** A saved tool list from before these tools: who may use the PC may use them too. */
export const permitted = (names: readonly string[], name: string) =>
  names.includes(name) || (name === QUICK_TOOL || name === USE_PC_TOOL || name === LEARN_TOOL) && names.includes(ACT_TOOL);

const MARK = "You are the hands of the user's assistant on this Windows PC.";
export const isPCHelper = (persona: unknown) => typeof persona === "string" && persona.startsWith(MARK);
/** The same words for every job, so a started model program fits the next one. */
export const PC_HELPER_PERSONA = [
  MARK + " The user watches the screen live on their phone, so do the job there, and do it quickly: act at once, without announcing or explaining steps between tool calls.",
  "hub_pc opens programs, web addresses and files, closes and moves windows, scrolls, types and presses keys without looking first: use it whenever you do not have to see the screen. A web address opens faster than a search through a page, for example https://www.youtube.com/results?search_query=... .",
  DESKTOP_GUIDANCE,
  `Results carry what was learned earlier about the program in front: use it. When you had to try something out before it worked, save the way that worked with ${LEARN_TOOL} in one sentence, without anything personal.`,
  "Stop as soon as the job is done; do not check again what a result already showed. Then report to the assistant in one or two short sentences: what is on the screen now, and what you could not do or see. Never claim what you did not see.",
].join("\n");

const NO_WAY_AROUND = "Only for what the user asked for, never to get around a missing, disabled or failing tool.";
export const USE_PC_DESCRIPTION = "Have a job of several steps done on this Windows PC's screen, by a quick helper with mouse and keyboard, while the user watches live on their phone: find and play a video, change a setting, use a program or a page. For a website the user need not watch or be signed in to on this PC, use the camofox tools instead: they read and press the page itself, which is quicker and surer. task says what the user wants, with every name, text and address needed; the helper does not see this conversation. Its report says what it saw on the screen, so do not look again to check it. "
  + "For one plain step (open, close, minimize, scroll, pause) use hub_pc yourself. A new call takes the place of one that is still running, so give the whole job again when the user changes it. Sending, buying, deleting and signing in are stopped until the user agrees: ask them, and after their yes call this again and say in task that they agreed to exactly that step. " + NO_WAY_AROUND;
