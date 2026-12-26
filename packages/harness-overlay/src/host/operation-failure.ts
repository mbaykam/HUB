/** Native end reasons are structured objects. Dispatch is never completion. */
export function operationFailure(reason:any):{kind:string;code:string;message:string;quota:boolean}|undefined {
  const kind=typeof reason==="string"?reason:reason?.kind??"unknown";
  if(kind==="completed")return;
  const code=String(reason?.error?.code??reason?.code??kind).slice(0,80);
  const message=String(reason?.error?.message??reason?.message??kind).slice(0,1000);
  return {kind,code,message,quota:isQuotaFailure({code,message})};
}
/** A pay-as-you-go account that is empty; unlike a plan's limit it does not reset by itself. */
export function isOutOfCredit(code:unknown,message:unknown){
  return /^(402|INSUFFICIENT_CREDITS|CREDITS_EXHAUSTED)$/i.test(String(code??""))||/^\s*402\b|requires? more credits|insufficient (?:credits|balance)|out of credits|no credits/i.test(String(message??""));
}
/** What the assistant says in a call when its model gave no answer. */
export function spokenFailure(reason:any,turkish:boolean){
  const failed=operationFailure(reason);if(!failed)return;
  if(isOutOfCredit(failed.code,failed.message))return turkish?"Aramalarda kullandığım modelin hesabında bakiye kalmamış. Bakiye ekleyebilir ya da ayarlardaki modlardan başka bir model seçebilirsin.":"The model I use for calls is out of credit. You can add credit, or pick another model under modes in the settings.";
  if(failed.quota)return turkish?"Aramalarda kullandığım modelin limiti doldu. Ayarlardaki modlardan başka bir model seçebilirsin.":"The model I use for calls has reached its limit. You can pick another one under modes in the settings.";
  return turkish?"Kullandığım model şu an cevap vermedi. Biraz sonra tekrar dener misin?":"The model I use didn't answer just now. Please try again in a moment.";
}
export function isQuotaFailure(error:any){
  if(isOutOfCredit(error?.code,error?.message))return true;
  return /^(QUOTA|INSUFFICIENT_QUOTA|INSUFFICIENT_CREDITS|CREDITS_EXHAUSTED|SUBSCRIPTION[-_]LIMIT|402)$/i.test(String(error?.code??"")) || /insufficient (?:quota|credits|balance)|out of credits|no credits|credit balance.*(?:low|exhaust)|usage limit.*(?:reached|exceeded)|hit your (?:[\w-]+ ){0,4}limit|in_flight_budget_exhausted/i.test(String(error?.message??""));
}
