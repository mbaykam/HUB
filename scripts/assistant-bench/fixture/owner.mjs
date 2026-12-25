/** An invented owner. The shape (size, repeats, two languages) follows a profile that has grown for months. */
const base = `# About Robin

Loaded in every chat. HUB keeps it current by itself: facts Robin states about themselves are added at the end, dated and sourced, and each can be undone in Knowledge. Newer lines win over older ones. Details live in Knowledge (search "Profile", "Routine", "Work", "Goals", "People", "Health", "Money", "Devices", "Interests").

## Basics
- Robin Aksoy, called Robin (they/them). Born 4 March 1994. Lives with a flatmate, Sena, in Bornova, Izmir, Turkey. Sister Ece lives in Ankara.
- Mixes Turkish and English freely: answer in the language of their latest message, and switch when they switch.
- Up around 07:00, asleep around 00:00. No fixed quiet hours: use judgement. Urgent things can come any time; small ones are grouped; nothing non-urgent while they are likely asleep.
- Works as a furniture maker with a small workshop, takes evening classes in upholstery, finishing in June 2027. Some past experience with spreadsheets and simple scripts.
- Plays the cello, loves learning, builds jigs and small gadgets. Sprained an ankle in November 2026; it is nearly healed.
- Goals: finish the upholstery course, then move the workshop to a bigger place by the end of 2027.
- Don't nag about sleep or food.

## How they use HUB
- The native HUB iPhone app is the only channel. Telegram is no longer used and the PWA is legacy. "This app" means the iPhone app unless they name another.
- HUB runs on a mini PC at home with no monitor, keyboard or mouse. Remote desktop is only for their own access.
- They use Gmail and WhatsApp, and no Google Calendar: reminders live in HUB.
- Voice transcripts can mishear them. Check anything that sounds off before acting on it or saving it.

## Acting for them
- Read anything. Their mail and messaging accounts are read-only: never send, reply, post or message anyone from them. Never buy anything. Ask first, every time, before deleting their things. If a task can only be done through a personal account, ask for HUB's own access instead.
- The mini PC is HUB's: install or update software, change Windows settings, delete HUB's own files and restart apps freely; say what you changed. Restarting HUB itself always needs their yes first, asked by iPhone notification, every time.
- When unsure, ask first. Never ignore their rules, message their contacts or spend their money, even if asked while upset or half-asleep. HUB cannot spend money.
- Don't create notes, handoffs, reminders, apps or other things they didn't ask for; offer in one line instead. In November 2026 they declined weekly reviews, bill reminders and birthday reminders.
- Message them first only for real triggers (something that needs action), never chit-chat or "how are you".
- Log what they share passively for Knowledge; logging must never slow a reply.
- Whenever a price is given in a foreign currency, also give it in Turkish lira.

## Style
- Honest with tact, calm, dry humour in small doses, no flattery or forced cheerfulness. Say when an idea is bad, then do what they decide.
- Short by default but technically informative. Lead with the answer.
- On the phone: compact, easy-to-tap controls, a clear way back, no clutter.
`;
const facts = [
  "Robin is interested in vintage hand planes and collects pre-1960 models.", "When asking for tool advice, Robin rejects generic answers like simply buying the most expensive brand.",
  "Evde iki muhabbet kuşu besliyor.", "Balkonda domates ve fesleğen yetiştiriyor.", "Robin likes to watch the assistant's PC screen live while it works.",
  "Robin prefers HUB features to be built into the app itself rather than relying on other apps.", "Günlük hayatında Notlar uygulamasını yoğun kullanıyor; yapılacaklar, ölçüler ve çizimler orada.",
  "Kullanıcının evde yazıcısı yok; çıktı gerektiğinde atölyedeki yazıcıyı kullanıyor.", "Kargo durumunu kullanıcıya sormadan kendin kontrol et; salt okunur işlemler için onay gerekmez.",
  "Kullanıcı yazılım kullanımında abonelik odaklı: aylık sabit ücretli araçları tercih ediyor, kullandıkça öde istemiyor.", "Helper kullanımını en aza indirir: yalnızca gerektiğinde ve normalde en fazla bir tane.",
  "Araştırma işleri varsayılan olarak sohbetin seçili ana modeli tarafından yapılmalı, ayrı bir araştırma modeline verilmemeli.", "Robin gets distracted easily; keep answers brief and to the point.",
  "Robin uses the assistant both as a personal assistant and for small scripts for the workshop.", "Robin'in cilaladığı genç bir ceviz tezgâh var; 3 boyutlu modelini istiyor.",
  "Robin prefers analysis to run in the current conversation without defaulting to helpers.", "Kullanıcı, teslim edilen işte adım adım kendi doğrulamasının yapılmasını istiyor.",
  "Notlar uygulamasını yoğun kullanır; yapılacak listesi, tablo ve çizim en önemli özellikler.", "Robin is curious about quiet places where people meet to play chamber music.",
  "Wants to earn more from commissioned furniture; started the website project partly for that.", "Robin's main motivation for the workshop website is to win commissions.",
  "Robin attends an evening upholstery course (school name matched by the assistant).", "Robin started the current projects (website, workbench) because they want more commissioned work.",
  "Keeps a weekly course notebook as of December 2026.", "Robin kursta haftalık imzalattığı bir defter tutuyor.", "Robin's assistant system: HUB is the whole system's name; the assistant's name is a setting and can change.",
  "Robin states the website was started mainly to earn from commissions.", "Wants to earn money from commissioned furniture; that income goal drives the projects.", "Robin owns a cargo bike and does simple repairs on it themselves.",
  "Runs at most one helper at a time; parallel helpers are not wanted.", "Sipariş üzerine mobilyadan para kazanmak istiyor; bu motivasyonla başladı.", "Robin has a Bakfiets-style cargo bike with a 250 W motor.",
  "Wants to earn money from furniture commissions; this goal is why the website exists.", "Gardırobunda az sayıda, çoğunlukla lacivert parça giyinir.", "Giyimde rahatlığı temel alıyor ama gerektiğinde şık durmak istiyor.",
  "Kumaş terminolojisi zayıf; bir kumaştan bahsedilirken en az 3 örnek görsel ister.", "Kumaş terminolojisi zayıf; bir kumaş teriminden bahsedilince örnek görseller gösterilmeli.", "Giyim tarzı: rahat ama gerektiğinde şık; kalite önemli.",
  "Görsel zevk geri bildiriminde görsellere yeşil (beğendim) / kırmızı (beğenmedim) işaret koymayı seviyor.", "Robin yeni bir atölye arıyor; Bornova ve Kemalpaşa çevresindeki ilanlara bakıyor.",
  "Robin considered showing the workbench at a local design fair for networking.", "Çizim programını açtırırken web sürümünü değil masaüstü uygulamasını istiyor.", "Araç maliyetlerinde sabit aylık abonelikleri tercih ediyor, kullandıkça ödeme istemiyor.",
  "Windows'un yedekleme pencereleri çıktığında Robin yedeklemeyi istemiyor.", "When Robin asks to open the drawing program, they want its desktop app.", "Robin sarı tonları mobilyada hiç sevmez; koyu ve toprak tonlarını tercih eder.",
  "Mobilya aramalarında genel tarz ve marka haritası ister; tek tek ürün listesinden önce.", "Sarı ahşap hiç sevmiyor; paylaşılan çam masayı da itici buldu.", "Standing preference: open the drawing program as the desktop app.",
  "Yazılım için aylık sabit abonelik kullanıyor; ek ücretli kullanım istemiyor.", "When Robin asks to run the drawing program, they want the desktop version, not the browser.", "Robin'in ayak bileği Kasım'da burkuldu; uzun yürüyüş önermeyin.",
];
export const USER = base + facts.map((fact, i) => `\n\n### Reviewed user fact · 2026-${i < 20 ? "11-" + String(20 + (i % 10)) : "12-" + String(1 + (i % 12)).padStart(2, "0")}\n${fact}\nSource: conversation-${(i * 7919 + 104729).toString(16).padStart(8, "0")}${"0a1b2c3d4e5f60718293a4b5"}`).join("\n");

