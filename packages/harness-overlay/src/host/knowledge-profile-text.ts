/** Facts go in without a review, so they are called learned. Files written
 * before that say "Reviewed"; both are read, and the next change renames them. */
export const learnedHeadings=(text:string)=>text.replaceAll("### Reviewed user fact ·","### Learned user fact ·");
export function withoutBlocks(content:string,blocks:readonly string[]){
  // The last copy goes first, so two identical entries lose the right one.
  for(const block of [...blocks].reverse()){const at=content.lastIndexOf(block);if(at>=0)content=content.slice(0,at)+content.slice(at+block.length);}
  return content;
}
