// Builds the "HUB architecture" app from the source as it is now: the parts of
// HUB, what each file is for (in the words of its own first comment), what it
// holds, what it uses, and a tour. Nothing is guessed and no model is asked, so
// it can run with every release.
//
//   node scripts/architecture-map.mjs <the new html>

import { execFileSync } from "node:child_process";
import { readFileSync, writeFileSync } from "node:fs";
import { basename, dirname, join, posix } from "node:path";
import { fileURLToPath } from "node:url";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const git = (...args) => execFileSync("git", args, { cwd: ROOT, encoding: "utf8", maxBuffer: 64e6 }).trim();
const SKIP = /(^|\/)(node_modules|public|resources|patches|third-party-notices|research_notes|probes|vendor)\/|(^|\/)assets\/|lock\.yaml$|\.(png|jpe?g|webp|svg|ico|icns|pdf|woff2?|ttf|mp4|wav|mp3|zip|tgz|onnx|bin)$|(^|\/)\.env/;
const LANGUAGE = { ts: "typescript", tsx: "typescript", mts: "typescript", js: "javascript", mjs: "javascript", cjs: "javascript", swift: "swift", py: "python", ps1: "powershell", cs: "csharp", md: "markdown", json: "json", yml: "yaml", yaml: "yaml", css: "css", html: "html", plist: "xml", pbxproj: "xcode", entitlements: "xml", rb: "ruby", sh: "shell" };

