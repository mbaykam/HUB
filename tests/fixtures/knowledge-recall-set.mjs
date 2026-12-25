/**
 * A made-up person's memory and the questions they would ask, for measuring
 * recall. Everything here is invented. English and Turkish are mixed on
 * purpose: notes are saved in the language they were said in.
 *
 * kind: "words" shares words with the note, "form" shares only other forms of
 * them (Turkish endings, plurals), "meaning" shares none, "cross" asks in the
 * other language. "none" questions need nothing from memory.
 */
export const facts = [
  ["dentist", "Dentist in Bostanlı", "My dentist is Dr. Selin Aksoy in Bostanlı, she only works on Tuesdays and Thursdays.", "people"],
  ["mum-birthday", "Annemin doğum günü", "Annem 14 Mart'ta doğdu, her yıl çiçek almayı unutuyorum.", "people"],
  ["nut-allergy", "Fındık alerjisi", "Fındığa karşı alerjim var, yanlışlıkla yersem boğazım şişiyor.", "life"],
  ["cycling-knee", "Knee pain after cycling", "My left knee hurts after rides longer than 40 km, the physio said to raise the saddle.", "life"],
  ["car", "Car details", "I drive a grey 2016 Skoda Octavia, the winter tyres are at my brother's garage.", "life"],
  ["rent", "Kira ödemesi", "Kiram 24.500 lira ve her ayın beşinde ev sahibine Ziraat hesabından gidiyor.", "life"],
  ["landlord", "Ev sahibi Nermin Hanım", "Ev sahibim Nermin Hanım kombiyi değiştirmeye söz verdi ama hâlâ bekliyoruz.", "people"],
  ["friend-izmir", "Kerem moved to Lisbon", "Kerem moved to Lisbon in September for a job at a wind turbine company.", "people"],
  ["sister-wedding", "Sister's wedding", "My sister Defne gets married on 20 June 2027 in Alaçatı.", "people"],
  ["coffee", "Coffee preference", "I like my coffee as a flat white with oat milk, never sugar.", "preferences"],
  ["reply-style", "How to answer me", "Give me short answers first, and only add detail when I ask for it.", "preferences"],
  ["window-seat", "Uçakta koltuk", "Uçakta hep cam kenarı istiyorum, koridoru sevmiyorum.", "preferences"],
  ["gym", "Gym routine", "I go to the climbing gym on Mondays and Wednesdays at 19:30 with Bora.", "life"],
  ["thesis", "Bitirme projesi", "Bitirme projem rüzgâr tünelinde küçük bir kanat profilinin titreşimini ölçmek.", "projects"],
  ["thesis-advisor", "Thesis advisor", "My advisor Prof. Ertan wants the vibration chapter before the end of January.", "projects"],
  ["printer", "3D printer nozzle", "The 3D printer has a 0.6 mm hardened nozzle now, PETG prints best at 245 degrees.", "learning"],
  ["drone", "Drone frame decision", "I decided to build the drone frame from carbon tubes instead of printing it, because printed arms cracked twice.", "decisions"],
  ["drone-battery", "Drone battery", "The drone uses a 4S 5200 mAh pack and flies about 17 minutes.", "projects"],
  ["bank", "Banka değişikliği", "Garanti yerine Enpara kullanmaya karar verdim çünkü havale ücreti yok.", "decisions"],
  ["stand-idea", "Ramen standı fikri", "Yazın sahilde küçük bir ramen standı açmayı düşünüyorum, en büyük sorun belediye izni.", "projects"],
  ["stand-supplier", "Noodle supplier", "The noodle supplier in Gaziemir asked 38 lira per portion for 500 portions.", "projects"],
  ["guitar", "Learning guitar", "I started learning the guitar in October, currently stuck on barre chords.", "learning"],
  ["german", "Almanca kursu", "Almanca kursum cumartesi sabahları, B1 sınavına nisanda gireceğim.", "learning"],
  ["cat", "Cat", "Our cat Pamuk is nine and has to eat kidney diet food.", "life"],
  ["glasses", "Glasses prescription", "My glasses are -2.25 left and -1.75 right.", "life"],
  ["wifi-box", "Router place", "The router is behind the bookshelf because the study had no signal.", "life"],
  ["insurance", "Kasko yenileme", "Kasko poliçem 3 Şubat'ta bitiyor, geçen yıl Allianz'dan yaptırmıştım.", "life"],
  ["passport", "Pasaport süresi", "Pasaportumun süresi 2028 Ağustos'ta doluyor.", "life"],
  ["book", "Book lent to Bora", "I lent Bora my copy of The Left Hand of Darkness and want it back.", "people"],
  ["bora-job", "Bora's work", "Bora works night shifts as a nurse, so call him after 14:00.", "people"],
  ["dad-health", "Babamın tansiyonu", "Babam tansiyon ilacına başladı, tuzu azaltması gerekiyor.", "people"],
  ["sleep", "Uyku düzeni", "Gece ikiden önce uyuyamıyorum, sabah toplantılarını on birden sonraya koymak istiyorum.", "preferences"],
  ["news-topics", "News interests", "I care about space launches and battery research, not about football.", "preferences"],
  ["server", "Home server", "The home server is a small fanless box with 32 GB of memory, backups run every Sunday night.", "projects"],
  ["garden", "Balkon domatesleri", "Balkondaki domatesler kurudu, bu yıl damla sulama deneyeceğim.", "life"],
  ["trip-japan", "Japan trip plan", "We plan to visit Japan in the second half of October, Kyoto first and then Kanazawa.", "decisions"],
  ["trip-budget", "Trip budget", "The most we want to spend on the autumn holiday is 3,200 euros for two people.", "decisions"],
  ["shoes", "Ayakkabı numarası", "Koşu ayakkabısında 44 numara giyiyorum, normal ayakkabıda 43.", "preferences"],
  ["monitor", "Monitor choice", "I returned the ultrawide monitor and kept the 27 inch 4K one, text was blurry on the other.", "decisions"],
  ["interview", "Job interview", "I have a second interview with a satellite company in Ankara, they asked for a portfolio.", "projects"],
];

