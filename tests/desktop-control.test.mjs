import assert from "node:assert/strict";
import test from "node:test";
import {desktopLock, installDesktopControl, parseKeyCombo, stepName, toScreen, DESKTOP_LOOK_TOOL, DESKTOP_ACT_TOOL} from "../packages/harness-overlay/src/host/desktop-control.ts";

// A 2x1 PNG header is enough: the tool only reads the size.
function pngOf(width, height) {
  const data = Buffer.alloc(33);
  Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]).copy(data, 0);
  data.writeUInt32BE(13, 8);
  data.write("IHDR", 12, "ascii");
  data.writeUInt32BE(width, 16);
  data.writeUInt32BE(height, 20);
  return data;
}

const user = (seq, text) => ({type: "user/message", seq, data: {source: {kind: "user"}, content: [{type: "text", text}]}});

function setup({vision = true, controls, run, capture, stuck, programs, read, picture, ...ports} = {}) {
  const tools = new Map();
  const commands = [];
  const sections = [];
  const input = {
    async info() { return {width: 2736, height: 1536, cursorX: 10, cursorY: 20}; },
    async windows() { return [{handle: "42", title: "Notepad", process: "notepad", left: 0, top: 0, width: 800, height: 600, focused: true, minimized: false}]; },
    ...(controls ? {controls} : {}),
    ...ports,
    ...(picture ? {capture: (_signal, options) => picture(options)} : {}),
    async run(command) { await run?.(command); commands.push(command); },
    dispose() {},
  };
  const dispose = installDesktopControl({
    tools: {register(tool) { tools.set(tool.name, tool); return () => tools.delete(tool.name); }},
    systemPrompt: {section(value) { sections.push(value); return () => {}; }},
  }, {
    async capture() { await capture?.(); return pngOf(1368, 768); }, stuck, read,
    input, programs,
    async vision() { return vision; },
    async save(data) { return {attachmentId: "sha256:" + "a".repeat(64), bytes: data.length, mediaType: "image/png"}; },
  });
  const events = [user(1, "please do it")];
  const agent = {id: "agent-1", session: {header: {id: "session-1"}, snapshotEvents: () => events}};
  const exec = () => ({agent, signal: new AbortController().signal});
  return {tools, commands, sections, dispose, exec, events};
}

test("key combinations map to virtual keys and reject unknown names", () => {
  assert.deepEqual(parseKeyCombo("ctrl+shift+t"), {keys: [0x11, 0x10, 0x54], extended: [false, false, false]});
  assert.deepEqual(parseKeyCombo("Alt + F4").keys, [0x12, 0x73]);
  assert.equal(parseKeyCombo("up").extended[0], true);
  assert.throws(() => parseKeyCombo("hyper+q"), /Unknown key "hyper"/);
  assert.throws(() => parseKeyCombo("a+b+c+d+e+f"), /up to five/);
});

test("screenshot points scale to physical screen pixels and stay on screen", () => {
  assert.deepEqual(toScreen(684, 384, {width: 1368, height: 768}, {width: 2736, height: 1536}), {x: 1368, y: 768});
  assert.deepEqual(toScreen(1368, 768, {width: 1368, height: 768}, {width: 2736, height: 1536}), {x: 2735, y: 1535});
  assert.throws(() => toScreen(1500, 10, {width: 1368, height: 768}, {width: 2736, height: 1536}), /outside/);
});

test("acting needs a look first, then uses that look's pixel grid", async () => {
  const {tools, commands, sections, exec, dispose} = setup();
  const act = tools.get(DESKTOP_ACT_TOOL), look = tools.get(DESKTOP_LOOK_TOOL);
  assert.ok(sections.some(section => /hub_desktop_look/.test(section.text)));
  await assert.rejects(act.execute({action: "click", x: 5, y: 5}, exec()), /Look at the screen/);
  const run = exec();
  const value = await look.execute({}, run);
  assert.equal(value.screenshot.width, 1368);
  assert.equal(value.windows[0].handle, "42");
  const content = look.finalizeContent(run, {isError: false});
  assert.equal(content[1].type, "image");
  await act.execute({action: "double_click", x: 684, y: 384}, exec());
  await act.execute({action: "keys", keys: "ctrl+l"}, exec());
  await act.execute({action: "type", text: "hello"}, exec());
  await act.execute({action: "focus", window: "42"}, exec());
  await act.execute({action: "scroll", amount: -3}, exec());
  assert.deepEqual(commands, [
    {op: "click", x: 1368, y: 768, button: "left", count: 2},
    {op: "keys", keys: [0x11, 0x4c], extended: [false, false]},
    {op: "type", text: "hello"},
    {op: "focus", handle: "42"},
    {op: "scroll", x: 10, y: 20, amount: -3, horizontal: false},
  ]);
  await assert.rejects(act.execute({action: "focus", window: "not-a-handle"}, exec()), /window handle/);
  await assert.rejects(act.execute({action: "explode"}, exec()), /Choose an action/);
  dispose();
  assert.equal(tools.size, 0);
});

