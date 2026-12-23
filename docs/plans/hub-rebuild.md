# HUB rebuild

Agreed with Mete on 2026-12-23: do everything needed to turn HUB into the app
below, back end first. This file is the source of truth for the order and state.

## What HUB becomes

- HUB is the app. Vera is the assistant living in it: her own character,
  sometimes proactive, one shared context across everything.
- iPhone app only. The mini PC is a headless server. HUB is for Mete alone.
- Home shows his life in one place: stocks, news, work, what is coming up,
  to-dos. No hourly tracker, no headline from Vera, no "take a look" buttons.
- Projects with threads, one-off chats, calendar, to-dos, and the second brain.
- Chat is a full screen with Talk and Camera always in reach. Press and hold
  gives more options everywhere.
- Look: dark glass, muted colours, navigation bar at the bottom. Keep the
  existing app's own knowledge graph; the mockup's graph is not wanted.
- Keep: own model providers, phone sensors, PC control, reminders, birthday
  reminders, unrestricted mode. Telegram can go.

## Order

Each stage ends with tests and a before/after check. Mark it done only with
evidence, and say what was not checked.

1. **Vera's core.** Measure the wait before her first words. Send her less:
   short instructions, few tools up front, the rest loaded when needed. Fix
   compaction failures. Same question set before and after.
2. **Second brain.** Any file, picture, audio or text goes in, is read in full,
   is filed, and is found again when it matters.
3. **Life data.** One feed for Home: stocks, news, work, coming up, to-dos.
   Repair the briefing. Birthday reminders repeat every year.
4. **Proactive Vera.** She speaks first when it is worth it, through iPhone
   notifications, with limits so she does not nag.
5. **Delegation and helpers.** Already exists (`hub_delegate`, background work,
   voice tasks). Review how it works in real use, find what fails or confuses,
   and improve it. Do not add a second system or bring characters back.
6. **Computer use.** Already exists. Review and improve how Vera sees and controls the PC and
   the browser: dependable steps, visible progress, clear stops for approval.
7. **Research.** Already exists. Review and improve quick and deep research: good sources, checked claims,
   progress while it runs, results kept in the second brain.
8. **iPhone app.** Home, Projects, Chat, Calendar and Brain in the new design,
   with helpers, computer use and research shown inside it.
9. **Voice, camera and screen sharing** in the same conversation and context.
10. **Clean up.** Remove Telegram and unused systems; get `Check` passing.

Mete asked on 2026-12-23 to keep working through this list without stopping
between stages, with occasional questions. He approved building, installing and
restarting HUB 1.10.58 on the PC.

## Rules

- Never lose conversations, knowledge sources or settings; back up before any
  change to stored data.
- Ask Mete before installing on the PC, releasing an iPhone build, or deleting
  his data.

## State

- Stage 1, 2026-12-23. Measured on 40 replies since 1 December: first words
  median 26 s, p90 158 s. About 7.5 s when no tool runs first, 31 s when one does.
  - Done in code, not installed: compaction no longer repeats within a turn;
    Vera says what she is about to do before her first tool.
  - Vera's Opus now runs Opus 5.6 (the CLI's "opus" still meant 5.5).
  - Live timing, one short question, Opus 5.5 at medium: 2.8 s with a one-line
    prompt, 2.5-2.7 s with her full instructions, 3.4-4.2 s with her 81 tools
    too. Instruction length is not the speed problem; tools cost about 1 s.
  - Three questions that need tools (two English, one Turkish; tools stubbed):
    old rule, silent before the first tool in all three; new rule, first words
    at 3.3-3.5 s in all three.
  - Installed on the PC as HUB 1.10.58 on 2026-12-23. Not checked: a real chat
    inside installed HUB.
  - Next: time real chats. Trim repeated rules and rarely used tools for
    reliability and usage limits, not for speed.
- Everything below is in code and tested, but not installed yet.
- Stage 2, 2026-12-23. Files were cut at 18,000 characters and recordings gave
  nothing. Now the full text of every document, picture and recording is kept on
  the PC, can be searched with the passage that matches, and is read page by
  page. Checked with a real 120-page PDF, slides and a spoken recording. Speech
  is turned into text on the PC: about talking speed up to five minutes, about
  2.5 times faster above that. Not checked: Turkish speech, a long recording.
- Stage 3, started. The briefing had never been written because it asked for two
  tools that do not exist; fixed. The schedule had no yearly repeat, so all 48
  birthday reminders (three for each of 16 birthdays) were saved as one-time; it
  now has yearly and monthly repeats, on the iPhone too. The saved reminders
  still have to be changed to yearly after the install. Ship the iPhone version
  together with it: build 53 would turn an edited yearly reminder into one-time.
- Stage 5, reviewed. 16 of 18 helpers since November finished; the other two were
  a usage limit and a stop by their parent. Nothing to repair.
- Stage 6, first part. Each PC action now returns the new screen, up to eight
  steps run in one go, and buttons can be pressed by name instead of by position.
  Not checked: real clicks with the new controls.
- Stage 7, first part. Research ran up to 509 s against a 30 s limit because
  searches and browser pages ignored it; every step now stops on time.