import test from 'node:test';import assert from 'node:assert/strict';
import {createServer,request} from 'node:http';import {once} from 'node:events';import {randomUUID,createHash} from 'node:crypto';
import {mkdtemp,rm,readFile,readdir} from 'node:fs/promises';import {tmpdir} from 'node:os';import {join,dirname,basename} from 'node:path';
import {KnowledgeAssets} from '../packages/harness-overlay/src/host/knowledge-assets.ts';
import {createUploadsHandler} from '../packages/harness-overlay/src/host/uploads.ts';
import {prepareVoiceShare} from '../packages/harness-overlay/src/host/voice-media.ts';
const png=Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aUkcAAAAASUVORK5CYII=','base64');
async function fixture(t,ports={}){
 const root=await mkdtemp(join(tmpdir(),'hub-eval-uploads-')),assets=new KnowledgeAssets(join(root,'vault'),join(root,'state'));let imageSaves=0;
 const handler=createUploadsHandler({assets,reject:req=>req.headers.cookie==='fixture=1'?undefined:401,session:async id=>id==='hub-eval-upload',saveImages:async items=>{imageSaves++;assert.deepEqual(items[0].data,png);return [{attachmentId:'a'.repeat(64),mediaType:'image/png',width:1,height:1,bytes:png.length}];},...ports});
 const server=createServer((req,res)=>void handler(req,res));server.listen(0,'127.0.0.1');await once(server,'listening');const url=`http://127.0.0.1:${server.address().port}/api/hub/uploads`;
 t.after(async()=>{server.closeAllConnections();await new Promise(r=>server.close(r));assert.equal(dirname(root),tmpdir());assert.ok(basename(root).startsWith('hub-eval-uploads-'));await rm(root,{recursive:true,force:true,maxRetries:10,retryDelay:50});});
 const upload=(data=png,id=randomUUID(),name='Fixture.png',headers={})=>fetch(url,{method:'POST',headers:{cookie:'fixture=1','x-hub-upload':'1','x-hub-upload-id':id,'x-hub-session':'hub-eval-upload','x-hub-file-name':encodeURIComponent(name),...headers},body:data});
 return {assets,url,upload,get imageSaves(){return imageSaves;}};
}
test('real binary uploads retain originals, native images and replay-safe session-owned receipts after restart',async t=>{
 const f=await fixture(t),id=randomUUID(),responses=await Promise.all([f.upload(png,id),f.upload(png,id)]);assert.deepEqual(responses.map(r=>r.status),[200,200]);assert.equal(f.imageSaves,1);
 const result=await responses[0].json();assert.equal(result.image,true);assert.match(result.text,new RegExp(id));assert.doesNotMatch(result.text,/C:\\|base64/);
 const cold=new KnowledgeAssets(f.assets.vault,f.assets.root),receipt=await cold.upload(id);assert.equal(receipt.sessionId,'hub-eval-upload');assert.equal(receipt.image.attachmentId,'a'.repeat(64));
 const original=await cold.get(receipt.assetId);assert.deepEqual(await readFile(await cold.path(original.path)),png);
 const download=await fetch(f.url+'/'+id,{headers:{cookie:'fixture=1'}});assert.equal(download.status,200);assert.match(download.headers.get('content-disposition'),/^attachment;/);assert.equal(download.headers.get('x-content-type-options'),'nosniff');assert.deepEqual(Buffer.from(await download.arrayBuffer()),png);
 assert.equal((await f.upload(Buffer.from('different'),id,'Other.txt')).status,409);
 assert.equal((await cold.uploadedAssets('another-session',result.text)).length,0);assert.equal((await cold.uploadedAssets('hub-eval-upload',result.text))[0].id,original.id);
});