test("a model without image input gets the window list instead of a screenshot", async () => {
  const {tools, exec} = setup({vision: false});
  const value = await tools.get(DESKTOP_LOOK_TOOL).execute({}, exec());
  assert.match(value.screenshot, /does not read images/);
  assert.equal(value.windows.length, 1);
});

const button = {kind: "button", name: "Save", left: 200, top: 100, width: 40, height: 20};

test("an action returns the new screen, and controls can be used by id", async () => {
  const {tools, commands, exec} = setup({controls: async () => [button, {...button, name: "Off screen", left: -900}]});
  const act = tools.get(DESKTOP_ACT_TOOL), first = await tools.get(DESKTOP_LOOK_TOOL).execute({}, exec());
  assert.deepEqual(first.controls, ['c1 button "Save" 110,55']);
  const run = exec(), value = await act.execute({action: "click", control: "c1", wait_ms: 0}, run);
  assert.deepEqual(commands, [{op: "click", x: 220, y: 110, button: "left", count: 1, named: {kind: "button", name: "Save"}}]);
  assert.equal(value.done, 'click button "Save"');
  assert.equal(act.finalizeContent(run, {isError: false})[1].type, "image");
  await assert.rejects(act.execute({action: "click", control: "c9"}, exec()), /no control "c9"/);
});

test("an opened editor is not typed into before a new document or a look", async () => {
  const programs = {async list() { return []; }, async find() {}, async countOpen() {}, async helpFor() { return []; }};
  const {tools, commands, exec} = setup({programs}), act = tools.get(DESKTOP_ACT_TOOL), quick = tools.get("hub_pc"), look = tools.get(DESKTOP_LOOK_TOOL);
  const typed = () => commands.filter(c => c.op === "type").length;
  await quick.execute({action: "open", target: "Notepad"}, exec());
  await assert.rejects(quick.execute({action: "type", text: "milk"}, exec()), /Nothing was typed.*ctrl\+n/);
  await assert.rejects(act.execute({action: "type", text: "milk"}, exec()), /Nothing was typed/);
  assert.equal(typed(), 0);
  // The keys alone say what is meant.
  await act.execute({keys: "ctrl+n", look: false}, exec());
  await act.execute({action: "type", text: "milk", look: false}, exec());
  assert.equal(typed(), 1);
  await quick.execute({action: "open", target: "Notepad"}, exec());
  await look.execute({windowsOnly: true}, exec());
  await assert.rejects(quick.execute({action: "type", text: "more"}, exec()), /Nothing was typed/, "a list of windows does not show the text");
  await look.execute({}, exec());
  await quick.execute({action: "type", text: "more"}, exec());
  assert.equal(typed(), 2);
});

test("steps run in order, are all checked first, and report where they stopped", async () => {
  const {tools, commands, exec} = setup({run: command => { if (command.op === "focus") throw new Error("That window is gone."); }});
  const act = tools.get(DESKTOP_ACT_TOOL);
  const open = [{action: "keys", keys: "win", wait_ms: 0}, {action: "type", text: "notepad", wait_ms: 0}];
  await assert.rejects(act.execute({steps: [...open, {action: "click", x: 5, y: 5}]}, exec()), /Look at the screen/);
  assert.equal(commands.length, 0, "a bad last step stops the others from starting");
  await assert.rejects(act.execute({steps: [...open, {action: "focus", window: "7"}]}, exec()), /Step 3 \(focus\) failed: That window is gone\. Already done: press win, type 7 characters\./);
  assert.deepEqual((await act.execute({steps: open, look: false}, exec())).done, ["press win", "type 7 characters"]);
  await assert.rejects(act.execute({steps: Array(9).fill(open[0])}, exec()), /between 1 and 8/);
});

