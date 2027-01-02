# Changelog

## 1.10.85

- Schedule: a job that runs a script you allowed, such as the Heartbeat, starts again. Since 1.10.83 it stopped before it began.
- Needs you, schedule and notifications: a fault in HUB itself is said in plain words instead of a list of internal names.

## iPhone build 64

Needs HUB 1.10.84 on the PC for what is new in it.

- Connection: the app keeps one connection for everything and checks it when you come back. Saved chats open at once. A message written without a connection waits in its chat and goes out once, by itself.
- Chats: your messages and the replies stand in bubbles on their own sides. While HUB works, one line says the current step in plain words.
- Projects: a project's page shows what needs a look, its open tasks and the done ones. You can start a thread for a piece of work, close it and open it again. Its card in the main chat says what it does now, then its result and how many files it made.
- Home: one list of everything that waits for you, such as questions, approvals and failed tasks.
- Visuals beside a reply: things to scale, a map with places and a route, a chart, the weather, steps with pictures, and dates.
- Schedule: what a job did, the scripts it may run for you to allow or deny, and email watches that go on after the first message.
- Notifications: a page with the latest ones and what became of each. The app tells HUB which ones arrived.
- Backup: the page says when a backup was last put back as a test and whether it worked.

## 1.10.84

- No more standstill after a start: opening a long chat for the first time filed the whole conversation once for every message in it and kept everything else waiting, up to 48 seconds. It is filed once now, and HUB answers meanwhile.
- The index for searching chats is made in a program of its own and leaves HUB's own notes out at once.
- Health: HUB checks itself every minute by loading a chat and notes what was running when that is slow. The keep-alive task brings a frozen HUB back after about a minute. Notes of HUB's own memory work are cleared after 30 days; your chats never are.
- Power cut, crash or update: HUB notes which answers it is in the middle of. After the next start it goes on with them once, and says how long it was away and what it missed.
- Notifications: what is held during the night, or could not be delivered, is gathered into the morning brief or one summary instead of being lost.
- Backup: once a month the newest copy is put back in a folder of its own, every file is compared and every database opened, and the folder is removed. You are told when something is wrong.
- Web search: a quick search answers first, usually in under a second; the browser search is the second way. Only the search words are sent.
- PC control: named buttons and fields are pressed through Windows itself, small things can be zoomed in on, drawn text can be read, and HUB can wait for something to appear.
- Videos: a refused download is tried again, the spoken words are kept when the pictures are refused, and any part of a long video can be looked at closely.
- Schedule: jobs run only scripts you allowed, remember what they saw and tell you a thing once.
- Projects: the project's note is corrected in place instead of only growing.
- Chat search reads every chat and stays up to date.
- Calls: your notes are looked up while HUB makes sure that you have finished, and an English answer starts a little sooner. The parts of the wait are noted in milliseconds, without any words.
- Settings on the PC no longer offer Tailscale.

## 1.10.82

- Schedule: a task or the heartbeat can use the PC's own tools again. Scheduled runs now join the same agent setup a chat uses, so the shell, file, web and Knowledge tools that the task lists are really offered; before, they were reported as not available and a task that runs a script could not do its work.

## iPhone build 63

Works with HUB 1.10.80; a fallback model and the settings of scheduled tasks need HUB 1.10.81 on the PC.

- Modes: each mode can have a fallback model, chosen in its settings. When it takes over, a mark above the reply names the model that wrote it and why.
- Schedule: a new page in three parts: what comes up, what repeats, and what HUB watches for you, awaited emails included. Birthdays are one row with a line for each person, and one joins what comes up a week before.
- Schedule: everything on it opens its own settings: what it runs on (automatic, a mode or one model), how often it checks, when it tells you, when it stops, its last result with the chat behind it, and run now, pause and delete. Reminders have only their text and time.
- Home: a tile with the next three things of the schedule. It is marked when something failed, and says nothing of birthdays unless one is this week.
- When something does not load, the app tries again a few times by itself first. Only then does a line say what is missing, and only on the page that needs it. The PC notes which request failed.

## 1.10.81

- Modes: a mode can have a fallback model. When its own model cannot be reached, has used up its limit or refuses to work, the reply is written by the fallback, and the chat says so. A step that was already done is not done again. Without a fallback everything stays as it was. Calls, check-ins and scheduled tasks use it too.
- Schedule: a task can run on a mode or on one model instead of the automatic choice, and a watch can stop on a day or once it has told you something. The assistant can set these too. What was scheduled before runs as it did.
- Schedule: the Home of the iPhone app can show it as a tile, below the to-dos.
- Knowledge: the graph that the iPhone downloads is about a third of its size; it no longer carries details that no screen shows. The saved graph keeps them.

## iPhone build 62

- Chats: the first message of a new chat no longer disappears for a moment after sending. HUB takes a message out of its queue before it writes it into the chat, and the app showed it in neither place; now it stays until HUB's copy is there. The same goes for a message sent while HUB still works on another one.
- Chats: a reply has its headings, lists, tables and bold words while it is being written, instead of jumping into shape at the end. Marks whose other half is not written yet, such as `**` or half a link, do not show.
- Chats: three moving dots in a bubble show that the assistant is typing. They take the place of the word "Thinking"; the line that names the current step stays above them.
- Theme: the light at the bottom runs faster, stands a little higher and breathes while HUB works in the open chat, and calms down when it is done. It still stands still with Reduce Motion, in Low Power Mode, and when its movement is switched off.
- Skills: "When to use it" can have 2,000 characters in the app too, as on the PC since 1.10.78. When a skill cannot be saved, the app says why.

## 1.10.80

- Web: when the assistant starts several searches, picture searches or browser pages in one step, they now run side by side instead of one after another; up to four searches and five opening pages at a time, so that search sites and the browser are not flooded. The iPhone shows searches of one answer together. Steps that change a page, such as clicking and typing, still go one by one.
- Web: the browser service on the PC no longer freezes after a few hundred requests. HUB did not read its log output, which blocked the service until HUB noticed and restarted it; searches took far longer or failed meanwhile. A search also stops waiting for result links that never open once four others work.

## 1.10.79

- Schedule: a task that reads several pages now finishes. It has 20 rounds of tool calls and 10 minutes instead of 4 and two and a half, and at the limit it answers with what it found instead of failing. Tasks saved with the old limit are raised once; a copy of the old list is kept.
- Schedule: watches and simple checks run on a quick, cheaper model of a plan you already have (Haiku, for example), never on one that is paid per use. The assistant can choose the main model for a task that needs real judgement. The list says which model a task runs on; the iPhone app shows it from its next update.
- Schedule: trying a task runs it at once, also while you chat, and the assistant gets the result. It tries a new watch before it says that it is set up.
- Schedule: when a task keeps failing and the message to the iPhone cannot go out, HUB sends it again after the next failure. The daily cost limit no longer counts runs on a subscription.

## 1.10.78

- Skills: the description, when to use a skill, can have 2,000 characters instead of 500, with line breaks. The assistant now sees all of it in every chat; before, it saw only the first 180 characters. With very many skills the longest descriptions are shortened, and no skill leaves the list. The iPhone app shows and uses such skills, but until its next update it cannot save changes to one whose description is over 500 characters.
- Skills: a script on the PC saves skills that are written as text (`scripts/skills/save-skills.mts`).

## 1.10.77

- Chats: the assistant reads the rules of a project (`AGENTS.md` and `CLAUDE.md`) when it works on that project's files, wherever they are on the PC. Before, it read them only in the folder of the chat itself, so chats from the phone missed them.
- PC: the Remote access settings are back in the Settings of the PC window. They went missing in 1.10.74.

