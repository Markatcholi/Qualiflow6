"use client";
import {dispatchScarUpdate} from "../../../../lib/scarNotificationClient";
import {useEffect,useState} from "react";
import {supabase} from "../../../../lib/supabaseClient";
import {hasScarPermission,type ScarAccess} from "../../../../lib/scarAccess";
import {signatureMatches,type FinalizationAssignment} from "../../../../lib/scarFinalization";
import {v2ValidDate} from "../../../../lib/scarV2Response";
import {v2OverallEffectiveAllowed,v2VerificationDateValid,v2FinalizationVisible,v2ReturnLabel,v2SupplierReturnDueLabel,v2ReworkRoute,
 type V2FinalizationState,type V2VerificationOutcome,type V2CustomerOutcome,type V2ReworkTarget,type V2ClosureReturnTarget} from "../../../../lib/scarV2Finalization";
import ScarVerificationEvidence,{type VerificationEvidenceStatus} from "./ScarVerificationEvidence";
import ScarSubmittedEvidence from "./ScarSubmittedEvidence";
type Props={tenantId:string;scarId:string;stage:string;ownerEmail:string|null;actor:string;access:ScarAccess;onRefresh:()=>Promise<void>};
export default function ScarPortalV2Finalization({tenantId,scarId,stage,ownerEmail,actor,access,onRefresh}:Props){
 const [state,setState]=useState<V2FinalizationState|null>(null),[busy,setBusy]=useState(true),[message,setMessage]=useState("");
 async function load(){
  setBusy(true);setMessage("");
  try{const {data,error}=await supabase.rpc("qualisphere_scar_v2_finalization_internal_state",{p_tenant_id:tenantId,p_scar_id:scarId});if(error||!data)throw new Error("Unable to load verification and closure state.");setState(data);}
  catch(e:any){setState(null);setMessage(e?.message||"Unable to load verification and closure state.");}finally{setBusy(false);}
 }
 useEffect(()=>{void load();},[tenantId,scarId,stage]);
 const canManage=hasScarPermission(access,"scar.own")&&(actor===ownerEmail||hasScarPermission(access,"scar.coordinate"));
 const canVerify=state?.stage==="v2_customer_effectiveness_pending"&&state.effectiveness_owner_email===actor&&hasScarPermission(access,"scar.verify");
 const canApprove=state?.stage==="v2_closure_review"&&state.closure_approver_email===actor&&hasScarPermission(access,"scar.approve");
 async function changed(){await load();await onRefresh();}
 if(!v2FinalizationVisible(stage)&&!state?.verifications.length&&!state?.closure_decisions.length&&!message)return null;
 return <div style={{borderTop:"1px solid #d1d5db",marginTop:20,paddingTop:16}}>
  <header style={{display:"flex",justifyContent:"space-between",alignItems:"center",gap:12}}><h3>Customer Effectiveness Verification &amp; SCAR Closure</h3><button disabled={busy} onClick={changed}>Refresh</button></header>
  {busy&&!state&&<p>Loading verification and closure…</p>}
  {state?.stage==="v2_customer_effectiveness_pending"&&<section style={section}>
   <h4>Customer Verification · Cycle {state.effectiveness_cycle}</h4>
   <p><strong>Assigned Verifier:</strong> {state.effectiveness_owner_email||"Not assigned"}</p>
   <p><strong>Internal verification Due By:</strong> {state.customer_verification_due_date||"Not set"}</p>
   <p><strong>Agreed supplier Effectiveness Due By:</strong> {state.effectiveness_due_date||"—"}</p>
   {canManage&&<Assignment key={"verify:"+state.effectiveness_cycle+":"+state.effectiveness_owner_email+":"+state.customer_verification_due_date} tenantId={tenantId} scarId={scarId}
    assignment="effectiveness" cycle={state.effectiveness_cycle} email={state.effectiveness_owner_email} due={state.customer_verification_due_date} onSaved={changed}/>}
   {state.supplier_result_id&&<section style={section}>
    <h4>Signed Supplier Effectiveness Results (Agreement Version {state.agreement_version})</h4>
    <p><strong>Outcome:</strong> {state.supplier_result_outcome==="effective"?"Effective":state.supplier_result_outcome==="ineffective"?"Ineffective":"—"}</p>
    <ReadField label="Results against agreed supplier criteria" value={state.supplier_result_response?.measured_results}/>
    <ReadField label="Evidence summary" value={state.supplier_result_response?.evidence_summary}/>
    <ScarSubmittedEvidence tenantId={tenantId} scarId={scarId} submissionId={state.supplier_result_id}/>
   </section>}
   {canVerify&&state.agreement_id&&state.supplier_result_id&&state.protocol?
    <VerificationForm key={state.effectiveness_cycle+":"+state.supplier_result_id} tenantId={tenantId} scarId={scarId} actor={actor} state={state} onSaved={changed}/>:
    <p>Only the assigned employee with SCAR verification permission can sign against the current accepted agreement and supplier results.</p>}
  </section>}
  {state?.verifications.map(v=><article key={v.id} style={section}>
   <h4>Signed Effectiveness Decision · Cycle {v.cycle} — {v.outcome==="effective"?"Effective":"Ineffective"}</h4>
   <ReadField label="Actual Check / Review Date" value={v.verified_on}/><ReadField label="Review of Signed Supplier Results" value={v.supplier_result_review}/>
   <ReadField label="Customer Verification" value={v.customer_required?(v.customer_outcome==="effective"?"Effective":"Ineffective"):"Not applicable"}/>
   {v.customer_required?<><ReadField label="Agreed Customer Method" value={v.method}/><ReadField label="Customer Findings" value={v.findings}/><ReadField label="Evidence Reference" value={v.evidence_reference}/></>:<ReadField label="N/A Rationale" value={v.customer_na_reason}/>}
   <ScarVerificationEvidence tenantId={tenantId} scarId={scarId} cycle={v.cycle}/>
   {v.v2_return_to&&<ReadField label="Return to" value={v2ReturnLabel(v.v2_return_to,v.v2_next_stage)}/>}
   <ReadField label="Supplier feedback" value={v.supplier_feedback}/><ReadField label="Revised Due By" value={v.v2_next_due_date}/>
   <SignatureRecord signedBy={v.signed_by} signedAt={v.signed_at} meaning={v.signature_meaning}/>
  </article>)}
  {state?.stage==="v2_closure_review"&&<section style={section}>
   <h4>Closure Approval · Cycle {state.closure_cycle}</h4><p><strong>Assigned Approver:</strong> {state.closure_approver_email||"Not assigned"}</p>
   <p><strong>Internal closure Due By:</strong> {state.closure_due_date||"Not set"}</p>
   {state.current_verification_id?<p style={{background:"#dcfce7",padding:10,borderRadius:6}}>Accepted implementation, effective supplier results and the current internal effectiveness decision are verified. Closure requires a separate electronic signature.</p>:<p>Current effective verification is unavailable. Closure is blocked.</p>}
   {canManage&&<Assignment key={"close:"+state.closure_cycle+":"+state.closure_approver_email+":"+state.closure_due_date} tenantId={tenantId} scarId={scarId}
    assignment="closure" cycle={state.closure_cycle} email={state.closure_approver_email} due={state.closure_due_date} onSaved={changed}/>}
   {canApprove&&state.current_verification_id?<ClosureForm key={state.closure_cycle+":"+state.current_verification_id} tenantId={tenantId} scarId={scarId} actor={actor} state={state} onSaved={changed}/>:<p>Only the assigned closure approver with SCAR approval permission may sign.</p>}
  </section>}
  {state?.closure_decisions.map(d=><article key={d.id} style={section}>
   <h4>Signed Closure Decision · Cycle {d.cycle} — {d.decision==="approved"?"Approved":"Returned"}</h4>
   <ReadField label="Internal decision comments" value={d.comments}/>{d.return_to&&<ReadField label="Return to" value={v2ReturnLabel(d.return_to,d.v2_next_stage)}/>}
   <ReadField label="Supplier feedback" value={d.supplier_feedback}/><ReadField label="Revised Due By" value={d.v2_next_due_date}/>
   <SignatureRecord signedBy={d.signed_by} signedAt={d.signed_at} meaning={d.signature_meaning}/>
  </article>)}
  {state?.stage==="closed"&&<p style={{background:"#dcfce7",padding:12,borderRadius:6}}><strong>Closed:</strong> {state.closed_at?new Date(state.closed_at).toLocaleString():"—"} by {state.closed_by||"—"}. Signed history is read-only.</p>}
  {message&&<p role="status">{message}</p>}
 </div>;
}
function Assignment({tenantId,scarId,assignment,cycle,email,due,onSaved}:{tenantId:string;scarId:string;assignment:FinalizationAssignment;cycle:number;email:string|null;due:string|null;onSaved:()=>Promise<void>}){
 const [target,setTarget]=useState(email||""),[date,setDate]=useState(due||""),[reason,setReason]=useState(""),[busy,setBusy]=useState(false),[message,setMessage]=useState("");
 async function save(){
  if(busy||!target.trim()||!v2ValidDate(date)||!reason.trim())return;
  setBusy(true);setMessage("");try{const {error}=await supabase.rpc("qualisphere_scar_assign_finalization",{p_tenant_id:tenantId,p_scar_id:scarId,p_assignment:assignment,p_cycle:cycle,p_email:target.trim(),p_due_date:date,p_reason:reason.trim(),p_expected_email:email});if(error)throw error;await onSaved();}
  catch(e:any){setMessage(e?.message||"Assignment failed.");}finally{setBusy(false);}
 }
 return <details style={section}><summary>{email?"Set internal deadline or reassign":"Assign"} {assignment==="effectiveness"?"verification":"closure"}</summary>
  <div style={{display:"grid",gap:10,marginTop:12}}>
   <label>Employee Email<input type="email" style={field} value={target} disabled={busy} onChange={e=>setTarget(e.target.value)}/></label>
   <label>Internal Due By<input type="date" style={field} value={date} disabled={busy} onChange={e=>setDate(e.target.value)}/></label>
   <label>Assignment Reason<input style={field} maxLength={1000} value={reason} disabled={busy} onChange={e=>setReason(e.target.value)}/></label>
   <button disabled={busy||!target.trim()||!v2ValidDate(date)||!reason.trim()} style={{justifySelf:"start"}} onClick={save}>Save Assignment</button>
   {message&&<p role="status">{message}</p>}
  </div>
 </details>;
}
function VerificationForm({tenantId,scarId,actor,state,onSaved}:{tenantId:string;scarId:string;actor:string;state:V2FinalizationState;onSaved:()=>Promise<void>}){
 const protocol=state.protocol!,required=protocol.customer_required===true;
 const [date,setDate]=useState(""),[review,setReview]=useState(""),[customerOutcome,setCustomerOutcome]=useState<V2CustomerOutcome|"">(required?"":"not_applicable"),
 [findings,setFindings]=useState(""),[reference,setReference]=useState(""),[na,setNa]=useState(required?"":String(protocol.customer_na_reason||"")),
 [outcome,setOutcome]=useState<V2VerificationOutcome|"">(""),[target,setTarget]=useState<V2ReworkTarget>("implementation"),[due,setDue]=useState(""),[feedback,setFeedback]=useState(""),
 [signature,setSignature]=useState(""),[attested,setAttested]=useState(false),[busy,setBusy]=useState(false),[message,setMessage]=useState("");
 const [evidence,setEvidence]=useState<VerificationEvidenceStatus>({ready:0,pending:0,available:false,busy:true});
 const earliest=required?state.implementation_completed_on:state.supplier_result_submitted_on;
 const effectiveAllowed=v2OverallEffectiveAllowed(state.supplier_result_outcome,customerOutcome,required);
 const valid=v2VerificationDateValid(date,earliest)&&!!review.trim()&&!!outcome&&(outcome!=="effective"||effectiveAllowed)
  &&(required?customerOutcome==="effective"||customerOutcome==="ineffective":customerOutcome==="not_applicable")
  &&(required?!!findings.trim()&&!!reference.trim()&&evidence.ready>0:!!na.trim())
  &&evidence.available&&!evidence.busy&&evidence.pending===0
  &&(outcome!=="ineffective"||v2ValidDate(due)&&!!feedback.trim())&&signatureMatches(actor,signature,attested);
 function change(set:(v:string)=>void){return (v:string)=>{set(v);setAttested(false);};}
 async function sign(){
  if(!valid||busy||!window.confirm(outcome==="effective"?"Sign the effective determination and submit for separate closure approval?":"Sign the ineffective determination and return the SCAR for additional action?"))return;
  setBusy(true);setMessage("");
  try{const {error}=await supabase.rpc("qualisphere_scar_complete_v2_effectiveness",{
   p_tenant_id:tenantId,p_scar_id:scarId,p_cycle:state.effectiveness_cycle,p_agreement_id:state.agreement_id,p_supplier_result_id:state.supplier_result_id,p_verified_on:date,
   p_supplier_result_review:review.trim(),p_customer_outcome:customerOutcome,p_customer_findings:required?findings.trim():null,p_customer_evidence_reference:required?reference.trim():null,p_customer_na_reason:required?null:na.trim(),
   p_outcome:outcome,p_return_to:outcome==="ineffective"?target:null,p_revised_due_date:outcome==="ineffective"?due:null,p_supplier_feedback:outcome==="ineffective"?feedback.trim():null,p_signature_email:signature.trim(),p_attested:attested});
   if(error)throw error;await dispatchScarUpdate(tenantId,scarId);await onSaved();
  }catch(e:any){setMessage(e?.message||"Verification could not be signed.");}finally{setBusy(false);}
 }
 return <div style={{display:"grid",gap:12,marginTop:16}}>
  <TextField label="Review of supplier effectiveness results and evidence (against agreed criteria)" value={review} set={change(setReview)} disabled={busy}/>
  <h4>Agreed Customer-Side Verification</h4>
  {required?<><ReadField label="Agreed method" value={String(protocol.customer_method||"")}/><ReadField label="Agreed acceptance criteria" value={String(protocol.customer_criteria||"")}/>
   <ReadField label="Agreed monitoring scope" value={String(protocol.customer_scope||"")}/><ReadField label="Required evidence" value={String(protocol.customer_evidence||"")}/>
   <label>Actual Customer Check Date<input type="date" min={earliest||undefined} value={date} style={field} disabled={busy} onChange={e=>change(setDate)(e.target.value)}/></label>
   <TextField label="Customer Findings and Measured Results" value={findings} set={change(setFindings)} disabled={busy}/>
   <TextField label="Objective Evidence Reference" value={reference} set={change(setReference)} disabled={busy}/>
   <label>Customer Verification Outcome<select style={field} value={customerOutcome} disabled={busy} onChange={e=>{const value=e.target.value as V2CustomerOutcome|"";setCustomerOutcome(value);setAttested(false);if(!v2OverallEffectiveAllowed(state.supplier_result_outcome,value,required)&&outcome==="effective")setOutcome("");}}>
    <option value="">Select result</option><option value="effective">Effective — criteria met</option><option value="ineffective">Ineffective — criteria not met</option></select></label>
  </>:<>
   <p>Customer-side verification is not applicable under the signed agreement.</p>
   <label>Actual Internal Review Date<input type="date" min={earliest||undefined} value={date} style={field} disabled={busy} onChange={e=>change(setDate)(e.target.value)}/></label>
   <TextField label="Confirm customer-side verification N/A rationale" value={na} set={change(setNa)} disabled={busy}/>
  </>}
  <ScarVerificationEvidence tenantId={tenantId} scarId={scarId} cycle={state.effectiveness_cycle} editable required={required} disabled={busy} onStatus={setEvidence}/>
  <label>Overall Effectiveness Decision<select style={field} value={outcome} disabled={busy} onChange={e=>{setOutcome(e.target.value as V2VerificationOutcome|"");setAttested(false);}}>
   <option value="">Select overall determination</option><option value="effective" disabled={!effectiveAllowed}>Effective — proceed to closure review</option><option value="ineffective">Ineffective — additional corrective action required</option>
  </select></label>
  {!effectiveAllowed&&<p>An effective decision requires effective supplier results and, when applicable, an effective customer check.</p>}
  {outcome==="ineffective"&&<ReworkFields target={target} setTarget={v=>{setTarget(v);setDue("");setAttested(false);}} due={due} setDue={change(setDue)} feedback={feedback} setFeedback={change(setFeedback)} implementationDue={state.implementation_due_date} disabled={busy}/>}
  <Signature actor={actor} value={signature} set={change(setSignature)} attested={attested} setAttested={setAttested} disabled={busy}
   meaning={outcome==="ineffective"?"I electronically verify that the corrective action is ineffective and request additional action.":"I electronically verify the effectiveness determination based on the reviewed supplier evidence and applicable customer check."}/>
  <button disabled={busy||!valid} style={{...button,justifySelf:"start"}} onClick={sign}>Sign Effectiveness Decision</button>
  {message&&<p role="status">{message}</p>}
 </div>;
}
function ClosureForm({tenantId,scarId,actor,state,onSaved}:{tenantId:string;scarId:string;actor:string;state:V2FinalizationState;onSaved:()=>Promise<void>}){
 const [decision,setDecision]=useState<"approved"|"returned"|"">(""),[target,setTarget]=useState<V2ClosureReturnTarget>("effectiveness"),[comments,setComments]=useState(""),
 [due,setDue]=useState(""),[feedback,setFeedback]=useState(""),[signature,setSignature]=useState(""),[attested,setAttested]=useState(false),[busy,setBusy]=useState(false),[message,setMessage]=useState("");
 const supplierReturn=decision==="returned"&&target!=="effectiveness";
 const valid=!!state.current_verification_id&&!!decision&&(decision!=="returned"||!!comments.trim())&&(!supplierReturn||v2ValidDate(due)&&!!feedback.trim())&&signatureMatches(actor,signature,attested);
 function change(set:(v:string)=>void){return (v:string)=>{set(v);setAttested(false);};}
 async function sign(){
  if(!valid||busy||!window.confirm(decision==="approved"?"Approve and permanently close this SCAR?":"Return SCAR for additional action?"))return;
  setBusy(true);setMessage("");
  try{const {error}=await supabase.rpc("qualisphere_scar_decide_v2_closure",{p_tenant_id:tenantId,p_scar_id:scarId,p_cycle:state.closure_cycle,p_verification_id:state.current_verification_id,p_decision:decision,p_comments:comments.trim()||null,
   p_return_to:decision==="returned"?target:null,p_supplier_feedback:supplierReturn?feedback.trim():null,p_revised_due_date:supplierReturn?due:null,p_signature_email:signature.trim(),p_attested:attested});
   if(error)throw error;await dispatchScarUpdate(tenantId,scarId);await onSaved();
  }catch(e:any){setMessage(e?.message||"Closure decision could not be signed.");}finally{setBusy(false);}
 }
 return <div style={{display:"grid",gap:12,marginTop:16}}>
  <label>Closure Decision<select style={field} disabled={busy} value={decision} onChange={e=>{setDecision(e.target.value as typeof decision);setAttested(false);}}><option value="">Select decision</option><option value="approved">Approve Closure</option><option value="returned">Return for Additional Action</option></select></label>
  {decision==="returned"&&<label>Return to<select style={field} disabled={busy} value={target} onChange={e=>{setTarget(e.target.value as V2ClosureReturnTarget);setDue("");setAttested(false);}}>
   <option value="effectiveness">Repeat Internal Verification</option><option value="implementation">Supplier Implementation</option><option value="investigation">Investigation and Corrective Action Proposal</option></select></label>}
  <TextField label={decision==="returned"?"Internal decision comments (required)":"Internal decision comments"} value={comments} set={change(setComments)} disabled={busy}/>
  {supplierReturn&&<ReworkFields target={target as V2ReworkTarget} setTarget={v=>{setTarget(v);setDue("");setAttested(false);}} due={due} setDue={change(setDue)} feedback={feedback} setFeedback={change(setFeedback)} implementationDue={state.implementation_due_date} disabled={busy} showTarget={false}/>}
  {decision==="returned"&&target==="effectiveness"&&<p>The accepted supplier results and agreement remain unchanged; the internal verifier must sign a new determination.</p>}
  <Signature actor={actor} value={signature} set={change(setSignature)} attested={attested} setAttested={setAttested} disabled={busy}
   meaning={decision==="returned"?"I electronically return this SCAR for additional action.":"I electronically approve SCAR closure after review of the effective verification."}/>
  <button disabled={busy||!valid} style={{...button,background:decision==="returned"?"#92400e":"#166534",justifySelf:"start"}} onClick={sign}>Sign {decision==="returned"?"Return Decision":"Closure Approval"}</button>
  {message&&<p role="status">{message}</p>}
 </div>;
}
function ReworkFields({target,setTarget,due,setDue,feedback,setFeedback,implementationDue,disabled,showTarget=true}:{target:V2ReworkTarget;setTarget:(v:V2ReworkTarget)=>void;due:string;setDue:(v:string)=>void;feedback:string;setFeedback:(v:string)=>void;implementationDue:string|null;disabled:boolean;showTarget?:boolean}){
 const route=v2ValidDate(due)?v2ReworkRoute(target,implementationDue,due):null;
 return <>
  {showTarget&&<label>Return to<select style={field} disabled={disabled} value={target} onChange={e=>setTarget(e.target.value as V2ReworkTarget)}><option value="implementation">Supplier Implementation</option><option value="investigation">Investigation and Corrective Action Proposal</option></select></label>}
  <label>{v2SupplierReturnDueLabel(target)}<input type="date" value={due} style={field} disabled={disabled} onChange={e=>setDue(e.target.value)}/></label>
  <TextField label="Feedback to Supplier (required)" value={feedback} set={setFeedback} disabled={disabled}/>
  {route==="v2_effectiveness_proposal_pending"&&<p>A revised implementation deadline requires a new supplier effectiveness proposal and bilateral agreement.</p>}
  {route==="v2_investigation_pending"&&<p>Revised corrective actions require a new approved investigation and bilateral effectiveness agreement.</p>}
 </>;
}
function Signature({actor,value,set,attested,setAttested,disabled,meaning}:{actor:string;value:string;set:(v:string)=>void;attested:boolean;setAttested:(v:boolean)=>void;disabled:boolean;meaning:string}){
 return <div style={{borderTop:"1px solid #e2e8f0",paddingTop:12,display:"grid",gap:8}}><strong>Electronic Signature</strong><span>Signed in as {actor}</span>
  <label>Confirm your employee email<input type="email" autoComplete="off" value={value} style={field} disabled={disabled} onChange={e=>set(e.target.value)}/></label>
  <label><input type="checkbox" checked={attested} disabled={disabled} onChange={e=>setAttested(e.target.checked)}/> {meaning}</label></div>;
}
function TextField({label,value,set,disabled}:{label:string;value:string;set:(v:string)=>void;disabled:boolean}){
 return <label>{label}<textarea rows={4} maxLength={6000} value={value} disabled={disabled} style={field} onChange={e=>set(e.target.value)}/></label>;
}
function ReadField({label,value}:{label:string;value?:string|null}){if(!value)return null;return <div style={{marginTop:8}}><strong>{label}</strong><p style={{whiteSpace:"pre-wrap",overflowWrap:"anywhere",margin:"4px 0"}}>{value}</p></div>;}
function SignatureRecord({signedBy,signedAt,meaning}:{signedBy:string;signedAt:string;meaning:string}){return <div style={{borderTop:"1px solid #e2e8f0",paddingTop:10}}><p><strong>Signed by:</strong> {signedBy} · {new Date(signedAt).toLocaleString()}</p><p>{meaning}</p></div>;}
const section:React.CSSProperties={border:"1px solid #e2e8f0",borderRadius:8,padding:16,marginTop:12};
const field:React.CSSProperties={display:"block",width:"100%",boxSizing:"border-box",border:"1px solid #cbd5e1",borderRadius:6,padding:8,fontFamily:"inherit"};
const button:React.CSSProperties={background:"#2563eb",color:"white",border:0,borderRadius:6,padding:"9px 14px",fontWeight:600};