/** Old values replaced by newer ones. */
export const replaced = [
  ["car-old", "Car", "I drive a red 2009 Fiat Punto.", "life", "car"],
  ["gym-old", "Gym days", "I go to the climbing gym on Tuesdays and Fridays.", "life", "gym"],
];

export const questions = [
  // words
  ["When does my dentist work?", ["dentist"], "words"],
  ["What tyres does my car have and where are the winter ones?", ["car"], "words"],
  ["Ev sahibi kombi için ne demişti?", ["landlord"], "words"],
  ["What nozzle is on the 3D printer?", ["printer"], "words"],
  ["Kasko ne zaman bitiyor?", ["insurance"], "words"],
  ["How long does the drone fly on one battery?", ["drone-battery"], "words"],
  ["What did the noodle supplier ask per portion?", ["stand-supplier"], "words"],
  ["Almanca sınavına ne zaman gireceğim?", ["german"], "words"],
  ["What does Kerem do in Lisbon?", ["friend-izmir"], "words"],
  ["Which days do I go climbing?", ["gym"], "words"],
  // form
  ["Annemi doğum gününde ne zaman arayayım?", ["mum-birthday"], "form"],
  ["Balkondaki domateslere bu sene ne yapacaktım?", ["garden"], "form"],
  ["Pasaportum ne zamana kadar geçerli?", ["passport"], "form"],
  ["Kirayı hangi gün ödüyorum?", ["rent"], "form"],
  ["Ramen standının önündeki en büyük engel neydi?", ["stand-idea"], "form"],
  ["Ayakkabı alacağım, numaram kaçtı?", ["shoes"], "form"],
  ["Bankamı neden değiştirmiştim?", ["bank"], "form"],
  ["Bitirme projemde neyi ölçüyorum?", ["thesis"], "form"],
  ["Did I ever get my books back from Bora?", ["book"], "form"],
  ["Is the server backed up?", ["server"], "form"],
  // meaning
  ["Someone offered me praline chocolate, can I have it?", ["nut-allergy"], "meaning"],
  ["Which optical lens strength should I order?", ["glasses"], "meaning"],
  ["What pet do we have and what does it eat?", ["cat"], "meaning"],
  ["Can we schedule the call for 9 am?", ["sleep"], "meaning"],
  ["What is the maximum we can pay for the vacation?", ["trip-budget"], "meaning"],
  ["Why not just print the quadcopter arms?", ["drone"], "meaning"],
  ["Babama akşam yemeğinde turşu versem olur mu?", ["dad-health"], "meaning"],
  ["Which instrument am I practising?", ["guitar"], "meaning"],
  ["What kind of latte should I order for myself?", ["coffee"], "meaning"],
  ["Which screen did I keep in the end?", ["monitor"], "meaning"],
  // cross
  ["When is my mother's birthday?", ["mum-birthday"], "cross"],
  ["Kız kardeşimin düğünü ne zaman?", ["sister-wedding"], "cross"],
  ["How much rent do I pay?", ["rent"], "cross"],
  ["Which seat should you book for my flight?", ["window-seat"], "cross"],
  ["Bora'yı saat kaçta arayabilirim?", ["bora-job"], "cross"],
  ["Bisiklet sürünce neremde ağrı oluyordu?", ["cycling-knee"], "cross"],
  ["Tez danışmanım ne istiyor, ne zamana kadar?", ["thesis-advisor"], "cross"],
  ["Japonya'ya ne zaman gidiyoruz?", ["trip-japan"], "cross"],
  ["When does my car insurance run out?", ["insurance"], "cross"],
  ["İş görüşmem hangi şirketleydi?", ["interview"], "cross"],
  // none: nothing in memory helps
  ["hey", [], "none"],
  ["Thanks, that's great!", [], "none"],
  ["What is 17 times 23?", [], "none"],
  ["Tamam teşekkürler, sonra devam ederiz", [], "none"],
  ["Translate 'good evening' into Spanish.", [], "none"],
  ["What's the capital of Mongolia?", [], "none"],
  ["Bana bir fıkra anlat", [], "none"],
  ["Can you make that a bit shorter?", [], "none"],
  ["How do I reverse a list in Python?", [], "none"],
  ["Ok do it", [], "none"],
  ["Who won the Nobel prize in physics in 1921?", [], "none"],
  ["Şunu bir daha yazar mısın?", [], "none"],
];

