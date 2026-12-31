import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {graphAssets,graphForClients} from '../packages/harness-overlay/src/host/knowledge.ts';

test('pictures shown in replies and files from chats become graph assets linked to their chat',async()=>{
 const file={id:'a'.repeat(64),name:'menu.pdf',mediaType:'application/pdf'};
 const store={
  archive:{async read(id){assert.equal(id,'conversation-noodle');return {messages:[
   {role:'user',text:'Show me small noodle stands ![not mine](https://example.com/user.jpg)'},
   {role:'assistant',text:'Here are two:\n![Par-boil cart](https://images.example.com/cart.jpg)\n![](https://www.street.example/stand.png)',assets:[file]},
  ]};}},
  assets:{async list(){return [];}},
 };
 const graph={nodes:[{id:'conversation-noodle',kind:'conversation',modifiedAt:1}]};
 const assets=await graphAssets(store,graph);
 assert.deepEqual(assets.map(a=>[a.kind,a.title]).sort(),[['file','menu.pdf'],['image','Par-boil cart'],['image','street.example']].sort());
 assert.ok(assets.every(a=>a.conversationIds.join()==='conversation-noodle'));
});

test('an app HUB built belongs to the domain where the notes from its chat are filed, and still links to that chat',async()=>{
 const chat='conversation-'+createHash('sha256').update('hub:chat-one').digest('hex').slice(0,32),app={id:'b'.repeat(64),name:'Tip calculator.html',mediaType:'text/html',createdIn:{sessionId:'chat-one',callId:'c',path:'tip.html',at:5}};
 const store={archive:{read:async()=>({messages:[]})},assets:{list:async()=>[app]}},nodes=[{id:chat,kind:'conversation',modifiedAt:1}];
 const edges=[{source:'note-a',target:chat},{source:chat,target:'note-b'},{source:'note-c',target:chat}],memberships=[{nodeId:'note-a',domainId:'money'},{nodeId:'note-b',domainId:'money'},{nodeId:'note-c',domainId:'travel'}];
 const [saved]=await graphAssets(store,{nodes,edges,memberships});
 assert.equal(saved.title,'Tip calculator.html');assert.equal(saved.domainId,'money');assert.deepEqual(saved.conversationIds,[chat]);
 const [loose]=await graphAssets(store,{nodes,edges:[],memberships});assert.equal('domainId' in loose,false,'nothing is guessed');
});

test('the graph a page downloads leaves out the evidence behind each link and keeps everything else',()=>{
 const graph={secondBrain:true,nodes:[{id:'a'}],edges:[{source:'a',target:'b'}],memberships:[{nodeId:'a',domainId:'d'}],domains:[],similarities:[],relationships:[{id:'r',evidence:['long text']}]};
 const page=graphForClients(graph);
 assert.equal('relationships' in page,false);assert.deepEqual(Object.keys(page),['secondBrain','nodes','edges','memberships','domains','similarities']);
 assert.equal(graph.relationships.length,1,'HUB itself still has it');
});
