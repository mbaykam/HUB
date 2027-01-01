import test from 'node:test';
import assert from 'node:assert/strict';
import {installDailyUseWeb} from '../packages/harness-overlay/src/host/daily-use-web.ts';

test('the chat list is listed once while nothing changes, and again after any chat event',async()=>{
 let listed=0,title='First';const routes=new Map(),handlers=[];
 const ctx={connection:{requestRejection:r=>r.headers.authorization==='fixture'?undefined:401},
  sessionController:{async list(){listed++;return{items:[{sessionId:'chat-1',running:false,updatedAt:1,projections:{values:{title}}}]};}},
  on(name,handler){if(name!=='session/event')return()=>{};handlers.push(handler);return()=>handlers.splice(handlers.indexOf(handler),1);},
  webServer:{register(r){routes.set(r.path,r);return()=>routes.delete(r.path);}}};
 const off=installDailyUseWeb(ctx);
 const get=async path=>{let value;await routes.get(path).handler({method:'GET',headers:{authorization:'fixture','x-hub-daily-use':'1'}},{writeHead(){},end(s){value=JSON.parse(s);}});return value;};
 try{
  assert.equal((await get('/api/hub/conversations')).conversations[0].title,'First');
  await get('/api/hub/conversations');await get('/api/hub/conversations');
  assert.equal(listed,1,'nothing changed, so the finished listing is reused');
  title='Renamed';handlers.forEach(h=>h({header:{id:'chat-1'}},{type:'session/title'}));
  assert.equal((await get('/api/hub/conversations')).conversations[0].title,'Renamed');
  assert.equal(listed,2);
 }finally{off();}
 assert.equal(handlers.length,0,'the event subscription ends with the routes');
});

test('stored chats are read once; open ones are looked at directly',async()=>{
 let listed=0;const routes=new Map(),on={},now=Date.now();
 const open={header:{id:'chat-2',cwd:'x',createdAt:now-5000},seq:3},values={title:'Open',sessionListMetadata:{blank:false,lastPromptAt:now}},live=[open];let status='running';
 const ctx={connection:{requestRejection:()=>undefined},
  sessionController:{async list(){listed++;return{items:[{sessionId:'chat-1',running:false,blank:false,updatedAt:1,projections:{values:{title:'Stored'}}},{sessionId:'chat-2',running:false,blank:false,updatedAt:2,projections:{values:{title:'Old name'}}}]};}},
  sessions:{list:()=>live},agents:{get:()=>({status})},sessionProjections:{cachedSnapshot:()=>({values})},
  on(name,handler){on[name]=handler;return()=>{delete on[name];};},
  webServer:{register(r){routes.set(r.path,r);return()=>routes.delete(r.path);}}};
 const off=installDailyUseWeb(ctx);
 const get=async path=>{let value;await routes.get(path).handler({method:'GET',headers:{'x-hub-daily-use':'1'}},{writeHead(){},end(s){value=JSON.parse(s);}});return value;};
 try{
  assert.deepEqual((await get('/api/hub/conversations')).conversations.map(c=>c.title),['Open','Stored']);
  values.title='Renamed';on['session/event']({header:open.header},{type:'assistant/message'});
  assert.equal((await get('/api/hub/conversations')).conversations[0].title,'Renamed');
  assert.equal((await get('/api/hub/activity')).byId['chat-2'].running,true);
  status='idle';on['session/disposed'](open);live.length=0;
  const after=await get('/api/hub/activity');
  assert.equal(after.byId['chat-2'].running,false);assert.equal(after.byId['chat-2'].title,'Renamed','a chat that closed keeps its last state');
  assert.equal(listed,1,'a busy chat does not make HUB read every stored chat again');
 }finally{off();}
 assert.deepEqual(Object.keys(on),[]);
});

test('one unreadable recent chat does not take the whole activity list down',async()=>{
 const now=Date.now(),routes=new Map();
 const done={events:[{type:'turn/end',data:{reason:{kind:'completed'}}}],[Symbol.dispose](){}};
 const ctx={connection:{requestRejection:()=>undefined},
  sessionController:{async list(){return{items:[
   {sessionId:'good',running:false,updatedAt:now-1000,projections:{values:{title:'Good'}}},
   {sessionId:'broken',running:false,updatedAt:now-2000,projections:{values:{title:'Broken'}}}]};}},
  sessionQuery:{async observeSession(id){if(id==='broken')throw new Error('truncated session file');return done;}},
  on(){return()=>{};},webServer:{register(r){routes.set(r.path,r);return()=>routes.delete(r.path);}}};
 const off=installDailyUseWeb(ctx);
 try{
  let status,value;
  await routes.get('/api/hub/activity').handler({method:'GET',headers:{'x-hub-daily-use':'1'}},{writeHead(code){status=code;},end(s){value=JSON.parse(s);}});
  assert.equal(status,200);
  assert.equal(value.byId.good.completed,true);
  assert.equal(value.byId.broken.completed,false,'the unreadable chat is still listed, just without a result');
 }finally{off();}
});
