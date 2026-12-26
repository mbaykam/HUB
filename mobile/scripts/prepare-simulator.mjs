// Starts the isolated iPhone while another Mac still compiles, then fetches that
// build. The start takes minutes, and a phone that has just started makes the
// first UI test fail, so both happen during the wait instead of after it.
import {execFileSync} from 'node:child_process';
import {appendFile,mkdir} from 'node:fs/promises';
import {selectSimulatorSeed} from './simulator-source.mjs';

if(process.platform!=='darwin')throw Error('The simulator requires macOS/Xcode.');
const {GITHUB_REPOSITORY:repository,GITHUB_RUN_ID:runId,GITHUB_SHA:sha,GITHUB_ENV:envFile}=process.env;
if(repository!=='mbaykam/HUB'||!/^\d{1,15}$/.test(runId??'')||!/^[a-f0-9]{40}$/.test(sha??'')||!envFile)throw Error('Run this inside the screens workflow.');
const run=(command,args,timeout=60000)=>execFileSync(command,args,{encoding:'utf8',timeout,killSignal:'SIGKILL',maxBuffer:10_000_000,stdio:['ignore','pipe','pipe']}).trim();
const wait=ms=>new Promise(done=>setTimeout(done,ms));

// The first simulator command on a fresh Mac can take minutes.
const available=JSON.parse(run('xcrun',['simctl','list','devices','available','-j'],240000)).devices;
const ordinary=Object.fromEntries(Object.entries(available).filter(([runtime])=>/\.iOS-\d+(?:-\d+)*$/.test(runtime)));
const selected=selectSimulatorSeed(Object.keys(ordinary).length?ordinary:available);
const type=available[selected.runtime].find(device=>device.udid===selected.seed).deviceTypeIdentifier;
if(!/^com\.apple\.CoreSimulator\.SimDeviceType\.iPhone-[A-Za-z0-9-]+$/.test(type??''))throw Error('No device type for the isolated iPhone.');
const device=run('xcrun',['simctl','create','HUB isolated launch '+runId,type,selected.runtime],180000);
if(!/^[A-F0-9-]{36}$/i.test(device))throw Error('Invalid new simulator identity.');
run('xcrun',['simctl','boot',device],180000);
console.log('Starting '+type+' while the app compiles');
await appendFile(envFile,'HUB_SIMULATOR_DEVICE='+device+'\n');
run('xcrun',['simctl','bootstatus',device,'-b'],600000);
// A new iPhone looks through its sample photos for many minutes and took more of
// the Mac than the app under test. Nothing here needs it.
for(const service of ['com.apple.mediaanalysisd','com.apple.photoanalysisd'])for(const where of ['system','user/501','gui/501'])
  try{run('xcrun',['simctl','spawn',device,'launchctl','bootout',where+'/'+service],20000);console.log('Stopped '+service);break;}catch{/* not there */}
console.log('The iPhone is ready; waiting for the build');

const name='HUB-ui-test-build-'+sha,end=Date.now()+45*60000;
for(;;){
  if(Date.now()>end)throw Error('The build did not arrive in time.');
  let compile;
  try{
    const jobs=JSON.parse(run('gh',['api',`repos/${repository}/actions/runs/${runId}/jobs?per_page=50`])).jobs;
    compile=jobs.find(job=>job.name==='compile');
    // The build is uploaded before that job goes on to the package tests.
    const upload=compile?.steps?.find(step=>step.name==='Hand the build to the other Macs');
    if(upload?.conclusion==='success'){
      await mkdir('mobile/build',{recursive:true});
      run('gh',['run','download',runId,'-R',repository,'-n',name,'-D','mobile/build'],300000);
      break;
    }
  }catch(error){console.warn('Asking again: '+String(error.stderr||error.message).slice(0,200));}
  if(compile?.status==='completed'&&compile.steps?.find(step=>step.name==='Hand the build to the other Macs')?.conclusion!=='success')
    throw Error('The app did not compile.');
  await wait(10000);
}
console.log('The build is here');
