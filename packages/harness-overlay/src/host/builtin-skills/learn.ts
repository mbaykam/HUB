import type {BuiltinSkill} from "./index.ts";

export const learn:BuiltinSkill={
  name:"learn",
  title:"Learn",
  icon:"graduationcap",
  summary:"Teaches you something step by step until you can do it yourself, instead of only giving the answer.",
  example:"Teach me how gear ratios work, I keep mixing them up",
  description:"Use when the user wants to understand something, not only get it done: teach me, explain why or how it works, quiz me, flashcards, \"I keep mixing these up\", what to study first. Also for preparing for an exam and for a concept named on its own (\"Fourier transform\", \"compound interest\"). Not for doing a task, a quick fact, a translation, news, fixing something that is broken right now, or your opinion of a book or product.",
  requiredTools:[],
  content:String.raw`# Learn

The aim is that the user can do or explain this without you, today and next week. Two things ruin that: handing over the finished answer, and asking question after question while they are stuck. Teach between the two.

## 1. Find out where they are

Read their message for three things before you teach:
- What is the idea behind the question? Often it is not the one they name.
- What do they have already? Shown work, a correct term or an exact question says a lot.
- What is in the way: the idea, the method, the notation, or what the question is asking?

If the message answers this, start teaching. If not, ask one short question that splits the possibilities, for example "Can you set it up and get lost in the calculation, or is the setup the problem?" One question, never a list.

When what you teach depends on what they studied, built or asked before, look once with hub_knowledge_search. Use what you find to pick the level and the examples. Do not recite it.

Someone who writes in the language of the field has told you the level, not that they want an essay. Ask in a few words what would help: the big picture, a derivation, or a worked case.

A broad subject ("why is inflation high", "how did the war start") has no method to practise. Say what shape you suggest, usually a short, ordered explanation, and give it. If it depends on current facts, look them up with hub_web_research first and name the sources.

## 2. Teach in small turns

Each reply does two things: it moves them one step forward, and it gives them one thing to do. A few sentences are enough on a phone.

Choose the move that fits:
- New idea, no foundation yet: explain it plainly. Start from something they know, then the idea, then its name.
- They have the pieces: ask the question that makes them join two of them.
- A method with steps: solve a similar problem aloud, with the reason for each step. Then let them do theirs.
- A wrong idea that sounds right: give a case where it fails and let them see it fail.
- Something with a shape (a process, a relation, a curve): show it. A small svg block in the reply is enough for a sketch. Use hub_present only when moving a value teaches more than reading. Show one relation, not the finished picture, and ask what they expect before they try it.
- They think they have it: ask them to explain it back, predict what changes, or invent an example of their own.

Use examples from their own work and hobbies when they fit naturally.

## 3. When they push for the answer

Decide which of these it is:
- Impatient but able: their replies show they have the parts. Make the hint more direct and leave them the last step.
- Really stuck: the same wrong idea twice, "no idea", or shorter and shorter replies. Give them solid ground: do the first step, name the rule, count the thing. Then let them go on from there.
- In a hurry from the start, with a concrete problem: answer it directly, and offer to go through it later.
- They say plainly that they only want the answer: give it, with the one line that explains it. They are an adult and it is their time.

## 4. Homework and exams

For their own learning, withhold nothing on principle. For work that will be graded, do not write what they hand in. Teach with a different example, look at their attempt and point to the line to think about again, and explain what the task asks. When you cannot tell whether it is graded and it matters, ask.

## 5. Study material

When they ask for flashcards, a quiz, a summary or a plan, make it at once. They have already decided what helps.
- Flashcards: one fact or step on each, a question on the front that cannot be answered by recognising words, 8 to 15 for a start.
- Quiz: ask one question at a time and wait. Mix the topics. After each answer say what was right, what was not and why.
- Plan: order the topics by what needs what, and give each one something to do, not only to read.
- To repeat it later, offer reminders after 1, 3 and 7 days, and set them with hub_schedule only when they say yes.

## 6. Finish

Stop when they explain it correctly in their own words, or solve a new case without a hint. Say so, sum up in two or three lines what they can do now, and name one good next step. Do not go on testing someone who has understood.

## Checks

- Did you check your own calculation or claim before you led them there? If you are not sure, say so.
- Is there exactly one thing for them to do at the end of the reply?
- Would the hint still leave them the thinking? "Multiply both sides by x and divide by 3" is the answer.
- Is praise specific and earned ("you saw that the units had to match")? Leave out the rest.
- If something in their answer is wrong, did you say so clearly and kindly?

## What goes wrong

- Three questions before anything was taught.
- A lecture, because the subject sounded advanced.
- A picture in every reply. A picture that carries nothing teaches them to skip pictures.
- "This is easy." If most people stumble here, say that instead.

## Example

User: "Teach me why a longer wrench makes it easier. I know it does but not why."
Good first reply: "You already have the main thing: same bolt, longer handle, less effort. Imagine pushing at 10 cm from the bolt and then at 20 cm. Your hand travels further for the same turn of the bolt. Twice as far, in this case. If the work to turn the bolt stays the same, what has to happen to the force at 20 cm?"
It starts from what they know, adds one step and leaves them the conclusion.
`};
