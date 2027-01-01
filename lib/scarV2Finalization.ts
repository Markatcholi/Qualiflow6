import type {V2EffectivenessProtocol} from "./scarV2Effectiveness";
import type {VerificationRecord,ClosureDecisionRecord} from "./scarFinalization";
import {v2ValidDate} from "./scarV2Response";
export type V2VerificationOutcome="effective"|"ineffective";
export type V2CustomerOutcome=V2VerificationOutcome|"not_applicable";
export type V2ReworkTarget="implementation"|"investigation";
export type V2ClosureReturnTarget=V2ReworkTarget|"effectiveness";
export type V2VerificationRecord=VerificationRecord&{v2_agreement_id:string;supplier_effectiveness_submission_id:string;customer_required:boolean;customer_outcome:V2CustomerOutcome;customer_na_reason:string|null;supplier_result_review:string;v2_return_to:V2ReworkTarget|null;v2_next_due_date:string|null;v2_next_stage:string|null};
export type V2ClosureRecord=Omit<ClosureDecisionRecord,"return_to">&{return_to:V2ClosureReturnTarget|null;v2_agreement_id:string;supplier_effectiveness_submission_id:string;v2_next_due_date:string|null;v2_next_stage:string};
export type V2FinalizationState={
 stage:string;effectiveness_cycle:number;closure_cycle:number;effectiveness_owner_email:string|null;customer_verification_due_date:string|null;effectiveness_due_date:string|null;implementation_due_date:string|null;
 closure_approver_email:string|null;closure_due_date:string|null;closed_at:string|null;closed_by:string|null;
 agreement_id:string|null;agreement_version:number|null;protocol:V2EffectivenessProtocol|null;
 supplier_result_id:string|null;supplier_result_outcome:V2VerificationOutcome|null;supplier_result_response:Record<string,string>|null;supplier_result_submitted_on:string|null;implementation_completed_on:string|null;
 current_verification_id:string|null;verifications:V2VerificationRecord[];closure_decisions:V2ClosureRecord[];
};
export type V2SupplierVerificationRecord={id:string;cycle:number;outcome:V2VerificationOutcome;signed_at:string;supplier_feedback:string|null;return_to:V2ReworkTarget|null;next_due_date:string|null;next_stage:string|null};
export type V2SupplierClosureRecord={id:string;cycle:number;decision:"approved"|"returned";signed_at:string;supplier_feedback:string|null;return_to:V2ClosureReturnTarget|null;next_due_date:string|null;next_stage:string|null};
export type V2SupplierFinalizationState={stage:string;closed_at:string|null;verifications:V2SupplierVerificationRecord[];closure_decisions:V2SupplierClosureRecord[]};
export const V2_FINALIZATION_LABELS:Record<string,string>={v2_customer_effectiveness_pending:"Customer Effectiveness Verification Pending",v2_closure_review:"SCAR Closure Review"};
export function v2FinalizationVisible(stage:string|null|undefined){return stage==="v2_customer_effectiveness_pending"||stage==="v2_closure_review"||stage==="closed";}
export function v2OverallEffectiveAllowed(supplier:unknown,customer:unknown,required:unknown){
 return supplier==="effective"&&(required===true&&customer==="effective"||required===false&&customer==="not_applicable");
}
export function v2VerificationDateValid(value:unknown,earliest:string|null){return v2ValidDate(value)&&!!earliest&&value>=earliest;}
export function v2ReturnLabel(target:V2ClosureReturnTarget|null,nextStage?:string|null){
 if(target==="effectiveness")return "Repeat Internal Effectiveness Verification";
 if(target==="investigation")return "Investigation and Corrective Action Proposal";
 if(target==="implementation")return nextStage==="v2_effectiveness_proposal_pending"?"Effectiveness Proposal and Renewed Agreement":"Supplier Implementation";
 return "—";
}
export function v2SupplierReturnDueLabel(target:V2ReworkTarget){return target==="investigation"?"Revised Investigation Due By":"Revised Implementation Due By";}
export function v2ReworkRoute(target:V2ClosureReturnTarget,currentImplementationDue:string|null,revisedDue:string){
 if(target==="effectiveness")return "v2_customer_effectiveness_pending";
 if(target==="investigation")return "v2_investigation_pending";
 return revisedDue===currentImplementationDue?"v2_implementation_pending":"v2_effectiveness_proposal_pending";
}
