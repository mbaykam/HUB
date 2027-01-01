import type {HubCharacter} from "./character-contract.ts";
export type AutomationTrigger =
 |{kind:"once";at:number}
 |{kind:"interval";seconds:number}
 |{kind:"calendar";hour:number;minute:number;days:number[];timezone:string}
 /** One day a year, or a month when `month` (1-12) is left out. */
 |{kind:"date";month?:number;day:number;hour:number;minute:number;timezone:string}
 |{kind:"watch";url:string;seconds:number;rule:"changed"|"contains"|"not-contains"|"above"|"below";value?:string;jsonPath?:string;fireOnFirst?:boolean}
 |{kind:"event";event:string;path?:string;operator?:"equals"|"contains"|"above"|"below";value?:string};
/** task: HUB does the prompt and reports; reminder: the prompt is sent as a
 * notification with no model call; heartbeat: a periodic check of the prompt's
 * checklist that stays silent unless something needs the user. */
export type AutomationKind="task"|"reminder"|"heartbeat";
/** Minutes after local midnight; end may be before start (overnight). */
export interface ActiveHours {start:number;end:number;timezone:string}
/** light: a quick, cheaper model of a plan the user already has, for watches and
 * simple checks. main, or nothing: the character's own model. */
export type AutomationModel="light"|"main";
export const AUTOMATION_MODELS:readonly AutomationModel[]=["light","main"];
/** One model the user chose for a task, in place of a mode's. */
export type AutomationRoute=NonNullable<HubCharacter["route"]>;
/** When a repeating task ends by itself: once it told the user something, or at a time. */
export interface AutomationStop {told?:true;at?:number}
/** A run that went on with the second model of its mode. */
export interface AutomationSwitch {from:string;to:string;why:string;until?:number}
/** Rounds of tool calls in one run. A guard against a run that never ends, not
 * a budget: a check of a few pages needs five to ten. */
export const TASK_STEPS=20,MAX_TASK_STEPS=30;
export interface AutomationInput {title:string;prompt:string;characterId:string;trigger:AutomationTrigger;missed:"skip"|"catch-up";tools:string[];allowWrites:boolean;maxOutputTokens:number;maxSteps:number;dailyMaxRuns:number;dailyBudget:number;inputPrice:number;outputPrice:number;notification:"pwa";sourceSessionId?:string;goalId?:string;kind?:AutomationKind;activeHours?:ActiveHours;model?:AutomationModel;
  route?:AutomationRoute;
  /** What is worth a message, in the user's words. */
  tellWhen?:string;stop?:AutomationStop;
  /** Looks for something, as opposed to work at set times. */
  watching?:boolean}
export type AutomationStatus="scheduled"|"checking"|"running"|"waiting-credit"|"budget-paused"|"delayed"|"failed"|"completed"|"paused"|"cancelled";
export interface AutomationRun {id:string;at:number;dueAt:number;sessionId:string;route?:string;status:"running"|"completed"|"failed"|"waiting-credit"|"interrupted";result?:string;error?:string;code?:string;estimatedCost:number;finishedAt?:number;
  /** The tools it used, each with how often. */
  did?:string[];
  /** Model calls this run made. */
  steps?:number;
  /** It looked and had nothing to tell. */
  quiet?:boolean;switched?:AutomationSwitch;
  /** Only while it runs: its note for the next run. */
  seen?:string}
export interface HubAutomation extends AutomationInput {id:string;revision:number;state:"active"|"paused"|"cancelled"|"completed";status:AutomationStatus;createdAt:number;updatedAt:number;nextAt?:number;lastCheckAt?:number;lastValue?:string;lastMatch?:boolean;pendingEvent?:string;lastError?:string;runs:AutomationRun[];
  /** Programs on this PC its text names, each with the answer of the user. */
  scripts?:{path:string;approved?:number;denied?:number}[];
  /** Its own note of what it had seen, for the next run. */
  seen?:string;
  /** The watched page as it was at the last look. */
  lastText?:string;
  /** Failed runs in a row. */
  failures?:number;
  /** When the user was told that it keeps failing; empty again once it works. */
  alertedAt?:number}
export interface AutomationsSnapshot {revision:number;automations:HubAutomation[];hostRunsOnlyWhileOnline:true;blockedRoutes:{route:string;message:string}[];characters:{id:string;name:string;route:{provider:string;model:string;reasoningEffort?:string}|null}[]}
export const defaultAutomation:Omit<AutomationInput,"characterId"|"title"|"prompt"|"trigger">={missed:"catch-up",tools:["hub_web_search","web_search","web_fetch","camofox_search","camofox_open","camofox_snapshot","camofox_close","hub_knowledge_search","hub_knowledge_read","hub_home_tiles"],allowWrites:false,maxOutputTokens:2048,maxSteps:TASK_STEPS,dailyMaxRuns:6,dailyBudget:.2,inputPrice:.1,outputPrice:.5,notification:"pwa"};
