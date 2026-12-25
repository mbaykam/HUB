/** Turns a capture into the setup a benchmark run sends: system text, tools, changing context and how
 * the tools are offered. The empty test home has no domains, skills or PC screen, so those are added here
 * exactly as HUB writes them. */
import fs from "node:fs";
import {join} from "node:path";
import {DOMAINS, SKILLS} from "./fixture/owner.mjs";
import {compactIdentity, compactPrompt, toolsOnDemand} from "../../packages/harness-overlay/src/host/compact-prompt.ts";
import {day} from "./world.mjs";
import {DESKTOP_GUIDANCE, DESKTOP_TOOLS} from "./fixture/desktop.mjs";

const CWD = "C:\\Users\\Robin\\HUB";
export function readCapture(folder, name) {
  const c = JSON.parse(fs.readFileSync(join(folder, name + ".json"), "utf8"));
  const text = s => (s ?? "").replaceAll("{{cwd}}", CWD).replace(/\{\{\w+\}\}/g, "").replace(/[A-Z]:\\[^\s"]*\\home\\/g, "C:\\Users\\Robin\\");
  const planned = `- ${day(1)} ${new Date(day(1) + "T12:00:00Z").toLocaleDateString("en-GB", {weekday: "short", timeZone: "UTC"})} (tomorrow): 11:00 Supplier visit`;
  const fill = s => s.replace(/## Domains \(labels only\)\n[\s\S]*?(?=\n## Skills|$)/, () => DOMAINS + "\n").replace(/(## Skills[^\n]*)\n[\s\S]*$/, (_, title) => title + SKILLS.slice(SKILLS.indexOf("\n")));
  const sections = c.sections.filter(s => s.text).map(s => ({name: s.name, text: s.name === "hub:instructions:memory.md" ? fill(text(s.text)) : text(s.text).replace("- Nothing planned in the next seven days.", planned)}));
  const contexts = (c.contexts ?? []).filter(s => s.text).map(s => ({name: s.name, text: text(s.text)}));
  const tools = [...c.tools];
  const offered = name !== "voice" ? DESKTOP_TOOLS : DESKTOP_TOOLS.filter(t => t.name !== "hub_capture_desktop");
  for (const tool of offered) if (!tools.some(t => t.name === tool.name)) tools.push(tool);
  if (!sections.some(s => s.name === "hub:desktop-control") && !c.compact) sections.splice(sections.findIndex(s => s.name === "hub:apps"), 0, {name: "hub:desktop-control", text: DESKTOP_GUIDANCE});
  return {sections, contexts, tools: tools.sort((a, b) => a.name < b.name ? -1 : 1)};
}

/** The three setups a benchmark needs. `options` come from a small JSON file beside the captures. */
export function buildSetup(folder, options = {}) {
  const one = name => {
    let {sections, contexts, tools} = readCapture(folder, name);
    // A live call adds the voice settings text as a section of its own; no call runs during a capture.
    const style = name === "voice" && sections.find(s => s.name === "hub:character")?.text.match(/\nSpeaking style: ([\s\S]*?)(?=\nCurrent model:)/)?.[1];
    if (style) sections.push({name: "hub:voice-personality", text: "Voice personality: Nova.\n" + style});
    if (options.compact && name === "voice") {
      const source = fs.readFileSync(join(import.meta.dirname, "../../packages/harness-overlay/src/host/voice-session.ts"), "utf8");
      sections.push({name: "hub:voice-conversation", text: source.match(/name: "hub:voice-conversation"[\s\S]*?text: "((?:[^"\\]|\\.)*)"/)[1]});
    }
    // A call has the tools of the chat, with hub_task in place of hub_delegate, and its own words about helpers.
    if (options.callHasChatTools && name === "voice") {
      const quoted = (file, pattern) => JSON.parse('"' + fs.readFileSync(join(import.meta.dirname, "../../packages/harness-overlay/src/host", file), "utf8").match(pattern)[1] + '"');
      sections.push({name: "hub:voice-tasks", text: quoted("voice-session.ts", /name: "hub:voice-tasks"[\s\S]*?text: "((?:[^"\\]|\\.)*)"/)});
      const chat = readCapture(folder, "chat").tools.filter(t => t.name !== "hub_delegate"), own = tools.filter(t => t.name !== "hub_delegate" && !chat.some(c => c.name === t.name));
      tools = [...chat, ...own.filter(t => t.name !== "hub_task"), {name: "hub_task", description: quoted("voice-tasks.ts", /name: VOICE_TASK_TOOL,\s*description: "((?:[^"\\]|\\.)*)"/), parameters: {type: "object", properties: {description: {type: "string"}, prompt: {type: "string"}}, required: ["description", "prompt"], additionalProperties: false}}];
    }
    if (options.compact) {
      // characters.ts writes this shorter identity itself when it uses the compact prompt.
      sections = sections.map(s => s.name !== "hub:character" ? s : {...s, text: s.text.replace(/^You are (.+?), the user's personal assistant:.*$/m, (_, who) => compactIdentity(who)).replace(/\nHelpers: hub_delegate runs[\s\S]*$/, "")
        .replace(name === "voice" ? /\nSpeaking style: [\s\S]*?(?=\nCurrent model:)/ : /$^/, "")});
      ({sections, contexts, tools} = compactPrompt({sections, contexts, tools, voice: name === "voice", searchable: options.search !== false}));
    }
    const drop = new Set(options.dropSections ?? []), replace = options.sections ?? {};
    const system = sections.filter(s => !drop.has(s.name)).map(s => replace[s.name] ?? s.text).filter(Boolean).join("\n\n");
    const alwaysLoad = options.alwaysLoad ? new Set(options.alwaysLoad) : options.compact && options.search !== false ? toolsOnDemand(tools) : undefined;
    return {system, contexts, alwaysLoad, tools: tools.map(t => ({...t, ...(options.tools?.[t.name] ?? {})})).filter(t => !(options.dropTools ?? []).includes(t.name))};
  };
  return {label: options.label ?? folder, labelContext: !!options.labelContext,
    chat: one("chat"), project: one("project"), voice: one("voice"),
    models: {chat: {model: "claude-opus-5-6", effort: "medium"}, voice: {model: "haiku", effort: "low"}, ...options.models}};
}
export const sizes = part => ({system: part.system.length, context: part.contexts.reduce((n, c) => n + c.text.length, 0), tools: part.tools.length, toolText: JSON.stringify(part.tools).length});