test("stopping the reply stops the remaining steps", async () => {
  const {tools, commands, exec} = setup(), stop = new AbortController();
  const running = tools.get(DESKTOP_ACT_TOOL).execute({steps: [{action: "type", text: "a", wait_ms: 5000}, {action: "type", text: "b"}]}, {...exec(), signal: stop.signal});
  setTimeout(() => stop.abort(), 50);
  await assert.rejects(running);
  assert.equal(commands.length, 1);
});

test("a slow or broken control list does not break looking", async () => {
  const {tools, exec} = setup({controls: async () => { throw new Error("timed out"); }});
  const value = await tools.get(DESKTOP_LOOK_TOOL).execute({}, exec());
  assert.equal(value.controls, undefined);
  assert.equal(value.screenshot.width, 1368);
});

const inMail = (kind, name, more = {}) => ({path: [{kind, name}], password: false, handle: "42", window: "New message", process: "olk", ...more});

test("sending waits for a yes written after the question, and the yes counts once", async () => {
  const send = {...button, name: "Send"};
  const {tools, commands, exec, events} = setup({controls: async () => [send], at: async () => inMail("button", "Send"), focused: async () => null});
  const act = tools.get(DESKTOP_ACT_TOOL), press = {action: "click", control: "c1", wait_ms: 0};
  await tools.get(DESKTOP_LOOK_TOOL).execute({}, exec());
  await assert.rejects(act.execute({...press, approved: true}, exec()), /has to agree first.*hub_ask_choice/);
  await assert.rejects(act.execute({...press, approved: true}, exec()), /has to agree first/, "its own word is not enough");
  events.push(user(2, "No, leave it"));
  await assert.rejects(act.execute({...press, approved: true}, exec()), /reads as a no/);
  await assert.rejects(act.execute(press, exec()), /has to agree first/);
  events.push(user(3, "Evet, gönder"));
  await act.execute({...press, approved: true}, exec());
  assert.equal(commands.length, 1);
  await assert.rejects(act.execute({...press, approved: true}, exec()), /has to agree first/);
});

test("Enter on a Delete button and a password field are stopped too; ordinary keys are not", async () => {
  let focus = inMail("button", "Sil");
  const {tools, commands, exec} = setup({at: async () => null, focused: async () => focus});
  const act = tools.get(DESKTOP_ACT_TOOL);
  await assert.rejects(act.execute({action: "keys", keys: "enter"}, exec()), /delete or lose something/);
  focus = inMail("edit", "Password", {password: true});
  await assert.rejects(act.execute({action: "type", text: "secret"}, exec()), /password field/);
  focus = inMail("edit", "Subject");
  await act.execute({action: "type", text: "Hello", wait_ms: 0}, exec());
  assert.equal(commands.length, 1);
  assert.throws(() => parseKeyCombo("win+l"), /lock this PC/);
  assert.deepEqual(parseKeyCombo("ctrl++").keys, [0x11, 0xbb]);
});

test("a control that moved is followed, and one that is gone is not replaced by its neighbour", async () => {
  let there = [button];
  const at = async (x, y) => inMail("button", there.find(c => x >= c.left && x < c.left + c.width && y >= c.top && y < c.top + c.height)?.name ?? "Other");
  const {tools, commands, exec} = setup({controls: async () => there, at, focused: async () => null});
  const act = tools.get(DESKTOP_ACT_TOOL);
  await tools.get(DESKTOP_LOOK_TOOL).execute({}, exec());
  there = [{...button, left: 600}];
  await act.execute({action: "click", control: "c1", wait_ms: 0}, exec());
  assert.equal(commands[0].x, 620);
  there = [];
  await assert.rejects(act.execute({action: "click", control: "c1", wait_ms: 0}, exec()), /"Save"|no control/);
  assert.equal(commands.length, 1);
});

test("while the owner has the PC a step waits, then returns the new screen instead of acting", async () => {
  const {tools, commands, exec} = setup();
  await tools.get(DESKTOP_LOOK_TOOL).execute({}, exec());
  desktopLock.take();
  const running = tools.get(DESKTOP_ACT_TOOL).execute({action: "click", x: 5, y: 5}, exec());
  setTimeout(() => desktopLock.giveBack(), 40);
  const value = await running;
  assert.equal(commands.length, 0);
  assert.deepEqual(value.notDone, ["click 5,5"]);
  await tools.get(DESKTOP_ACT_TOOL).execute({action: "click", x: 5, y: 5, wait_ms: 0}, exec());
  assert.equal(commands.length, 1);
});