## 1.10.76

- PC control: works on Windows' own screens too. Permission prompts, the lock screen and the Ctrl+Alt+Del screen no longer go black on the iPhone, and they take your taps and typing. This needs the small extra programs for administrator windows, installed once on the PC; without them HUB says in words what Windows is showing.

## 1.10.75

- Skills: a page of its own behind the plus in a chat, in three groups: what comes with HUB, yours, and what HUB learned. Every skill has a line that says what it does, something to try, and a switch. A skill that is off is not used, in no chat and not through Knowledge, and nothing of it is deleted. Commands and abilities are on a page of their own.
- Skills: four come with HUB: Learn, Deep research, Canvas design and Skill creator. Each can be changed, and the original brought back.
- Skills: add one by hand, or describe it in the chat and HUB writes the whole page. What HUB learned by itself is still saved the same way, now as a complete page.
- Chats: a reply made with a skill says which one above it. A tap opens the skill.
- PC: HUB now starts minimized in the taskbar, also after an update or restart. Opening it brings the window up as you left it, and HUB's browser keeps showing pages while the window is minimized.

## 1.10.74

- HUB no longer contains Telegram, Discord or WeChat: the bots, Telegram calls, their settings pages and the saved-login helper are gone. Settings and jobs saved by an older version still open. The iPhone app is the way to reach HUB.

## 1.10.73

- Memory: a fact about you that changed takes the place of the old one, with Undo, and repeats stay out of your profile. A chat with many facts worth keeping no longer loses all but four.

## 1.10.72

- Usage: opening or reloading the page asks Claude Code for its current limits, instead of showing the numbers from the last reply. This uses none of the limit.

## 1.10.71

- Chats: the assistant notices what you say in passing, such as an appointment, something that ran out, or a plan that clashes with an earlier decision, and offers one useful thing. It stays quiet when nothing needs doing.

## 1.10.70

- Chats: the mode can be changed right after HUB restarts, also in a chat that was not used since.

## 1.10.69

- Notes: a changed note that the phone sends again after a lost answer is kept once, not as a new copy every time.

## 1.10.68

- PC: plain steps such as open, close, minimize, pause or scroll happen in about a second, without looking at the screen first. Longer jobs go to a quick model of their own, and "stop" ends them at once.
- PC: the assistant uses the PC by itself when that fits what you ask, and says right away what it could not see. It knows which programs are installed and remembers what it learns about them.
- PC: an editor often opens with old text in it. The assistant starts a new document before it types, so your text stays as it was.
- Models: choose the default mode for new chats and calls, and the model that works on the PC. A call stays on the mode of its chat.
- Chats: the work of the assistant is one grey line that opens with a tap, instead of a box. Links can be tapped everywhere.
- Chats: the question with buttons appears only when the assistant cannot go on without you.
- iPhone: the small PC window shrinks to a button at the edge of the screen and comes back with a tap.
- Apps: every app can be deleted, also the ones made from Files, with Undo.
- Notes: a save whose answer got lost no longer makes a second copy of the note.
- Files: folders of the PC also open when Windows gives your user folder in its short form.

## 1.10.67

- Settings, Instructions: the modes have their own names there, and each text says in plain words when it is sent.

## 1.10.66

- Files: a page for everything HUB keeps, by time and with small pictures. Search by name or inside the files, also in the folders of the PC. Rename, share, use one in a chat, and delete with thirty days to change your mind.
- Brain: search and get what fits together with what it is linked to, as a map you walk through from note to note.
- Live camera: the assistant can write on things, draw paths and mark areas, and its marks also stay on things that move.
- Notes: draw in a note or on a picture, make pictures larger or smaller with a finger, and a new bar above the keyboard.
- PC screen: talk to the assistant while you watch it work on the PC. Start the call there or bring a running one along.
- PC screen: in control the pointer is a ring with a dot on the exact spot, and it closes when you click.
- The assistant reads much shorter standing instructions before each answer.

## 1.10.65

- Backup: the daily copy can also go to your iCloud, locked with a recovery code that only you keep. It is off until you turn it on in Settings, Backup, and it needs iCloud for Windows on the PC.
- Calls: the voice says prices, percentages, times, dates and units as words, in English and Turkish. Before, 1.05 became "1.5" and Turkish numbers were hard to understand.
- Calls: a sign the voice does not know, such as ₺, no longer makes it skip the whole sentence.

## 1.10.64

- iPhone: a new look on plain black, with a faint light at the bottom edge. The colour of that light can be chosen or left to change slowly.
- iPhone: Home tiles come in three sizes, and the Usage tile shows the limits you choose. The parts of Data can be swiped.
- iPhone: talk into a note, undo and redo, and see notes by folder and day.
- iPhone: projects and chats are easier to tell apart, with every chat by day and the archive one tap away.
- Markets: save how many you own of a share or coin to see what it is worth and how it changed.
- PC screen: quicker pictures with less data, the keyboard button stays with the buttons hidden, and a thin slider scrolls.
- PC screen: an administrator window no longer blocks control. An optional small program, installed once on the PC, also lets the owner click inside such windows.
- HUB copies its data once a day and keeps older copies. A Backup page in Settings shows them and brings one back into a new folder. The copies are on the same PC.
- Several searches for one question run side by side.
- Claude models show their exact version. Sonnet now uses 5.6 and Haiku 5.5.
- When a model account is empty or a call has no answer, HUB says why in plain words. Chats that could not be learned from meanwhile are read later.
- iPhone: a chat no longer jumps back to the end when you flick up, holding a tile never opens it, and a research page that does not load says so and can be tried again.

## 1.10.63

- Modes: a model that was never used before can now be chosen for a mode. HUB registers it when the mode is saved; earlier the save failed.

## 1.10.62

- Modes: make your own, each with a name, a symbol, a model and its own instructions, and choose one in a chat. The earlier three become the first modes.
- iPhone: a project opens its main chat. Bigger tasks get their own threads, and the results come back to the main chat. Tasks, results and sources are behind the project's name.
- iPhone: a PC tab with files in both directions, and a Data tab for notes, apps, 3D objects and files.
- iPhone: the PC screen fills the phone, with left and right mouse buttons, a crosshair, copy and paste, buttons that can be hidden, and a zoom to the text while typing.
- iPhone: a search in a chat can be opened to see the page being read, live.
- iPhone: chats stay where they were left, pictures reach every chat, buttons react to the whole touch, and the plus menu is new.
- Calls: speech recognition uses Soniox v6 and also gets the words the assistant says aloud. The voice no longer pauses at every comma; its speed and pauses can be set.
- Newer models get a short prompt and older ones clear steps. A chat starts with the remembered facts that matter to it.
- The news feed is gone.

## 1.10.61

- iPhone: tap the assistant for a quick chat; hold it and swipe up for projects. A project holds many threads, which can be renamed, pinned, marked as unread, copied, moved, stopped and archived. One search covers all chats.
- iPhone: a small floating window shows research, browser work or the PC screen, and the PC can be controlled by touch and keyboard.
- 3D builds: describe an object, change its sizes, take it apart, go back to an earlier version and export it as STL, 3MF or STEP.
- Research checks its claims against the pages it read and does not open addresses on a private network.
- Notes are found by meaning as well as by words. A chat that could not be read for memory is tried again.
- Calls use the same tools as chats, and ask before they delete, share, send or buy.
- The assistant's standing instructions are much shorter.
- The assistant saves a skill by itself after work that is likely to come back, says so, and can take the last save back.
- Files start sending when they are attached, large ones in parts, and a file that failed can be tried again.
## 1.10.60