/** The parts of HUB as its user knows them. The first match decides. */
const PARTS = [
  ["tests", "Checks", "Automatic checks. They try HUB's parts with made-up data before a new version goes out.", /(^|\/)(tests?|Tests|HubWorkspaceUITests)\//],
  ["building", "Building and releasing", "How the PC program and the iPhone app are made, checked and sent out, and the written guides.", /^(\.github|scripts|config|docs|mobile\/scripts)\/|^[^/]+$|Fixture|Sample\.swift$|(^|\/)(package|tsconfig[^/]*)\.json$|\.(pbxproj|plist|entitlements|md)$|^mobile\/[^/]+$|Package\.swift$/],
  ["web", "The older web page", "HUB in a browser, from before the iPhone app. It still works, but new things are made for the iPhone.", /^packages\/harness-overlay\/src\/client\/|^desktop\/renderer\/|\/pwa/],
  ["camera", "Live camera", "The camera in a call: what the assistant sees, and what it draws on things that stay or move.", /HubCamera|HubObjectFollower|HubLabelPlacer|voice-screen/],
  ["pc", "Your PC from the phone", "The PC's live screen, controlling it by touch, its files and clipboard, and the assistant's own hands on the PC.", /HubLive(Screen|Control|Click|Clipboard|Float|Call)|HubScreen(Control|Frames|Live)|HubPC|HubFloatingWork|HubComputerWords|HubSteps|pc-files|desktop-(control|helper|lock|safety)|admin-hands|permission-screens|live-(picture|screen)|file-answers|small-pictures|terminal\.ts/],
  ["voice", "Calls and voice", "Talking with the assistant: hearing you, answering, speaking, and the call on the Lock Screen.", /voice|Voice|speech|Speech|soniox|Soniox|Dictation|HubRTVI|HubAssistantCoordinator|HubScreen(Capture|Share|Highlighter)|siri|Siri|packages\/harness-overlay\/voice\//],
  ["memory", "Memory and Brain", "What the assistant remembers about you, where it is from, and the Brain tab that shows it.", /knowledge|Knowledge|memory|Memory|Brain|profile-core|picture-descriptions|bilingual/],
  ["data", "Notes, files, apps and 3D", "The Data tab: your notes, the files HUB keeps, small apps and 3D models.", /Note|notes-|HubData|SavedFile|HubFile|saved-files|\/apps|HubBuild|HubGLB|build(s|ing)?[-.]|builds|modeling|image-to-3d|HubSharedFiles|ShareInbox|canvas-guide|craft-guide/],
  ["day", "Home, plans and markets", "The Home page with its tiles, calendar, to-dos, reminders, timed work, birthdays and prices.", /Home|Tile|tiles|lanner|genda|Schedule|schedule|automation|Routine|Market|markets|check-in|Widget|QuickAction|UsageMeters|Usage|usage|PhoneContext|phone-context|PhoneSense/],
  ["work", "Projects, research and longer work", "Projects with their chats, goals, web research, and helpers that work in the background.", /roject|goal|Goal|research|Research|helper-(retry|routing|work)|HubHelper|result-cards|HubResultCard|web-research|live-work|bookmarks|Channel|channels|HubPlan|LibraryPlan|task-turn|background-admission/],
  ["assistant", "The assistant itself", "Its instructions, its three modes, the models it may use, and the tools it can reach: mail, maps, web, files.", /character|instruction|mode|Mode|compact-prompt|provider|openrouter|unlid|tool|Tool|mail|maps|media-inspection|agent-|claude-code|harness-overlay\/src\/index\.ts$|camofox|browser|operation-failure|quota/],
  ["chat", "Chats", "Writing with the assistant: the chat page, its message bar, pictures and files, history and threads.", /Chat|chat|Conversation|conversation|Thread|threads|Markdown|Attachment|upload|Trajectory|HubAnswerLayout|SentFiles|presentation|screenshot-delivery|HubDayGroup|HubAddMenu|HubAssistantDrawer|HubSearchMatch/],
  ["phone", "The iPhone app's frame", "How the app starts, connects to your PC, looks, moves and tells you about news.", /^mobile\//],
  ["pcprogram", "The program on the PC", "What runs on the PC: it starts HUB, keeps it running and safe, backs it up, and answers the phone.", /./]
];

const SHORT = { building: "Building", tests: "Checks", web: "Web page", camera: "Camera", pc: "PC screen", voice: "Calls", memory: "Brain", data: "Data", day: "Home", work: "Projects", assistant: "Assistant", chat: "Chats", phone: "iPhone app", pcprogram: "PC program" };

/** Read in this order, from the phone in your hand to the PC behind it. */
const TOUR = [
  ["Your phone and your PC", "HUB has two halves. The iPhone app is what you see. A program on your mini PC does the work and keeps your data. The phone reaches it over the internet, through a door only you can open.", ["mobile/ios/App/App/HubConnectionViewController.swift", "mobile/native/Sources/HubNative/HubServer.swift", "mobile/native/Sources/HubNative/HubConversationAPI.swift", "packages/harness-overlay/src/index.ts"]],
  ["Home", "The first page: tiles, your day, prices, and the assistant's button at the bottom. Tiles come from the PC, and the last ones stay on the phone so the page is there at once.", ["mobile/ios/App/App/HubHomeView.swift", "mobile/ios/App/App/HubTabBar.swift", "mobile/ios/App/App/HubHomeTilesModel.swift", "packages/harness-overlay/src/host/home-tiles.ts"]],
  ["A chat message", "You write in the chat page. The PC gives your message, the assistant's instructions and what it remembers to the model, and the answer comes back word by word.", ["mobile/ios/App/App/HubLiveChatView.swift", "packages/harness-overlay/src/characters.ts", "packages/harness-overlay/src/host/compact-prompt.ts", "packages/harness-overlay/src/host/uploads.ts"]],
  ["Who the assistant is", "One assistant with three modes: Smart, Fast and Unrestricted. Its character and your own rules are short texts on the PC. Each mode has its own model.", ["packages/harness-overlay/src/host/instruction-files.ts", "packages/harness-overlay/src/host/modes.ts", "mobile/ios/App/App/HubModesView.swift", "packages/harness-overlay/src/host/tool-catalog.ts"]],
  ["A call", "Your voice goes to the PC, becomes text, the assistant answers, and the answer is spoken. Numbers are turned into words first. Longer work goes to a helper, so the call never waits.", ["mobile/ios/App/App/HubNativeVoice.swift", "packages/harness-overlay/src/host/voice-session.ts", "packages/harness-overlay/voice/voice_pipeline.py", "packages/harness-overlay/voice/spoken_numbers.py", "packages/harness-overlay/src/host/voice-tasks.ts"]],
  ["The live camera", "In a call you can show what is in front of you. The assistant marks things, writes on them and draws paths. The marks stay on the thing, also when it moves.", ["mobile/ios/App/App/HubCameraVision.swift", "mobile/ios/App/App/HubCameraPins.swift", "mobile/native/Sources/HubNative/HubObjectFollower.swift", "packages/harness-overlay/src/host/voice-screen-tool.ts"]],
  ["Your PC in your hand", "The PC's screen, live. You can take control by touch, or talk to the assistant and watch it work. It uses the mouse and keyboard like you do.", ["mobile/ios/App/App/HubLiveControlView.swift", "mobile/ios/App/App/HubLiveScreenCanvas.swift", "packages/harness-overlay/src/host/live-screen.ts", "packages/harness-overlay/src/host/desktop-control.ts"]],
  ["What it remembers", "After a chat, a small model keeps what is worth keeping, with a link to where you said it. The Brain tab shows it as a map you can search and walk through.", ["packages/harness-overlay/src/host/knowledge.ts", "packages/harness-overlay/src/host/knowledge-curator.ts", "packages/harness-overlay/src/host/knowledge-recall.ts", "mobile/ios/App/App/HubBrainExplorer.swift"]],
  ["Notes and files", "Notes are yours: plain files on the PC that the assistant only reads. Files keeps everything sent or made in a chat, with search inside them and thirty days to change your mind.", ["packages/harness-overlay/src/host/notes-store.ts", "mobile/ios/App/App/HubNoteEditor.swift", "packages/harness-overlay/src/host/saved-files.ts", "mobile/ios/App/App/HubSavedFilesView.swift"]],
  ["Plans and timed work", "To-dos and appointments are only a list. Timed work is different: at its time the assistant really does something, like a morning message.", ["packages/harness-overlay/src/host/planner.ts", "packages/harness-overlay/src/host/schedule.ts", "packages/harness-overlay/src/host/automations.ts", "mobile/ios/App/App/HubScheduleView.swift"]],
  ["Projects and research", "A project holds its chats, files and rules together. Research reads many pages, checks what it found, and can be watched while it runs.", ["packages/harness-overlay/src/host/projects.ts", "mobile/ios/App/App/HubProjectPage.swift", "packages/harness-overlay/src/host/research.ts", "mobile/ios/App/App/HubResearchWatchView.swift"]],
  ["Safe copies", "Every day HUB makes a copy of your data on the PC. If you turn it on, a locked copy also goes to your iCloud. Only your code opens it.", ["packages/harness-overlay/src/host/hub-backup.ts", "packages/harness-overlay/src/host/hub-backup-away.ts", "mobile/ios/App/App/HubBackupView.swift"]]
];

const sentence = text => text.replace(/\s+/g, " ").trim().slice(0, 600);
const words = name => name.replace(/^\./, "").replace(/(?<=.)\.[^.]+$/, "").replace(/^Hub(?=[A-Z])/, "").replace(/[+_\-.]+/g, " ").replace(/([a-z0-9])([A-Z])/g, "$1 $2").toLowerCase().trim();

/** The comment that ends on the line before `line`. */
function commentAbove(lines, line, language) {
  const found = [];
  if (language === "python" || language === "powershell") { for (let at = line - 1; at >= 0 && /^\s*#(?!!)/.test(lines[at]); at--) found.unshift(lines[at].replace(/^\s*#+\s?/, "")); return sentence(found.join(" ")); }
  let at = line - 1;
  while (at >= 0 && /^\s*@\w+(\(.*\))?\s*$/.test(lines[at])) at--;
  if (/\*\/\s*$/.test(lines[at] ?? "")) { for (; at >= 0; at--) { found.unshift(lines[at].replace(/^\s*\/?\*+\/?\s?|\*\/\s*$/g, "").replace(/^\s*\/\*+\s?/, "")); if (/\/\*/.test(lines[at])) break; } }
  else for (; at >= 0 && /^\s*\/\/[/!]?/.test(lines[at]); at--) found.unshift(lines[at].replace(/^\s*\/\/[/!]?\s?/, ""));
  return sentence(found.join(" ").replace(/`/g, ""));
}

function headComment(lines, language) {
  if (language === "markdown") return sentence(lines.filter(line => line.trim() && !/^(#|<!--|---|\||!\[|```)/.test(line.trim())).slice(0, 3).join(" ").replace(/[*_`]|\[([^\]]*)\]\([^)]*\)/g, "$1"));
  const text = lines.slice(0, 60).join("\n");
  if (language === "python") { const doc = /^(?:\s*#[^\n]*\n)*\s*(?:"""|''')([\s\S]*?)(?:"""|''')/.exec(text); if (doc) return sentence(doc[1].split(/\n\s*\n/)[0]); }
  if (["python", "powershell", "yaml"].includes(language)) { const head = /^(?:#!.*\n)?((?:\s*#[^\n]*\n)+)/.exec(text + "\n"); return head ? sentence(head[1].replace(/^\s*#+\s?/gm, "")) : ""; }
  if (["typescript", "javascript", "swift", "csharp"].includes(language)) { const head = /^(?:#!.*\n)?\s*(\/\*[\s\S]*?\*\/|(?:\s*\/\/[^\n]*\n)+)/.exec(text + "\n"); return head ? sentence(head[1].replace(/^\s*(\/\*+|\*+\/|\*|\/\/+)\s?|\*\/\s*$/gm, "")) : ""; }
  return "";
}

const DECLARED = {
  swift: [/^(?:@\w+(?:\([^)]*\))?\s+)*(?:public |private |fileprivate |internal |final |indirect |nonisolated )*(struct|class|enum|actor|protocol)\s+(\w+)/, /^(?: {4})?(?:@\w+(?:\([^)]*\))?\s+)*(?:public |internal |static |override |nonisolated |mutating |final )*(func)\s+(\w+)/],
  typescript: [/^export\s+(?:default\s+)?(?:abstract\s+)?(class|interface|type|enum)\s+(\w+)/, /^export\s+(?:async\s+)?(function|const)\s*\*?\s+(\w+)/],
  javascript: [/^(?:export\s+)?(class)\s+(\w+)/, /^(?:export\s+)?(?:async\s+)?(function)\s+(\w+)/],
  python: [/^(class)\s+(\w+)/, /^(?:async\s+)?(def)\s+([a-z]\w+)/],
  csharp: [/^\s*(?:public |internal |static |sealed )*(class|struct)\s+(\w+)/]
};

/** Types and functions other files can use, each with its own comment. */
function declared(lines, language) {
  const found = [], [types, functions] = DECLARED[language] ?? [];
  lines.forEach((line, at) => {
    const type = types?.exec(line), run = !type && functions?.exec(line), match = type || run;
    if (!match || found.some(other => other.name === match[2] && other.type === (type ? "class" : "function"))) return;
    let end = at; const indent = /^\s*/.exec(line)[0].length;
    if (language === "python") { while (end + 1 < lines.length && (!lines[end + 1].trim() || /^\s*/.exec(lines[end + 1])[0].length > indent)) end++; }
    else if (/\{\s*$/.test(line)) { while (end + 1 < lines.length && !(lines[end].startsWith(" ".repeat(indent) + "}") && end > at)) end++; }
    found.push({ type: type ? "class" : "function", name: match[2], from: at + 1, to: end + 1, about: commentAbove(lines, at, language) });
  });
  return found.slice(0, 40);
}

function read() {
  const paths = git("ls-files").split("\n").filter(path => !SKIP.test(path)), files = new Map();
  for (const path of paths) {
    let text; try { text = readFileSync(join(ROOT, path), "utf8"); } catch { continue; }
    if (text.includes("\u0000")) continue;
    const lines = text.split(/\r?\n/), language = LANGUAGE[path.split(".").pop().toLowerCase()] ?? "text";
    files.set(path, { path, text, lines, language, part: PARTS.find(part => part[3].test(path))[0], holds: declared(lines, language) });
  }
  return files;
}

function about(file) {
  const head = headComment(file.lines, file.language), first = file.holds.find(item => item.about && item.type === "class") ?? file.holds.find(item => item.about);
  // The licence of a borrowed file says nothing about what it does.
  if (head && !/^<reference|^eslint|^@ts-/.test(head) && !/licen[cs]e|copyright/i.test(head.slice(0, 200))) return head;
  if (first) return first.about;
  const name = words(basename(file.path)), holds = file.holds.slice(0, 5).map(item => item.name).join(", ");
  if (file.part === "tests") return `Checks for ${name.replace(/ tests?$/, "")}.`;
  return sentence(`${name[0]?.toUpperCase() ?? ""}${name.slice(1)}${holds ? `. It holds ${holds}.` : "."}`);
}

function links(files) {
  const found = new Map(), add = (from, to) => { if (from !== to && files.has(to)) found.set(from + "\n" + to, [from, to]); };
  const resolve = (from, name) => {
    const base = posix.normalize(posix.join(posix.dirname(from), name));
    return [base, base + ".ts", base + ".tsx", base + ".mjs", base + ".mts", base + "/index.ts", base.replace(/\.js$/, ".ts")].find(path => files.has(path));
  };
  // Swift files of one app see each other without saying so: a name used is a link.
  const owner = new Map();
  for (const file of files.values()) if (file.language === "swift") for (const item of file.holds) if (item.type === "class" && item.name.length > 5) owner.set(item.name, file.path);
  for (const file of files.values()) {
    if (["typescript", "javascript"].includes(file.language)) for (const [, name] of file.text.matchAll(/(?:from|import|import\()\s*["'](\.{1,2}\/[^"']+)["']/g)) { const to = resolve(file.path, name); if (to) add(file.path, to); }
    if (file.language === "python") for (const [, name] of file.text.matchAll(/^\s*(?:from|import)\s+\.?(\w+)/gm)) add(file.path, posix.join(posix.dirname(file.path), name + ".py"));
    if (file.language === "swift") for (const name of new Set(file.text.replace(/\/\/.*$/gm, "").match(/\b[A-Z]\w{5,}\b/g) ?? [])) if (owner.has(name)) add(file.path, owner.get(name));
  }
  // The phone and the PC meet at an address.
  const serves = new Map();
  for (const file of files.values()) if (/^(packages|desktop)\/.*\.ts$/.test(file.path)) {
    for (const [, address] of file.text.matchAll(/(?:path:\s*|_PATH\s*=\s*)"\/(api\/hub\/[\w/-]+)"/g)) serves.set(address, file.path);
    // One handler for a list of addresses: ["open","close"].map(action => … path: "/api/hub/voice/" + action
    for (const [, list, quoted, ticked] of file.text.matchAll(/\[((?:\s*"[\w-]+",?)+)\]\.map\(action\s*=>[^\n]*?path:\s*(?:"\/(api\/hub\/[\w/-]*)"\s*\+|`\/(api\/hub\/[\w/-]*)\$)/g)) for (const [, name] of list.matchAll(/"([\w-]+)"/g)) serves.set((quoted ?? ticked) + name, file.path);
  }
  const calls = [];
  for (const file of files.values()) if (/^mobile\/native\/Sources\//.test(file.path)) for (const address of new Set(file.text.match(/api\/hub\/[\w/-]+/g) ?? [])) {
    const to = serves.get(address) ?? [...serves].filter(([path]) => address.startsWith(path + "/")).sort((a, b) => b[0].length - a[0].length)[0]?.[1];
    if (to) calls.push([file.path, to, "/" + address]);
  }
  return { uses: [...found.values()], calls };
}

/** The title a person would give a file: its name in words. */
const title = path => { const name = words(basename(path)); return name === "index" ? words(basename(dirname(path))).replace(/^src$/, "hub on the pc") : name; };
const upper = text => text && text[0].toUpperCase() + text.slice(1).replace(/\b(pc|ui|api|pwa|ocr|glb|ics|tts|stt|im|hub)\b/g, word => word.toUpperCase());

export function architecture(version) {
  const files = read(), { uses, calls } = links(files), at = new Map([...files.keys()].map((path, index) => [path, index])), between = new Map(), missing = [];
  for (const [from, to] of [...uses, ...calls]) {
    const pair = [files.get(from).part, files.get(to).part].sort(); if (pair[0] === pair[1] || pair.includes("tests")) continue;
    between.set(pair.join(), (between.get(pair.join()) ?? 0) + 1);
  }
  const tour = TOUR.map(([name, about, paths]) => { for (const path of paths) if (!files.has(path)) missing.push(path); return { title: name, about, files: paths.map(path => at.get(path)) }; });
  if (missing.length) throw Error("The tour names files that are gone: " + missing.join(", "));
  return {
    version, at: new Date().toISOString(),
    parts: PARTS.map(([id, name, text]) => ({ id, name, short: SHORT[id] ?? name, about: text, count: [...files.values()].filter(file => file.part === id).length })).reverse(),
    between: [...between].map(([pair, count]) => [...pair.split(","), count]), tour,
    files: [...files.values()].map(file => ({ path: file.path, name: upper(title(file.path)), part: file.part, about: about(file), lines: file.lines.length, holds: file.part === "tests" ? [] : file.holds.map(item => [upper(words(item.name)), item.about.slice(0, 300)]) })),
    uses: uses.map(([from, to]) => [at.get(from), at.get(to)]), calls: calls.map(([from, to, address]) => [at.get(from), at.get(to), address])
  };
}

/** One page with its data inside: it needs no server and asks nobody. */
export function architecturePage(data) {
  const page = readFileSync(join(ROOT, "scripts/architecture-map.html"), "utf8");
  return page.replace("/*DATA*/", () => JSON.stringify(data).replace(/</g, "\\u003c"));
}

if (process.argv[1] && basename(process.argv[1]) === "architecture-map.mjs") {
  const to = process.argv[2]; if (!to) { console.error("Usage: node scripts/architecture-map.mjs <the new html>"); process.exit(2); }
  const data = architecture(JSON.parse(readFileSync(join(ROOT, "package.json"), "utf8")).version); writeFileSync(to, architecturePage(data));
  console.log(`HUB ${data.version}: ${data.files.length} files, ${data.uses.length + data.calls.length} links, ${data.tour.length} steps`);
  for (const part of data.parts) console.log(String(part.count).padStart(5), part.name);
}
