export type VerificationOutcome="effective"|"ineffective";
export type ClosureDecision="approved"|"returned";
export type ClosureReturnTarget="implementation"|"effectiveness";
export type FinalizationAssignment="effectiveness"|"closure";
export type VerificationRecord={
 id:string;cycle:number;implementation_submission_id:string;assigned_due_date:string|null;verifier_email:string;verified_on:string;
 method:string;findings:string;evidence_reference:string;outcome:VerificationOutcome;supplier_feedback:string|null;
 revised_implementation_due_date:string|null;signed_by:string;signature_meaning:string;signed_at:string;
};
export type ClosureDecisionRecord={
 id:string;cycle:number;verification_id:string;assigned_due_date:string|null;approver_email:string;decision:ClosureDecision;
 comments:string|null;return_to:ClosureReturnTarget|null;supplier_feedback:string|null;revised_implementation_due_date:string|null;
 signed_by:string;signature_meaning:string;signed_at:string;
};
export type ScarFinalizationState={
 stage:string;effectiveness_cycle:number;closure_cycle:number;effectiveness_owner_email:string|null;effectiveness_due_date:string|null;
 closure_approver_email:string|null;closure_due_date:string|null;closed_at:string|null;closed_by:string|null;
 verifications:VerificationRecord[];closure_decisions:ClosureDecisionRecord[];
};
export function signatureMatches(actor:string,typed:string,attested:boolean):boolean {
 return !!actor.trim()&&actor.trim().toLowerCase()===typed.trim().toLowerCase()&&attested===true;
}
export function needsSupplierRework(outcome:VerificationOutcome|ClosureDecision,returnTo?:ClosureReturnTarget):boolean {
 return outcome==="ineffective"||(outcome==="returned"&&returnTo==="implementation");
}
export const SCAR_FINALIZATION_TEXT_LIMIT=6000;