- The tiles on the iPhone's Home screen can be changed by asking the assistant, also during a call: it can add a tile, swap, move, hide or remove one, and bring one back. An open phone shows the change at once, and the last changes can be undone.
- The assistant can make small tiles of its own: a number, a countdown, a short list, progress, a chart or a shortcut.
- A scheduled task can keep such a tile up to date. It cannot add, move or remove tiles, or change what a tile opens.
- The assistant can look up and change the price watchlist during a call.
- iPhone: hold the assistant button and swipe up for projects and earlier chats, with Talk, Camera and New chat next to your thumb. Notes has the place in the bar that Projects had.
- iPhone: Home starts with less on it. Work shows only while something runs, failed or just finished; Mini PC, Steps and Notes can be added from the menu. A new Usage tile shows how much of each AI plan is used.
## 1.10.59

- Files are read in full. Before, HUB kept only the first 18,000 characters of a document and nothing of a recording. Now the whole text of documents, pictures and recordings is kept on the PC, can be searched, and is read page by page. Recordings are turned into text on the PC.
- Reminders can repeat every year or every month. Birthday reminders no longer end after the first one.
- Vera can write first: once or twice a day she looks at dates, to-dos, prices and open chats, and writes only when it helps. It can be switched off.
- Market prices: a watchlist that you or Vera can fill.
- The news briefing works. It asked for two tools that do not exist, so it had never been written.
- Web research keeps its time limit. A search with a 30-second limit could run for more than 8 minutes, because searches and browser pages ignored it.
- PC control: every action returns the new screen, up to eight steps run in one go, and buttons can be pressed by name.
- The test for mail access no longer uses the mailbox connected on the PC that runs it.
## 1.10.58

- Vera says in one sentence what she is about to do before she uses a tool, instead of working in silence. In a test on 23 December with three questions, her first words came after 3.3 to 3.5 seconds; before, she said nothing until the tools had run.
- Long chats with Claude no longer get stuck shortening themselves. HUB shortened the chat again after every step because Claude Code's own copy never got smaller: 340 of 375 times since 20 November were repeats within one reply, mostly 20 to 30 seconds each.
- Vera's Opus is now Opus 5.6.
## 1.10.57

- Vera's browser (Camofox) can read several pages in a row again. Right after one page closed, opening the next one failed for a moment and HUB gave up, so most back-to-back reads failed (1 of 12 pages in a test on 13 December; 12 of 12 now). HUB now waits briefly and opens the page again.
- When Camofox freezes after many pages, HUB stops it and starts it again by itself. Before, every browser task failed until the browser was killed by hand.
## 1.10.56

- Continue after limit is now off unless you turn it on for a chat (chat menu, "Continue after limit"). Chats that were on only because of the old default are off too.
- When it is on, the continuation after a subscription limit resets works again. Every turn records its model at the start, and the continuation took that record for a model change and cancelled itself ("Subscription continuation route changed; no model request was sent"). In the wardrobe chat on 10 December this turned the 17:30 continuation into "This turn failed". Only a different model now cancels it.
- iPhone build 53: HUB's own "[HUB subscription continuation …]" note no longer appears in the chat as if you had written it.
## 1.10.55

- When Vera recommends, compares or lists things you could buy, wear, visit or eat, the reply starts with a photo of each one (name and price under it), like the ChatGPT, Gemini and Claude apps. Photos come from the item's own page or HUB's picture search, never a guessed link; without a photo the answer still comes in full. This applies to every chat.
- iPhone build 52: the usage ring in the chat header now appears. It loaded its numbers only after it was shown, and it was shown only after the numbers loaded, so it never appeared.
- iPhone build 52: the steps card under a running reply shows only the current request's steps. Before, a new request could continue the previous request's list ("27 earlier steps").
- iPhone build 51: the chat list opens from the phone's copy straight away, and the connection and "Updating your workspace" banners stay away while things are already on screen.
## 1.10.54

- Vera asks with the question box only when you really have to choose before she can go on, or before a step that needs your consent (sending your files to an outside service, using a free quota, anything costly or hard to undo). The old rule made the box required for every yes/no or suggested next step, so it appeared for questions that fit in a sentence. Simple follow-ups now go in the reply, or are left out.
- iPhone build 50: Commands & skills also lists HUB's saved skills (tap one to ask Vera to use it) and what HUB can do on its own. Before, its Skills list was empty because HUB's skills are kept in Knowledge.
- iPhone build 50: the camera button moves from the top of the chat to the message box, next to dictation; tapping it asks whether to share the camera or the iPhone screen.
- iPhone build 50: the chat header shows a usage ring for the selected model's tightest limit (Claude 5-hour or weekly, Codex, or a spending cap); tap it for Usage limits.

## 1.10.53

- A chat whose automatic continuation after a subscription limit failed no longer rejects every later message with "This turn failed" ("Subscription continuation cancelled; user review required"). HUB treated the old continuation message as the current one, because your new message is added only after that check; the turn failed and your message was dropped. In the wardrobe chat on 8 December, "Devam et", "Hey." and "Devam" were lost this way. The continuation checks now apply only to the turn the continuation started.

## 1.10.52

- Opus and other Claude Code models now send a summary of their thinking, so the iPhone shows it live under the steps (build 49). Claude Code had been sending the thinking sections empty, so a chat showed only the three dots while the model thought.

## 1.10.51

- Vera can search for pictures. A new picture search tool reads Bing Images in HUB's own browser and falls back to Openverse and Wikimedia Commons, returning each picture's link, thumbnail and source page. Before, asking for photos sent Vera through web search and page reads that were blocked or returned no pictures.
- HUB's browser (Camofox) now gets up to 45 seconds to start, and the error says to retry once while it is still starting.
- iPhone build 49: a picture Vera sends shows in the chat instead of only its name; tap it to open it full size.
- iPhone build 49: tapping Other on a question keeps the question and its options in view while you type the answer. A question you close stays as a small button above the message box until your next message, so you can open it again.
- iPhone build 49: while Vera works, each step shows what it is about (the search, the site, the file or the command); all steps are listed instead of the last five, and a tap shows a step in full. Models that share their thinking show it live under the steps, and each finished step keeps it in Activity and the turn history.
## 1.10.50

- Voice calls no longer take two words of Vera's own reply, heard back from the phone's loudspeaker, as the caller. In a call on 7 December the reply "İyiyim, teşekkür ederim. Sen nasılsın?" came back as "Teşekkür ederim." and cut the reply; only three or more reply words were treated as echo. Now two or more words that appear one after another in the reply are dropped while it plays; one repeated word, or the same words in another order, still count as you.
- iPhone build 48: files HUB sends open in the app: pictures (zoom with a pinch or double tap), video and audio, Word, Excel, PowerPoint, CSV and other files the phone can preview, and GLB 3D models (Blender exports) with their base colors. Before, these offered only Save or Share.

## 1.10.49

- Web research reads pages again when Google is slow. Each search now runs Google in the browser and a browserless search at the same time; Google is used only if it answers within 6 seconds (8 for deep research), and reading pages gets its own 15 seconds (30 for deep) after the searches. Before, a cold browser could spend the whole minute on searching and read nothing, as in the "Michael Saylor" chat (56 s, 0 pages).
- Google's redirect links are replaced by the same result's direct address when the other engine found it too, so the page is read with a plain fetch instead of a browser tab.
- With Claude Code models, the newest 8 tool results reach the model whole (up to 30,000 characters each); before, every result was cut to 4,000 characters, so most of a research result never reached the model.
- iPhone build 47: under a reply that used the web, a Sources row shows the sites read, the time taken and about how many tokens it cost; tap it for every page with its link and the searches. A chat's Activity shows the same line for each research step.
- iPhone build 47: an HTML file HUB sends opens as a page (it showed raw code, or nothing above 400 KB), with a Full screen button. Self-contained pages may use their own embedded data and play narration; they still cannot reach the network.
- iPhone build 47: coming back to Home from a chat no longer shows "Connecting" and locks the panels for a moment; within three minutes of a good check the data refreshes in place. The right panel's Knowledge card shows a placeholder while loading and a Retry button if it could not load.

