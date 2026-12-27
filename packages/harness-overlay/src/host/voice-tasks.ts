import type { ToolRunContext,ToolGuard } from "@deepseek-ai/dsh-tools";
import type { VoiceAgent, VoiceModelRoute } from "./voice-session.ts";
import { currentTurnHasUserRequest, TASK_NOTIFICATION_RULE } from "./task-turn.ts";
import type { VoiceProfile } from "../voice-profile-contract.ts";
import { USE_PC_TOOL } from "./pc-tools.ts";
import { allowedInCall } from "./voice-profile-policy.ts";

export const VOICE_TASK_TOOL = "hub_task";
/** Work with many steps that would keep the call silent; its helper does it while the user watches and talks. */
const HELPER_ONLY = new Set(["hub_desktop_act"]);
const TELLS_A_RESULT = new Set([VOICE_TASK_TOOL, USE_PC_TOOL, "hub_present", "hub_research", "list_agents", "interrupt_agent"]);

/** Hard to undo or seen by others: goes by what the tool says it does, so a new tool needs no entry here. */
export function readsBackFirst(name: string, args: unknown): boolean {
  const action = args && typeof args === "object" ? (args as Record<string, unknown>).action : undefined;
  if (name === "send_message" || name === "hub_send_file") return false; // to its own helper, to the user's own phone
  return /(^|_)(delete|remove|share|send|buy|pay|purchase|order|checkout)(_|$)/.test(name)
    || typeof action === "string" && /^(delete|remove|send|share|approve|buy|pay)$/.test(action);
}
/** The user is answering: what they heard just before this message was a question. */
export function answersAQuestion(agent: Parameters<typeof currentTurnHasUserRequest>[0]): boolean {
  const events = agent.session.snapshotEvents();
  let index = events.length - 1;
  const fromUser = (event: { type: string; data?: unknown }) => event.type === "user/message" && (event.data as { source?: { kind?: string } } | undefined)?.source?.kind === "user";
  while (index >= 0 && !fromUser(events[index]!)) index--;
  for (index--; index >= 0 && !fromUser(events[index]!); index--) {
    if (events[index]!.type !== "assistant/message") continue;
    const content = (events[index]!.data as { message?: { content?: { type: string; text?: string }[] } } | undefined)?.message?.content;
    const text = Array.isArray(content) ? content.filter(block => block.type === "text").map(block => block.text ?? "").join(" ") : "";
    if (text.trim()) return text.includes("?");
  }
  return false;
}
export type VoiceTaskAttachment = (() => Promise<void>) & { allowNested?: (execution: Parameters<ToolGuard>[0]) => boolean; currentProfile?: () => VoiceProfile; releaseIdentity?: () => void };

/** An optionally route-pinned alias of the existing native delegation tool. Never
 * install a new delegation capability: re-enter native dispatch so its preset,
 * allowed-model policy, depth limit, approvals and tool filters remain binding.
 * The alias owns no child agent, scheduler or cancellation lifetime.
 */
