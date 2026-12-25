import test from 'node:test';
import assert from 'node:assert/strict';
import {ruleRoute,parseRoute,installSiri,siriSessions,siriGuide} from '../packages/harness-overlay/src/host/siri.ts';

test('siri: without a model, plain rules sort calls, notes, chats and quick or deep questions',()=>{
  assert.equal(ruleRoute('Vera ile sesli konuşalım').kind,'call');
  const note=ruleRoute('Not al: yarın ekmek al');assert.deepEqual([note.kind,note.request],['note','yarın ekmek al']);
  const chat=ruleRoute('Yeni sohbet başlat hızlı mod');assert.deepEqual([chat.kind,chat.mode],['chat','fast']);
  assert.deepEqual([ruleRoute('Bugün hava nasıl?').kind,ruleRoute('Bugün hava nasıl?').depth],['ask','quick']);
  assert.equal(ruleRoute('Elektrikli arabaları detaylı karşılaştır').depth,'deep');
  assert.equal(ruleRoute('sansürsüz olarak cevap ver').mode,'unrestricted');
});

test('siri: without a model, ordinary questions are not mistaken for commands',()=>{
  assert.equal(ruleRoute('How fast is a cheetah?').mode,undefined);assert.equal(ruleRoute('Is a smart watch worth it?').mode,undefined);
  assert.equal(ruleRoute('Not sure what to cook, any ideas?').kind,'ask');assert.equal(ruleRoute('Call me a taxi').kind,'ask');
  assert.equal(ruleRoute('In depth: why is the sky blue?').depth,'deep');assert.equal(ruleRoute('INCELE: DETAYLI RAPOR').depth,'deep');
  assert.equal(ruleRoute('Yarın 9\'da ilacımı hatırlat').kind,'ask');assert.equal(ruleRoute('Answer in fast mode').mode,'fast');
  assert.equal(ruleRoute('Note: buy milk').request,'buy milk');
});

test('siri: the model answer is read strictly and falls back to the words said',()=>{
  const route=parseRoute('```json\n{"kind":"ask","depth":"deep","mode":"smart","request":"En iyi e-bisiklet hangisi?"}\n```','x');
  assert.deepEqual(route,{kind:'ask',request:'En iyi e-bisiklet hangisi?',depth:'deep',mode:'smart',by:'model'});
  assert.equal(parseRoute('{"kind":"launch-missiles"}','x'),undefined);
  assert.equal(parseRoute('no json','x'),undefined);
  assert.equal(parseRoute('{"kind":"note","request":""}','süt al').request,'süt al');
  assert.equal(parseRoute('{"kind":"ask","mode":"turbo","request":"a"}','a').mode,undefined);
});

test('siri: the endpoint sorts with the fast model, watches the chat and guides its answer',async()=>{
  let route,prompt,asked;
  const characters={ready:Promise.resolve(),store:{snapshot:()=>({mainId:'m',voiceId:'v',characters:[{id:'m',route:{provider:'p',model:'smart'}},{id:'v',route:{provider:'p',model:'fast'}}]})}};
  const ctx={
    connection:{requestRejection:()=>undefined},
    webServer:{register:r=>{route=r;return()=>{};}},
    systemPrompt:{section:s=>{prompt=s;return()=>{};}},
    llm:{async *stream(request){asked=request;const text='{"kind":"call","request":"konuşalım"}';
      yield {type:'block-start',index:0,blockType:'text'};yield {type:'text-delta',index:0,text};yield {type:'block-end',index:0,block:{type:'text',text}};}},
  };
  installSiri(ctx,characters);
  const call=async(body,headers={'x-hub-siri':'1'})=>{
    const {Readable}=await import('node:stream');const req=Readable.from([Buffer.from(JSON.stringify(body))]);Object.assign(req,{method:'POST',headers});
    let code,sent;const res={writeHead:c=>{code=c;},end:t=>{sent=JSON.parse(t);}};await route.handler(req,res);return {code,sent};
  };
  assert.equal((await call({action:'route',text:'hi'},{})).code,403,'Only the phone app may ask');
  const answer=await call({action:'route',text:'Vera ile biraz konuşmak istiyorum'});
  assert.equal(answer.code,200);
  assert.deepEqual([answer.sent.kind,answer.sent.by],['call','model'],'Understood from meaning, not a keyword');
  assert.equal(asked.model,'fast','Sorting uses the Fast model');
  assert.equal((await call({action:'watch',sessionId:'session-1',depth:'deep'})).code,200);
  assert.equal(prompt.text({scope:{id:'session-1'}}),siriGuide('deep'));assert.equal(prompt.text({scope:{id:'other'}}),'');
  assert.ok(siriSessions.has('session-1'));siriSessions.delete('session-1');
  assert.equal((await call({action:'watch',sessionId:'bad id'})).code,400);
});