## 1.10.48

- iPhone build 46: a voice call starts without the call screen. The call bar appears at once with your words as you speak, and the chat opens as soon as the call connects; in a chat the call starts right there. During a call the call button still opens its controls.

From the research on multimodal second brains (items 1–3 of its adoption list):
- Knowledge reads the text in images (screenshots, photos of pages and signs) with the PC's own OCR, free and offline, once per image; Knowledge AI can then file and quote it like a PDF.
- Knowledge search follows saved links one step from its best hits, so a related note shows up even without shared words.
- A newer fact (a move, a new job, a changed preference) marks the older memory outdated instead of piling up beside it; the old note is kept and never edited. Vera sees each recalled memory's date and whether it is outdated.

## 1.10.47

- iPhone build 45: Coming up lists everything ahead on the agenda for the next three months (DevFest Ankara as well as birthdays and holidays), on Home's Your day card and the Your day page; a tap shows that day.

- Chats that once hit a subscription limit open again after HUB restarts. HUB had written its own waiting notes into those chats, which the core refused to read ("Connection interrupted", nothing could be sent). Three chats were affected, among them "Saksıda dut fidanı". Those notes are now skipped on read and no longer written.

## 1.10.46

- Knowledge AI writes its note as a short list: what the source is about, then "→ where: why" for each link, the shelf it used and each new note.
- When the Obsidian copy lagged behind, Knowledge AI's note was replaced by a technical error and the notes it picked from the conversation were never saved (19 of the last 20 organized passes). Both are kept now, and the lost ones are restored from the saved plans without a new model call.
- Knowledge AI knows whose library it keeps: a few lines on HUB, the assistant's name and the user's profile (about 120 tokens).

## 1.10.45

- Vera knows your coming week without looking it up: the next seven days of events, to-dos due and birthdays in the month ahead are in her context.
- Home's Your day card has a full calendar: a week or the whole month (one tap switches), swiped sideways into the weeks or months ahead, with dots for plans, warm marks for birthdays and holidays, and the chosen day's plans underneath with an Add button.
- Knowledge AI Activity is short: each entry shows the note, "→ what it was linked to · why", where it was filed and its tags; the technical notes moved under Details.
- Notifications: one screen everywhere (the old one from the Options menu is gone), its status updates live, it can turn notifications off, quick changes save in order, and the descriptions name Siri answers and awaited mail. An answer to a Siri question arrives as "Vera answered".

## 1.10.44

- Notes no longer duplicate while you type: an edit made while the previous one was still saving builds on it instead of becoming a copy.
- Your day shows the whole week, day by day; swipe left or right for the next or previous week, or open the month with its marked days.
- Events can repeat every year, month or week. Birthdays come back every year, and Vera saves them that way.
- Birthdays, anniversaries and Turkey's national holidays are marked on the calendar, with a "Coming up" list and a countdown.
- Finished and removed items can be deleted for good, one by one or all at once; an event's Delete button is no longer hidden.
- Home's Your day card is short: today, tomorrow, the next special day and your to-dos for soon.
- Vera writes the morning briefing herself: a few lines on the day and the stories she read, each with a sentence and a direct link to the publisher.
- Maps: Vera finds places and plans routes with a Google Maps link and a time estimate, and events can have a place that opens directions in Google Maps.
- In a chat, a swipe from the left edge goes back Home; on Home it opens the chat list.
- Home is calmer: no corner buttons (the chat list and tools slide in from the edges), the Knowledge button sits above the message box, and the graph's bottom bar is one slim line.
- During a voice call there is one bar: your words are written into it as you speak, and the chat's own message box steps aside.
- Siri understands what you mean: "Ask HUB" (or "Ask Vera", also in Turkish) asks or researches in a new chat and notifies you with the answer, saves a note, opens a chat in Smart, Fast or Unrestricted, or starts a call when you want to talk.
- Research has two depths: quick by default (a few sources, seconds) and deep only when you ask for thorough research, a comparison or a report.

## 1.10.43

- Voice calls connect about five seconds sooner: the PC no longer waits for a STUN server that times out before answering a call.

## 1.10.42

- Voice calls listen from the moment you tap: what you say while the call connects appears at once and is answered as soon as HUB is ready.
- Voice calls connect faster: the phone no longer waits for every network route, and HUB no longer re-reads its speech settings and model at each call.
- Voice calls on the loudspeaker no longer hear themselves: leftover echo can no longer open the microphone or get transcribed as you.
- When Vera offers a follow-up choice, the full answer with its sources comes first instead of after you answer.
- Vera's short notes while working follow your language.
- Web pages too deeply nested to convert (listing sites such as Patibul) are read as plain text instead of coming back empty.
- iPhone build 41: no sharing panel inside HUB; while sharing, the call bar's screen button stops it.

## 1.10.41

- Tapping a reminder notification opens that reminder in full, with the chat it was set in, instead of an empty agenda.
- When Vera suggests something you must do on a page (sign up, RSVP, book), she gives the steps and what happens next in the same reply.
- Vera can watch for an email you are waiting for; HUB notifies you when it arrives and the chat shows what you need from it.
- Knowledge looks at new notes every 20 minutes and links them to older ones, and runs its link pass every night instead of weekly.
- A single unverifiable observation no longer throws away a whole Knowledge learning pass.
- Voice typing listens from the moment you tap, so the first words are no longer lost.
- Stopping screen sharing also ends the call it started, and the microphone no longer stays in the Dynamic Island after HUB is closed.

## 1.10.40

- When a call started for screen or camera sharing ends before it connects, the chat now says why.
- The iPhone app sends short step notes about calls and screen sharing to HUB, so problems that happen only on the phone can be found and fixed.

## 1.10.39

- Continuing a chat after a subscription limit now actually works; before, HUB failed silently every time it tried.
- One "Continue after limit" setting in the chat menu instead of two, and a Continue now button when HUB could not continue by itself.
- Share iPhone screen is in the chat menu.

## 1.10.38

- Better technical 3D modeling: the assistant now has Blender and a CAD library on the PC, renders its models from every side with a scale grid, and lays them over your photos to check them.
- The assistant asks yes/no questions and offers with the choice bar instead of in text.

## 1.10.37

- "Your work" and the running/finished state of chats show again after a HUB restart. One chat that could not be read made the whole list fail.

## 1.10.36

- The assistant can ask with buttons: a question bar above the message box with tap-to-answer options (and Other). It asks this way before sending your files to an outside service.
- Photo to 3D model with Microsoft TRELLIS.2 on Hugging Face's free GPUs. Add a free Hugging Face read token in Settings → 3D models; the assistant looks at the result from four angles.
- Clearer assistant rules: Windows settings allowed with a report, HUB restarts only after you approve by notification, mail and messaging read-only, skills saved only when you agree, HUB changed in its repository instead of the installed copy.

## 1.10.35

