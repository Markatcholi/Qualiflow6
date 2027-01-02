export const V2_PHASE_FIELDS={
 initial_response:[["supplier_decision","SCAR Acceptance"],["supplier_owner_name","Supplier SCAR Owner Name"],["supplier_owner_email","Supplier SCAR Owner Email"],["dispute_rationale","Rejection / Dispute Rationale"],["containment","Immediate containment"],["immediate_correction","Immediate correction"],["affected_scope","Affected products, lots and scope"]],
 investigation:[["investigation","Investigation findings"],["root_cause","Root cause"],["corrective_actions","Proposed corrective actions"],["proposed_completion_date","Proposed implementation completion date"]],
} as const;
export type V2Phase=keyof typeof V2_PHASE_FIELDS;
export type V2Response=Record<string,string>;
export type V2Submission={id:string;phase:V2Phase;cycle:number;response:V2Response;due_date:string;submitted_at:string;signed_by:string;signer_name:string;signature_meaning:string;decision:"accepted"|"returned"|"withdrawn"|null;supplier_feedback:string|null;reviewed_at:string|null;next_due_date:string|null;internal_notes?:string|null;reviewed_by?:string|null;review_signature_meaning?:string|null};
export type V2State={stage:string;initial_response_due_date:string|null;investigation_due_date:string|null;implementation_due_date:string|null;initial_response_cycle:number;investigation_cycle:number;draft?:V2Response|null;history:V2Submission[]};
export const V2_STAGE_LABELS:Record<string,string>={
 v2_initial_pending:"Initial Response Pending",v2_initial_review:"Initial Response Under Review",
 v2_investigation_pending:"Investigation and Corrective Action Proposal Pending",v2_investigation_review:"Investigation Under Review",
 v2_effectiveness_proposal_pending:"Effectiveness Check Proposal Pending",
};
export function isV2Phase(value:unknown):value is V2Phase{return value==="initial_response"||value==="investigation";}
export function v2PhaseLabel(phase:V2Phase){return phase==="initial_response"?"Initial Response":"Investigation and Corrective Action Proposal";}
export function v2ActivePhase(stage:string):V2Phase|null{
 if(stage==="v2_initial_pending"||stage==="v2_initial_review")return "initial_response";
 if(stage==="v2_investigation_pending"||stage==="v2_investigation_review")return "investigation";
 return null;
}
export function v2Cycle(state:V2State,phase:V2Phase){return phase==="initial_response"?state.initial_response_cycle:state.investigation_cycle;}
export function v2Due(state:V2State,phase:V2Phase){return phase==="initial_response"?state.initial_response_due_date:state.investigation_due_date;}
export function v2Editable(stage:string,phase:V2Phase){return stage===(phase==="initial_response"?"v2_initial_pending":"v2_investigation_pending");}
export function v2ValidDate(value:unknown):value is string{
 if(typeof value!=="string"||!/^\d{4}-\d{2}-\d{2}$/.test(value)||value.startsWith("0000"))return false;
 const d=new Date(value+"T00:00:00Z");return Number.isFinite(d.getTime())&&d.toISOString().slice(0,10)===value;
}
export function v2Disputed(response:V2Response){return response.supplier_decision==="disputed";}
export function v2VisibleField(phase:V2Phase,field:string,response:V2Response){
 if(phase==="investigation"||field==="supplier_decision")return true;
 if(v2Disputed(response))return field==="dispute_rationale";
 return response.supplier_decision==="accepted"&&field!=="dispute_rationale";
}
export function v2RequiredField(phase:V2Phase,field:string,response:V2Response){
 return v2VisibleField(phase,field,response);
}
// Existing signed snapshots are preserved, including any historically supplied
// owner or containment details. New disputes have only decision and rationale.
export function v2SnapshotField(phase:V2Phase,field:string,response:V2Response){
 if(phase==="investigation")return true;
 if(v2Disputed(response))return field==="supplier_decision"||field==="dispute_rationale"||!!response[field]?.trim();
 return field!=="dispute_rationale"&&(!["supplier_decision","supplier_owner_name","supplier_owner_email"].includes(field)||field in response);
}
export function v2OwnerEmailValid(email:string){return !!email&&email.length<=254&&/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email);}
export function normalizeV2Response(phase:V2Phase,input:unknown):V2Response|null {
 if(!input||typeof input!=="object"||Array.isArray(input))return null;
 const fields=V2_PHASE_FIELDS[phase].map(f=>String(f[0])),raw=input as Record<string,unknown>,out:V2Response={};
 if(Object.keys(raw).some(k=>!fields.includes(k)))return null;
 for(const f of fields){const value=raw[f]??"";if(typeof value!=="string"||value.length>6000)return null;out[f]=value.trim();}
 if(phase==="initial_response"){
  if(!["","accepted","disputed"].includes(out.supplier_decision))return null;
  if(v2Disputed(out)){
   for(const [field] of V2_PHASE_FIELDS.initial_response)if(field!=="supplier_decision"&&field!=="dispute_rationale")out[field]="";
  }else{
   if(out.supplier_owner_name.length>200||out.supplier_owner_email.length>254)return null;
   out.supplier_owner_email=out.supplier_owner_email.toLowerCase();
   if(out.supplier_owner_email&&!v2OwnerEmailValid(out.supplier_owner_email))return null;
   if(out.supplier_decision==="accepted")out.dispute_rationale="";
  }
 }
 if(phase==="investigation"&&out.proposed_completion_date&&!v2ValidDate(out.proposed_completion_date))return null;
 return out;
}
export function v2ResponseComplete(phase:V2Phase,response:V2Response){if(phase==="initial_response"&&(!["accepted","disputed"].includes(response.supplier_decision)||!v2Disputed(response)&&(!v2OwnerEmailValid((response.supplier_owner_email||"").trim())||(response.supplier_owner_name||"").trim().length>200)))return false;
 return V2_PHASE_FIELDS[phase].every(([f])=>!v2RequiredField(phase,f,response)||!!response[f]?.trim())&&(phase!=="investigation"||v2ValidDate(response.proposed_completion_date));}
export function v2NextDueLabel(phase:V2Phase,decision:"accepted"|"returned"){
 if(decision==="returned")return phase==="initial_response"?"Revised Initial Response Due By":"Revised Investigation Due By";
 return phase==="initial_response"?"Investigation Due By":"Implementation Due By";
}
