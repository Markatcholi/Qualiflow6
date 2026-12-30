"use client";

import {useEffect,useState} from "react";
import {supabase} from "../../../../lib/supabaseClient";
import {dispatchScarUpdate} from "../../../../lib/scarNotificationClient";
import {hasScarPermission,type ScarAccess} from "../../../../lib/scarAccess";
import {signatureMatches,needsSupplierRework,SCAR_FINALIZATION_TEXT_LIMIT,type ScarFinalizationState,type VerificationOutcome,type ClosureDecision,type ClosureReturnTarget,type FinalizationAssignment} from "../../../../lib/scarFinalization";
import ScarVerificationEvidence,{type VerificationEvidenceStatus} from "./ScarVerificationEvidence";

type Props={tenantId:string;scarId:string;ownerEmail:string|null;actor:string;access:ScarAccess;onRefresh:()=>Promise<void>};
export default function ScarPortalFinalization({tenantId,scarId,ownerEmail,actor,access,onRefresh}:Props){
 const [state,setState]=useState<ScarFinalizationState|null>(null),[busy,setBusy]=useState(false),[message,setMessage]=useState("");
 async function load(){
  setBusy(true);setMessage("");
  try{
   const {data,error}=await supabase.rpc("qualisphere_scar_finalization_state",{p_tenant_id:tenantId,p_scar_id:scarId});
   if(error)throw error;setState(data);
  }catch{setState(null);setMessage("Unable to load verification and closure state.");}
  finally{setBusy(false);}
 }
 useEffect(()=>{void load();},[tenantId,scarId]);
 const canManage=hasScarPermission(access,"scar.own")&&(actor===ownerEmail||hasScarPermission(access,"scar.coordinate"));
 const canVerify=state?.stage==="effectiveness_pending"&&state.effectiveness_owner_email===actor&&hasScarPermission(access,"scar.verify");
 const canApprove=state?.stage==="closure_review"&&state.closure_approver_email===actor&&hasScarPermission(access,"scar.approve");
 const current=state?.verifications.find(v=>v.cycle===state.effectiveness_cycle&&v.outcome==="effective");
 async function changed(){await load();await onRefresh();}
 const show=state&&(state.verifications.length>0||state.closure_decisions.length>0||["effectiveness_pending","closure_review","closed"].includes(state.stage));
 if(!show&&!busy&&!message)return null;
 return <div style={{borderTop:"1px solid #d1d5db",marginTop:20,paddingTop:16}}>
  <div style={{display:"flex",justifyContent:"space-between",alignItems:"center",gap:12,flexWrap:"wrap"}}>
   <h3 style={{margin:0}}>Effectiveness Verification &amp; SCAR Closure</h3>
   <button disabled={busy} onClick={changed}>Refresh</button>
  </div>
  {busy&&!state&&<p>Loading verification and closure…</p>}
  {state?.stage==="effectiveness_pending"&&<section style={section}>
   <h4 style={{margin:0}}>Effectiveness Verification — Cycle {state.effectiveness_cycle}</h4>
   <p style={{margin:"6px 0"}}><strong>Assigned Verifier:</strong> {state.effectiveness_owner_email||"Not assigned"} | <strong>Due:</strong> {state.effectiveness_due_date||"Not assigned"}</p>
   {canManage&&<Assignment key={"verification"+state.effectiveness_cycle+"|"+state.effectiveness_owner_email+"|"+state.effectiveness_due_date}
    tenantId={tenantId} scarId={scarId} assignment="effectiveness" cycle={state.effectiveness_cycle} currentEmail={state.effectiveness_owner_email} dueDate={state.effectiveness_due_date} onSaved={changed}/>}
   {canVerify?<VerificationForm key={state.effectiveness_cycle} tenantId={tenantId} scarId={scarId} cycle={state.effectiveness_cycle} actor={actor} onSaved={changed}/>:
    <p style={{color:"#475569"}}>Only the assigned employee with SCAR verification permission can sign this verification.</p>}
  </section>}
  {state?.stage==="closed"&&<p style={{background:"#dcfce7",padding:12,borderRadius:6}}><strong>Closed:</strong> {state.closed_at?new Date(state.closed_at).toLocaleString():"—"} by {state.closed_by||"—"}. Signed history is read-only.</p>}
  {state?.verifications.map(v=><article key={v.id} style={section}>
   <h4 style={{margin:0}}>Verification {v.cycle} — {v.outcome==="effective"?"Effective":"Ineffective"}</h4>
   <ReadField label="Actual Verification Date" value={v.verified_on}/><ReadField label="Verification Method" value={v.method}/>
   <ReadField label="Findings and Result" value={v.findings}/><ReadField label="Objective Evidence Reference" value={v.evidence_reference}/>
   <ScarVerificationEvidence tenantId={tenantId} scarId={scarId} cycle={v.cycle}/>
   {v.supplier_feedback&&<ReadField label="Feedback to Supplier" value={v.supplier_feedback}/>}
   {v.revised_implementation_due_date&&<ReadField label="Revised Implementation Deadline" value={v.revised_implementation_due_date}/>}
   <SignatureRecord signedBy={v.signed_by} signedAt={v.signed_at} meaning={v.signature_meaning}/>
  </article>)}
  {state?.stage==="closure_review"&&<section style={section}>
   <h4 style={{margin:0}}>Closure Approval — Cycle {state.closure_cycle}</h4>
   <p style={{margin:"6px 0"}}><strong>Assigned Approver:</strong> {state.closure_approver_email||"Not assigned"} | <strong>Due:</strong> {state.closure_due_date||"Not assigned"}</p>
   {current&&<p style={{background:"#dcfce7",padding:10,borderRadius:6}}>Current effectiveness verification is signed as effective. Review the implementation and verification history before deciding closure.</p>}
   {canManage&&<Assignment key={"closure"+state.closure_cycle+"|"+state.closure_approver_email+"|"+state.closure_due_date} tenantId={tenantId} scarId={scarId}
    assignment="closure" cycle={state.closure_cycle} currentEmail={state.closure_approver_email} dueDate={state.closure_due_date} onSaved={changed}/>}
   {canApprove&&current?<ClosureForm key={state.closure_cycle} tenantId={tenantId} scarId={scarId} cycle={state.closure_cycle} verificationId={current.id} actor={actor} onSaved={changed}/>:
    <p style={{color:"#475569"}}>Only the assigned independent SCAR Approver can approve or return this record.</p>}
  </section>}
  {state?.closure_decisions.map(d=><article key={d.id} style={section}>
   <h4 style={{margin:0}}>Closure Decision {d.cycle} — {d.decision==="approved"?"Approved":"Returned"}</h4>
   {d.comments&&<ReadField label="Internal Decision Comments" value={d.comments}/>}
   {d.return_to&&<ReadField label="Returned To" value={d.return_to==="implementation"?"Supplier Implementation":"Internal Effectiveness Verification"}/>}
   {d.supplier_feedback&&<ReadField label="Feedback to Supplier" value={d.supplier_feedback}/>}
   {d.revised_implementation_due_date&&<ReadField label="Revised Implementation Deadline" value={d.revised_implementation_due_date}/>}
   <SignatureRecord signedBy={d.signed_by} signedAt={d.signed_at} meaning={d.signature_meaning}/>
  </article>)}
  {message&&<p role="status">{message}</p>}
 </div>;
}

