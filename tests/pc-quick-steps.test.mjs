// Quick steps on a pretend PC: no window, key or program of this computer is touched.
import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {quickStep,saysStop,spokenStep,surely,windowsNamed} from '../packages/harness-overlay/src/host/desktop-quick.ts';
import {DesktopPrograms} from '../packages/harness-overlay/src/host/desktop-programs.ts';
import {DesktopApprovals} from '../packages/harness-overlay/src/host/desktop-safety.ts';
import {permitted} from '../packages/harness-overlay/src/host/pc-tools.ts';
import {describeWork} from '../packages/harness-overlay/src/host/live-work.ts';

const win=(handle,title,process,more={})=>({handle,title,process,focused:false,minimized:false,left:0,top:0,width:800,height:600,...more});
const INSTALLED=[{name:'Google Chrome',id:'Chrome'},{name:'Spotify',id:'Spotify.App'},{name:'Hesap Makinesi',id:'Calc.App'}];
async function pc(windows,{stubborn=false}={}){
  const root=await mkdtemp(join(tmpdir(),'hub-quick-')),ran=[],steps=[];
  const programs=new DesktopPrograms(root,async()=>INSTALLED);
  const input={
    async windows(){return windows.map(w=>({...w}));},
    async info(){return {width:1920,height:1080,cursorX:1500,cursorY:900};},
    async run(command){
      ran.push(command);
      if(command.op==='window'&&command.to==='close'&&!stubborn)windows=windows.filter(w=>w.handle!==command.handle);
      if(command.op==='window'&&command.to==='minimize')windows=windows.map(w=>w.handle===command.handle?{...w,minimized:true}:w);
      if(command.op==='focus')windows=windows.map(w=>({...w,focused:w.handle===command.handle}));
      if(command.op==='open')windows=[win('99',command.target.startsWith('http')?'YouTube - Google Chrome':'New window','new',{focused:true}),...windows.map(w=>({...w,focused:false}))];
    }};
  const exec={agent:{id:'chat'},signal:AbortSignal.timeout(20_000)};
  return {ran,steps,programs,do:step=>quickStep(step,exec,{input,programs,async step(args){steps.push(args);return 'done';}}),end:()=>rm(root,{recursive:true,force:true})};
}

