import {v2ValidDate} from "./scarV2Response";
import type {V2EffectivenessProposal} from "./scarV2Effectiveness";
export const V2_DELIVERY_FIELDS={
 v2_implementation:[["implemented_actions","Completed corrective actions (trace to approved actions)"],["actual_completion_date","Actual implementation completion date"],["evidence_summary","Objective implementation evidence summary"]],
 supplier_effectiveness:[["actual_check_date","Actual effectiveness check date"],["measured_results","Measured results against the agreed supplier criteria"],["outcome","Supplier effectiveness outcome"],["evidence_summary","Objective effectiveness evidence summary"]]
} as const;
export type V2DeliveryPhase=keyof typeof V2_DELIVERY_FIELDS;
export type V2DeliveryResponse=Record<string,string>;
export type V2DeliverySubmission={id:string;phase:V2DeliveryPhase;cycle:number;response:V2DeliveryResponse;due_date:string;agreement_id:string;implementation_submission_id:string|null;signed_by:string;signer_name:string;signature_meaning:string;submitted_at:string;decision:"accepted"|"returned"|null;supplier_feedback:string|null;reviewed_at:string|null;next_due_date:string|null;return_to:"implementation"|"investigation"|null;next_stage:string|null;internal_notes?:string;reviewed_by?:string;review_signature_meaning?:string};
export type V2DeliveryState={stage:string;implementation_cycle:number;supplier_effectiveness_cycle:number;implementation_due_date:string|null;effectiveness_due_date:string|null;agreement_id:string|null;agreement_version:number|null;approved_corrective_actions:string|null;supplier_protocol:V2EffectivenessProposal|null;agreement_accepted_on:string|null;implementation_completed_on:string|null;current_review_feedback:string|null;draft:V2DeliveryResponse|null;history:V2DeliverySubmission[]};
export const V2_DELIVERY_LABELS:Record<string,string>={
 v2_implementation_pending:"Implementation Pending",
 v2_implementation_review:"Implementation Evidence Under Review",
 v2_supplier_effectiveness_pending:"Supplier Effectiveness Results Pending",
 v2_customer_effectiveness_pending:"Customer Effectiveness Verification Pending"
};
export function isV2DeliveryPhase(value:unknown):value is V2DeliveryPhase{return value==="v2_implementation"||value==="supplier_effectiveness";}
export function deliveryPhaseLabel(phase:V2DeliveryPhase){return phase==="v2_implementation"?"Corrective Action Implementation":"Supplier Effectiveness Results";}
export function activeDeliveryPhase(stage:string):V2DeliveryPhase|null{
 if(stage==="v2_implementation_pending"||stage==="v2_implementation_review")return "v2_implementation";
 if(stage==="v2_supplier_effectiveness_pending"||stage==="v2_customer_effectiveness_pending")return "supplier_effectiveness";
 return null;
}
export function deliveryEditable(stage:string,phase:V2DeliveryPhase){return stage===(phase==="v2_implementation"?"v2_implementation_pending":"v2_supplier_effectiveness_pending");}
export function deliveryCycle(state:V2DeliveryState,phase:V2DeliveryPhase){return phase==="v2_implementation"?state.implementation_cycle:state.supplier_effectiveness_cycle;}
export function deliveryDue(state:V2DeliveryState,phase:V2DeliveryPhase){return phase==="v2_implementation"?state.implementation_due_date:state.effectiveness_due_date;}
export function earliestDeliveryDate(state:V2DeliveryState,phase:V2DeliveryPhase){return phase==="v2_implementation"?state.agreement_accepted_on:state.implementation_completed_on;}
export function deliveryDateKey(phase:V2DeliveryPhase){return phase==="v2_implementation"?"actual_completion_date":"actual_check_date";}
export function normalizeV2Delivery(phase:V2DeliveryPhase,input:unknown):V2DeliveryResponse|null{
 if(!input||typeof input!=="object"||Array.isArray(input))return null;
 const keys:string[]=V2_DELIVERY_FIELDS[phase].map(f=>String(f[0])),raw=input as Record<string,unknown>,out:V2DeliveryResponse={};
 if(Object.keys(raw).some(k=>!keys.includes(k)))return null;
 for(const k of keys){const v=raw[k]===undefined?"":raw[k];if(typeof v!=="string"||v.length>6000)return null;out[k]=v.trim();}
 const date=out[deliveryDateKey(phase)];if(date&&!v2ValidDate(date))return null;
 if(phase==="supplier_effectiveness"&&!["","effective","ineffective"].includes(out.outcome))return null;
 return out;
}
export function deliveryComplete(phase:V2DeliveryPhase,r:V2DeliveryResponse,earliest:string|null){
 const actual=r[deliveryDateKey(phase)];
 return V2_DELIVERY_FIELDS[phase].every(([f])=>!!r[f]?.trim())&&v2ValidDate(actual)&&!!earliest&&actual>=earliest&&(phase!=="supplier_effectiveness"||["effective","ineffective"].includes(r.outcome));
}
export function currentImplementationReview(state:V2DeliveryState|null){return state?.stage==="v2_implementation_review"?state.history.find(s=>s.phase==="v2_implementation"&&s.cycle===state.implementation_cycle&&s.agreement_id===state.agreement_id&&!s.decision):undefined;}
export function implementationReturnStage(target:"implementation"|"investigation",currentDue:string|null,newDue:string){
 if(target==="investigation")return "v2_investigation_pending";
 return currentDue===newDue?"v2_implementation_pending":"v2_effectiveness_proposal_pending";
}
