import { CHOICE_GUIDE } from "./chat-choices.ts";

/**
 * Questions to the user go in the conversation itself.
 *
 * The harness's ask_user_question tool waits for an answer from whichever
 * client registered an answerer, which on this PC is HUB's own desktop window.
 * The user is on the iPhone or a voice call, neither of which shows that
 * prompt, so the turn hung until someone answered on the PC. Instead the tool
 * returns at once and points the assistant to hub_ask_choice or a plain
 * question in its reply; the user's next message is the answer.
 */
/** When the assistant sends the user somewhere to do something (sign up,
 * RSVP, buy a ticket, change a setting), the user needs the steps in that
 * same reply, not only after asking what the word on the page means. */
export const STEPS_FIRST_GUIDE = "When you suggest something the user has to do themself on a page or in an app (sign up, register or RSVP, apply, book, pay, change a setting), give the steps in that same reply: the link, what to tap or fill in on that page, roughly how long it takes, and what happens afterwards (for example a confirmation email arrives, or nothing else is needed). Explain any term the page will show that they may not know (RSVP, waitlist, 2FA). Keep it to a short numbered list. Do not wait for them to ask how.";

/** Seen in a Turkish chat: "Let me check the listing sites…", "Fetch failed; using the browser." */
export const PROGRESS_NOTES_GUIDE = "When a reply needs tools, first write one short sentence in the user's language saying what you are about to do, before the first tool call, so they never wait on silence. During longer work add a short line only when you start a new part or change your plan. A reply that needs no tools starts with the answer.";

export const CHAT_QUESTIONS_GUIDE = `${CHOICE_GUIDE} Do not call ask_user_question; it cannot reach the user on their phone or in a voice call. ${STEPS_FIRST_GUIDE} ${PROGRESS_NOTES_GUIDE}`;

export class ChatQuestionRedirect extends Error {
  readonly code = "ASK_IN_CHAT";
  constructor(questions: readonly {question?: string; header?: string; options?: readonly {label?: string}[]}[]) {
    const asked = questions.map(q => {
      const options = (q.options ?? []).map(o => o.label).filter(Boolean);
      return `"${q.question ?? q.header ?? "your question"}"${options.length ? ` (options: ${options.join(" / ")})` : ""}`;
    }).join("; ");
    super(`The user cannot see this question prompt on the device they are using. Ask it with hub_ask_choice, or in your reply if it has no options: ${asked}. Then end your turn and wait; their next message is the answer. Do not assume an answer and do not retry this tool.`);
    this.name = "UserQuestionError";
  }
}

export function installChatQuestions(ctx: any): () => void {
  const offAnswerer = ctx.on?.("user-questions/request", (request: any) => {
    throw new ChatQuestionRedirect(Array.isArray(request?.questions) ? request.questions : []);
  }, {prepend: true});
  const offGuide = ctx.systemPrompt?.section?.({name: "hub:chat-questions", order: 91, text: CHAT_QUESTIONS_GUIDE});
  return () => { offGuide?.(); offAnswerer?.(); };
}