function Assignment({tenantId,scarId,assignment,cycle,currentEmail,dueDate,onSaved}:{
 tenantId:string;scarId:string;assignment:FinalizationAssignment;cycle:number;currentEmail:string|null;dueDate:string|null;onSaved:()=>Promise<void>;
}){
 const [email,setEmail]=useState(currentEmail||""),[due,setDue]=useState(dueDate||""),[reason,setReason]=useState(""),[busy,setBusy]=useState(false),[message,setMessage]=useState("");
 async function assign(){
  if(busy||!email.trim()||!due||!reason.trim())return;
  setBusy(true);setMessage("");
  try{
   const {error}=await supabase.rpc("qualisphere_scar_assign_finalization",{p_tenant_id:tenantId,p_scar_id:scarId,p_assignment:assignment,p_cycle:cycle,
    p_email:email.trim(),p_due_date:due,p_reason:reason.trim(),p_expected_email:currentEmail});
   if(error)throw error;await onSaved();
  }catch(e:any){setMessage(e?.message||"Assignment failed.");}
  finally{setBusy(false);}
 }
 return <details style={{border:"1px solid #e2e8f0",padding:12,borderRadius:8,marginTop:10}}>
  <summary style={{cursor:"pointer",fontWeight:600}}>{currentEmail?"Reassign":"Assign"} {assignment==="effectiveness"?"Effectiveness Verifier":"Independent Closure Approver"}</summary>
  <div style={{display:"grid",gap:10,marginTop:12}}>
   <label>Employee Email<input type="email" value={email} disabled={busy} onChange={e=>setEmail(e.target.value)} style={field}/></label>
   <label>Due Date<input type="date" value={due} disabled={busy} onChange={e=>setDue(e.target.value)} style={field}/></label>
   <label>Assignment Reason<input value={reason} maxLength={1000} disabled={busy} onChange={e=>setReason(e.target.value)} style={field}/></label>
   {assignment==="closure"&&<span style={{fontSize:13,color:"#475569"}}>Approver must be an eligible employee independent of the owner, verifier and current accepted-response reviewers.</span>}
   <button disabled={busy||!email.trim()||!due||!reason.trim()} onClick={assign} style={{...button,justifySelf:"start"}}>Save Assignment</button>
   {message&&<p role="status">{message}</p>}
  </div>
 </details>;
}

