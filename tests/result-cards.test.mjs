import test from 'node:test';
import assert from 'node:assert/strict';
import {parseResults,resultsAnswer,resultsPresentation} from '../packages/harness-overlay/src/host/result-cards.ts';
import {CALL_TOOLS,CORE_TOOLS,compactPrompt} from '../packages/harness-overlay/src/host/compact-prompt.ts';

const jacket={name:' Wool  plaid jacket ',url:'https://www.northlane.example/p/1',image:'https://cdn.northlane.example/1.jpg',price:'£64',before:'£95',seller:'Northlane',tag:'Best buy'};

test('what was found becomes cards with real links only',()=>{
  const value=parseResults({items:[jacket,{...jacket,name:'Twice'},{name:'No link'},{name:'Bad',url:'javascript:alert(1)'},{name:'Home',url:'http://127.0.0.1/x'},{name:'Coat',url:'https://pine.example/c',image:'http://plain.example/a.jpg',before:'£20'}]});
  assert.deepEqual(value.items,[{name:'Wool plaid jacket',url:jacket.url,site:'northlane.example',image:jacket.image,price:'£64',before:'£95',seller:'Northlane',tag:'Best buy'},
    {name:'Coat',url:'https://pine.example/c',site:'pine.example'}],'an old price alone and an unsafe picture are left out');
  assert.equal(value.left.length,4);
  assert.deepEqual(resultsPresentation(value),{kind:'hub-results',items:value.items});
  assert.throws(()=>parseResults({items:[]}),/at least one/);
  assert.throws(()=>parseResults({items:[{name:'x',url:'nothing'}]}),/web link/);
  assert.equal(parseResults({items:Array.from({length:14},(_,i)=>({name:'n'+i,url:'https://a.example/'+i}))}).items.length,10);
});

test('on a call the cards are shown, not read out',()=>{
  const value=parseResults({items:[jacket]});
  assert.match(resultsAnswer(value,true),/do not read them out/);
  assert.match(resultsAnswer(value,false),/Do not list them again/);
  // Both can read real shop pages at once instead of answering from snippets.
  for(const list of [CALL_TOOLS,CORE_TOOLS])for(const name of ['hub_web_research','hub_show_results'])assert.ok(list.includes(name),name);
  const tools=['hub_show_results','hub_web_research','hub_image_search','hub_knowledge_search'].map(name=>({name,description:name,parameters:{}}));
  for(const voice of [true,false]){const text=compactPrompt({sections:[],tools,voice}).sections.map(s=>s.text).join('\n');assert.match(text,/hub_show_results/);}
  assert.doesNotMatch(compactPrompt({sections:[],tools:tools.slice(1),voice:true}).sections.map(s=>s.text).join('\n'),/hub_show_results/);
});
