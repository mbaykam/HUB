import {learn} from "./learn.ts";
import {deepResearch} from "./deep-research.ts";
import {canvasDesign} from "./canvas-design.ts";
import {skillCreator} from "./skill-creator.ts";

/** A skill that comes with HUB. It is part of the program, so an update can
 * improve it; the user's own version of one is an ordinary saved skill with
 * the same name, and that one is used instead. */
export interface BuiltinSkill {
  name:string;
  title:string;
  /** An SF Symbol for the Skills page. */
  icon:string;
  /** One line for the user: what they get. */
  summary:string;
  /** Something the user could send to start it. */
  example:string;
  /** When the assistant uses it. The list in its instructions shows only the first 180 characters. */
  description:string;
  requiredTools:string[];
  content:string;
}
export const BUILTIN_SKILLS:readonly BuiltinSkill[]=[learn,deepResearch,canvasDesign,skillCreator];
