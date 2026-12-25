/**
 * Word matching for Knowledge search, in English and Turkish.
 *
 * Whole words are compared, not letters inside other words ("is" is not in
 * "this"). Turkish endings are allowed for ("kirayı" finds "kiram"), and so is
 * typing without Turkish letters ("dogum gunu" finds "doğum günü").
 */

/** Words that say nothing about the subject, already folded. */
const COMMON=new Set((
  "a an the and or but nor so if then than that this these those there here it its he him his she her hers they them their we us our ours you your yours my mine me i "+
  "is are was were be been being am do does did done doing have has had having can could will would shall should may might must "+
  "of in on at to for from by with without about into onto over under off out up down as per via not no yes "+
  "what which who whom whose when where why how much many any some all both each every other another such only just also too very really still even ever never again already yet "+
  "get got give let make made want need know think say said tell told please thanks thank ok okay hey hi hello great good nice sure well thing things stuff something anything nothing everything one ones "+
  "bit more less most least same own don doesn didn isn aren wasn won ll ve re "+
  "ben sen o biz siz onlar bana sana ona bize size onlara beni seni onu bizi sizi onlari benim senin onun bizim sizin onlarin bende sende onda benden senden ondan "+
  "bir bu su sey seyi seyler ve veya ya da de ile icin ama fakat cunku eger gibi kadar daha en cok az her hic hep bazi tum butun ayni diger baska sadece bile artik henuz hala yine tekrar bir "+
  "ne nasil neden niye nicin nerede nereye nereden hangi hangisi kim kime kimin kac kaca kacta zaman mi mu misin misin musun miyim muyum miydi muydu "+
  "var yok evet hayir tamam olur olsun oldu olan olarak olacak olabilir oluyor olmaz degil idi imis ise iste sonra once simdi boyle soyle oyle bunu sunu bunun sunun bunlar sunlar burada surada orada "+
  "lazim gerek gerekiyor istiyorum ister istersen edebilir eder misin yapar yap yapayim et tesekkurler tesekkur sagol merhaba selam lutfen hadi peki haydi yani falan filan gun devam eder ederiz edelim edeyim"
).split(/\s+/));

/** One spelling for search: lower case, no accents, dotted and dotless i alike. */
export const foldKnowledgeText=(text:string)=>text.normalize("NFKC").toLocaleLowerCase("tr").normalize("NFD").replace(/\p{M}+/gu,"").replace(/ı/g,"i");
/** Words of a text; an ending after an apostrophe ("Bora'yı", "HUB's") is dropped. */
const wordsOf=(text:string)=>foldKnowledgeText(text).replace(/(?<=[\p{L}\p{N}])['’`]\p{L}{1,6}(?![\p{L}\p{N}])/gu," ").match(/[\p{L}\p{N}]+/gu)??[];
/** The words of a question that carry its subject. */
export const knowledgeQueryWords=(query:string)=>[...new Set(wordsOf(query))].filter(w=>w.length>=2&&w.length<=40&&!COMMON.has(w)).slice(0,80);

/** The different words of a text, grouped by their first three letters. */
export type KnowledgeWords=Map<string,Set<string>>;
export const wordStart=(word:string)=>word.slice(0,3);
export function knowledgeWords(text:string):KnowledgeWords{
  const words:KnowledgeWords=new Map();
  for(const word of wordsOf(text)){const start=wordStart(word);let group=words.get(start);if(!group)words.set(start,group=new Set());group.add(word);}
  return words;
}

/** 1 for the same word, less for another form of it, 0 for a different word. */
export function sameWord(asked:string,word:string){
  if(asked===word)return 1;
  if(/\p{N}/u.test(asked)||/\p{N}/u.test(word))return 0;
  const short=Math.min(asked.length,word.length),long=Math.max(asked.length,word.length);let shared=0;
  while(shared<short&&asked[shared]===word[shared])shared++;
  // "cat" and "cats"; other three-letter beginnings are mostly chance.
  if(shared===3)return short===3&&long===4&&(asked.endsWith("s")||word.endsWith("s"))?.8:0;
  if(shared<4)return 0;
  if(shared===short)return shared/long>=.5?.85:.4;
  return shared/long>=.6?.7:0;
}
/** Best match of an asked word among the words of a text. */
export function matchWord(asked:string,words:KnowledgeWords){
  let best=0;
  for(const word of words.get(wordStart(asked))??[]){best=Math.max(best,sameWord(asked,word));if(best===1)break;}
  return best;
}

/**
 * Scores texts by how much of the question they cover; rare words count more
 * than common ones. `share` is that coverage from 0 to 1, comparable between
 * questions, so weak matches can be left out instead of always filling a list.
 */
export function rankWords<T extends {title:KnowledgeWords;body:KnowledgeWords;length:number}>(asked:readonly string[],texts:readonly T[],total=texts.length){
  total=Math.max(total,50); // in a handful of notes every word looks common
  const matches=texts.map(text=>asked.map(word=>({title:matchWord(word,text.title),body:matchWord(word,text.body)})));
  const weight=asked.map((_,i)=>{const seen=matches.reduce((n,m)=>n+(m[i]!.title||m[i]!.body?1:0),0);return Math.log(1+(total-seen+.5)/(seen+.5));});
  const all=weight.reduce((a,b)=>a+b,0)||1;
  return texts.map((text,t)=>{
    let share=0,score=0;
    for(let i=0;i<asked.length;i++){const m=matches[t]![i]!;share+=weight[i]!*Math.max(m.title,m.body);score+=weight[i]!*Math.max(m.title*1.4,m.body);}
    // A long chat mentions many things in passing.
    const long=1+Math.log1p(text.length/1500)*.2;
    return {text,share:share/all/long,score:score/all/long};
  });
}
