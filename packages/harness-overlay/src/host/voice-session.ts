import { ReasoningEffortId, type LlmCallConfig } from "@deepseek-ai/dsh-llm";
import { createVoiceConversation, type VoiceConversationPorts } from "./voice-conversation.ts";
import type { HistorySession } from "./conversation-history.ts";
import type { PresentationAgent, PresentationRuntime } from "./presentation.ts";
import { attachVoiceHistoryTool, type VoiceHistoryPort } from "./voice-history-tool.ts";
import type { ToolRuntime } from "@deepseek-ai/dsh-tools";
import { voiceProfileSchema, type VoiceProfile } from "../voice-profile-contract.ts";
import { allowedInCall, attachVoiceProfilePolicy } from "./voice-profile-policy.ts";
import type { createVoiceTaskPolicies } from "./voice-task-policy.ts";
import type {VoiceTaskAttachment} from "./voice-tasks.ts";
import {saysStop,spokenHands,spokenStep} from "./desktop-quick.ts";
import {voiceReplyLanguage} from "./voice-reply-language.ts";

export interface VoiceModelRoute { provider: string; model: string; reasoningEffort?: string;temperature?:number;maxTokens?:number }
export interface VoiceModelCatalog {
  resolveModelInfo(provider: string, model: string, signal?: AbortSignal): Promise<{
    provider: string; id: string; reasoning?: { efforts: readonly { id: string; name?: string }[] };
  }>;
}

/** Check the actual installed adapter before creating a transcript or starting
 * speech. A missing model/effort must never fall back to another billing route.
 * Resolve per admission so plugin updates do not leave a stale startup verdict.
 */
export async function validateVoiceModel(catalog: VoiceModelCatalog, route: VoiceModelRoute, signal: AbortSignal): Promise<void> {
  signal.throwIfAborted();
  const model = await catalog.resolveModelInfo(route.provider, route.model, signal);
  signal.throwIfAborted();
  if (model.provider !== route.provider || model.id !== route.model) throw new Error("The configured voice model is unavailable");
  if (route.reasoningEffort !== undefined && !model.reasoning?.efforts.some(item => item.id === route.reasoningEffort)) {
    throw new Error("The configured voice reasoning setting is unavailable");
  }
}

export interface VoiceAgent {
  id: string;
  status: string;
  session: HistorySession;
  cancel(cause: { kind: "user" }, options: { keepInbox: true }): void;
  whenIdle(): Promise<void>;
  inbox: {
    nextTurn: readonly { id: string; source: { kind: string; rpcId?: string } }[];
    nextStep: readonly { id: string; source: { kind: string; rpcId?: string } }[];
    remove(id: string): boolean;
  };
  ctx: {
    tools?: PresentationAgent["ctx"]["tools"] & Partial<Pick<ToolRuntime, "get" | "execute" | "guard">>;
    systemPrompt: { section(section: { name: string; order: number; text: string }): () => void };
    on(event: "agent/request", listener: (payload: { agent: { id: string } }, next: () => Promise<LlmCallConfig>) => Promise<LlmCallConfig>, options?: { prepend?: boolean }): () => void;
  };
}
export interface NativeVoiceContext {
  sessionController: {
    create(request: { sessionId?: string }): Promise<{ sessionId: string }>;
    resolveAgent(sessionId: string): Promise<{ agent: VoiceAgent } | { error: unknown }>;
    rename(request: { sessionId: string; title: string }): Promise<unknown>;
    prompt(request: Parameters<VoiceConversationPorts["prompt"]>[0], signal: AbortSignal): ReturnType<VoiceConversationPorts["prompt"]>;
  };
  agents: { get(id: string): VoiceAgent | undefined };
  on(event: "session/event", listener: (session: { header: { id: string } }, event: { type: string; data: unknown }) => void, options?: { global?: boolean }): () => void;
}

