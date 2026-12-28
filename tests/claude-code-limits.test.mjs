import test from 'node:test';
import assert from 'node:assert/strict';
import {createClaudeUsageReader,parseClaudeUsageText,resetTime} from '../packages/harness-overlay/src/host/claude-code-limits.ts';
import {parseClaudeCodeUsage} from '../packages/harness-overlay/src/usage-contract.ts';

const now=new Date(2026,11,28,8,48),at=(...d)=>Math.floor(new Date(...d).getTime()/1000);
const TEXT='You are currently using your subscription to power your Claude Code usage\n\nCurrent session: 2% used · resets Dec 28, 1:30pm (Europe/Istanbul)\nCurrent week (all models): 83% used · resets Jan 1, 2027, 9am (Europe/Istanbul)\nCurrent week (Sonnet only): 7% used\n\nLast 24h · 417 requests\n  93%  Review sessions';

test('the limits Claude Code prints become the windows of the Usage page',()=>{
  const limits=parseClaudeUsageText(TEXT,now);
  assert.deepEqual(limits.windows,[{id:'five_hour',usedPercent:2,resetsAt:at(2026,11,28,13,30)},{id:'seven_day',usedPercent:83,resetsAt:at(2027,0,1,9)},{id:'seven_day_sonnet',usedPercent:7}]);
  assert.equal(parseClaudeCodeUsage({state:'ready',...limits}).windows.length,3);
  assert.equal(parseClaudeUsageText('Please log in',now),undefined);
});

test('a reset time without a day or year is the next one',()=>{
  assert.equal(resetTime('1:30pm (Europe/Istanbul)',now),at(2026,11,28,13,30));
  assert.equal(resetTime('7am',now),at(2026,11,29,7));
  assert.equal(resetTime('Jan 1, 9am',now),at(2027,0,1,9));
  assert.equal(resetTime('12am',now),at(2026,11,29,0));
  assert.equal(resetTime('soon',now),undefined);
});

const T=now.getTime(),reading=(ageMs,used,resets,more={})=>({observedAt:new Date(T-ageMs).toISOString(),windows:[{id:'five_hour',usedPercent:used,resetsAt:Math.floor((T+resets)/1000),...more}]});

test('a reload asks again when the last reply is old, and once for two pages at the same time',async()=>{
  let asks=0;const read=createClaudeUsageReader({now:()=>T,saved:async()=>({state:'ready',...reading(7*3600e3,1,-7200e3)}),ask:async()=>{asks++;return reading(0,40,3600e3);}});
  const [a,b]=await Promise.all([read(),read()]);
  assert.equal(a.windows[0].usedPercent,40);assert.deepEqual(a,b);assert.equal(asks,1);
  await read();assert.equal(asks,1,'fresh numbers are not asked for again');
});

test('numbers from a reply seconds ago are used as they are',async()=>{
  const read=createClaudeUsageReader({now:()=>T,saved:async()=>({state:'ready',...reading(5000,12,3600e3)}),ask:()=>assert.fail('asked')});
  assert.equal((await read()).windows[0].usedPercent,12);
});

test('when Claude Code does not answer, old numbers stay, but never a limit that has already reset',async()=>{
  const old=reading(7*3600e3,1,-7200e3);old.windows.push({id:'seven_day',usedPercent:77,resetsAt:Math.floor(T/1000)+9999});
  const slow=createClaudeUsageReader({now:()=>T,waitMs:5,saved:async()=>({state:'ready',...old}),ask:()=>new Promise(()=>{})});
  assert.deepEqual((await slow()).windows.map(w=>w.id),['seven_day']);
  const gone=createClaudeUsageReader({now:()=>T,saved:async()=>({state:'ready',...reading(7*3600e3,1,-7200e3)}),ask:async()=>{throw Error('no');}});
  assert.equal((await gone()).state,'error');
  const none=createClaudeUsageReader({saved:async()=>({state:'not-configured'}),ask:()=>assert.fail('asked')});
  assert.deepEqual(await none(),{state:'not-configured'});
});

test('the note about a reached limit stays until that limit resets',async()=>{
  const saved={state:'ready',...reading(3600e3,100,1800e3,{status:'rejected'}),warning:'reached'};
  const read=createClaudeUsageReader({now:()=>T,saved:async()=>saved,ask:async()=>reading(0,100,1800e3)});
  assert.equal((await read()).warning,'reached');
});
