// Splits the UI tests over several Macs. The tests are read from the source, so
// a new test always runs somewhere; the seconds only balance the groups.
const seconds={
  testHomeTilesPanelsAndMenus:206,testNativeScreenTourForVisualReview:131,testNativeKnowledgeShowsNoteSourceAndCurationEvidence:120,
  testAssistantChangesHomeLive:97,testNativeKnowledgeSkillsFindsExistingWorkflows:86,
  testChatShowsAnInteractiveVisualFromTheModel:79,testNativeChatStopWaitsForTheTurnToEndAndKeepsTheDraft:66,testAppsTab:58,
  testNativeGeneralSettingsDisplaySharedHUBPreferences:55,testCalendarAndTodosOpenFromHome:53,testNotesTab:51,testBrainTab:33,testHomeWithLargeText:23,
  // Guesses until they have run once.
  testBuildsOpenTurnChangeAndExport:200,testLiveScreenFloatsAndOpens:110,testLiveScreenFloatsOverAChat:60,
  testFilesShowProgressAndTryAgain:60,testStepsOnThePCShowTheirPicture:45,testNewBuildPage:45,
  testProjectsHoldThreadsAndTheirControls:140,testArchiveUndoAndSearch:80,testQuickChatOpensReadyToType:60,
};

export const uiTestNames=source=>[...String(source).matchAll(/^\s*func (test[A-Za-z0-9_]+)\s*\(/gm)].map(match=>match[1]);

export function shardTests(names,shard){
  const match=/^([1-9]\d?)\/([1-9]\d?)$/.exec(shard??''),index=Number(match?.[1]),count=Number(match?.[2]);
  if(!match||index>count)throw Error('A shard looks like 1/3.');
  if(!names.length||new Set(names).size!==names.length)throw Error('Expected a list of different UI tests.');
  const groups=Array.from({length:count},()=>({total:0,tests:[]}));
  const time=name=>seconds[name]??90;
  for(const name of [...names].sort((a,b)=>time(b)-time(a)||a.localeCompare(b))){
    const group=groups.reduce((least,next)=>next.total<least.total?next:least);
    group.tests.push(name);group.total+=time(name);
  }
  if(!groups[index-1].tests.length)throw Error('More shards than UI tests.');
  return groups[index-1].tests;
}
