import {execFileSync,spawn} from 'node:child_process';
import {copyFile,mkdir,readFile,readdir,writeFile,lstat,realpath} from 'node:fs/promises';
import {cpus,loadavg} from 'node:os';
import {resolve,sep} from 'node:path';
import {selectSimulatorSeed,uiTestsToRetry} from './simulator-source.mjs';
import {shardTests,uiTestNames} from './ui-test-shards.mjs';

if(process.platform!=='darwin')throw Error('Native simulator launch requires macOS/Xcode.');
const run=(command,args,timeout=60000)=>execFileSync(command,args,{encoding:'utf8',timeout,killSignal:'SIGKILL',maxBuffer:10_000_000,stdio:['ignore','pipe','pipe']}).trim();
const sim=(...args)=>run('xcrun',['simctl',...args]);
const nativeDevelopment=process.env.HUB_NATIVE_WORKSPACE_SIMULATOR==='1';
const workspaceUITest=nativeDevelopment && process.env.HUB_NATIVE_WORKSPACE_UI_TEST==='1';
// Screens-only runs: just the UI tests (no first-launch proof), optionally
// limited to one test, so a design round trip takes minutes, not a full check.
const screensOnly=workspaceUITest && process.env.HUB_SCREENS_ONLY==='1';
const onlyTest=process.env.HUB_SCREENS_TEST??'';
if(onlyTest&&!/^test[A-Za-z0-9_]+$/.test(onlyTest))throw Error('HUB_SCREENS_TEST must be one UI test method name.');
// One of several Macs that share the tests, for example 1/3. Each uses the same build.
const shard=screensOnly&&!onlyTest?process.env.HUB_SCREENS_SHARD??'':'';