export async function attachNativeVoiceTasks(agent: VoiceAgent, route?: VoiceModelRoute, options?: { toolName?: string; targetName?: string; target?: () => {toolName?:string;targetName?:string}; allowNested?: (exec: { callId: unknown; parent?: unknown }) => boolean; currentProfile?: () => VoiceProfile }): Promise<VoiceTaskAttachment | undefined> {
  const tools = agent.ctx.tools;
  const nativeName = options?.toolName ?? "subagent";
  const native = tools?.get?.(nativeName, agent);
  const properties = native?.parameters.properties as Record<string, unknown> | undefined;
  if (!tools?.execute || !native || !properties?.run_in_background) return;
  if (route && (!properties.provider || !properties.model)) throw new Error("The requested task model requires native subagent model selection; enable that setting before using this route.");
  const executeNative = tools.execute.bind(tools);
  // Omission preserves the native configured child model, not the voice hook.
  const selectedRoute = route ? { provider: route.provider, model: route.model,
    ...(route.reasoningEffort ? { reasoning_effort: route.reasoningEffort } : {}) } : {};
  let active = true;
  const dispatched = new Map<string, {name:string;parent:unknown}>();
  // A call has the tools of the chat; hub_task takes the place of hub_delegate.
  // A tool the call would refuse is not offered either.
  // Filter the MODEL's view, rather than restricting inherited execution
  // capabilities that the specialist needs. The native guard below still
  // rejects guessed names, and the child's own assembled scope is untouched.
  const prompt = agent.ctx.systemPrompt as typeof agent.ctx.systemPrompt & { assemble?: unknown };
  const offSchemas = typeof prompt.assemble === "function" ? (agent.ctx.on as Function)("system-prompt/assemble", async (_assembly: unknown, context: { scope?: { id?: string } }, next: () => Promise<{ tools: { name: string }[] }>) => {
    const assembled = await next();
    return context.scope?.id === agent.id ? { ...assembled, tools: assembled.tools.filter(tool => tool.name !== "hub_delegate" && !HELPER_ONLY.has(tool.name) && (!options?.currentProfile || allowedInCall(options.currentProfile(), tool.name))) } : assembled;
  }, { prepend: true }) as (() => void) : undefined;
  if (!tools.guard) throw new Error("Voice coordination requires native execution guards");
  // Scope to the coordinator identity: children keep the user's actual tool
  // policy. The nested subagent call is allowed only during this alias dispatch.
  const offGuard = tools.guard(exec => {
    // Only a result that arrives by itself is limited: it is told or shown, and
    // text inside it can never start work that nobody asked for.
    if (exec.agent !== agent || TELLS_A_RESULT.has(exec.name)) return;
    if (HELPER_ONLY.has(exec.name)) return "In a call a helper uses the PC, so you can keep talking and the user can watch: start it with hub_use_pc.";
    if (currentTurnHasUserRequest(agent)) return readsBackFirst(exec.name, exec.arguments) && !answersAQuestion(agent)
      ? "Not done yet: a word can be misheard in a call. Say in one short sentence what exactly you are about to do and ask if that is right, then end your turn. Do it after their yes." : undefined;
    if (options?.allowNested?.(exec)) return;
    const dispatch=dispatched.get(exec.callId);
    if (dispatch?.name===exec.name && dispatch.parent===exec.parent) return;
    return TASK_NOTIFICATION_RULE;
  });
  let off: () => void;
  try { off = tools.register({
    name: VOICE_TASK_TOOL,
    description: "Start work in the background with the stronger main assistant and keep talking. Put everything it needs in prompt: it does not see what is only said here. Its result comes back to this call. For something to show, ask it to return a complete hub_present payload (title and kind app with self-contained HTML, or kind vega; see canvas.md).",
    parameters: { type: "object", properties: { description: { type: "string" }, prompt: { type: "string" } }, required: ["description", "prompt"], additionalProperties: false },
    output: { schema: { ...native.output.schema }, render: (_args, value) => [{ type: "text", text: JSON.stringify(value) }] },
    async execute(args, context) {
      // Native runtime supplies execution identity; require it, including for PTC
      // nested calls. Never manufacture a parent token or accept another agent.
      const exec = context as ToolRunContext;
      exec.signal.throwIfAborted();
      if (!active || exec.agent !== agent || !exec.token || !exec.callId || !exec.deferContext) throw new Error("Tasks require this active voice conversation");
      if (!currentTurnHasUserRequest(agent)) { exec.concludeTurn?.(); throw new Error(TASK_NOTIFICATION_RULE); }
      // Resolve once per dispatch. An explicit speaker handoff changes future
      // tasks, never the identity/permissions of an already-running child.
      const target=options?.target?.()??{toolName:nativeName,targetName:options?.targetName};
      const targetName=target.toolName;
      const selectedNative=targetName?tools.get?.(targetName,agent):undefined;
      const selectedProperties=selectedNative?.parameters.properties as Record<string,unknown>|undefined;
      if(!selectedNative || !selectedProperties?.run_in_background || !options?.target && selectedNative!==native)throw new Error("Native delegation changed; reopen voice before starting a task");
      if (!args || typeof args !== "object" || Array.isArray(args)) throw new Error("Invalid task arguments");
      const input = args as Record<string, unknown>;
      if (Object.keys(input).some(key => key !== "description" && key !== "prompt") || typeof input.description !== "string" || !input.description.trim() || typeof input.prompt !== "string" || !input.prompt.trim()) throw new Error("A task needs a description and prompt");
      const nativeCallId = `${exec.callId}:native-task` as typeof exec.callId;
      dispatched.set(nativeCallId, {name:targetName!,parent:exec.token});
      let result;
      try { result = await executeNative({ name: targetName!, callId: nativeCallId,
        rootCallId: exec.rootCallId, parent: exec.token, agent: exec.agent, signal: exec.signal,
        arguments: { ...input, ...(target.targetName ? { description: `${target.targetName} · ${input.description}` } : {}), ...selectedRoute, run_in_background: true } }); }
      finally { dispatched.delete(nativeCallId); }
      for (const deferred of result.additionalContexts ?? []) exec.deferContext(deferred);
      if (result.isError) throw new Error(result.error.message);
      // A successful background handoff ends this spoken turn immediately.
      // The native child owns its own lifetime and later completion notice.
      exec.concludeTurn?.();
      return result.value;
    },
  }); } catch (error) { offSchemas?.(); offGuard(); throw error; }
  if (!tools.get?.(VOICE_TASK_TOOL, agent)) { active = false; off(); offGuard(); offSchemas?.(); return; }
  const release:VoiceTaskAttachment=async () => { if (active) { active = false; off(); offGuard(); offSchemas?.(); } };
  release.allowNested=exec=>{const dispatch=dispatched.get(exec.callId);return active&&exec.agent===agent&&((dispatch?.name===exec.name&&dispatch.parent===exec.parent)||!!options?.allowNested?.(exec));};
  return release;
}
