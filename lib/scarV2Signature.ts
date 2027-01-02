import {signatureMatches} from "./scarFinalization";

// Civil date on the signer's device. The server checks the same date against
// its trusted clock and retains the actual signed timestamp independently.
export function scarApprovalToday(now:Date=new Date()):string {
 const two=(n:number)=>String(n).padStart(2,"0");
 return String(now.getFullYear()).padStart(4,"0")+"-"+two(now.getMonth()+1)+"-"+two(now.getDate());
}
export function scarApprovalSignatureValid(actor:string,email:string,date:string,attested:boolean,now:Date=new Date()):boolean {
 return signatureMatches(actor,email,attested)&&date===scarApprovalToday(now);
}
export function scarApprovalTimezone():string {
 return Intl.DateTimeFormat().resolvedOptions().timeZone||"UTC";
}