- Research reads many websites at once (hub_web_research): up to 8 Google searches run together in HUB's browser, then up to 40 distinct pages are read in parallel, at most two per site, in about 30-50 seconds. Only the passages that answer the question come back, numbered for citation.
- Chat history on the phone loads a dozen of your prompts at a time from a compact page (12 prompts in about 150-300 KB instead of 3-6 MB for one or two), and busy chats open quickly with a shorter first window.
- When a chat runs on Fast (for example after the Claude limit), it keeps Vera's full set of tools instead of the voice call's short list, so scheduling, notes and web tools keep working. Desktop control is never used to work around a blocked tool.
- Chats continue by themselves after a Claude or Codex quota resets, unless you turn that off for a chat.
- The assistant can delete a Knowledge note when you ask (undoable in Knowledge); this was a live patch before.
- Safer self-restart: HUB is restarted from outside its own process tree, so it does not stay offline after restarting itself.
- A Claude Code turn that produces no output for 6 minutes ends with a clear error instead of showing "working" forever (one chat waited 16 hours for a reply that never came).## 1.10.34

- Library review splits crowded domains: a domain holding more than 12 notes directly lists all of them for the review, which opens subdomains by topic and moves the notes into them (a note the user filed by hand stays). A crowded domain also makes the daily review due.

## 1.10.33

- Your assistant has its own name, which you set on the phone (Settings → Assistant). It introduces itself with it in chats, voice and Telegram; HUB stays the name of the app and the PC system.
- Daily briefing for Home: headlines on the topics you follow, read from news feeds on the PC (no model tokens). You add, remove and reorder topics on the phone; the assistant can follow or drop a topic itself when your interests change (hub_briefing_topics), and marks those.
- Watching videos: a YouTube, Instagram, TikTok, X or Vimeo link, or a video you attach (MP4, MOV, WebM), is first watched as a whole: one or two contact sheets of the moments where the picture changes, labelled with their times, plus the words from the platform's captions or local speech recognition, shortened evenly. That is about 1-2k image tokens plus a small transcript for the whole video (up to three hours); the assistant looks closer at a time range only when it needs to.
## 1.10.32

- Library review: Knowledge AI looks at the whole library, not one chat at a time, and keeps it in order: a few broad main domains (up to 10), specific topics as subdomains, every note filed, domains renamed when what they hold changes. The local embedding model summarizes the library first (typical and newest notes per domain, groups of unfiled notes with their nearest domain), so a review reads about 4-5k tokens whatever the library's size. The first plan waits for the user's approval on the phone; later reviews apply directly and stay undoable in the domain history.
- Chats and the user's own notes (My Notes) are their own sections in Knowledge, apart from the knowledge domains.
- Automatic recall also offers the user's own notes that share words with the message (read-only).

## 1.10.31

- Notes: your own notes in HUB, apart from Knowledge. Each note is a Markdown file in Documents\HUB Notes, folders are folders, deleted notes stay in Recently Deleted for 30 days, and every change keeps the earlier version. The iPhone app reads and writes them (and works offline); an edit made on an older version is kept as a second note instead of overwriting.
- The assistant can find and read your notes (hub_notes_find, hub_note_read) and creates or changes one only when you ask (hub_note_write); its change can be undone from the note's history. Voice can use them too.

## 1.10.30

- When Smart's Claude subscription reaches its limit (for example the 5-hour window), the fast model answers the message instead of the chat showing an error, and says Smart is back at the reset time. Claude Code is not started again until then.

## 1.10.29

- Pictures HUB showed in a chat (web photos in its replies) appear in the Home graph as pictures linked to that chat, next to the files.

## 1.10.28

- Smart (Claude Code) no longer compacts the chat before nearly every reply. The CLI reports the sum of all model calls in a turn (about 700k tokens for a six-step turn on a 100k chat), which HUB read as a full context and compacted twice, about 60 s, before 13 of the last 33 Smart replies. Each step now reports its own call.
- Smart gets every tool call of one answer at once (three web pages fetched together instead of one per round trip).
- Every reply starts about 0.7 s sooner, with any model: the automatic note recall before each answer re-read and decoded all 34 MB of stored note vectors on every search (~0.75 s, past its own deadline, so its results were dropped). Vectors now stay in memory (a search takes ~0.1 s, recall ~0.4 s, same notes found), and the recall's three vault scans share one pass.
- Models through OpenRouter (GLM 5.3 Flash, Fable) go to the model's fastest hosts instead of the cheapest: GLM was writing about 22 tokens a second with ~2.8 s before the first word; its fastest hosts write 120-200 a second. This costs a little more per token (about $2-3 a month at current use).
- The chat list and Your work reuse the last listing until a chat changes, instead of listing every conversation (1.4 s) on each request.
- Smart shows a finished paragraph at once instead of holding its last words until the next tool call.
- Web guidance: a simple question is one search, then the best two or three pages read together, then the answer.
- A tool that fails four times in a row, or is called 40 times in one turn, stops with a message instead of looping; hub_research explains what it needs when called without a question.
- The Home knowledge graph lists pictures and files with the chats they came from.
- Closing a browser tab no longer holds a turn up (it finishes in the background after 5 s).

## 1.10.27

- hub_web_search: fast search without a browser (DuckDuckGo, then Bing); pages are read with web_fetch first. Camofox is used only when a fetch fails, a page needs clicking, or the user is watching the PC screen, and its window is visible only while they watch.
- Skill headers whose long values were folded onto several lines by the vault sync are read whole.

## 1.10.26

- Backend for the iPhone's live Your work: running items report the tool in use and when they started; /api/hub/screen-view serves the PC screen while the phone's live view is open; Camofox runs with a visible window so browsing shows on that screen.
- hub_send_file sends any file HUB made (up to 20 MB) to the phone through the chat's outputs; 3D models open in the phone's 3D viewer.
- Skill learning: HUB saves a skill by itself after a reusable multi-step task and the skill list says when to use each one. A 3D-modeling skill is included.
- Calls use the voice chosen in Speech settings; a voice stored on the voice model no longer overrides it.

## 1.10.25

- hub_find_chat: when you mention something discussed before, HUB finds that chat (titles and the chat archive) and offers a button back to it; voice can use it too.
- Research reads pages with a fast plain fetch first and uses the browser only for blocked or script-only pages (a browser read takes about 5 s, a fetch about 0.5 s).

## 1.10.24

- Schedule replaces Tasks, modelled on OpenClaw: reminders (your own words sent at a time, no AI run), jobs HUB runs at a time, and a heartbeat that checks a short list during your active hours and stays silent unless something needs you. HUB manages them with one tool, hub_schedule.
- One identity in every chat: no character roster, the iPhone app is "this app", one working folder, and tools that duplicate another (other web searches and browsers, extra delegation and scheduling routes, ask_user_question) are no longer offered in chat.
- Camofox is the main web search and falls back from Google to Bing and DuckDuckGo when an engine blocks. Research runs several searches and reads at once, retries a blocked page through a plain fetch and an archived copy, and follows a plan, read, find-gaps loop.
- Profile facts you state are added to USER.md automatically, dated and sourced; each can be undone on its own. Notes can be updated in place (hub_knowledge_update_note) instead of duplicated.
- Automatic recall searches with your latest message, not the start of the chat, so it stops pulling the same notes into every reply.
- HUB can ask you to share your screen or camera (hub_request_share); the chat shows a button that starts the call.
- Skills whose header was rewritten as YAML by another editor load again.
## 1.10.23

- Knowledge notes list the chats they were learned from, so the iPhone shows those chats' photos, screenshots and web pictures with the note.
- Your work on Home includes every chat used in the last day, not only ones that ran tools.

## 1.10.22

- Several Gmail accounts: search one or all of them; a draft names the account it should be sent from.
- A voice call in a chat switched to Unrestricted keeps the unrestricted model.
- Replies can show real photos as a swipeable strip and small SVG diagrams inline (iPhone build 22).
- Knowledge: a weekly pass looks for links between the least-connected notes; chat archives name their chat so the phone can show its photos and screenshots.