/** "Close Chrome" and "stop" are done before a model has read them; it only has
 * to say so. Everything else, and everything unclear, is left to the model. */
async function handsFirst(agent: VoiceAgent, text: string): Promise<string | undefined> {
  try {
    if (saysStop(text)) return spokenHands.stop?.(agent.id) ? "HUB has already stopped the work on the PC. Confirm it in one or two words and start nothing." : undefined;
    const done = await spokenHands.say?.(agent, text, AbortSignal.timeout(9_000));
    return done && `HUB has already done this on the PC: ${done}. Do not do it again; say so in a few words.`;
  } catch { return undefined; }
}

/** Native Session Controller owns creation, preset permissions, persistence and
 * history visibility. The voice connection never disposes this agent, so native
 * continuable tasks and the saved chat remain available after the call closes.
 */
export async function openNativeVoiceSession(ctx: NativeVoiceContext, route: VoiceModelRoute, options: {
  sessionId?: string;
  profile?: VoiceProfile;
  taskPolicies?: ReturnType<typeof createVoiceTaskPolicies>;
  created?: (agent: VoiceAgent) => Promise<void>;
  presentations?: PresentationRuntime;
  history?: VoiceHistoryPort;
  tasks?: (agent: VoiceAgent) => Promise<VoiceTaskAttachment | undefined>;
} = {}) {
  if (!route.provider?.trim() || !route.model?.trim()) throw new Error("An explicit voice model route is required");
  if (route.reasoningEffort !== undefined && (!route.reasoningEffort.trim() || route.reasoningEffort.length > 80)) throw new Error("Invalid voice reasoning effort");
  const profile = options.profile ? voiceProfileSchema.parse(options.profile) : undefined;
  let sessionId: string;
  let agent: VoiceAgent | undefined;
  if (options.sessionId !== undefined) {
    if (!/^[A-Za-z0-9][A-Za-z0-9._-]{0,199}$/.test(options.sessionId)) throw new Error("Invalid native conversation identity");
    // resolveAgent resumes ONLY an existing native identity, checks subagent
    // ownership and returns not-found. create({sessionId}) could accidentally
    // manufacture a new chat from a stale or fabricated browser selection.
    const resolved = await ctx.sessionController.resolveAgent(options.sessionId);
    if ("error" in resolved) throw new Error("Could not resume the selected conversation");
    agent = resolved.agent; sessionId = options.sessionId;
  } else {
    ({ sessionId } = await ctx.sessionController.create({}));
    agent = ctx.agents.get(sessionId);
  }
  if (!agent) throw new Error("Native voice session is unavailable");
  if (agent.id !== sessionId) throw new Error("Native conversation identity mismatch");
  if (agent.status !== "idle" || agent.inbox.nextTurn.length || agent.inbox.nextStep.length) throw new Error("Conversation is busy; wait for its current work before enabling voice");
  if (options.sessionId === undefined) await options.created?.(agent);
  const offPrompt = agent.ctx.systemPrompt.section({
    name: "hub:voice-conversation", order: 1000,
    text: "This is a live voice call: the user hears what you write. It is the same conversation, with the same memory and permissions, as the written chat. Understand English and Turkish, also mixed in one sentence, and answer in the language the user is speaking now unless they ask for another. Usually say one or two short, natural sentences and ask one question at a time. Never read Markdown, code, long links or long lists aloud; put them on the screen or in the chat. For a price, say the currency and the time. Say something is done only after its tool confirmed it, and say plainly what failed (an output limit is not an empty balance). A word can be misheard. So before anything that sends, shares, deletes, overwrites, buys or pays, say in one short sentence what exactly you are about to do (what, to whom, how much), and do it only after a clear yes to that sentence. When the user interrupts, only your speech stops, not background work. A background result that arrives is something to tell, not a new request: say what was found or what failed in one or two sentences, and start or repeat no work without a new request.",
  });
  const offRoute = agent.ctx.on("agent/request", async ({ agent: subject }, next) => {
    const config = await next();
    if (subject.id !== sessionId) return config;
    const selectedRoute=offTasks?.currentProfile?.().route??route;
    // Route only this voice session; Session Controller's selectModel would
    // also change the user's saved default for unrelated desktop conversations.
    const { reasoningEffort: _reasoning,temperature:_temperature, ...base } = config;
    // Spoken brevity belongs in the persona, not a token cap that also cuts
    // off structured tool arguments (a modest interactive Vega spec can exceed
    // 1024 tokens before its short spoken explanation has even started).
    return { ...base, provider: selectedRoute.provider, model: selectedRoute.model, maxTokens: selectedRoute.maxTokens??4096,...(selectedRoute.temperature===undefined?{}:{temperature:selectedRoute.temperature}),
      ...selectedRoute.reasoningEffort === undefined ? {} : { reasoningEffort: ReasoningEffortId(selectedRoute.reasoningEffort) } };
  }, { prepend: true });
  let offPresentation: (() => void) | undefined;
  let offHistory: (() => void) | undefined;
  let offTasks: VoiceTaskAttachment | undefined;
  let offTaskPrompt: (() => void) | undefined;
  let offProfile: (() => void) | undefined;
  let offTaskPolicy: (() => void) | undefined;
  try {
    if (options.tasks) {
      offTasks = await options.tasks(agent);
      if (offTasks) offTaskPrompt = agent.ctx.systemPrompt.section({ name: "hub:voice-tasks", order: 1001,
        text: "You have the same tools as the written chat. Do quick things yourself: look something up, search the web, read mail, notes and plans, set a reminder. The PC is yours to use, and the user can watch it live on their phone: when something can be done or shown on its screen, do it there, except research. One plain step (open, close, minimize, scroll, pause, volume) you do yourself with hub_pc; a job of two or more steps, such as opening a program and typing in it, goes to hub_use_pc in one piece. For both, act first and without a sentence before it; afterwards say in a few words what is there now, or straight away what you could not do or see. For other work that is long or hard (files, building something, research with many sources), say so in a few words, call hub_task once with everything the helper needs to know, and end your turn. The helper is the stronger main assistant; you keep talking, and its result comes back to you to say. When they correct, add or stop something while a helper works, pass it on in their words with send_message, or stop it with interrupt_agent; never start a second helper for it. Do not wait for the helper or do the same work yourself. Asked how it is going, use list_agents and say only what it shows, without inventing a time. To show something, call hub_present (see canvas.md); saying it shows nothing. For a bigger visual, ask the helper to return a complete hub_present payload and present it when it arrives. A whole app or website is built and tested by the helper and saved with hub_app_save, so it opens from Apps on the iPhone." });
    }
    if (options.history) {
      if (!agent.ctx.tools) throw new Error("Native history tool registry is unavailable");
      offHistory = attachVoiceHistoryTool({ id: agent.id, ctx: { tools: agent.ctx.tools, systemPrompt: agent.ctx.systemPrompt } }, options.history);
    }
    if (options.presentations) {
      if (!agent.ctx.tools) throw new Error("Native visual tool registry is unavailable");
      offPresentation = options.presentations.attach({ id: agent.id, ctx: { tools: agent.ctx.tools, systemPrompt: agent.ctx.systemPrompt } });
    }
    if (profile) { offProfile = attachVoiceProfilePolicy(agent, profile,exec=>offTasks?.allowNested?.(exec)??false,offTasks?.currentProfile); offTaskPolicy = await options.taskPolicies?.bind(agent, offTasks?.currentProfile?()=>offTasks!.currentProfile!().tools:profile.tools); }
  } catch (error) { offTaskPolicy?.(); offProfile?.(); offPresentation?.(); offHistory?.(); offTaskPrompt?.(); offRoute(); offPrompt(); await offTasks?.(); offTasks?.releaseIdentity?.();throw error; }
  const replyLanguage=voiceReplyLanguage(agent);
  const automaticOutput=!profile||["supertonic","bilingual"].includes(profile.speech.tts.engine)&&(!("language" in profile.speech.tts)||profile.speech.tts.language===undefined||profile.speech.tts.language==="auto");
  const admit: VoiceConversationPorts["prompt"] = request => {
    const {replyLanguage: language, backgroundContext, ...native} = request;
    if (language && automaticOutput || backgroundContext) replyLanguage.admit(request.requestId, automaticOutput ? language : undefined, backgroundContext);
    return ctx.sessionController.prompt(native, new AbortController().signal);
  };
  const voice = createVoiceConversation({
    sessionId,
    running: () => agent.status !== "idle",
    // Direct Host calls do not receive the signal injected by the Remote RPC
    // transport. Let admission settle before the existing exact-RPC interrupt
    // logic cancels queued/running work; do not abandon an uncertain admission.
    prompt: request => {
      const words = request.content.map(block => block.text).join(" ");
      // Everything that is not a plain PC command goes to the model without a moment's wait.
      if (!saysStop(words) && !spokenStep(words) || profile && !allowedInCall(offTasks?.currentProfile?.() ?? profile, "hub_pc")) return admit(request);
      return handsFirst(agent, words).then(done => admit(done ? {...request, backgroundContext: [request.backgroundContext, done].filter(Boolean).join("\n")} : request));
    },
    // The web plugin's composition can be a sibling of the native session's
    // scope. Observe globally, but deliver ONLY this already-authorized lease's
    // exact session; never depend on incidental composition ancestry.
    subscribe: listener => ctx.on("session/event", (session, event) => { if (session.header.id === sessionId) listener(event); }, { global: true }),
    cancel: requestId => {
      replyLanguage.forget(requestId);
      const queued = [...agent.inbox.nextTurn, ...agent.inbox.nextStep].find(message => message.source.kind === "user" && message.source.rpcId === requestId);
      // Retract only this unclaimed utterance. Preserve unrelated queued input
      // and child notifications instead of wiping the native inbox on barge-in.
      if (queued) agent.inbox.remove(queued.id);
      else {
        // Admission can race a notification or complete before interruption.
        // Cancel only an open native turn that actually claimed this RPC.
        const events = agent.session.snapshotEvents();
        let claimed = false;
        for (let index = events.length - 1; index >= 0; index--) {
          const event = events[index] as { type: string; data?: { source?: { kind?: string; rpcId?: string } } };
          if (event.type === "turn/end") break;
          if (event.type === "user/message" && event.data?.source?.kind === "user" && event.data.source.rpcId === requestId) claimed = true;
          if (event.type === "turn/start") {
            if (claimed) agent.cancel({ kind: "user" }, { keepInbox: true });
            break;
          }
        }
      }
    },
    whenIdle: () => agent.whenIdle(),
  });
  // A synthetic user rename would pin a generic title forever. Native title
  // events now describe voice topics while leaving user-chosen names intact.
  let closing: Promise<void> | undefined;
  return {
    ...voice,
    close() {
      if (closing) return closing;
      // Revoke new saves before waiting for a possibly unwinding native turn.
      offHistory?.();
      closing = (async () => {
        // Attempt both shutdowns even if one fails. Retain permission guards
        // on uncertain cleanup, and return the same verdict to every closer.
        const results = await Promise.allSettled([
          Promise.resolve().then(() => offTasks?.()), voice.close(),
        ]);
        replyLanguage.close();
        const failed = results.find(result => result.status === "rejected");
        if (failed?.status === "rejected") throw failed.reason;
        offTaskPolicy?.(); offProfile?.(); offPresentation?.(); offRoute(); offPrompt(); offTaskPrompt?.();
        offTasks?.releaseIdentity?.();
      })();
      return closing;
    },
  };
}
