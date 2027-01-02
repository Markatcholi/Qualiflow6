// An opaque grant locator is not an authentication credential. It is only
// useful with the assigned email and delivery of a fresh single-use token.
export const SCAR_RECOVERY_REFERENCE=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export const SCAR_RECOVERY_EMAIL=/^[^\s@]+@[^\s@]+\.[^\s@]+$/;
export const SCAR_RECOVERY_MESSAGE="If this request matches an authorized supplier contact, a new one-time access link will be sent. Check your inbox and spam folder. If needed, retry after five minutes or contact the issuing company.";
export function scarRecoveryReference(value:unknown):value is string{
 return typeof value==="string"&&SCAR_RECOVERY_REFERENCE.test(value);
}
export function scarReturnLink(origin:string,reference:unknown):string|null{
 return scarRecoveryReference(reference)?origin+"/supplier-portal#request="+reference:null;
}
export function scarInviteReferenceSuffix(reference:unknown):string{
 return scarRecoveryReference(reference)?"&request="+reference:"";
}
export function validScarRecoveryRequest(reference:unknown,email:unknown):boolean{
 return scarRecoveryReference(reference)&&typeof email==="string"&&email.trim().length<=254&&SCAR_RECOVERY_EMAIL.test(email.trim());
}

// The credential expires, but the same emailed URL still carries the opaque
// recovery locator. Do not confuse invitation expiry with the recovery option.
export function scarInvitationInstructions(validity:"30 days"|"24 hours",reference:unknown):string{
 return "This one-time invitation expires in "+validity+" and can only be used once."+
  (scarRecoveryReference(reference)?"\n\nTo return to this SCAR after using the invitation or when it expires, open the same portal link above and select Request a New Secure Access Link.":"\n\nIf you need another invitation, contact the issuing company.");
}