test('plain steps run without a look at the screen and say what happened',async()=>{
  const at=await pc([win('1','Song - YouTube - Google Chrome','chrome',{focused:true}),win('2','Notes.txt - Notepad','notepad')]);
  try{
    assert.match(await at.do({action:'minimize'}),/^minimized "Song/);
    assert.match(await at.do({action:'close',target:'Chrome'}),/^closed "Song/);
    assert.deepEqual(at.ran.at(-1),{op:'window',handle:'1',to:'close'});
    assert.equal(await at.do({action:'play_pause'}),'pressed play/pause');
    assert.equal(await at.do({action:'scroll',amount:-5}),'scrolled down');
    const wheel=at.ran.at(-1);assert.ok(wheel.x<800&&wheel.y<600,'the wheel turns over the window, not wherever the pointer was left');
    await at.do({action:'keys',keys:'ctrl+t'});assert.equal(at.steps[0].keys,'ctrl+t','keys go through the same checks as every other step');
  }finally{await at.end();}
});

test('an editor is opened with a warning, because it may show text of the user',async()=>{
  const at=await pc([win('5','*my draft - Notepad','Notepad'),win('6','Song - Google Chrome','chrome')]);
  try{
    assert.match(await at.do({action:'open',target:'Notepad'}),/was open already.*ctrl\+n/);
    assert.doesNotMatch(await at.do({action:'open',target:'Chrome'}),/ctrl\+n/);
  }finally{await at.end();}
});

test('open finds an installed program, a page or a running window, and never a script',async()=>{
  const at=await pc([win('5','Spotify Premium','Spotify')]);
  try{
    assert.match(await at.do({action:'open',target:'spotify'}),/open already/);assert.deepEqual(at.ran,[{op:'focus',handle:'5'}]);
    assert.match(await at.do({action:'open',target:'chrome'}),/^opened Google Chrome/);assert.equal(at.ran.at(-1).target,'shell:AppsFolder\\Chrome');
    assert.match(await at.do({action:'open',target:'youtube'}),/youtube\.com in the browser/);
    const before=at.ran.length;
    await assert.rejects(at.do({action:'open',target:'C:\\Users\\x\\setup.exe'}),/program or script/);
    await assert.rejects(at.do({action:'open',target:'C:\\x\\run.ps1'}),/program or script/);
    await assert.rejects(at.do({action:'open',target:'Photoshop'}),/not installed/);
    assert.equal(at.ran.length,before,'nothing was started');
  }finally{await at.end();}
});

test('HUB stays open, and a window that asks something is not called closed',async()=>{
  const own=await pc([win('7','HUB','HUB',{focused:true})]),asks=await pc([win('8','Report - Word','WINWORD',{focused:true})],{stubborn:true});
  try{
    await assert.rejects(own.do({action:'close',target:'HUB'}),/stays open/);assert.equal(own.ran.length,0);
    await assert.rejects(asks.do({action:'close'}),/still open; it may be asking/);
  }finally{await own.end();await asks.end();}
});

test('only sentences that are one plain step are done without a model',()=>{
  const step=text=>spokenStep(text)?.step;
  assert.deepEqual(step('Can you close Chrome, please?'),{action:'close',target:'chrome'});
  assert.deepEqual(step('Open Spotify.'),{action:'open',target:'spotify'});
  assert.deepEqual(step("Chrome'u kapat"),{action:'close',target:'chrome'});
  assert.deepEqual(step('minimize the window'),{action:'minimize'});
  assert.equal(spokenStep('minimize the window').aboutPC,true);
  assert.equal(step('scroll down').action,'scroll');
  assert.equal(step('pause the video').action,'play_pause');
  for(const text of ['open Chrome and play a song','close the deal with Anna for me tomorrow','open the note about tea','close the door','what is open?','open','down','I want to close Chrome later','open my chat'])assert.equal(spokenStep(text),undefined,text);
  for(const text of ['Stop.','stop it','Dur!','iptal et','okay, stop','cancel that'])assert.ok(saysStop(text),text);
  for(const text of ['stop at the second video','do not stop','when does the bus stop?','durum ne?'])assert.ok(!saysStop(text),text);
});

test('a spoken name must surely be a program here',()=>{
  assert.ok(surely('youtube',undefined));assert.ok(surely('spotify',INSTALLED[1]));
  assert.ok(!surely('music',undefined));
  assert.equal(windowsNamed([win('1','Inbox - Chrome','chrome'),win('2','Chrome tips.txt - Notepad','notepad')],'chrome').length,1,'the program, not every title with its name');
});

test('what was learned about a program comes back for that program only, and can be removed',async()=>{
  const at=await pc([]);
  try{
    const saved=await at.programs.learn('YouTube','Press f for full screen.');
    assert.ok((await at.programs.helpFor('chrome','Song - YouTube - Google Chrome')).some(text=>/full screen/.test(text)));
    assert.equal((await at.programs.helpFor('notepad','Notes.txt - Notepad')).length,0);
    assert.equal(await at.programs.forget(saved.id),true);
    assert.equal((await at.programs.learned()).length,0);
  }finally{await at.end();}
});

test('a helper cannot agree to its own risky step: the user has to answer in the chat',()=>{
  const says=(id,...texts)=>({id,session:{snapshotEvents:()=>texts.map((text,seq)=>({type:'user/message',seq,data:{source:{kind:'user'},content:[{type:'text',text}],message:{content:[{type:'text',text}]}}}))}});
  const words=['Buy the tea'],chat=()=>says('chat',...words),risk={key:'buy',what:'buy something',where:'Shop'},rules=new DesktopApprovals();
  const helper=says('helper-1','Buy the tea');
  assert.throws(()=>rules.require(helper,risk,false,chat()),/Stop here and report/);
  assert.throws(()=>rules.require(helper,risk,true,chat()),/Stop here and report/,'nobody answered');
  words.push('Yes, buy it');
  assert.throws(()=>rules.require(helper,risk,true,chat()),/Stop here and report/,'the same run was not told of the answer');
  assert.doesNotThrow(()=>rules.require(says('helper-2','They agreed to buy it'),risk,true,chat()));
});

test('old tool lists that allowed the PC allow its new tools, and nobody else gets them',()=>{
  assert.ok(permitted(['hub_desktop_act'],'hub_pc'));assert.ok(permitted(['hub_desktop_act'],'hub_use_pc'));
  assert.ok(!permitted(['hub_note'],'hub_pc'));assert.ok(!permitted(['hub_desktop_act'],'pwsh'));
});

test('the phone names a quick step in plain words, without typed text',()=>{
  assert.equal(describeWork('hub_pc',{action:'open',target:'https://www.youtube.com/results?search_query=secret'}).text,'Opening youtube.com');
  assert.equal(describeWork('hub_pc',{action:'close',target:'Chrome'}).text,'Closing Chrome');
  assert.equal(describeWork('hub_pc',{action:'type',text:'private words'}).text,'Typing');
});
