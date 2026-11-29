import test from 'node:test';
import assert from 'node:assert/strict';
import {installDailyUseWeb} from '../packages/harness-overlay/src/host/daily-use-web.ts';

test('the chat list is listed once while nothing changes, and again after any chat event',async()=>{
 let listed=0,title='First';const routes=new Map(),handlers=[];
 const ctx={connection:{requestRejection:r=>r.headers.authorization==='fixture'?undefined:401},
  sessionController:{async list(){listed++;return{items:[{sessionId:'chat-1',running:false,updatedAt:1,projections:{values:{title}}}]};}},
  on(name,handler){assert.equal(name,'session/event');handlers.push(handler);return()=>handlers.splice(handlers.indexOf(handler),1);},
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