## 1.10.21

- One assistant, three models: Smart (chat), Fast (voice) and Unrestricted. A chat switches between them with one button; every mode keeps HUB's personality and memory.
- Helpers (hub_delegate) choose a model instead of a character; the unrestricted model only runs for a chat the user switched to it. The iPhone can read a helper's brief, steps and replies.
- Gmail, read-only: the Smart model can search and read mail over IMAP with an app password, leaving everything unread. HUB cannot send mail; hub_mail_draft shows a draft the user sends from their own mail app.

## 1.10.20

- Instagram reels can be watched again: when the only combined video is over 25 MB, HUB takes the small picture and sound tracks separately.
- Chats build visuals and small apps only when asked or when a chart or adjustable tool is really needed; plans and designs stay in text, and real photos are preferred over sketches.
- A chat can open a new chat with a starting brief (hub_new_chat) and create projects or move chats into and out of them (hub_projects), when the user asks.
## 1.10.19

- Chat screenshots carry their position in the conversation, so the iPhone app keeps each one between the messages around it after the reply finishes.

## 1.10.18

- Projects: group chats under a named project. Creating one only asks for a name; HUB makes its folder in Documents\HUB Projects on this PC.
- Each project has instructions and a shared note that every chat in it reads; the assistant keeps the note current with the new hub_project_note tool.
- Any existing chat can be added to, moved between or removed from projects; removing a project keeps its chats, folder and note.

## 1.10.17

- Knowledge learns the people in your life and what you do: new memory categories 'people' and 'life', on by default; small asides count.
- A Knowledge AI model call gives up after five minutes instead of freezing the queue.
- A chat with no activity for ten minutes no longer holds back Knowledge, Goals and Automations.

## 1.10.16

- Delegating to a character with an allowed-tools list works; lists naming conversation-scoped tools (Knowledge) no longer fail every delegation.
- hub_highlight_screen draws aim lines and routes (paths of 2-6 points: arrow, line or dashed) and target circles, besides boxes - enough to show a pool shot on a shared phone screen.

## 1.10.15

- Questions to the user are asked in the conversation: ask_user_question no longer waits on a prompt only HUB's desktop window shows, which hung chats on the phone, Telegram and voice.
- Automation tool errors say what to send (trigger kinds, epoch-millisecond times, the current revision); a new automation needs no exact revision.
- A duplicate Knowledge note title names the existing note's id.

## 1.10.14

- hub_capture_desktop works in any conversation turn the user started, whatever the wording; it no longer matches screenshot keywords. Background work still cannot capture.
- The assistant guidance says screenshots saved to files by other tools do not appear in the chat, so it uses hub_capture_desktop to show the screen.

## 1.10.13

- A screenshot taken during a reply now appears in the iPhone chat right away: a screenshot list asked for mid-turn waits briefly for a just-taken capture instead of answering without it.

## 1.10.12

- Desktop screenshots work on an idle PC: the Windows screen saver (which runs on its own desktop and blocks every capture) is closed first, as moving the mouse would. Voice calls can take a screenshot directly with hub_capture_desktop.
- Knowledge apps and Apps run pages are sent with no-transform, so a Cloudflare tunnel cannot rewrite them on the way to the phone.
- Claude Code subscription limits (5-hour and weekly) appear on the Usage page, from the rate-limit report of HUB's latest Claude Code run.

## 1.10.11

- Video calls: camera frames carry the phone's numbered marks. hub_view_screen can read just the marks as text, or zoom into a grid cell or mark (cropped on this PC from the full frame).
- hub_show_overlay pins arrows, circles, labels and numbered steps into the user's live camera view, anchored to real objects.
- Notifications carry real content, group per chat and offer Reply, Approve/Deny and Snooze buttons; hub_notify; per-kind preferences, quiet hours and a test notification.
- Agenda reminders before events and a morning brief.
- Apps page at /apps with hub_app_save/list/share/unshare/remove; sharing publishes to here.now with an expiry.
- Archived conversations can be restored.
- Claude Code as a model provider (Opus, Sonnet, Haiku) using HUB's tools.
- Craft standards for every assistant.
- Wake word: background results are announced with a 30 s reply window; only the waking sentence reaches Soniox; "that's all" returns to wake-word listening.

## 1.10.10

- Knowledge AI writes a plain librarian note per source.
- Daily domain review: rename, nest, merge and retire domains with a note; undoable.
- Desktop screenshot requests are understood in natural English and Turkish; refusals point to hub_desktop_look instead of looping.

## 1.10.9

- Computer use on the HUB PC: hub_desktop_look (screen, cursor, windows) and hub_desktop_act (click, type, keys, scroll, drag, focus).

## 1.10.8

- Voice calls can use hub_phone_context and hub_highlight_screen directly, so a voice character answers "where am I?" itself.
- Delegated helper agents get hub_phone_context as well.

## 1.10.7

- Assistants can read the iPhone's location, place, nearby places and battery with hub_phone_context when the HUB app shares them.
- During screen sharing, assistants can mark regions with hub_highlight_screen; the iPhone shows the marked screenshot as a notification.

## 1.10.6

- Knowledge AI keeps the verified links of a plan when one proposed link is misquoted, and says how many were left out.
- A Knowledge AI timeout or cut-off answer is retried once automatically.

## 1.10.5

- List a chat's generated files with their size and checksum for the native iPhone app, and download each one by itself.
- Voice typing for the native iPhone app: HUB issues a two-minute Soniox key so the phone can turn mixed English and Turkish speech into text without starting a voice call.

## 1.10.4

- Capture the primary Windows display for a direct screenshot request and show it in the same chat.
- Reject transparent or invalid screenshots and report Windows capture failures clearly.

## 1.10.3

- Repair phone composer control placement, Stop focus, and drawer navigation after Home.
- Recover from failed or blank iPhone pages and bound browser cancellation when a connection fails.
- Deliver requested screenshots in chat and report recorded tokens and available OpenRouter receipts.

## 1.10.2

- Add a read-only Knowledge AI activity log beside the sidebar Knowledge tile,
  with committed changes, sources, recorded timing and failure/retry explanations.
- Prepare the matching iPhone client's installed renderer and nonblocking local
  boot, preserving authenticated compatibility checks and HTTPS web recovery.
- Remove the WebKit form accessory through its public responder override;
  retain the normal keyboard/editor and verify actual simulator behavior.

## 1.10.1

- Repair the compact phone composer against actual input slot wrappers, keeping
  menu, voice and Send visible and preserving existing input handlers.
- Load the full Knowledge graph on demand; minify versioned UI factories and
  privately cache verified static assets without caching conversations or drafts.
- Remove the iPhone's extra Start voice confirmation after a deliberate Speak tap;
  preserve microphone permission, call ownership and main-frame navigation checks.

## 1.10.0

- Supply authenticated host endpoints for the iPhone companion's conversations,
  opt-in notifications and explicitly consented screen frames.
- Keep native audio and saved-call recovery separate from unprivileged remote
  PWA content; preserve existing web and Telegram workflows and user settings.
- Validate a real Apple-signed iPhone archive and App Store export. TestFlight
  delivery and physical-device acceptance remain distinct from build success.

## 1.9.2

- Add new voice conversations to normal Recents automatically, without a
  separate Save request, and retain their visibility after reopening the PWA.
- Verify foreground interruption against a bounded playback-audio reference
  before admitting speech; keep capture open and preserve buffered first sounds.
- Compact Knowledge navigation and controls, show domain labels at overview
  scale, and separate 2D domain groups from the original chat archive.

## 1.9.1

