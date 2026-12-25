import test from 'node:test';import assert from 'node:assert/strict';
import {createRequire} from 'node:module';import {pathToFileURL} from 'node:url';import {randomUUID,createHash} from 'node:crypto';
import {mkdtemp,rm} from 'node:fs/promises';import {tmpdir} from 'node:os';import {join} from 'node:path';
import {KnowledgeAssets} from '../packages/harness-overlay/src/host/knowledge-assets.ts';
import {createUploadsHandler,registerUploads} from '../packages/harness-overlay/src/host/uploads.ts';
import {registerAppFiles} from '../packages/harness-overlay/src/host/apps.ts';

// HUB's own web server, not a stand-in: which paths reach a route is decided there.
async function realServer(t){
 const at=new URL('../vendor/deepseek-harness/packages/host/webserver/package.json',import.meta.url),{Context}=await import(pathToFileURL(createRequire(at).resolve('@deepseek-ai/cordis')).href),{WebServer}=await import(new URL('./lib/index.js',at).href);
 const ctx=new Context(),fiber=ctx.plugin(WebServer,{host:'127.0.0.1',port:0,compression:'none'});await fiber;
 t.after(()=>fiber.dispose());
 return {server:ctx.webServer,url:`http://127.0.0.1:${ctx.webServer.port}`};
}

test('a photo or file reaches its chat through the real web server, in parts and whole',async t=>{
 const root=await mkdtemp(join(tmpdir(),'hub-eval-routes-'));t.after(()=>rm(root,{recursive:true,force:true,maxRetries:10,retryDelay:50}));
 const {server,url}=await realServer(t),assets=new KnowledgeAssets(join(root,'vault'),join(root,'state')),sent=[];
 t.after(registerUploads(server,createUploadsHandler({assets,reject:()=>undefined,session:async id=>id==='session-fixture',saveImages:async()=>[],prompt:async request=>{sent.push(request);return {accepted:true};}})));
 const data=Buffer.from('a small note for the garden'),id=randomUUID(),base=url+'/api/hub/uploads';
 const headers={'x-hub-upload':'1','x-hub-upload-id':id,'x-hub-session':'session-fixture','x-hub-file-name':'note.txt','x-hub-upload-total':String(data.length),'x-hub-upload-hash':createHash('sha256').update(data).digest('hex'),'x-hub-upload-offset':'0'};
 assert.deepEqual(await (await fetch(base+'/part',{headers})).json(),{received:0,total:data.length,done:false});
 const put=await fetch(base+'/part',{method:'POST',headers,body:data});assert.equal(put.status,200);assert.equal((await put.json()).done,true);
 for(const step of ['/state','/draft'])assert.equal((await fetch(base+step,{headers})).status,200,step);
 const whole=await fetch(base,{method:'POST',headers:{...headers,'x-hub-upload-id':randomUUID()},body:data});assert.equal(whole.status,200);
 const send=await fetch(base+'/send',{method:'POST',headers:{'x-hub-upload':'1'},body:JSON.stringify({requestId:randomUUID(),sessionId:'session-fixture',text:'What is this?',uploads:[id]})});
 assert.equal(send.status,200);assert.equal(sent.length,1);
 const original=await fetch(base+'/'+id);assert.equal(original.status,200);assert.deepEqual(Buffer.from(await original.arrayBuffer()),data);
});

test('an app HUB built opens at its own address through the real web server',async t=>{
 const {server,url}=await realServer(t),seen=[];
 t.after(registerAppFiles(server,async(req,res)=>{seen.push(req.url);res.end('app');}));
 const id=randomUUID();
 for(const path of ['/apps/run/'+id,'/apps/','/apps/manifest.webmanifest'])assert.equal((await fetch(url+path)).status,200,path);
 assert.deepEqual(seen,['/apps/run/'+id,'/apps/','/apps/manifest.webmanifest']);
 assert.equal((await fetch(url+'/appsomething')).status,404);
});
