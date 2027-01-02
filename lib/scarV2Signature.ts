import {signatureMatches} from "./scarFinalization";

// Civil date on the signer's device. The server checks the same date against
// its trusted clock and retains the actual signed timestamp independently.
export function scarApprovalToday(now:Date=new Date()):string {
 const two=(n:number)=>String(n).padStart(2,"0");
 return String(now.getFullYear()).padStart(4,"0")+"-"+two(now.getMonth()+1)+"-"+two(now.getDate());
}
// Keep the feedback and the signing gate derived from the same checks.
export function scarApprovalSignatureIssues(actor:string,email:string,date:string,attested:boolean,now:Date=new Date()) {
 const emailIssue=!actor.trim()?"Signed-in employee email is unavailable. Refresh or sign in again.":
  !email.trim()?"Enter your signed-in employee email.":
  !signatureMatches(actor,email,true)?`Approver email must match the signed-in email: ${actor.trim()}.`:null;
 const dateIssue=!date?"Select today's approval date.":date!==scarApprovalToday(now)?"Approval date must be today.":null;
 const attestationIssue=attested===true?null:"Confirm the electronic signature before signing.";
 return {email:emailIssue,date:dateIssue,attestation:attestationIssue};
}
export function scarApprovalSignatureValid(actor:string,email:string,date:string,attested:boolean,now:Date=new Date()):boolean {
 const issues=scarApprovalSignatureIssues(actor,email,date,attested,now);
 return !issues.email&&!issues.date&&!issues.attestation;
}
export function scarApprovalTimezone():string {
 return Intl.DateTimeFormat().resolvedOptions().timeZone||"UTC";
}