test("the phone gets a plain line for each step", () => {
  assert.equal(stepName({done: 'click button "Save"'}), 'Click button "Save"');
  assert.match(stepName({done: ["press win"], changed: "no visible change"}), /^Press win · nothing changed/);
});

test("a locked PC is told to the phone once, and again only after it worked in between", async () => {
  const {DesktopUnavailable} = await import("../packages/harness-overlay/src/host/desktop-helper.ts");
  let trouble; const told = [];
  const {tools, exec} = setup({capture: () => { if (trouble) throw trouble; }, stuck: (agent, reason) => told.push([agent.id, reason])});
  const look = () => tools.get(DESKTOP_LOOK_TOOL).execute({}, exec());
  trouble = new Error("A picture failed."); await assert.rejects(look()); assert.deepEqual(told, [], "Ordinary trouble stays in the chat");
  trouble = new DesktopUnavailable("Windows is locked.");
  await assert.rejects(look(), /locked/); await assert.rejects(look(), /locked/);
  assert.deepEqual(told, [["agent-1", "Windows is locked."]]);
  trouble = undefined; await look(); trouble = new DesktopUnavailable("Windows is locked."); await assert.rejects(look());
  assert.equal(told.length, 2);
});

test("words read from the picture can be pressed, with the same stop before a risky one", async () => {
  const line = (text, top) => ({text, left: 100, top, width: 60, height: 20});
  const place = {path: [{kind: "pane", name: ""}], password: false, handle: "42", window: "Old program", process: "old"};
  const {tools, commands, exec} = setup({controls: async () => [], read: async () => [line("Next page", 50), line("Delete", 100)], at: async () => place, focused: async () => place});
  const first = await tools.get(DESKTOP_LOOK_TOOL).execute({}, exec()), act = tools.get(DESKTOP_ACT_TOOL);
  assert.deepEqual(first.controls, ['c1 text "Next page" 130,60', 'c2 text "Delete" 130,110']);
  await act.execute({action: "click", control: "c1", look: false}, exec());
  assert.deepEqual(commands, [{op: "click", x: 260, y: 120, button: "left", count: 1}]);
  await assert.rejects(act.execute({action: "click", control: "c2", look: false}, exec()), /user has to agree first/);
  assert.equal(commands.length, 1);
});

test("a part of the screen is enlarged without changing where things are", async () => {
  const asked = [], {tools, commands, exec} = setup({controls: async () => [button], picture: async options => { asked.push(options.area); return {data: pngOf(300, 200)}; }});
  const look = tools.get(DESKTOP_LOOK_TOOL);
  await assert.rejects(look.execute({zoom: {x: 0, y: 0, x2: 50, y2: 50}}, exec()), /whole screen first/);
  await look.execute({}, exec());
  const run = exec(), value = await look.execute({zoom: {x: 100, y: 50, x2: 200, y2: 100}}, run);
  assert.deepEqual(asked, [{left: 200, top: 100, width: 200, height: 100}]);
  assert.equal(value.part, "100,50 to 200,100");
  assert.equal(look.finalizeContent(run, {isError: false})[1].type, "image");
  await tools.get(DESKTOP_ACT_TOOL).execute({action: "move", x: 684, y: 384, look: false}, exec());
  assert.deepEqual(commands, [{op: "move", x: 1368, y: 768}]);
});

test("waiting ends when the text is there, and says so when it never comes", async () => {
  let asked = 0;
  const {tools, commands, exec} = setup({sees: async text => text === "Saved" && ++asked > 2}), act = tools.get(DESKTOP_ACT_TOOL);
  const value = await act.execute({steps: [{action: "wait", text: "Saved", seconds: 5}, {action: "keys", keys: "enter"}], look: false}, exec());
  assert.deepEqual(value.done, ['wait until "Saved" is there', "press enter"]);
  assert.equal(commands.length, 1);
  await assert.rejects(act.execute({action: "wait", text: "Never", seconds: 1, look: false}, exec()), /"Never" has not come up after 1 seconds/);
});
