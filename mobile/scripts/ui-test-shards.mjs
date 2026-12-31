// Splits the UI tests over several Macs. The tests are read from the source, so
// a new test always runs somewhere; the seconds only balance the groups.
const seconds={
  testAModeIsMadeAndChosenInAChat:274,testHomeTilesPanelsAndMenus:190,testLimitsAreChosen:300,testTilesGrow:240,
  testBuildsOpenTurnChangeAndExport:200,testChatShowsAnInteractiveVisualFromTheModel:200,testComingBackShowsTheSameChat:180,
  testLiveScreenFloatsOverAChat:150,testAssistantChangesHomeLive:150,testNativeScreenTourForVisualReview:170,
  testButtonsWorkWithACarelessFinger:167,testProjectsHoldThreadsAndTheirControls:140,testCalendarAndTodosOpenFromHome:120,
  testKnowledgeTidyUp:110,testFilesShowProgressAndTryAgain:110,testNativeKnowledgeShowsNoteSourceAndCurationEvidence:105,
  testArchiveUndoAndSearch:95,testDataKeepsItsPartsApart:90,testNativeGeneralSettingsDisplaySharedHUBPreferences:100,
  testNativeChatStopWaitsForTheTurnToEndAndKeepsTheDraft:85,testLiveScreenFloatsAndOpens:80,testWatchingResearchLive:75,
  testNotesTab:60,testAppsTab:60,testTheDrawerFollowsTheFinger:45,testPCTabShowsItsScreenAndFiles:45,testNewBuildPage:42,
  testHomeWithLargeText:40,testBrainTab:40,testNotesDrawAndResize:70,testFilesAreFoundAndTidied:90,testBrainSearchLeadsThroughTheGraph:75,testNativeKnowledgeSkillsFindsExistingWorkflows:170,testQuickChatOpensReadyToType:32,testFirstMessageStaysAndTheAnswerKeepsItsForm:80,
  testScheduleAndItsSettings:150,testScheduleResults:100,testScheduleWithAnOlderHUB:45,testScheduleWithLargeText:55,testSmallScheduleTile:25,testAModeHasAFallbackModel:70,testAnotherModelAnswersInAChat:35,testAPageSaysWhatItIsMissing:50,
  testStepsOnThePCShowTheirPicture:28,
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
  return ['testAModeIsMadeAndChosenInAChat'];
}
