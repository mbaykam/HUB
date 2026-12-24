// Waits for the simulator screens of a commit and downloads them as PNGs.
// Works headless on the HUB machine: only git, gh and Node are needed.
//
//   node mobile/scripts/fetch-screens.mjs            # this checkout's HEAD
//   node mobile/scripts/fetch-screens.mjs <sha>      # another pushed commit
//
// Screens land in mobile/build/screens/<sha7>/ with index.json describing
// each capture. See mobile/SCREEN_REVIEW.md for how to review them.
import {execFileSync} from 'node:child_process';
import {copyFile,mkdir,readFile,readdir,rm,writeFile} from 'node:fs/promises';
import {resolve} from 'node:path';

const repo='mbaykam/HUB';
const workflows=['ios-native-screens.yml','ios-native-workspace-check.yml'];
const gh=(...args)=>execFileSync('gh',args,{encoding:'utf8',maxBuffer:20_000_000,stdio:['ignore','pipe','pipe']}).trim();
const sha=(process.argv[2]??execFileSync('git',['rev-parse','HEAD'],{encoding:'utf8'})).trim();
if(!/^[a-f0-9]{40}$/.test(sha))throw Error('Give a full 40-character commit SHA.');
const sleep=ms=>new Promise(done=>setTimeout(done,ms));

function runsFor(){
  const found=[];
  for(const workflow of workflows){
    try{
      const runs=JSON.parse(gh('run','list','-R',repo,'--workflow',workflow,'--commit',sha,'-L','5',
        '--json','databaseId,status,conclusion,createdAt,url'));
      for(const run of runs)found.push({...run,workflow});
    }catch{}
  }
  // Prefer the fast screens run, then the newest.
  return found.sort((a,b)=>(a.workflow===workflows[0]?-1:0)-(b.workflow===workflows[0]?-1:0)||b.createdAt.localeCompare(a.createdAt));
}

const deadline=Date.now()+60*60_000;
let run;
for(;;){
  // A cancelled run has no screens; wait for the preferred run that is still going.
  const runs=runsFor().filter(candidate=>candidate.conclusion!=='cancelled');
  run=runs[0];
  if(run?.status==='completed')break;
  if(Date.now()>deadline)throw Error('No finished simulator run for '+sha+' within an hour.');
  console.log(run?`Waiting for ${run.workflow} (${run.status}) ${run.url}`:'No run for '+sha.slice(0,7)+' yet; has it been pushed?');
  await sleep(run?45_000:20_000);
}

const target=resolve('mobile/build/screens',sha.slice(0,7));
await rm(target,{recursive:true,force:true});
await mkdir(target,{recursive:true});
try{
  // The fast run has one artifact for each group of tests, the full check has one.
  const parts=resolve(target,'parts'),index=[];
  gh('run','download',String(run.databaseId),'-R',repo,'-p','HUB-native-screens-*'+sha,'-D',parts);
  for(const part of await readdir(parts)){
    for(const name of await readdir(resolve(parts,part)))if(name.endsWith('.png'))await copyFile(resolve(parts,part,name),resolve(target,name));
    index.push(...JSON.parse(await readFile(resolve(parts,part,'index.json'),'utf8').catch(()=>'{"screens":[]}')).screens);
  }
  await writeFile(resolve(target,'index.json'),JSON.stringify({screens:index}));
}catch(error){
  console.error('No screens artifact on run '+run.url+' ('+run.conclusion+'): '+String(error.stderr??error.message).trim());
  // Show why: compile errors, failed tests, or a job that never got a runner.
  try{
    const log=gh('run','view',String(run.databaseId),'-R',repo,'--log-failed');
    const lines=[...new Set(log.split('\n').map(line=>line.replace(/^.*?\d{4}-\d\d-\d\dT[\d:.]+Z\s?/,''))
      .filter(line=>/\.swift:\d+:\d+: error:|error:|Test Case .* failed|\*\* TEST FAILED|xcodebuild failed/.test(line)))];
    for(const line of lines.slice(0,40))console.error('  '+line.replace(/^.*\/mobile\/ios\/App\//,''));
    if(!lines.length)console.error('  '+gh('run','view',String(run.databaseId),'-R',repo).split('\n').filter(line=>/ANNOTATIONS|X |acquired/.test(line)).join('\n  '));
  }catch{}
  process.exit(1);
}
const files=(await readdir(target)).filter(name=>name.endsWith('.png')).sort();
const index=JSON.parse(await readFile(resolve(target,'index.json'),'utf8').catch(()=>'{"screens":[]}'));
console.log(`Run ${run.conclusion}: ${run.url}`);
console.log(`${files.length} screens in ${target} (simulator only; not physical-device acceptance)`);
for(const screen of index.screens??[])console.log('  '+screen.file);
if(run.conclusion!=='success')process.exitCode=2;
