import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm,mkdir,readFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {expandKnowledgeLinks} from '../packages/harness-overlay/src/host/knowledge-retrieval.ts';
import {validateMemories} from '../packages/harness-overlay/src/host/knowledge-distillation.ts';
import {KnowledgeStore} from '../packages/harness-overlay/src/host/knowledge-store.ts';
import {KnowledgeAssets} from '../packages/harness-overlay/src/host/knowledge-assets.ts';

const note=(id,score,extra={})=>({id,title:id,body:id,modifiedAt:1,retrieval:{kind:'lexical',score},...extra});

test('search follows saved links one hop from the best hits, at half their score',()=>{
  const ranked=[note('a',.03),note('b',.02)],all=[note('a',0),note('b',0),note('c',0),note('d',0)].map(({retrieval,...n})=>n);
  const result=expandKnowledgeLinks(ranked,all,[{source:'a',target:'c'},{source:'x',target:'y'}],5);
  assert.deepEqual(result.map(n=>n.id),['a','b','c']);
  assert.equal(result[2].retrieval.kind,'linked');assert.equal(result[2].retrieval.via,'a');assert.equal(result[2].retrieval.score,.015);
  assert.deepEqual(expandKnowledgeLinks(ranked,all,[{source:'a',target:'c'}],2).map(n=>n.id),['a','b'],'The limit still holds');
  assert.equal(expandKnowledgeLinks(ranked,all,[],5),ranked);
});

test('a newer memory marks the older one outdated without rewriting it; an undone replacement does not count',async t=>{
  const root=await mkdtemp(join(tmpdir(),'hub-supersede-'));t.after(()=>rm(root,{recursive:true,force:true}));
  const store=new KnowledgeStore(join(root,'vault'),join(root,'store'));await mkdir(join(root,'store'),{recursive:true});
  const old={id:'memory-'+'a'.repeat(32),title:'Lives in Istanbul'},current={id:'memory-'+'b'.repeat(32),title:'Lives in Ankara'};
  await store.recordSupersessions([{oldId:old.id,newId:current.id,revision:'r1',at:Date.parse('2026-12-03T10:00:00Z')}]);
  const outdated=await store.outdated([old,current]);
  assert.deepEqual(outdated.get(old.id),{by:current.id,title:'Lives in Ankara',at:Date.parse('2026-12-03T10:00:00Z')});
  assert.equal(outdated.has(current.id),false);
  assert.equal((await store.outdated([old])).size,0,'If the newer note was undone, the old one is current again');
  assert.equal(JSON.parse(await readFile(join(root,'store','supersessions.json'),'utf8')).length,1);
});

test('the librarian may name an earlier memory a new one replaces, and nothing else',()=>{
  const source={id:'s',channel:'native',content:'',authorRole:'user',spans:[{role:'user',text:'Artık Ankara’da yaşıyorum, taşındım.'}]};
  validateMemories([{title:'Lives in Ankara',category:'life',evidence:'Artık Ankara’da yaşıyorum',supersedes:'memory-'+'a'.repeat(32)}],source);
  assert.throws(()=>validateMemories([{title:'Lives in Ankara',category:'life',evidence:'Artık Ankara’da yaşıyorum',supersedes:'conversation-x'}],source),/earlier extracted memory/);
});

test('image text is read once and kept by the file hash with the reader that made it',{skip:process.platform!=='win32'},async t=>{
  const root=await mkdtemp(join(tmpdir(),'hub-ocr-'));t.after(()=>rm(root,{recursive:true,force:true}));
  const assets=new KnowledgeAssets(join(root,'vault'),join(root,'store'));
  // A 1x1 PNG has no text: the read finishes with nothing and is remembered.
  const png=Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==','base64');
  const asset=await assets.save(png,'dot.png');
  assert.equal(await assets.extract(asset),'');
  const saved=JSON.parse(await readFile(join(root,'store','derived',asset.id+'.ocr.json'),'utf8'));
  assert.equal(saved.extractor,'windows-ocr-1');assert.equal(saved.assetId,asset.id);
});