/** Ordinary chats and notes around the facts, all different, none an answer. */
export function filler(notes, chats) {
  const places = ["harbour", "library", "workshop", "museum", "station", "market", "bridge", "castle", "airfield", "aquarium", "theatre", "quarry"];
  const subjects = ["solar panel mounting", "sourdough starter", "pump efficiency", "keyboard switches", "tax form", "bearing noise", "photo backup", "marathon results", "chess opening", "paint drying", "soldering iron", "garage door", "rust borrow checker", "kettle descaling", "satellite tracking", "heat exchanger", "podcast editing", "bicycle chain", "irrigation valve", "font licence"];
  const konular = ["güneş paneli montajı", "ekşi maya", "pompa verimi", "klavye tuşları", "vergi formu", "rulman sesi", "fotoğraf yedeği", "maraton sonuçları", "satranç açılışı", "boya kuruması", "havya ucu", "garaj kapısı", "çaydanlık kireci", "uydu takibi", "ısı eşanjörü", "podcast kurgusu", "bisiklet zinciri", "sulama vanası", "yazı tipi lisansı", "akvaryum filtresi"];
  const pick = (list, i, step) => list[(i * step + Math.floor(i / list.length)) % list.length];
  return {
    notes: Array.from({length: notes}, (_, i) => i % 2
      ? {id: `filler-note-${i}`, title: `${pick(subjects, i, 7)} ${i}`, body: `Read about ${pick(subjects, i, 7)} near the ${pick(places, i, 5)}. Attempt ${i} took ${3 + i % 9} hours and the result was ${i % 3 ? "acceptable" : "poor"}.`}
      : {id: `filler-note-${i}`, title: `${pick(konular, i, 7)} ${i}`, body: `${pick(konular, i, 7)} hakkında okudum. ${i}. deneme ${3 + i % 9} saat sürdü, sonuç ${i % 3 ? "idare eder" : "kötü"} çıktı.`}),
    chats: Array.from({length: chats}, (_, i) => ({
      key: `filler-chat-${i}`,
      user: i % 2 ? `Can you explain ${pick(subjects, i, 3)} to me and what I should do when it goes wrong at the ${pick(places, i, 7)}?` : `${pick(konular, i, 3)} nasıl çalışıyor, ters giderse ne yapmam gerekiyor?`,
      assistant: (i % 2 ? `Here is how ${pick(subjects, i, 3)} works in short. You should first check the simple things and have a look at the date, the time and what changed. ` : `${pick(konular, i, 3)} kısaca şöyle çalışır. Önce basit şeylere bak, ne zaman ve hangi gün başladığını not et. `).repeat(6 + i % 12),
    })),
  };
}