test('native-to-composer handoff reads only the exact session receipt and cannot expose content or start work',async t=>{
 const f=await fixture(t),receipt=await(await f.upload(Buffer.from('private fixture original'),randomUUID(),'Notes.txt')).json();
 const headers={cookie:'fixture=1','x-hub-upload':'1','x-hub-upload-id':receipt.id,'x-hub-session':'hub-eval-upload'};
 const get=extra=>fetch(f.url+'/draft',{headers:{...headers,...extra}});
 const r=await get();assert.equal(r.status,200);assert.equal(r.headers.get('cache-control'),'no-store');
 assert.deepEqual(await r.json(),{id:receipt.id,sessionId:'hub-eval-upload',name:'Notes.txt',bytes:24,mediaType:'text/plain',image:false});
 assert.equal((await get({cookie:''})).status,401);assert.equal((await get({'sec-fetch-site':'cross-site'})).status,403);
 assert.equal((await get({'x-hub-upload':'0'})).status,403);assert.equal((await get({'x-hub-session':'other'})).status,404);
 assert.equal((await get({'x-hub-upload-id':randomUUID()})).status,404);assert.equal(f.imageSaves,0);
});
test('documents have bounded untrusted previews, unknown files remain honest, and transport guards fail closed',async t=>{
 const f=await fixture(t),text=await (await f.upload(Buffer.from('A real bilingual fixture: merhaba / hello.'),randomUUID(),'Notes.txt')).json();assert.match(text.text,/BEGIN UNTRUSTED FILE CONTENT/);assert.match(text.text,/merhaba \/ hello/);
 const unknown=await (await f.upload(Buffer.from('fixture binary'),randomUUID(),'Original.bin')).json();assert.match(unknown.text,/no local text preview/);assert.equal(unknown.image,false);
 assert.equal((await f.upload(png,randomUUID(),'X.png',{cookie:''})).status,401);assert.equal((await f.upload(png,randomUUID(),'X.png',{'sec-fetch-site':'cross-site'})).status,403);
 assert.equal((await f.upload(png,randomUUID(),'X.png',{'x-hub-upload':'0'})).status,403);assert.equal((await f.upload(png,randomUUID(),'X.png',{'x-hub-session':'other'})).status,404);
 assert.equal((await f.upload(Buffer.alloc(0))).status,400);assert.equal((await f.upload(Buffer.alloc(25_000_001),'f'.repeat(36))).status,400);
 assert.equal((await f.upload(Buffer.alloc(25_000_001))).status,413);assert.equal((await fetch(f.url+'/not-a-receipt',{headers:{cookie:'fixture=1'}})).status,404);
});
test('voice sharing validates ownership and HUB vision before admitting a text-only Mira request',async t=>{
 const f=await fixture(t),result=await (await f.upload()).json();let modalities=['text','image'];
 const ctx={get:name=>name==='hubKnowledgeAssets'?{assets:f.assets}:undefined,hubCharacters:{voiceTarget:()=>({name:'HUB',route:{provider:'fixture',model:'vision'}})},llm:{resolveModelInfo:async()=>({inputModalities:modalities})}};
 const text=await prepareVoiceShare(ctx,'hub-eval-upload',[result.id],'Read the label');assert.match(text,/Read the label/);assert.match(text,/hub_task/);assert.match(text,/HUB_ATTACHMENT/);assert.doesNotMatch(text,/attachmentId|base64/);
 await assert.rejects(prepareVoiceShare(ctx,'other',[result.id],''),/another conversation/);modalities=['text'];await assert.rejects(prepareVoiceShare(ctx,'hub-eval-upload',[result.id],''),/vision model/);
 const doc=await (await f.upload(Buffer.from('test file'),randomUUID(),'Doc.txt')).json();assert.match(await prepareVoiceShare(ctx,'hub-eval-upload',[doc.id],''),/test file/);
});
const sha=data=>createHash('sha256').update(data).digest('hex');
function parts(f,data,id=randomUUID(),name='Big.txt'){
 const headers=offset=>({cookie:'fixture=1','x-hub-upload':'1','x-hub-upload-id':id,'x-hub-session':'hub-eval-upload','x-hub-file-name':encodeURIComponent(name),'x-hub-upload-total':String(data.length),'x-hub-upload-hash':sha(data),'x-hub-upload-offset':String(offset)});
 return {id,headers,put:(from,to,extra={})=>fetch(f.url+'/part',{method:'POST',headers:{...headers(from),...extra},body:data.subarray(from,to)}),ask:()=>fetch(f.url+'/part',{headers:headers(0)})};
}
test('a large file goes on where the connection dropped and arrives whole',async t=>{
 const f=await fixture(t),data=Buffer.alloc(30_000_000,'long recording of the garden project. '),p=parts(f,data);
 assert.deepEqual(await (await p.put(0,7_000_000)).json(),{received:7_000_000,total:data.length,done:false});
 // A connection that dies in the middle of a part keeps what arrived.
 await new Promise(done=>{const req=request(f.url+'/part',{method:'POST',headers:{...p.headers(7_000_000),'content-length':8_000_000}});req.on('error',()=>{});req.write(data.subarray(7_000_000,9_000_000),()=>setTimeout(()=>{req.destroy();done();},300));});
 let at=0;for(let n=0;n<50&&at<=7_000_000;n++){at=(await (await p.ask()).json()).received;await new Promise(r=>setTimeout(r,20));}
 assert.ok(at>7_000_000&&at<=9_000_000,'got '+at);
 assert.equal((await (await p.put(0,1000)).json()).received,at,'a wrong place is answered with the right one');
 let last;for(;at<data.length;at=last.received)last=await (await p.put(at,at+8_000_000)).json();
 assert.equal(last.done,true);assert.equal(last.receipt.name,'Big.txt');
 assert.deepEqual((await f.assets.read((await f.assets.get(sha(data))).path)).bytes,data);assert.deepEqual(await readdir(join(f.assets.root,'upload-parts')),[]);
 assert.equal((await (await p.put(0,1000)).json()).done,true,'asking again after success is harmless');
 // The same file in another message does not travel again.
 assert.equal((await (await parts(f,data).ask()).json()).done,true);
});
test('parts are checked: size, owner, content and permission',async t=>{
 const f=await fixture(t),data=Buffer.from('small sample'),p=parts(f,data);
 assert.equal((await p.put(0,5,{'x-hub-upload':'0'})).status,403);assert.equal((await p.put(0,5,{cookie:''})).status,401);
 assert.equal((await p.put(0,5,{'x-hub-upload-total':'200000001'})).status,413);assert.equal((await p.put(0,5,{'x-hub-session':'other'})).status,404);
 assert.equal((await p.put(0,5)).status,200);assert.equal((await p.put(5,12,{'x-hub-upload-hash':sha('else')})).status,409);
 const bad=parts(f,data);assert.equal((await bad.put(0,12,{'x-hub-upload-hash':'0'.repeat(64)})).status,422);
 assert.equal((await bad.put(0,12)).status,200,'after a damaged transfer the file can be sent again');
});
test('a message with files is delivered once, with their text and pictures',async t=>{
 const got=[];const f=await fixture(t,{prompt:async request=>{got.push(request);await new Promise(r=>setTimeout(r,30));return {accepted:true};}});
 const doc=await (await f.upload(Buffer.from('The tent is in the attic.'),randomUUID(),'Camping.txt')).json(),photo=await (await f.upload()).json();
 const body={requestId:randomUUID(),sessionId:'hub-eval-upload',text:'Where is it?',uploads:[doc.id,photo.id],mode:'queue'};
 const post=value=>fetch(f.url+'/send',{method:'POST',headers:{cookie:'fixture=1','x-hub-upload':'1'},body:JSON.stringify(value)});
 const answers=await Promise.all([post(body),post(body)]);assert.deepEqual(answers.map(r=>r.status),[200,200]);assert.equal((await post(body)).status,200);assert.equal(got.length,1);
 const [text,image]=got[0].content;assert.match(text.text,/^Where is it\?\n\nUser attachment: Camping\.txt\n/);assert.match(text.text,/tent is in the attic/);assert.equal(image.data,png.toString('base64'));assert.equal(got[0].content.length,2);
 assert.equal((await post({...body,requestId:randomUUID(),uploads:[randomUUID()]})).status,404);assert.equal((await post({...body,requestId:randomUUID(),text:'',uploads:[]})).status,400);assert.equal(got.length,1);
});
test('a refused message says why and can be sent again',async t=>{
 let refuse=true;const f=await fixture(t,{prompt:async()=>{if(refuse)throw Object.assign(Error('x'),{code:'session/attachment-invalid',data:{reason:'MODEL_DOES_NOT_SUPPORT_IMAGES'}});return {accepted:true};}});
 const photo=await (await f.upload()).json(),body=JSON.stringify({requestId:randomUUID(),sessionId:'hub-eval-upload',uploads:[photo.id]}),post=()=>fetch(f.url+'/send',{method:'POST',headers:{cookie:'fixture=1','x-hub-upload':'1'},body});
 const no=await post();assert.equal(no.status,422);assert.match((await no.json()).error,/cannot see pictures/);refuse=false;assert.equal((await post()).status,200);
});
test('the phone can ask how far reading is, and why a file cannot be read',async t=>{
 const f=await fixture(t),ask=async id=>(await fetch(f.url+'/state',{headers:{cookie:'fixture=1','x-hub-upload':'1','x-hub-upload-id':id,'x-hub-session':'hub-eval-upload','x-hub-upload-wait':'5'}})).json();
 const doc=await (await f.upload(Buffer.from('hello there'),randomUUID(),'a.txt')).json();assert.deepEqual(await ask(doc.id),{state:'ready',characters:11});
 const old=await (await f.upload(Buffer.from([1,0,2]),randomUUID(),'Letter.doc')).json();assert.match((await ask(old.id)).reason,/old Office format/);
});
test('the same file sent twice is kept once with the conversation',async t=>{
 const names=[];const f=await fixture(t,{kept:async(_session,name)=>{names.push(name);}});await f.upload();await f.upload();assert.deepEqual(names,['Fixture.png']);
});