function VerificationForm({tenantId,scarId,cycle,actor,onSaved}:{tenantId:string;scarId:string;cycle:number;actor:string;onSaved:()=>Promise<void>}){
 const [date,setDate]=useState(""),[method,setMethod]=useState(""),[findings,setFindings]=useState(""),[reference,setReference]=useState("");
 const [outcome,setOutcome]=useState<VerificationOutcome|"">(""),[feedback,setFeedback]=useState(""),[due,setDue]=useState("");
 const [signature,setSignature]=useState(""),[attested,setAttested]=useState(false),[busy,setBusy]=useState(false),[message,setMessage]=useState("");
 const [evidence,setEvidence]=useState<VerificationEvidenceStatus>({ready:0,pending:0,available:false,busy:true});
 const supplierReturn=outcome!==""&&needsSupplierRework(outcome);
 const valid=!!date&&!!method.trim()&&!!findings.trim()&&!!reference.trim()&&!!outcome&&(!supplierReturn||!!feedback.trim()&&!!due)
  &&signatureMatches(actor,signature,attested)&&evidence.available&&!evidence.busy&&evidence.pending===0;
 async function submit(){
  if(!valid||busy)return;
  setBusy(true);setMessage("");
  try{
   const {error}=await supabase.rpc("qualisphere_scar_complete_effectiveness",{p_tenant_id:tenantId,p_scar_id:scarId,p_cycle:cycle,p_verified_on:date,
    p_method:method.trim(),p_findings:findings.trim(),p_evidence_reference:reference.trim(),p_outcome:outcome,p_supplier_feedback:supplierReturn?feedback.trim():null,
    p_revised_due_date:supplierReturn?due:null,p_signature_email:signature.trim(),p_attested:attested});
   if(error)throw error;await dispatchScarUpdate(tenantId,scarId);await onSaved();
  }catch(e:any){setMessage(e?.message||"Verification could not be signed.");}
  finally{setBusy(false);}
 }
 return <div style={{display:"grid",gap:12,marginTop:16}}>
  <label>Actual Verification Date<input type="date" value={date} onChange={e=>setDate(e.target.value)} disabled={busy} style={field}/></label>
  <TextField label="Verification Method" value={method} set={setMethod} disabled={busy}/>
  <TextField label="Findings and Result" value={findings} set={setFindings} disabled={busy}/>
  <TextField label="Objective Evidence Reference (required)" value={reference} set={setReference} disabled={busy}/>
  <ScarVerificationEvidence key={cycle} tenantId={tenantId} scarId={scarId} cycle={cycle} editable disabled={busy} onStatus={setEvidence}/>
  <label>Effectiveness Outcome<select value={outcome} disabled={busy} onChange={e=>{setOutcome(e.target.value as VerificationOutcome|"");setAttested(false);}} style={field}>
   <option value="">Select result</option><option value="effective">Effective</option><option value="ineffective">Ineffective — additional supplier action required</option></select></label>
  {supplierReturn&&<><TextField label="Supplier-Visible Feedback (required)" value={feedback} set={setFeedback} disabled={busy}/>
   <label>Revised Implementation Deadline<input type="date" value={due} onChange={e=>setDue(e.target.value)} disabled={busy} style={field}/></label></>}
  <SignatureForm actor={actor} value={signature} set={setSignature} attested={attested} setAttested={setAttested} disabled={busy}
   meaning={outcome==="ineffective"?"I verify that the corrective action is ineffective and request additional supplier action.":"I verify that the corrective action is effective based on the recorded objective evidence."}/>
  <button disabled={busy||!valid} onClick={submit} style={{...button,justifySelf:"start"}}>Sign Verification</button>
  {message&&<p role="status">{message}</p>}
 </div>;
}
function ClosureForm({tenantId,scarId,cycle,verificationId,actor,onSaved}:{tenantId:string;scarId:string;cycle:number;verificationId:string;actor:string;onSaved:()=>Promise<void>}){
 const [decision,setDecision]=useState<ClosureDecision|"">(""),[returnTo,setReturnTo]=useState<ClosureReturnTarget|"">(""),[comments,setComments]=useState(""),[feedback,setFeedback]=useState(""),[due,setDue]=useState("");
 const [signature,setSignature]=useState(""),[attested,setAttested]=useState(false),[busy,setBusy]=useState(false),[message,setMessage]=useState("");
 const supplierReturn=decision==="returned"&&returnTo==="implementation";
 const valid=!!decision&&(decision!=="returned"||!!returnTo&&!!comments.trim())&&(!supplierReturn||!!feedback.trim()&&!!due)&&signatureMatches(actor,signature,attested);
 async function submit(){
  if(!valid||busy||!window.confirm(decision==="approved"?"Approve and permanently close this SCAR?":"Return this SCAR for additional action?"))return;
  setBusy(true);setMessage("");
  try{
   const {error}=await supabase.rpc("qualisphere_scar_decide_closure",{p_tenant_id:tenantId,p_scar_id:scarId,p_cycle:cycle,p_verification_id:verificationId,p_decision:decision,
    p_comments:comments.trim()||null,p_return_to:decision==="returned"?returnTo:null,p_supplier_feedback:supplierReturn?feedback.trim():null,
    p_revised_due_date:supplierReturn?due:null,p_signature_email:signature.trim(),p_attested:attested});
   if(error)throw error;await dispatchScarUpdate(tenantId,scarId);await onSaved();
  }catch(e:any){setMessage(e?.message||"Closure decision could not be signed.");}
  finally{setBusy(false);}
 }
 return <div style={{display:"grid",gap:12,marginTop:16}}>
  <label>Closure Decision<select value={decision} disabled={busy} onChange={e=>{setDecision(e.target.value as ClosureDecision|"");setAttested(false);}} style={field}>
   <option value="">Select decision</option><option value="approved">Approve Closure</option><option value="returned">Return for Additional Action</option></select></label>
  {decision==="returned"&&<label>Return To<select value={returnTo} disabled={busy} onChange={e=>{setReturnTo(e.target.value as ClosureReturnTarget|"");setAttested(false);}} style={field}>
   <option value="">Select return stage</option><option value="implementation">Supplier Implementation</option><option value="effectiveness">Internal Effectiveness Verification</option></select></label>}
  <TextField label={decision==="returned"?"Internal Decision Comments (required)":"Internal Decision Comments"} value={comments} set={setComments} disabled={busy}/>
  {supplierReturn&&<><TextField label="Supplier-Visible Feedback (required)" value={feedback} set={setFeedback} disabled={busy}/>
   <label>Revised Implementation Deadline<input type="date" value={due} onChange={e=>setDue(e.target.value)} disabled={busy} style={field}/></label></>}
  <SignatureForm actor={actor} value={signature} set={setSignature} attested={attested} setAttested={setAttested} disabled={busy}
   meaning={decision==="returned"?"I return this SCAR for additional action.":"I approve the SCAR closure after review of the accepted implementation and effective verification."}/>
  <button disabled={busy||!valid} onClick={submit} style={{...button,background:decision==="returned"?"#92400e":"#166534",justifySelf:"start"}}>Sign {decision==="returned"?"Return Decision":"Closure Approval"}</button>
  {message&&<p role="status">{message}</p>}
 </div>;
}
function SignatureForm({actor,value,set,attested,setAttested,disabled,meaning}:{actor:string;value:string;set:(v:string)=>void;attested:boolean;setAttested:(v:boolean)=>void;disabled:boolean;meaning:string}){
 return <div style={{borderTop:"1px solid #e2e8f0",paddingTop:12,display:"grid",gap:8}}>
  <strong>Electronic Signature</strong><span style={{fontSize:13}}>Signed in as {actor}</span>
  <label>Confirm your employee email<input type="email" autoComplete="off" value={value} onChange={e=>set(e.target.value)} disabled={disabled} style={field}/></label>
  <label style={{display:"flex",alignItems:"start",gap:8}}><input type="checkbox" checked={attested} onChange={e=>setAttested(e.target.checked)} disabled={disabled}/>{meaning}</label>
 </div>;
}
function TextField({label,value,set,disabled}:{label:string;value:string;set:(v:string)=>void;disabled:boolean}){
 return <label>{label}<textarea rows={4} maxLength={SCAR_FINALIZATION_TEXT_LIMIT} value={value} onChange={e=>set(e.target.value)} disabled={disabled} style={field}/></label>;
}
function ReadField({label,value}:{label:string;value:string}){
 return <div style={{marginTop:8}}><strong>{label}</strong><p style={{whiteSpace:"pre-wrap",overflowWrap:"anywhere",margin:"4px 0"}}>{value}</p></div>;
}
function SignatureRecord({signedBy,signedAt,meaning}:{signedBy:string;signedAt:string;meaning:string}){
 return <div style={{marginTop:12,paddingTop:10,borderTop:"1px solid #e2e8f0",fontSize:14,color:"#475569"}}>
  <div><strong>Signed by:</strong> {signedBy}</div><div><strong>Signed at:</strong> {new Date(signedAt).toLocaleString()}</div><div><strong>Signature meaning:</strong> {meaning}</div>
 </div>;
}
const section:React.CSSProperties={border:"1px solid #e2e8f0",borderRadius:8,padding:16,marginTop:16};
const field:React.CSSProperties={display:"block",width:"100%",boxSizing:"border-box",border:"1px solid #cbd5e1",borderRadius:6,padding:8,fontFamily:"inherit",marginTop:5};
const button:React.CSSProperties={background:"#2563eb",color:"white",padding:"8px 14px",border:0,borderRadius:6,fontWeight:600};