// Every XCTAttachment screenshot leaves the Mac-only result bundle as a PNG
// named after its test and capture, so a headless reviewer can look at it.
async function exportScreens(resultBundle,folder,attempt=''){
  const raw=resolve(folder,'screens-raw'+attempt),out=resolve(folder,'screens');
  await mkdir(raw,{recursive:true});await mkdir(out,{recursive:true});
  try{
    run('xcrun',['xcresulttool','export','attachments','--path',resultBundle,'--output-path',raw],120000);
  }catch(error){console.warn('No screenshots exported: '+String(error.stderr??error.message).slice(0,400));return [];}
  const manifest=JSON.parse(await readFile(resolve(raw,'manifest.json'),'utf8').catch(()=>'[]'));
  const index=[],used=new Set();
  const slug=text=>String(text).replace(/\.[a-z0-9]+$/i,'').replace(/_\d+_[0-9A-F-]{36}$/i,'')
    .replace(/[^A-Za-z0-9]+/g,'-').replace(/^-|-$/g,'').toLowerCase().slice(0,60)||'screen';
  for(const test of manifest){
    const testName=slug(String(test.testIdentifier??'test').split('/').pop().replace(/\(\)$/,'').replace(/^test/,''));
    for(const attachment of test.attachments??[]){
      const file=String(attachment.exportedFileName??'');
      if(!/\.(png|jpe?g|heic)$/i.test(file)||file.includes('/')||file.includes('..'))continue;
      let name=testName+'--'+slug(attachment.suggestedHumanReadableName??file),n=1;
      while(used.has(name))name=testName+'--'+slug(attachment.suggestedHumanReadableName??file)+'-'+(++n);
      used.add(name);
      const target=name+file.slice(file.lastIndexOf('.')).toLowerCase();
      // One missing file must not cost every other screen.
      try{await copyFile(resolve(raw,file),resolve(out,target));}catch{console.warn('Not exported: '+target);continue;}
      index.push({file:target,test:test.testIdentifier,capture:attachment.suggestedHumanReadableName??null});
    }
  }
  await writeFile(resolve(out,'index'+attempt+'.json'),JSON.stringify({...source,simulatorOnly:true,physicalAcceptance:false,screens:index},null,2));
  console.log('Exported '+index.length+' screenshots to '+out);
  return index;
}
// One line per UI test, so a failed run says which tests failed and why
// without opening the Mac-only result bundle.
function reportTests(resultBundle,label='UI TEST '){
  const summary=run('xcrun',['xcresulttool','get','test-results','tests','--path',resultBundle],120000);
  const reasons=node=>[...(node.nodeType==='Failure Message'?[node.name]:[]),...(node.children??[]).flatMap(reasons)];
  const visit=node=>{
    if(node.nodeType==='Test Case'){
      console.log(label+node.result+': '+node.name+(node.duration?' in '+node.duration:''));
      if(node.result!=='Passed')for(const reason of new Set(reasons(node)))console.log('UI TEST REASON: '+String(reason).slice(0,500));
    }else for(const child of node.children??[])visit(child);
  };
  for(const node of JSON.parse(summary).testNodes??[])visit(node);
  return summary;
}
// Notes what the app is doing when it stays busy for 20 seconds, so a stuck
// page can be told from a slow Mac. It only reads; it never touches the app.
function watchBusyApp(out){
  const script=`n=0; busy=0
while [ $n -lt 24 ]; do
  sleep 5
  pid=$(pgrep -f '/App.app/App( |$)' | head -1)
  if [ -z "$pid" ]; then busy=0; continue; fi
  cpu=$(ps -o %cpu= -p "$pid" | cut -d. -f1 | tr -d ' ')
  if [ "\${cpu:-0}" -ge 60 ]; then busy=$((busy+1)); else busy=0; fi
  if [ $busy -ge 4 ]; then
    # The newest eight are kept: a page that hangs is often at the end.
    f="$1/busy-app-$((n%8+1)).txt"; n=$((n+1)); busy=0
    { date -u; ps -Ao %cpu,comm -r | head -8; } > "$f"
    sample "$pid" 3 >> "$f" 2>&1
  fi
done`;
  const child=spawn('/bin/sh',['-c',script,'watch',out],{stdio:'ignore'});
  child.on('error',error=>console.warn('No busy-app notes: '+error.message));
  child.unref();
  return child;
}
let source;
if(nativeDevelopment){
  const {GITHUB_REPOSITORY:repository,GITHUB_REF:ref,GITHUB_SHA:sha,GITHUB_RUN_ID:runId}=process.env;
  const allowedRefs=['refs/heads/codex/ios-native-workspace',...(screensOnly?['refs/heads/codex/ios-native-screens']:[])];
  if(repository!=='mbaykam/HUB'||!allowedRefs.includes(ref)||!/^[a-f0-9]{40}$/.test(sha??'')||
      !/^\d{1,15}$/.test(runId??'')||run('git',['rev-parse','HEAD'])!==sha)throw Error('Unexpected development build source.');
  source={repository,sha,runId,source:'same-run unsigned development build'};
  await mkdir('mobile/build/simulator-download',{recursive:true});
  await copyFile('mobile/build/HUB-ios-simulator.zip','mobile/build/simulator-download/HUB-ios-simulator.zip');
}else{
  source=JSON.parse(await readFile('mobile/build/simulator-launch/source-run.json','utf8'));
  if(source.repository!=='mbaykam/HUB'||source.sha!==process.env.SOURCE_SHA||source.runId!==process.env.SOURCE_RUN_ID)throw Error('Simulator source proof does not match the requested build.');
}
const folder=resolve('mobile/build/simulator-launch'),extracted=resolve(folder,'extracted'),zip=resolve('mobile/build/simulator-download/HUB-ios-simulator.zip');
await mkdir(extracted,{recursive:true});
const entries=run('/usr/bin/unzip',['-Z1',zip]).split('\n');
if(entries.some(name=>name.startsWith('/')||name.includes('\\')||name.split('/').includes('..')))throw Error('Unsafe archive paths.');
run('/usr/bin/ditto',['-x','-k',zip,extracted]);
const app=resolve(extracted,'App.app');
if((await lstat(app)).isSymbolicLink()||!(await realpath(app)).startsWith(extracted+sep))throw Error('Unexpected simulator bundle location.');
const info=JSON.parse(run('/usr/bin/plutil',['-convert','json','-o','-',resolve(app,'Info.plist')]));
if(info.CFBundleIdentifier!=='com.mbaykam.hub'||!info.CFBundleSupportedPlatforms?.includes('iPhoneSimulator')||info.CFBundleExecutable!=='App')throw Error('Not the expected HUB simulator app.');
// The first simulator command on a fresh Mac can take minutes.
const available=JSON.parse(run('xcrun',['simctl','list','devices','available','-j'],240000)).devices;
// Prefer the ordinary iOS runtime used for the phone-sized acceptance
// fixture. A model-specific Duo runtime booted but hung installing App.app.
const ordinary=Object.fromEntries(Object.entries(available).filter(([runtime]) => /\.iOS-\d+(?:-\d+)*$/.test(runtime)));
const selected=selectSimulatorSeed(nativeDevelopment && Object.keys(ordinary).length ? ordinary : available);
const baselineMode=nativeDevelopment?'fresh-isolated-device':'cloned-runner-seed';
let device,stage='create-device',displayMode='headless',watcher,bundle=resolve(folder,'workspace-ui.xcresult'),attempt='';
try{
  if(nativeDevelopment){
    // Sign only the extracted simulator fixture. Embedded extensions are code
    // in their own right, so sign them before sealing the containing app.
    stage='ad-hoc-sign';
    const plugins=await readdir(resolve(app,'PlugIns'),{withFileTypes:true}).catch(error=>{
      if(error.code==='ENOENT')return [];
      throw error;
    });
    for(const plugin of plugins){
      if(plugin.isDirectory()&&plugin.name.endsWith('.appex')){
        run('/usr/bin/codesign',['--force','--sign','-',resolve(app,'PlugIns',plugin.name)]);
      }
    }
    run('/usr/bin/codesign',['--force','--sign','-',app]);
    run('/usr/bin/codesign',['--verify','--deep','--strict',app]);
    stage='create-device';
  }
  const name='HUB isolated launch '+process.env.GITHUB_RUN_ID;
  if(nativeDevelopment){
    // Clones of the hosted seed have repeatedly stalled in Data Migration.
    const seed=available[selected.runtime].find(device=>device.udid===selected.seed);
    const type=seed.deviceTypeIdentifier??JSON.parse(sim('list','devicetypes','-j')).devicetypes.find(type=>type.name===seed.name)?.identifier;
    if(!/^com\.apple\.CoreSimulator\.SimDeviceType\.iPhone-[A-Za-z0-9-]+$/.test(type??''))throw Error('No device type for the isolated iPhone.');
    console.log('Creating an isolated '+type+' for '+selected.runtime);
    // prepare-simulator.mjs may already have started this run's own iPhone.
    const prepared=screensOnly?process.env.HUB_SIMULATOR_DEVICE??'':'';
    if(prepared&&!available[selected.runtime].some(entry=>entry.udid===prepared&&entry.name===name))throw Error('The prepared iPhone is not from this run.');
    device=prepared||sim('create',name,type,selected.runtime);
  }else{
    console.log('Cloning an isolated simulator without modifying its runner seed: '+JSON.stringify(selected));
    device=sim('clone',selected.seed,name);
  }
  if(!/^[A-F0-9-]{36}$/i.test(device))throw Error('Invalid new simulator identity.');
  stage='boot';
  if(device!==process.env.HUB_SIMULATOR_DEVICE){console.log('Booting '+device);sim('boot',device);}
  // Hosted Xcode installations may not register Simulator with Launch Services.
  // Use the Simulator belonging to the selected toolchain, not an app-name lookup.
  const simulatorApp=resolve(run('/usr/bin/xcode-select',['-p']),'Applications/Simulator.app');
  // Some hosted toolchains ship CoreSimulator without Simulator.app. simctl
  // can still install, launch and capture the isolated device headlessly.
  if(!nativeDevelopment&&(await lstat(simulatorApp).catch(error=>{if(error.code==='ENOENT')return undefined;throw error;}))?.isDirectory()){
    run('/usr/bin/open',['-a',simulatorApp,'--args','-CurrentDeviceUDID',device]);
    displayMode='simulator-app';
  }
  stage='bootstatus';console.log('Waiting for native simulator startup');
  run('xcrun',['simctl','bootstatus',device,'-b'],480000);
  if(workspaceUITest){
    if(screensOnly){
      // The first launch on a new iPhone takes a minute, and its own start-up work
      // left the app almost no time: the first test failed for that alone. So it is
      // launched once before, and the Mac gets a few minutes to become quiet.
      stage='settle';
      try{
        run('xcrun',['simctl','install',device,app],180000);
        run('xcrun',['simctl','launch',device,'com.mbaykam.hub','--hub-native-home-fixture'],180000);
      }catch(error){console.warn('No first launch before the tests: '+String(error.stderr||error.message).slice(0,200));}
      const begin=Date.now(),calm=cpus().length*1.5;
      while(Date.now()-begin<240000&&(Date.now()-begin<20000||loadavg()[0]>calm))await new Promise(done=>setTimeout(done,10000));
      console.log('Settled for '+Math.round((Date.now()-begin)/1000)+' s, load '+loadavg()[0].toFixed(1)+' on '+cpus().length+' cores');
      try{sim('terminate',device,'com.mbaykam.hub');}catch{}
    }
    stage='xctest';
    console.log('Exercising the HUB workspace with XCUITest');
    await mkdir(resolve(folder,'screens'),{recursive:true});
    watcher=watchBusyApp(resolve(folder,'screens'));
    // A build from another Mac is described by its .xctestrun file, not by the project.
    const products='mobile/build/DerivedData/Build/Products',plan=(await readdir(products)).filter(name=>name.endsWith('.xctestrun'));
    if(shard&&plan.length!==1)throw Error('Expected one .xctestrun file, found '+plan.length+'.');
    const what=shard?['-xctestrun',products+'/'+plan[0]]:['-project','mobile/ios/App/App.xcodeproj','-scheme','App'];
    const runTests=(tests,minutes)=>run('xcodebuild',['test-without-building',...what,
      '-destination','platform=iOS Simulator,id='+device,'-derivedDataPath',shard?'mobile/build/ShardData':'mobile/build/DerivedData',
      '-parallel-testing-enabled','NO',
      // Collecting system diagnostics after each failure slows every later test.
      '-collect-test-diagnostics','never',
      // A stuck test ends after ten minutes instead of using up the whole run,
      // which would also lose every screenshot. The longest takes about five,
      // and twice that on a slow Mac.
      '-test-timeouts-enabled','YES','-default-test-execution-time-allowance','600','-maximum-test-execution-time-allowance','600',
      ...(tests.length?tests.map(test=>'-only-testing:HubWorkspaceUITests/HubWorkspaceUITests/'+test):['-only-testing:HubWorkspaceUITests']),
      '-resultBundlePath',bundle,'CODE_SIGNING_ALLOWED=NO'],minutes*60000);
    const limit=Math.min(90,Number(process.env.HUB_UI_TEST_MINUTES)||30),wanted=onlyTest?[onlyTest]:shard?shardTests(uiTestNames(await readFile('mobile/ios/App/HubWorkspaceUITests/HubWorkspaceUITests.swift','utf8')),shard):[];
    if(shard)console.log('Group '+shard+': '+wanted.join(', '));
    let retried=[],output;
    try{output=runTests(wanted,limit);}
    catch(error){
      // Hosted runners intermittently time out XCUITest's accessibility snapshots
      // in a different test each run. Xcode's own retry is skipped whenever the
      // test runner restarts after a failure, so failed tests get their one
      // second try here; a real failure fails both.
      // xcodebuild prints its list of failed tests on stderr, not stdout.
      const everything=['(all)'],firstOutput=String(error.stdout??'')+'\n'+String(error.stderr??'');
      const again=error.signal?[]:uiTestsToRetry(firstOutput,everything);
      if(!again.length)throw error;
      retried=again;
      await writeFile(resolve(folder,'screens','xctest-output-first.txt'),firstOutput);
      await exportScreens(bundle,folder,'-first');
      try{reportTests(bundle,'UI TEST first try ');}catch(summaryError){console.warn('No test list: '+String(summaryError.message).slice(0,400));}
      console.log('Second try for: '+again.join(', '));
      bundle=resolve(folder,'workspace-ui-second.xcresult');attempt='-second';
      output=runTests(again===everything?wanted:again,again===everything?limit:Math.min(limit,30));
    }
    await writeFile(resolve(folder,'screens','xctest-output.txt'),output);
    await exportScreens(bundle,folder,attempt);
    try{reportTests(bundle);}catch(error){console.warn('No test list: '+String(error.message).slice(0,400));}
    try{sim('terminate',device,'com.mbaykam.hub');}catch{}
    // xcodebuild can leave the device shut down after a long test run; the
    // first-launch proof below needs it booted again.
    const state=Object.values(JSON.parse(sim('list','devices','-j')).devices).flat().find(entry=>entry.udid===device)?.state;
    if(!screensOnly&&state!=='Booted'){
      stage='reboot';console.log('Rebooting the simulator after the UI tests ('+state+')');
      sim('boot',device);run('xcrun',['simctl','bootstatus',device,'-b'],480000);
    }
    if(screensOnly){
      await writeFile(resolve(folder,'screens-proof.json'),JSON.stringify({...source,runtime:selected.runtime,
        isolatedSimulator:true,nativeHomeFixture:true,physicalAcceptance:false,onlyTest:onlyTest||null,uiTestsPassed:true,passedOnSecondTry:retried},null,2));
    }else{
      await writeFile(resolve(folder,'workspace-ui-proof.json'),JSON.stringify({...source,runtime:selected.runtime,
        isolatedSimulator:true,nativeHomeFixture:true,physicalAcceptance:false,drawersPlannerComposerKeyboardPassed:true,
        knowledgeNoteAndReviewPassed:true,generalPreferencesPassed:true,chatStopAndDraftPassed:true,
        knowledgeSkillsPassed:true,chatFileOutputPassed:true,voiceProfileEditorPassed:true,usageLimitsPassed:true},null,2));
    }
  }else{
    stage='install';console.log('Installing the verified existing bundle');
    if(!nativeDevelopment){
      try{sim('uninstall',device,'com.mbaykam.hub');}catch{} // Only the new isolated clone, never its seed.
    }
    run('xcrun',['simctl','install',device,app],120000);
  }
  if(screensOnly){
    console.log('Screens-only run finished; the first-launch proof was not attempted.');
  }else{
  const testInstalledUI=process.env.TEST_INSTALLED_UI==='1';
  const launchArguments = [];
  if(testInstalledUI){
    const manifest=JSON.parse(await readFile(resolve(app,'public/installed-ui/manifest.json'),'utf8'));
    if(manifest.schema!==1||manifest.profile!=='hub-installed-web-v1')throw Error('The simulator app has no installed renderer.');
    // The simulator process reads this through its UserDefaults argument domain.
    // Writing the preferences plist on the host can race the simulator's cfprefsd.
    launchArguments.push('-hub.ios.server-origin.v1', 'https://installed-ui-simulator.invalid/');
  }
  if(nativeDevelopment)launchArguments.push('--hub-native-home-fixture');
  stage='launch';console.log('Launching HUB');
  const launch=sim('launch',device,'com.mbaykam.hub',...launchArguments),pid=Number(launch.match(/:\s*(\d+)$/)?.[1]);
  if(!pid)throw Error('The app did not report a process ID.');
  // A process can exist before SwiftUI replaces the launch screen.
  await new Promise(resolve=>setTimeout(resolve,4000));
  stage='process';const processName=run('/bin/ps',['-ww','-p',String(pid),'-o','comm=']);
  if(processName!=='App'&&!processName.endsWith('/App.app/App'))throw Error('HUB did not stay running after first launch.');
  // Newer iPhone runtime seeds can expose multiple displays. Capture the
  // primary phone display explicitly rather than relying on simctl's default.
  stage='screenshot';
  const screenshot=resolve(folder,'native-first-launch.png');
  if(nativeDevelopment){
    const candidate=resolve(folder,'native-launch-candidate.png');
    const checker=resolve('mobile/scripts/check-native-home-image.mjs');
    let visible=false;
    for(let attempt=0;attempt<6&&!visible;attempt++){
      if(attempt>0)await new Promise(resolve=>setTimeout(resolve,3500));
      for(const display of ['default','1','0']){
        try{
          const displayArgs=display==='default'?[]:['--display='+display];
          sim('io',device,'screenshot',...displayArgs,candidate);
          run(process.execPath,[checker,candidate]);
          await copyFile(candidate,screenshot);
          visible=true;
          break;
        }catch(error){
          console.warn('Native Home not visible on display '+display+': '+String(error.stderr??error.message).trim().slice(-400));
        }
      }
    }
    if(!visible){
      let logs='';
      try{logs=run('xcrun',['simctl','spawn',device,'log','show','--last','2m','--info','--predicate','process == "App" OR subsystem == "com.mbaykam.hub"'],20_000).slice(-20_000);}
      catch(error){logs=String(error.message).slice(0,1000);}
      await writeFile(resolve(folder,'native-launch-diagnostics.json'),JSON.stringify({logs},null,2));
      throw Error('Native workspace did not appear on a simulator display.');
    }
  }else{
    sim('io',device,'screenshot','--display=1',screenshot);
  }
  await writeFile(resolve(folder,'launch-proof.json'),JSON.stringify({...source,runtime:selected.runtime,baselineMode,displayMode,hostArchitecture:process.arch,bundleId:info.CFBundleIdentifier,appProcessAlive:true,screenshot:'native-first-launch.png',isolatedSimulator:true,freshOS:nativeDevelopment,serverSetupAttempted:testInstalledUI,syntheticOfflineOrigin:testInstalledUI,nativeHomeFixture:nativeDevelopment,physicalAcceptance:false,signedIPhoneDelivery:false},null,2));
  console.log('Isolated native simulator launched HUB and captured its initial UI; no account/server/microphone setup was attempted.');
  }
}catch(error){
  await writeFile(resolve(folder,'launch-failure.json'),JSON.stringify({...source,stage,runtime:selected.runtime,baselineMode,code:error.code??null,signal:error.signal??null,message:String(error.message).slice(0,4000),stdout:String(error.stdout??'').slice(-12000),stderr:String(error.stderr??'').slice(-12000)},null,2));
  if(stage==='xctest'){
    // Keep the whole XCUITest transcript and the per-test failure summary; the
    // JSON above only holds the tail, which hides the failing step.
    await writeFile(resolve(folder,'xctest-output.txt'),String(error.stdout??'')+'\n--- stderr ---\n'+String(error.stderr??'')).catch(()=>{});
    // Screens captured before a failure are often what explains it.
    await exportScreens(bundle,folder,attempt).catch(exportError=>console.warn('Screens export failed: '+exportError.message));
    await copyFile(resolve(folder,'xctest-output.txt'),resolve(folder,'screens','xctest-output.txt')).catch(()=>{});
    try{
      const summary=reportTests(bundle);
      await writeFile(resolve(folder,'xctest-results.json'),summary);
    }catch(summaryError){console.warn('No xcresult summary: '+String(summaryError.message).slice(0,400));}
  }
  throw error;
}finally{
  watcher?.kill();
  if(device&&/^[A-F0-9-]{36}$/i.test(device)){
    for(const action of ['shutdown','delete']){
      try{run('xcrun',['simctl',action,device],20000);}catch(error){console.warn('Isolated simulator cleanup '+action+' failed: '+(error.code??error.message));}
    } // Never mask the original launch failure; runner disposal is the final boundary.
  }
}