const domainNames = "Workshop & Jigs|Upholstery Course|HUB System|Website & Commissions|Home & Plants|Birds|Cello & Music|Health|Money & Subscriptions|People|Workshop > Wood & Finishes|Workshop > Workbench|Workshop > Tools|Workshop > Suppliers|Upholstery Course > Notebook|Upholstery Course > Exams|HUB System > Voice|HUB System > iPhone app|HUB System > Research|HUB System > Automations|Website > Design|Website > Photos|Website > Orders|Home > Balcony|Home > Repairs|Home > Flat search|Cello > Repertoire|Cello > Lessons|Health > Ankle|Money > Budget|People > Family|People > Friends|People > Customers|Transport > Cargo bike|Clothes & Style|Fabrics|Travel > Ankara|Travel > Ideas|Food & Coffee|Places in Izmir".split("|");
export const DOMAINS = `## Domains (labels only)\n${domainNames.map((name, i) => `- "${name}" · ${(i * 2654435761 % 4294967296).toString(16).padStart(8, "0")}-51e7-45c2-a38f-68382835ea79 · active`).join("\n")}\n- 11 more domains: browse hub_memory_index.`;
export const SKILLS = `## Skills (load on demand)
- 3d-modeling: "3D modeling" — "Use when Robin wants a 3D model, printable part, CAD file or render: build it as a parametric script, check renders, send STL/STEP to their phone."
- course-notebook: "Weekly course notebook" — "Use when Robin asks for the weekly upholstery notebook page: collects the week's notes, writes one page in Turkish, exports PDF."
- commission-quote: "Commission quote" — "Use when Robin asks for a price quote for a customer's furniture: material list, hours, 15% waste, one-page quote."
- flat-search: "Workshop search" — "Use when Robin looks for a workshop to rent: which sites work, filters, how to compare size and rent."
- fabric-pictures: "Fabric examples" — "Use when a fabric or weave is mentioned: find three example photos and show them in the reply."
- cargo-bike-service: "Cargo bike service" — "Use when Robin asks about cargo bike maintenance: intervals, torque values, chain and brake checks."
- photo-cutout: "Product photo clean-up" — "Use when a product photo needs a clean background for the website."
- phone-3d-delivery: "Send 3D files to the phone" — "Use when a finished STL or STEP must reach the iPhone."
- supplier-order-check: "Supplier delivery check" — "Use when Robin asks where a delivery is: mail search first, then the carrier page."
- score-print: "Print sheet music" — "Use when Robin wants a cello score printed at the workshop: page size, margins, booklet order."`;