- Keep inline visuals at their intended height inside the chat layout.
- Bring the canvas into view when opening it or returning from full screen,
  preserving local inputs when using its navigation button.
- Refine automatic chat titles after a completed reply and a short pause, using
  the conversation topic while preserving manually named chats.
- Keep voice title fallbacks from replacing a refined topic title.

## 1.9.0

- Add an inline conversation canvas for interactive HTML apps, charts and diagrams,
  with full-screen expansion, reset, live updates and saved-chat recovery.
- Share inspectable canvas.md instructions with conversation characters, covering
  when and how to use visuals without changing personality or tool permissions.
- Remove game-specific controls from general HTML previews.

## 1.8.2

- Open saved HTML apps from Knowledge inside the PWA, preserving original
  downloads and adding phone game controls.
- Fix blank shared previews of JavaScript apps with an isolated renderer.

## 1.8.1

- Fall back to the permitted fetch reader after browser read failures and reject
  HTTP error pages as source evidence.
- Keep research scope and citation checks when saving from the Goals editor.
- Deliver completed research to a loaded conversation and its active voice
  result channel, with tools disabled for result-only replies.
- Render inline report links and emphasis without interpreting raw HTML.

## 1.8.0

- Add direct character selection beside attachments and in voice controls, with
  safe selection for the next reply when one is already running.
- Put bounded background research and saved reports under the composer **+**.
  Reuse configured researchers, Camofox/search tools and the Goals runtime;
  retain source passages and check citation references before completion.
- Remove the composer access-level button while preserving native permissions.
  See [Research](docs/research.md) for scope, limits and recovery.

## 1.7.2

- Switch the active speaker during a live voice call without reconnecting or
  losing context. The next reply uses the selected character's actual model,
  personality and tool policy; the PWA and Telegram call identity follows it.
- Keep worker targets consistent after a speaker change and retain existing
  workers' original permission snapshots. Use the current roster directly for
  character navigation instead of researching earlier routing conversations.

## 1.7.1

- PWA Home: larger interactive 2D Knowledge preview with compact statistics,
  simpler daily planner, working empty-field to-do creation, and protection
  against a delayed refresh hiding a newly saved item. Retired memory tools
  are distinguished from available tools. See [daily use](docs/daily-assistant.md).
- Match the model's advertised tools to the selected character's existing
  permissions, including voice delegation. Keep wide-PWA panel controls behind
  Settings so its Close button remains usable.

## 1.7.0
- PWA UI update: consistent written-answer typography, readable comparisons and
  code, with scoped table scrolling. See [written replies](docs/written-replies.md).
- Full-screen PWA apps with isolated HTML playback and optional touch game controls.
- Recover running work and recent replies after reopening the PWA; retain generated
  file originals, source conversations and Knowledge excerpts.
- Correct OpenRouter reasoning discovery and automatic output reservations; simplify
  model parameter editing with clear save and cancel behavior.
- Compact conversation, Settings and Knowledge navigation; remove Home overlap and
  preserve readable currency formatting. See [release notes](docs/releases/v1.7.0.md).

## 1.6.3

- Hold Soniox endpoints while local voice activity still indicates speech, and
  merge a continuing segment before sending one confirmed utterance to HUB.
- Use a short endpoint settling window and lower semantic endpoint sensitivity
  to protect sentence endings; keep unconfirmed words out of model requests.
- Cancel pending speech submissions on Background, mute, disconnect and hangup.
  Add numeric endpoint diagnostics without recording microphone audio.

## 1.6.2

- Clarify Knowledge AI's decision contract: relationships, reflections and
  sourced memories require an organization decision, while archive-only and
  skipped records have no mutations. Keep evidence validation unchanged.

## 1.6.1

- Fix the model-catalogue middleware returning a promise instead of a token
  stream, which stopped inference before requests reached the provider.
- Requeue credit-waiting Knowledge jobs when its selected model route changes,
  while retaining unrelated validation failures and existing spending limits.
- Keep historical quota errors from reopened chats out of current provider health.

## 1.6.0

- Add the Home Knowledge overview, personal agenda and near/later to-dos, with
  sidebar access, recoverable removal and conversation-specific agent steps.
- Discover the complete Unlid model catalogue with truthful capabilities and
  independent cached refresh; preserve current character selections.
- Carry chat uploads into Knowledge curation and retain attributed document
  quotations, source reasons and precise evidence alongside original files.
- Fix spreadsheet shared-string previews and long-upload evidence boundaries.
- Allow foreground voice interruption with playback echo filtering and less
  aggressive Soniox endpoint timing; preserve local background wake behavior.

## 1.5.0

- Add Unlid account credit and spending trackers and Soniox project cost,
  request and audio-duration trackers in Settings → HUB → Usage.
- Preserve visible balances during partial provider failures, distinguish
  unavailable readings from zero usage, and retain precision for small charges.
- Explain usage scope, UTC speech periods and the Soniox billing link.

## 1.4.0

- Add Soniox streaming recognition setup in global Speech settings, with host
  credential storage and multilingual recognition choices.
- Close the paid stream in Background and on hangup. Use a bounded
  local wake listener, preserve same-breath requests and discard ambient text.
- Keep local voice synthesis and saved model/character choices. Provide a retry
  path for speech connection and balance errors. Physical Soniox acceptance is
  pending the user's key; this is a local candidate.

## 1.3.3

- Keep character references independent of editable display names: expose roles
  and stable IDs to the assistant for handoffs and background delegation.
- Use Vera and B4D (pronounced Bad) for the initial voice and custom specialist
  characters. Keep existing saved character choices and historical chats intact.
- Remove fixed character names from camera, instruction and attachment guidance.
  Use Vera as the initial wake phrase; saved wake phrases remain editable.

## 1.3.2

- Fix the Background / Resume button's missing host route. Listening changes now
  reach the existing call through the authenticated PWA endpoint, including
  Telegram calls controlled from the PWA, without reconnecting the call.
- Cover plugin route registration as well as call ownership and runtime dispatch.

## 1.3.1

- Keep local speech at the native 48 kHz call output rate. Avoid a second
  streaming conversion that could discard word endings between generated clauses.
- Preserve streamed text when the sentence tokenizer's data is unavailable or
  denied by Windows path redirection; use bounded word cuts without weakening
  the tokenizer's filesystem protection.
- Preserve existing speech models, voices, quality settings and 16 kHz recognition.
  Synthetic audio/transport checks do not replace physical phone acceptance.

## 1.3.0

- Add Background / Resume for open voice calls, configurable automatic idle and
  local wake-phrase checks. Keep surrounding speech in a bounded optional recent
  context instead of sending every utterance to the model.
- Keep background words out of live user transcripts and personal-fact evidence;
  preserve the call, warm speech models and queued task results while waiting.
- Extract selected useful user quotations into separate source-linked Knowledge
  notes without rewriting original chats or existing notes. Reuse the current
  curator request and budget, with review, deduplication, retry and note undo.
- Keep withdrawn import-derived notes out of recall while preserving their bytes.
  See docs/background-listening.md for operation and physical-device limits.

## 1.2.2

- Speak Mira's reply to a native agent's relayed result, including results sent
  before the worker finishes. A later completion notice in the same turn keeps
  the answer already collected instead of replacing it with a closing remark.
- Preserve the separate foreground voice response and cursor-based result
  channel, without repeating work or speaking over a human turn.

## 1.2.1

- Fix the voice character allow-list blocking the internal native dispatch of an
  authorized HUB task, including actual shared photo delivery. Keep other tool
  permissions and durable child restrictions in force.
- Add explicit English/Turkish recognition for complete short and long turns,
  and carry each final utterance's language into automatic spoken replies.
  Keep uncertain speech from becoming a permanent language preference.
