import {execFileSync} from 'node:child_process';
import {mkdir,writeFile,readFile} from 'node:fs/promises';
import {resolve,dirname} from 'node:path';
import {createHash,randomUUID} from 'node:crypto';
import {cpus,loadavg} from 'node:os';
import {setTimeout as delay} from 'node:timers/promises';
import {validateRendererReceipt} from './renderer-receipt.mjs';
import {readInstalledUI} from './installed-ui-bundle.mjs';
import {selectSimulatorSeed} from './simulator-source.mjs';

if(process.platform!=='darwin')throw Error('Actual installed renderer checks require macOS/Xcode/iOS Simulator.');
if(!process.env.HUB_INSTALLED_UI_DOCUMENT_PATH)throw Error('Explicit verified installed document path is required.');
const documentPath=resolve(process.env.HUB_INSTALLED_UI_DOCUMENT_PATH);
if(!documentPath.endsWith('/document.html'))throw Error('Expected exact exported document.html.');
const built=await readInstalledUI(dirname(documentPath));
const output=resolve('mobile/build/installed-renderer'),evidence=resolve(output,'evidence');
await mkdir(evidence,{recursive:true});
const env=Object.fromEntries(['PATH','HOME','TMPDIR','DEVELOPER_DIR','LANG','LC_ALL'].filter(name=>process.env[name]).map(name=>[name,process.env[name]]));
env.HUB_INSTALLED_UI_DOCUMENT_PATH=documentPath;
const run=(command,args,timeout=60000)=>execFileSync(command,args,{env,encoding:'utf8',timeout,maxBuffer:18_000_000,stdio:['ignore','pipe','pipe']}).trim();
// The Intel Macs start at once but are several times slower: a new iPhone alone
// needs eight to ten minutes there.
const sim=(...args)=>run('xcrun',['simctl',...args],240000);
const result=resolve(evidence,'renderer.xcresult'),project=resolve(output,'project'),derived=resolve(output,'derived');
let device,stage='prepare';
try{
 const xcode=run('xcodebuild',['-version']);
 if(!/^Xcode 2[67]\b/mu.test(xcode))throw Error('Actual renderer probe requires Xcode 26 or 27.');
 run('python3',['mobile/probes/KeyboardAccessory/generate-project.py','--output',project]);
 const copied=await readInstalledUI(resolve(project,'InstalledUI'));
 if(copied.manifest.document.sha256!==built.manifest.document.sha256||!copied.document.equals(built.document)||!copied.data.equals(built.data))throw Error('Generator changed exact exported bytes.');
 const selected=selectSimulatorSeed(JSON.parse(sim('list','devices','available','-j')).devices);
 stage='clone';device=sim('clone',selected.seed,'HUB isolated renderer '+(process.env.GITHUB_RUN_ID??'local'));
 if(!/^[A-F0-9-]{36}$/iu.test(device))throw Error('Unexpected isolated simulator identity.');
 stage='boot';sim('boot',device);run('xcrun',['simctl','bootstatus',device,'-b'],1200000);
 const args=['-project',resolve(project,'KeyboardAccessory.xcodeproj'),'-scheme','KeyboardAccessory','-destination','platform=iOS Simulator,id='+device,'-derivedDataPath',derived,'CODE_SIGNING_ALLOWED=NO'];
 stage='build-for-testing';await writeFile(resolve(evidence,'build.log'),run('xcodebuild',['build-for-testing',...args],1500000));
 const embedded=await readInstalledUI(resolve(derived,'Build/Products/Debug-iphonesimulator/KeyboardAccessory.app/InstalledUI'));
 if(!embedded.document.equals(built.document)||!embedded.data.equals(built.data))throw Error('Built app does not embed exact verified renderer/manifest bytes.');
 // A new iPhone looks through its sample photos for many minutes and starves
 // the page under test: one question to the screen then took over 30 seconds.
 // Nothing here needs those services, and the Mac gets time to become quiet.
 stage='settle';
 for(const service of ['com.apple.mediaanalysisd','com.apple.photoanalysisd'])for(const where of ['system','user/501','gui/501'])
  try{run('xcrun',['simctl','spawn',device,'launchctl','bootout',where+'/'+service],20000);console.log('Stopped '+service);break;}catch{/* not there */}
 const settle=async()=>{
  const begin=Date.now(),calm=cpus().length*1.5;
  while(Date.now()-begin<360000&&(Date.now()-begin<20000||loadavg()[0]>calm))await delay(10000);
  console.log('Settled for '+Math.round((Date.now()-begin)/1000)+' s, load '+loadavg()[0].toFixed(1)+' on '+cpus().length+' cores');
 };
 await settle();
 stage='actual-renderer-ui-test';
 // One more try: a slow runner can fail the simulator, not the renderer. The
 // first failure stays in the evidence, and the second try must pass in full.
 const uiTest=bundle=>run('xcodebuild',['test-without-building',...args,'-only-testing:KeyboardAccessoryUITests/KeyboardAccessoryUITests/testInstalledRendererActualHomeAndCompactComposer','-parallel-testing-enabled','NO','-resultBundlePath',bundle],1200000);
 let log;
 try{log=uiTest(result);}catch(error){
  await writeFile(resolve(evidence,'first-try.log'),String(error.stdout??'')+String(error.stderr??''));
  console.warn('Renderer UI test failed once; trying again.');await settle();
  log=uiTest(resolve(evidence,'renderer-retry.xcresult'));
 }
 await writeFile(resolve(evidence,'xcodebuild.log'),log);
 if(!/testInstalledRendererActualHomeAndCompactComposer.*passed/u.test(log)||/testInstalledRendererActualHomeAndCompactComposer.*skipped/iu.test(log))throw Error('Required actual renderer test did not explicitly pass.');
 stage='fresh-renderer-receipt';
 const nonce=randomUUID(),bundle='dev.hub.probe.KeyboardAccessory';
 // simctl launch hung past 60 s on a busy runner (build 54) after the UI test
 // itself had passed: give it longer, and one more try.
 const launch=()=>run('xcrun',['simctl','launch','--terminate-running-process',device,bundle,'--installed-renderer','--renderer-receipt-nonce',nonce],300000);
 try{launch();}catch(error){if(error.code!=='ETIMEDOUT')throw error;await delay(5000);launch();}
 const container=sim('get_app_container',device,bundle,'data');
 const receiptFile=resolve(container,'Documents',`installed-renderer-${nonce}.json`);
 let receipt;
 for(let attempt=0;attempt<720;attempt++){
  try{receipt=JSON.parse(await readFile(receiptFile,'utf8'));break;}catch(error){if(error.code!=='ENOENT')throw error;}
  await delay(250);
 }
 validateRendererReceipt(receipt,{nonce,documentSHA256:built.manifest.document.sha256,manifestSHA256:createHash('sha256').update(built.data).digest('hex'),documentBytes:built.document.length});
 await writeFile(resolve(evidence,'renderer-receipt.json'),JSON.stringify(receipt,null,2));
 stage='simulator-renderer-screenshot';
 const screenshot=resolve(evidence,'renderer-ios.png');
 // simctl io can hang on a busy runner (build 43 timed out twice at 60 s):
 // give it longer and try again before failing the probe.
 for(let attempt=1;;attempt++){
  try{run('xcrun',['simctl','io',device,'screenshot','--display=1',screenshot],180000);break;}
  catch(error){if(attempt>=3)throw error;await delay(5000);}
 }
 const png=await readFile(screenshot);
 if(png.length<1000||!png.subarray(0,8).equals(Buffer.from([137,80,78,71,13,10,26,10]))||png.readUInt32BE(16)<1||png.readUInt32BE(20)<1)throw Error('Simulator did not produce an actual renderer PNG');
 await writeFile(resolve(evidence,'proof.json'),JSON.stringify({screenshot:{file:'renderer-ios.png',sha256:createHash('sha256').update(png).digest('hex'),bytes:png.length,width:png.readUInt32BE(16),height:png.readUInt32BE(20)},receiptNonce:nonce,sourceSha:process.env.GITHUB_SHA,artifactSourceSha:process.env.HUB_PROBE_ARTIFACT_SOURCE_SHA??process.env.GITHUB_SHA,documentSHA256:built.manifest.document.sha256,documentBytes:built.document.length,manifestSHA256:createHash('sha256').update(built.data).digest('hex'),productionWebViewSHA256:createHash('sha256').update(await readFile('mobile/native/Sources/HubNative/HubWebView.swift')).digest('hex'),xcode,runtime:selected.runtime,isolatedSimulator:true,exactEmbeddedBytes:true,realRendered:true,actualUIKitScene:true,nativeBridge:false,networkBlockedByTestCSP:true,physicalIPhoneAcceptance:false},null,2));
 console.log('Actual exported renderer Home and compact composer passed in an isolated iOS UIKit app host; physical iPhone/auth acceptance remains separate.');
}catch(error){
 await writeFile(resolve(evidence,'failure.json'),JSON.stringify({stage,code:error.code??null,message:String(error.message).slice(0,2000),stdout:String(error.stdout??'').slice(-30000),stderr:String(error.stderr??'').slice(-5000)},null,2));
 throw error;
}finally{
 try{run('xcrun',['xcresulttool','export','attachments','--path',result,'--output-path',resolve(evidence,'attachments')],60000);}catch{}
 if(device&&/^[A-F0-9-]{36}$/iu.test(device))for(const action of ['shutdown','delete'])try{run('xcrun',['simctl',action,device],120000);}catch{}
 // Left alone, GitHub needed 14 minutes to clear away what the simulator leaves
 // running. Only on its throwaway Macs.
 if(process.env.GITHUB_ACTIONS==='true')try{run('pkill',['-9','-f','CoreSimulator'],20000);}catch{}
}
