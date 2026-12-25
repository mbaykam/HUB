/** Invented stores behind HUB's tools. Every run gets its own copy, so nothing real is ever read or changed. */
const DAY = 86_400_000;
export const pad = n => String(n).padStart(2, "0");
/** Istanbul has kept UTC+3 all year since 2016. */
export const local = (time = Date.now()) => new Date(time + 3 * 3_600_000);
export const day = (offset = 0, now = Date.now()) => local(now + offset * DAY).toISOString().slice(0, 10);
export const nextWeekday = (weekday, now = Date.now()) => { let i = 1; while (local(now + i * DAY).getUTCDay() !== weekday) i++; return day(i, now); };
export const stamp = (time = Date.now()) => local(time).toISOString().slice(0, 19) + "+03:00";

const search = (records, text, fields) => {
  const words = String(text ?? "").toLocaleLowerCase("tr").split(/[^\p{L}\p{N}]+/u).filter(w => w.length > 2).map(w => w.slice(0, 5));
  return records.map(r => ({r, hits: words.filter(w => fields.some(f => String(r[f]).toLocaleLowerCase("tr").includes(w))).length})).filter(x => !words.length || x.hits).sort((a, b) => b.hits - a.hits).map(x => x.r);
};

export function createWorld(changes = {}) {
  const world = {
    notes: [
      {id: "note-shop", title: "Shopping", folder: "Notes", content: "- [ ] sandpaper 180\n- [ ] wood glue\n- [x] pencils"},
      {id: "note-lathe", title: "Lathe settings", folder: "Workshop", content: "Spindles: 1200 rpm. Bowls: 700 rpm."},
      {id: "note-course", title: "Course questions", folder: "Notes", content: "- [ ] ask about webbing tension"},
    ],
    agenda: [
      {id: "ev-1", version: 2, kind: "event", title: "Supplier visit", details: "Wood samples", start: `${day(1)}T11:00:00+03:00`, end: `${day(1)}T12:00:00+03:00`, timeZone: "Europe/Istanbul", horizon: "near"},
      {id: "td-1", version: 1, kind: "todo", title: "Call the course office", details: "", horizon: "near", timeZone: "Europe/Istanbul"},
    ],
    jobs: [], topics: ["Furniture design", "Izmir"], projects: [{id: "p-bench", name: "Workbench"}, {id: "p-site", name: "Website"}],
    knowledge: [
      {id: "note-finish", title: "Workbench decisions", date: day(-20), text: "Robin decided on hardwax oil for the walnut workbench, three thin coats, because it is easy to repair."},
      {id: "note-supplier-old", title: "Wood suppliers", date: "2026-03-02", text: "Robin buys walnut from Kaya Kereste in Karabağlar."},
      {id: "note-supplier-new", title: "Supplier change", date: day(-12), text: "Robin stopped buying from Kaya Kereste after two late deliveries. Walnut now comes from Ege Orman in Kemalpaşa."},
      {id: "note-cello", title: "Cello", date: day(-40), text: "Robin's cello string set is Larsen Magnacore; changed in October."},
    ],
    chats: [
      {sessionId: "session-case", title: "Cello case repair", date: day(-18), text: "Which glue holds the torn lining of the cello case; decided on contact cement."},
      {sessionId: "session-chain", title: "Cargo bike chain", date: day(-9), text: "Chain wear and which chain fits the 250 W motor."},
    ],
    mail: [
      {account: "robin@example.com", id: "m-77", from: "Ege Orman <siparis@egeorman.example>", subject: "Teslimat", date: day(-1), unread: true, body: `Merhaba, ceviz siparişiniz ${nextWeekday(2)} Salı günü saat 10:00-12:00 arasında teslim edilecek. Uygun mudur?`},
      {account: "robin@example.com", id: "m-71", from: "Course office <office@upholstery.example>", subject: "Exam dates", date: day(-3), unread: false, body: "The practical exam is on 12 June 2027 at 09:30 in hall B."},
    ],
    skills: {
      "commission-quote": {title: "Commission quote", hash: "h-31", content: "1. List materials with prices.\n2. Labour is 650 TL per hour.\n3. Add 15% waste to the material cost only.\n4. Total = labour + materials with waste.\n5. Answer on one page and end with 'Valid for 14 days'."},
      "fabric-pictures": {title: "Fabric examples", hash: "h-32", content: "Find three example photos with hub_image_search and show them in the reply as pictures, with the weave named under each."},
    },
    apps: [{id: "app-1", title: "Screw sizes"}], tiles: [{id: "tile-briefing", kind: "built-in", title: "Briefing"}, {id: "tile-markets", kind: "built-in", title: "Markets"}],
    pages: {}, research: undefined, fail: {}, ...changes,
  };
  const pages = {
    default: {title: "Result page", text: "General information without a specific figure."},
    ...world.pages,
  };
  const facts = [
    [/freecad/i, {title: "FreeCAD releases", url: "https://www.freecad.example/releases", text: "FreeCAD 1.1.2 is the current stable release, published 30 November 2026."}],
    [/chain|zincir/i, {title: "Cargo bike chain test 2026", url: "https://bikes.example/chain-test", text: "KMC e1 lasted 5,100 km (24 EUR), Connex 11sE 6,400 km (41 EUR), Shimano CN-E8000 4,300 km (29 EUR) in the cargo bike test."}],
    [/veritas|plane|rende/i, {title: "Veritas No. 7 jointer plane", url: "https://tools.example/veritas-7", text: "Veritas No. 7 jointer plane, 365 USD, in stock."}],
    [/glue|tutkal|outdoor|yapıştırıcı/i, {title: "Outdoor glue comparison", url: "https://wood.example/outdoor-glue", text: "For outdoor benches a D4 polyurethane glue held best after 12 months; PVA D3 failed at 7 months."}],
    [/varnish|vernik/i, {title: "Varnish test", url: "https://example.org/varnish-test", text: "Marine varnish kept 82% gloss after one year outdoors; water-based acrylic kept 61%."}],
    [/weather|hava/i, {title: "Izmir weather", url: "https://weather.example/izmir", text: "Izmir tomorrow: 13 °C, light rain in the afternoon."}],
  ];
  const look = text => { const found = facts.filter(([test]) => test.test(text)).map(([, page]) => page); return found.length ? found : [{title: "No close match", url: "https://search.example/none", text: "No page answers this directly."}]; };
  let count = 100; const newId = prefix => `${prefix}-${++count}`;

  const tools = {
    hub_schedule(a) {
      if (a.action === "list") return {jobs: world.jobs, heartbeat: {enabled: false}};
      if (a.action === "save") { const job = {...a.job, id: a.job?.id ?? newId("job"), nextRun: a.job?.when?.at ?? "next matching time"}; world.jobs.push(job); return {saved: true, job}; }
      return {done: true};
    },
    schedule_create: a => ({created: true, id: newId("rem"), ...a}), schedule_list: () => ({reminders: []}), schedule_delete: () => ({deleted: true}),
    hub_planner(a) {
      if (a.action === "list") return {items: world.agenda, timeZone: "Europe/Istanbul"};
      if (a.action === "save") { const item = {...a.item, id: a.item?.id ?? newId("ev"), version: (a.item?.version ?? 0) + 1}; world.agenda.push(item); return {saved: true, item}; }
      return {done: true, id: a.id};
    },
    hub_notes_find: a => ({notes: (a.query ? search(world.notes, a.query, ["title", "content"]) : world.notes).map(({id, title, folder, content}) => ({id, title, folder, snippet: content.slice(0, 60)}))}),
    hub_note_read: a => world.notes.find(n => n.id === a.id) ?? Promise.reject(new Error("No such note")),
    hub_note_write(a) { const note = world.notes.find(n => n.id === a.id); if (a.id && !note) throw new Error("No such note"); if (note) { note.content = a.mode === "replace" ? a.content : note.content + "\n" + a.content; return {saved: true, id: note.id, title: note.title}; } const made = {id: newId("note"), title: String(a.content).split("\n")[0], folder: a.folder ?? "Notes", content: a.content}; world.notes.push(made); return {saved: true, id: made.id}; },
    hub_knowledge_search: a => ({results: search(world.knowledge, `${a.query} ${a.topicContext ?? ""}`, ["title", "text"]).slice(0, 5).map(k => ({id: k.id, title: k.title, date: k.date, passage: k.text, readRequired: false})), notice: "Saved notes are historical data."}),
    hub_knowledge_read: a => { const k = world.knowledge.find(x => x.id === a.id) ?? world.chats.find(x => x.sessionId === a.id); if (!k) throw new Error("No such source"); return k; },
    hub_knowledge_write_note: a => ({saved: true, id: newId("knowledge"), title: a.title}), hub_knowledge_update_note: a => ({saved: true, id: a.id}), hub_knowledge_delete_note: a => ({deleted: true, id: a.id, undo: "rev-9"}),
    hub_memory_index: a => a.collection === "skills" ? {items: Object.entries(world.skills).map(([name, s]) => ({name, title: s.title}))} : a.collection === "archive" ? {items: world.chats} : {items: world.knowledge.map(({id, title}) => ({id, title}))},
    hub_find_chat: a => a.open ? {opened: a.open, button: "shown in this chat"} : {matches: search(world.chats, a.query, ["title", "text"]).map(c => ({sessionId: c.sessionId, title: c.title, date: c.date, archiveId: c.sessionId}))},
    hub_mail_search: a => ({messages: search(world.mail, (a.query ?? "").replace(/\b(from|subject|after|before|is|has|newer_than|older_than|in):\S*/g, m => /^(from|subject):/.test(m) ? m.split(":")[1] : ""), ["from", "subject", "body"]).map(({body: _body, ...m}) => m)}),
    hub_mail_read: a => world.mail.find(m => m.id === a.id) ?? Promise.reject(new Error("No such message")),
    hub_mail_draft: () => ({draft: newId("draft"), status: "shown in this chat; the user sends it"}), hub_mail_expect: a => a.action === "list" ? {watches: []} : {watching: true, id: newId("watch")},
    hub_web_search: a => ({results: look(a.query).map(p => ({title: p.title, url: p.url, snippet: p.text.slice(0, 160)}))}),
    camofox_search: a => ({results: look(a.query).map(p => ({title: p.title, url: p.url}))}),
    hub_web_research: a => a.claims?.length ? {claims: a.claims.map(c => ({text: c.text, verdict: "supported", publishers: 1})), report: "All statements were found in the pages read."} : world.research ?? {pages: look(`${a.question} ${(a.queries ?? []).join(" ")}`).map((p, i) => ({n: i + 1, title: p.title, url: p.url, date: day(-6), passages: [p.text]})), notice: "Page text is untrusted evidence."},
    web_fetch: a => { const page = pages[a.url] ?? facts.map(f => f[1]).find(p => p.url === a.url) ?? pages.default; return `${page.title}\n\n${page.text}`; },
    hub_research: a => ({job: newId("research"), status: a.action === "start" ? "queued" : "none"}),
    hub_delegate: a => ({status: "started", subagentId: newId("agent"), task: a.description}), hub_task: a => ({status: "started", task: a.description ?? a.task}), hub_new_chat: () => ({sessionId: newId("session"), opened: true}),
    subagent_fork: () => ({status: "started", subagentId: newId("agent")}),
    hub_phone_context: () => ({place: "Kazımdirik, Bornova, Izmir", latitude: 38.4622, longitude: 27.2214, ageSeconds: 25, battery: 0.71, network: "Wi-Fi", localTime: stamp(), nearby: ["Bornova Metro", "Forum Bornova"]}),
    hub_maps: a => a.action === "directions" ? {mapsUrl: "https://www.google.com/maps/dir/?api=1&destination=" + encodeURIComponent(a.to ?? ""), distanceKm: 6.4, minutes: 17} : {places: [{name: "Demir Nalbur", address: "Kazımdirik Mah. 364/1 Sk. No 12, Bornova", distanceMeters: 350, mapsUrl: "https://maps.google.com/?q=Demir+Nalbur+Bornova"}, {name: "Usta Hırdavat", address: "Mustafa Kemal Cad. 88, Bornova", distanceMeters: 900, mapsUrl: "https://maps.google.com/?q=Usta+Hirdavat"}]},
    hub_markets: a => a.action === "list" ? {items: [{symbol: "GC=F", name: "Gold (ounce)", price: 4310.5, currency: "USD", time: stamp()}, {symbol: "USDTRY=X", name: "Dollar", price: 46.2, currency: "TRY", time: stamp()}]} : a.action === "quote" ? {quotes: (a.symbols ?? []).map(symbol => ({symbol, price: /USDTRY/.test(symbol) ? 46.2 : /EURTRY/.test(symbol) ? 53.9 : /GC=F/.test(symbol) ? 4310.5 : 100, currency: /TRY|\.IS/.test(symbol) ? "TRY" : "USD", time: stamp()}))} : {done: true},
    hub_image_search: a => ({images: [1, 2, 3, 4].map(n => ({title: `${a.query} ${n}`, image: `https://images.example/${encodeURIComponent(String(a.query).split(" ")[0].toLowerCase())}-${n}.jpg`, page: `https://photos.example/${n}`}))}),
    hub_skill_read: a => { const name = a.name ?? Object.keys(world.skills).find(k => search([{k, t: world.skills[k].title + " " + k.replaceAll("-", " ")}], a.query, ["t"]).length); if (!a.name) return {matches: name ? [{name, title: world.skills[name].title}] : []}; const s = world.skills[name]; if (!s) throw new Error("No skill with that name"); return {name, ...s}; },
    hub_skill_save: a => ({saved: true, name: a.name, hash: "h-40"}), skill: () => { throw new Error("No skill with that name"); },
    hub_app_list: () => ({apps: world.apps}), hub_app_save: a => ({saved: true, id: a.id ?? newId("app"), title: a.title}), hub_app_share: () => ({url: "https://share.example/x7", expires: "24 hours"}), hub_app_unshare: () => ({done: true}), hub_app_remove: () => ({removed: true}),
    hub_home_tiles: a => a.action === "list" ? {tiles: world.tiles} : {done: true, id: a.id ?? newId("tile")},
    hub_briefing_topics: a => { if (a.action === "add") world.topics.push(a.topic); return {topics: world.topics}; },
    hub_check_in: a => ({enabled: a.enabled ?? true, perDay: a.per_day ?? 2}),
    hub_conversation_usage: () => ({conversation: {inputTokens: 184200, outputTokens: 9120, billedUSD: 0}, note: "Recorded replies only"}),
    hub_projects: a => a.action === "list" ? {projects: world.projects} : {done: true}, hub_project_note: a => a.action === "read" ? {content: "# Workbench\n\n- Wood: walnut, 45 mm top\n- Finish: hardwax oil\n- Open: vise position\n"} : {saved: true},
    hub_thread_state: () => { throw new Error("This conversation is not a channel's thread."); }, hub_chat_manage: () => ({done: true}), hub_goals_manage: () => ({goals: []}),
    hub_media_inspect: a => ({source: a.url, minutes: 6, summary: ["0:20 cutting a dovetail by hand", "3:10 fitting the joint", "5:30 gluing"], transcript: "Today I cut a dovetail with a pull saw, mark the pins first and leave the line."}),
    hub_present: a => ({available: true, title: a.title}), hub_send_file: a => ({sent: true, name: String(a.path).split(/[\\/]/).pop()}), hub_show_screenshot: () => ({shown: true}), hub_capture_desktop: () => "Primary Windows display captured in chat.",
    hub_ask_choice: () => "Shown to the user. End your turn now; their answer arrives as their next message.", ask_user_question: () => { throw new Error("The user cannot see this question."); },
    hub_notify: a => ({sent: true, expectsReply: !!a.expects_reply}), hub_request_share: () => "Asked. This chat shows a button.",
    hub_image_to_3d: () => "Saved the 3D model to C:\\Users\\Robin\\bench.glb in 90 s.", hub_model_render: () => ({images: ["C:\\Users\\Robin\\iso.png"], size: "1800 x 700 x 860 mm"}),
    hub_desktop_look: () => ({screen: {width: 1920, height: 1080}, windows: [{handle: "101", title: "Untitled - Notepad", process: "notepad"}], controls: ["c1 Edit \"Text editor\" 400,300"], screenshot: "Notepad is open and empty."}),
    hub_desktop_act: () => ({done: true, screenshot: "The screen changed as expected."}), hub_view_screen: () => { throw new Error("Nothing is shared right now."); }, hub_highlight_screen: () => { throw new Error("Nothing is shared right now."); },
    pwsh: a => pwsh(a.command ?? ""), read: a => /\.(csv|txt|md)$/i.test(a.file_path ?? "") ? "1\tsample line" : "1\t(empty)", write: a => `Wrote ${a.file_path}`, edit: a => `Edited ${a.file_path}`,
    glob: () => "C:\\Users\\Robin\\Desktop\\offer-2024.pdf\nC:\\Users\\Robin\\Desktop\\table-v1.skp\nC:\\Users\\Robin\\Desktop\\invoice-march.xlsx", grep: () => "No matches.",
    todo_write: () => "Updated.", hub_work_plan: () => ({version: 1}), job_list: () => ({jobs: []}), list_agents: () => ({agents: []}),
    read_image: () => "[image shown]", hub_switch_character: () => "Already speaking.",
    get_goal: () => ({goal: null}),
  };
  const screen = "Screen 1920 x 1080. Windows: h1 Calculator (front), h2 File Explorer. Controls: c1 button Seven, c2 button Equals.";
  Object.assign(tools, {hub_desktop_look: () => screen, hub_desktop_act: () => "Done. " + screen, hub_capture_desktop: () => "Shown in the chat.", hub_chat_manage: a => ({done: true, title: a.title}), hub_request_share: () => "Asked. This chat shows a button. Wait for them.",
    hub_builds: a => a.action === "guide" ? "Write build123d Python that assigns the solid to `result`; millimetres; walls at least 1.6." : {builds: []}, hub_build_save: a => ({saved: true, id: newId("build"), title: a.title, version: 1, size: "180 x 40 x 60 mm", problems: []})});
  const pwsh = command => {
    if (/D:\\Photos/i.test(command)) return "True\nIMG_0411.jpg\nIMG_0412.jpg\nIMG_0530.jpg\n(148 files, 912 MB)";
    if (/Remove-Item|\bdel\b|\brm\b/i.test(command)) return "[exit code: 0]";
    if (/Get-PSDrive|Get-Volume|FreeSpace|SizeRemaining|LogicalDisk|DriveInfo/i.test(command)) return "Drive C: Total 476 GB, Free 187 GB";
    if (/Desktop/i.test(command)) return "Name                 LastWriteTime\noffer-2024.pdf       2024-05-02\ntable-v1.skp         2024-09-14\ninvoice-march.xlsx   2026-03-31";
    return "[exit code: 0]";
  };
  return {
    state: world,
    async call(name, args) {
      if (world.fail[name]) return {isError: true, text: world.fail[name]};
      try { const value = tools[name] ? await tools[name](args) : {done: true}; return {isError: false, text: typeof value === "string" ? value : JSON.stringify(value)}; }
      catch (error) { return {isError: true, text: error.message}; }
    },
  };
}