- Make spoken responses more direct, without repeated introductions, language
  announcements or emoji.
- Expand the phone camera preview and add photo review, retake and explicit
  send. Preserve the whole frame at up to a 2,048-pixel edge and keep retries
  on the same request while the microphone stays connected.

## 1.2.0

- Attach photos and files from the PWA Home or chat composer. Keep native image
  previews and removable file chips, retain drafts after failed sends, and save
  originals with their conversation in the vault.
- Open a camera preview during a Mira voice conversation, switch cameras and
  share a still photo with a shutter press and an optional instruction. Queue
  the request without restarting audio; HUB receives the actual image through
  native background delegation. The PWA can also accompany a Telegram call.
- Check model vision support before sharing, keep retries on the same receipt,
  and release camera video independently of the voice microphone.

## 1.1.0

- Group character tool permissions into memory reading, note saving, skills and
  other tools. Retire redundant legacy MCP memory tools in the second-brain profile.
- Open Knowledge in 2D and remove the floating color and memory-scope legend.
- Add a read-only Full prompt tab with the complete last conversational model
  request, including shared instructions, history, tools and model options.
- Name new voice logs from their conversation topics while preserving manual names.

## 1.0.0

HUB's first numbered product release establishes the current Windows host,
mobile PWA and Telegram assistant as the 1.0 baseline. Existing profiles,
conversations, Knowledge sources, characters and settings are retained.

- Publish a Windows x64 installer and SHA-256 checksums with reviewed release notes.
- Align all first-party packages and the installed runtime/PWA to 1.0.0.
- Retain the connected Knowledge vault, separate original-chat archive, managed
  `memory.md`, portable Skills, character delegation, unified Tasks and tool inventory.
- Keep the compact Home/chat interface, multilingual local speech options,
  browser/media tools, live visuals and native context compaction from 0.4.54.
- Preserve Goal output evidence when Windows uses a short-name or junction path,
  while keeping private files and recorded artifact versions protected.
- Establish a release standard centered on complete user workflows, clear controls,
  failure recovery, data preservation and evidence from the supported interfaces.

See [v1.0.0 release notes](docs/releases/v1.0.0.md) for setup, upgrade instructions
and known boundaries. A version milestone does not imply untested platform or
physical-device support.

## 0.4.54

- Add a refreshed, context-injected `memory.md` domain map and a portable Skills library with character discovery, versioned edits and interrupted-save recovery.
- Combine Home writing and speaking in a bottom bar; group chat activity, fit narrow-screen statistics and simplify Knowledge, task, model and Settings controls.
- Show registered tools, character policy and browser readiness in Settings → Tools. Add grounded browser clicks, form filling, keys and native screenshot evidence.
- Inspect bounded video attachments and supported public media links using actual frames and local audio; report blocked acquisition and unsupported model inputs honestly.
- Improve personal-assistant compaction checkpoints and prevent cancelled automatic compaction from committing late summaries.
- Refresh the project page with current PWA screenshots, multilingual wording and clear maintainer credit.

## 0.4.50

- Separate original chats into a Chat archive cloud and searchable list on the same Knowledge screen, outside brain domains and suggested groups.
- Connect saved information to its original conversation using visible source links, including retained legacy receipts; preserve original text, archive history and recall.
- Distinguish archive connections in 2D and 3D and keep the full-screen reader visible when its launching panel changes at a responsive breakpoint.

## 0.4.49

- Centralize speech engines, language detection and quality in Settings; keep character voice choices and cached auditions separate while preserving existing selections and active calls.
- Combine Goals and automations in one Tasks window, with common filters, status and pause/resume controls plus the existing detailed editors.
- Focus PWA settings on HUB, add a functional model catalogue entry and show provider capabilities, defaults and exact adapter reasoning levels with editable output and supported temperature controls.
- Color unassigned records individually, show suggested communities alongside confirmed domains and explain the graph legend and shared workspace memory scope.

- Fix the Knowledge 2D view packing sparse sources into a narrow vertical strip. Use stable domain positions, fit after the canvas becomes visible, show separate 2D controls and provide a view-only reset for old saved arrangements.

## 0.4.48

- Organize original Knowledge sources into configurable main domains and subdomains, with multiple memberships, reviewed lifecycle changes and compatible undo.
- Show filled 3D domain clouds, distance-sensitive labels, counted display budgets and paged sourced connections without limiting stored node degree.
- Add multilingual cited recall, source coverage and context estimates, responsive local indexing, explained graph paths and local group suggestions adapted in part from Graphify.
- Keep exact history exports in a private quarantine; preview messages, admit selected pilots and withdraw batches while preserving originals, shared files and later edits.
- Add verified complete dataset backups and separate-copy restore with saved background work held for review.

## 0.4.42

- Retain observed file and tool receipts when a goal is paused or a round fails, so resumed work can use completed actions without repeating them.
- Keep paused goals visible in the default list, show counts and selected states on filters, and hide inactive next-work times.

## 0.4.41

- Fix desktop/PWA startup by reusing the base profile's native Goal service instead of registering it twice.
- Disable the base automatic goal driver so background goal rounds follow HUB's saved limits and admission policy.

## 0.4.40

- Add Goals to the mobile/desktop right panel: six-tab editing, character routes, approaches, named helpers, independent verification, resources, limits and evidence-backed completion.
- Support immediate, timed, calendar, watch and event starts, with continuing outcomes or separate recurring results; automations can wake an active linked goal.
- Resume native goal sessions across rounds and owner changes, preserve checkpoints and plan/history, require exact-operation approval, and inspect uncertain restart writes.
- Share background admission and quota between Goals, Automations and Knowledge AI; keep goal working context out of automatic personal Knowledge capture.
- Add checked output downloads and approved original-archive import previews without rewriting original conversations.

## 0.4.39

- Declare the Knowledge plugin's character-service dependency so the full desktop/PWA host boots correctly with the new shared quota and profile reflection features.
- Cover Knowledge startup through the actual Cordis plugin loader without paid model calls.

## 0.4.38

- Preserve original conversations, including failed/partial chats, as a single protected record independent of model credits; retain imported branch/media metadata.
- Replace automatic note rewriting with sourced relationships, separate reflection and reviewed profile additions; project real Obsidian properties without modifying conversation bodies.
- Add durable HUB-wide automations in the PWA right panel, with time/calendar/watch/event triggers, limits, permissions, run history and pause/recovery controls.
- Share provider quota waiting across background queues and distinguish native failure from successful completion.


## 0.4.26 — source publication baseline

This source snapshot consolidates the locally developed HUB capabilities and
publication housekeeping. It does not imply that every platform has a released
installer or a completed physical-device acceptance test.

- Character routes, model catalogs and native delegation; task completion
  delivery to voice and bounded per-step output for configured workers.
- Telegram paired text with edited replies and an optional incoming-only
  user-account call bridge.
- Local speech engines, English/Turkish profiles, prepared voice samples,
  live transcript and playback/echo-tail protection.
- AI-managed Markdown/Obsidian-compatible knowledge, related-note links,
  explicit archive import, media/source records and topic-cloud views.
- Dark glass/gradient-mesh PWA, a simpler live voice card and native
  conversation/Home navigation.
- Synchronized package versions and network identifiers; portable QA paths,
  explicit shared IPC contracts and a complete source test catalog.
- Windows-aware filesystem fixtures, less brittle source-text test debt,
  ignored private/cache artifacts and removal of unused upstream screenshots.
- New README, contributor/security guidance, setup/feature documentation,
  source links and retained upstream license notices.

Earlier upstream and HUB development remains available in Git history.
