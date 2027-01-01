import {v2ValidDate} from "./scarV2Response";
export const V2_SUPPLIER_CHECK_FIELDS=[
 ["supplier_method","Supplier process effectiveness method"],
 ["supplier_criteria","Measurable acceptance criteria"],
 ["supplier_scope","Sample size, monitoring period and scope (or rationale if not applicable)"],
 ["supplier_evidence","Evidence to provide"],
 ["check_due_date","Effectiveness Check Due By"],
] as const;
export const V2_CUSTOMER_CHECK_FIELDS=[
 ["customer_method","Customer verification method (e.g. receiving inspection or recurrence monitoring)"],
 ["customer_criteria","Customer acceptance criteria"],
 ["customer_scope","Sample size, monitoring period and scope (or rationale if not applicable)"],
 ["customer_evidence","Customer verification evidence"],
] as const;
export type V2EffectivenessProposal=Record<string,string>;
export type V2EffectivenessProtocol=Record<string,string|boolean>&{customer_required:boolean};
export type V2ProposalSnapshot={id:string;cycle:number;protocol:V2EffectivenessProposal;submitted_at:string;signed_by:string;signer_name:string;signature_meaning:string};
export type V2Agreement={id:string;version:number;proposal_submission_id:string;previous_agreement_id:string|null;protocol:V2EffectivenessProtocol;check_due_date:string;implementation_due_date_snapshot:string;owner_summary:string|null;owner_signed_by:string;owner_signed_at:string;owner_signature_meaning:string;decision:"accepted"|"returned"|null;supplier_signed_at:string|null;supplier_signed_by?:string;supplier_signer_name?:string;supplier_comments?:string;supplier_signature_meaning?:string;internal_notes?:string;investigation_submission_id?:string};
export type V2EffectivenessState={stage:string;proposal_cycle:number;agreement_version:number;implementation_due_date:string|null;effectiveness_due_date:string|null;agreed_effectiveness_id:string|null;draft:V2EffectivenessProposal|null;proposals:V2ProposalSnapshot[];agreements:V2Agreement[]};
export const V2_EFFECTIVENESS_LABELS:Record<string,string>={
 v2_effectiveness_proposal_pending:"Effectiveness Check Proposal Pending",
 v2_effectiveness_proposal_review:"Effectiveness Check Proposal Under Review",
 v2_effectiveness_agreement_pending:"Supplier Effectiveness Agreement Pending",
 v2_effectiveness_agreement_review:"Effectiveness Agreement Returned for Revision",
 v2_implementation_pending:"Implementation Pending"
};
export function v2EffectivenessVisible(stage:string|null|undefined){return stage==="closed"||!!stage&&stage.startsWith("v2_")&&!["v2_initial_pending","v2_initial_review","v2_investigation_pending","v2_investigation_review"].includes(stage);}
const supplierKeys:string[]=V2_SUPPLIER_CHECK_FIELDS.map(([field])=>field);
const customerKeys:string[]=[...V2_CUSTOMER_CHECK_FIELDS.map(([field])=>field),"customer_na_reason"];
function normalizeText(input:Record<string,unknown>,keys:string[]){const out:Record<string,string>={};for(const k of keys){const v=input[k]===undefined?"":input[k];if(typeof v!=="string"||v.length>6000)return null;out[k]=v.trim();}return out;}
export function normalizeV2EffectivenessProposal(input:unknown):V2EffectivenessProposal|null{
 if(!input||typeof input!=="object"||Array.isArray(input))return null;
 const raw=input as Record<string,unknown>;if(Object.keys(raw).some(k=>!supplierKeys.includes(k)))return null;
 const response=normalizeText(raw,supplierKeys);
 if(!response||response.check_due_date&&!v2ValidDate(response.check_due_date))return null;
 return response;
}
export function v2CheckDateValid(value:unknown,implementationDue:string|null){
 return v2ValidDate(value)&&!!implementationDue&&v2ValidDate(implementationDue)&&value>=implementationDue;
}
export function proposalComplete(p:V2EffectivenessProposal,implementationDue:string|null){
 return supplierKeys.every(k=>!!p[k]?.trim())&&v2CheckDateValid(p.check_due_date,implementationDue);
}
export function normalizeV2EffectivenessProtocol(input:unknown,implementationDue:string|null):V2EffectivenessProtocol|null{
 if(!input||typeof input!=="object"||Array.isArray(input))return null;
 const raw=input as Record<string,unknown>;
 if(typeof raw.customer_required!=="boolean"||Object.keys(raw).some(k=>!supplierKeys.includes(k)&&!customerKeys.includes(k)&&k!=="customer_required"))return null;
 const base=normalizeText(raw,supplierKeys),customer=normalizeText(raw,customerKeys);
 if(!base||!customer||!proposalComplete(base,implementationDue))return null;
 if(raw.customer_required){if(V2_CUSTOMER_CHECK_FIELDS.some(([k])=>!customer[k]))return null;customer.customer_na_reason="";}
 else {if(!customer.customer_na_reason)return null;for(const [k] of V2_CUSTOMER_CHECK_FIELDS)customer[k]="";}
 return {...base,...customer,customer_required:raw.customer_required};
}
export function currentAgreement(s:V2EffectivenessState|null):V2Agreement|undefined{return s?.stage==="v2_effectiveness_agreement_pending"?s.agreements.find(a=>a.version===s.agreement_version&&!a.decision):undefined;}
export function previousReturnedAgreement(s:V2EffectivenessState|null):V2Agreement|undefined{return s?.stage==="v2_effectiveness_agreement_review"?s.agreements.find(a=>a.version===s.agreement_version-1&&a.decision==="returned"):undefined;}
