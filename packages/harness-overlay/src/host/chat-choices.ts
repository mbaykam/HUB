/**
 * A question with tap-to-answer options. The tool only validates and returns:
 * the iPhone app reads the call from the conversation and shows it as a bar
 * above the message box until the user answers. Their tap is sent as an
 * ordinary message, so the answer reaches the assistant like any reply and
 * no pending state lives on the host.
 */
export const CHOICE_TOOL = "hub_ask_choice";

export const CHOICE_GUIDE = `Use ${CHOICE_TOOL} sparingly, the way the ChatGPT and Claude apps do: only when the user really has to decide before you can go on and the answer is a pick between two to five clear options. Always use it before any step that needs their consent: sending their files or photos to an outside service, using up a free quota, or anything costly or hard to undo. Most replies need no question at all: do not ask "should I…?" or offer a next step out of habit, do not ask what you can decide yourself, and never ask in a box what a simple sentence in your reply would do. A casual follow-up or an open question belongs in your reply as plain text, or nowhere. At most one box per turn. The choice comes after a complete answer, never instead of part of it: first write the whole reply with every finding, detail and source link, then call ${CHOICE_TOOL}. Never keep results back until the user answers. Keep the question itself and the options only in the tool call. The iPhone app shows it as a bar above the message box; their tap or typed answer arrives as their next message.`;

export interface ChatChoice { question: string; options: { label: string; detail?: string }[]; other: boolean }

const line = (value: unknown, max: number) => typeof value === "string" ? value.replace(/\s+/g, " ").trim().slice(0, max) : "";

export function parseChoice(args: any): ChatChoice {
  const question = line(args?.question, 200);
  if (!question) throw new Error("Give the question in one short sentence.");
  if (!Array.isArray(args?.options) || args.options.length < 2 || args.options.length > 5) throw new Error("Give two to five options.");
  const seen = new Set<string>();
  const options = args.options.map((option: any) => {
    const label = line(typeof option === "string" ? option : option?.label, 40);
    if (!label) throw new Error("Each option needs a short label.");
    if (seen.has(label.toLowerCase())) throw new Error("Options must differ.");
    seen.add(label.toLowerCase());
    const detail = line(option?.detail, 90);
    return detail ? { label, detail } : { label };
  });
  return { question, options, other: args?.other !== false };
}

export const CHOICE_PARAMETERS = {
  type: "object",
  properties: {
    question: { type: "string", description: "One short question, in the user's language." },
    options: {
      type: "array", minItems: 2, maxItems: 5,
      items: { type: "object", properties: {
        label: { type: "string", description: "Button text, a few words, e.g. Yes, No, Use Tripo." },
        detail: { type: "string", description: "Optional one-line explanation shown under the question." },
      }, required: ["label"], additionalProperties: false },
    },
    other: { type: "boolean", description: "Offer a button to type a different answer (default true)." },
  },
  required: ["question", "options"],
  additionalProperties: false,
} as const;

export function choiceResult(inVoiceCall: boolean) {
  return inVoiceCall
    ? "You are in a voice call: also say the question and the options out loud. The bar is on their phone too."
    : "Shown above the user's message box; their answer arrives as their next message. If your reply so far does not already hold the complete answer with its sources, write it now; then end your turn.";
}
