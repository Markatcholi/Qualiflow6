"use client";
import {dispatchScarUpdate} from "../../../../lib/scarNotificationClient";
import {useEffect,useState} from "react";
import {supabase} from "../../../../lib/supabaseClient";
import {v2ActivePhase,v2Cycle,v2Editable,v2Due,v2PhaseLabel,v2NextDueLabel,v2ValidDate,v2Disputed,type V2State} from "../../../../lib/scarV2Response";
import ScarV2ResponseSnapshot from "../../../components/ScarV2ResponseSnapshot";
import ScarSubmittedEvidence from "./ScarSubmittedEvidence";
import ScarV2Signature from "./ScarV2Signature";
import {scarApprovalSignatureValid,scarApprovalTimezone} from "../../../../lib/scarV2Signature";
export default function ScarPortalV2ResponseReview({tenantId,scarId,actor,canReview,canWithdraw,onRefresh}:{tenantId:string;scarId:string;actor:string;canReview:boolean;canWithdraw:boolean;onRefresh:()=>Promise<void>}){
 const [state,setState]=useState<V2State|null>(null),[feedback,setFeedback]=useState(""),[notes,setNotes]=useState(""),[nextDue,setNextDue]=useState(""),[decision,setDecision]=useState<"accepted"|"returned"|"withdrawn">("accepted"),[signature,setSignature]=useState(""),[signatureDate,setSignatureDate]=useState(""),[attested,setAttested]=useState(false),[busy,setBusy]=useState(true),[message,setMessage]=useState("");
 async function load(){
  setBusy(true);
  try{const {data,error}=await supabase.rpc("qualisphere_scar_v2_response_internal_state",{p_tenant_id:tenantId,p_scar_id:scarId});if(error||!data)throw new Error("Unable to load supplier responses.");
   setState(data);
   const active=v2ActivePhase(data.stage);
   const pending=active&&data.history.find((s:any)=>s.phase===active&&s.cycle===v2Cycle(data,active)&&!s.decision);
   setDecision(pending&&v2Disputed(pending.response)?"returned":"accepted");setAttested(false);setSignature("");setSignatureDate("");setNextDue("");
  }catch(e:any){setState(null);setMessage(e?.message||"Unable to load supplier responses.");}finally{setBusy(false);}
 }
 useEffect(()=>{void load();},[tenantId,scarId]);
 const phase=state?v2ActivePhase(state.stage):null;
 const current=state&&phase&&!v2Editable(state.stage,phase)?state.history.find(s=>s.phase===phase&&s.cycle===v2Cycle(state,phase)&&!s.decision):null;
 async function review(){
  if(!current||!canReview||busy||!scarApprovalSignatureValid(actor,signature,signatureDate,attested)||decision==="withdrawn"&&(!canWithdraw||!v2Disputed(current.response))||decision==="accepted"&&v2Disputed(current.response)||decision!=="withdrawn"&&!v2ValidDate(nextDue)||decision!=="accepted"&&!feedback.trim())return;
  if(!window.confirm("Electronically sign this review decision? The supplier response and decision will remain read-only."))return;
  setBusy(true);setMessage("");
  try{const {error}=await supabase.rpc("qualisphere_scar_review_v2_response",{p_tenant_id:tenantId,p_scar_id:scarId,p_submission_id:current.id,p_decision:decision,p_next_due_date:decision==="withdrawn"?null:nextDue,p_supplier_feedback:feedback.trim()||null,p_internal_notes:notes.trim()||null,p_signature_email:signature.trim(),p_signature_date:signatureDate,p_signature_timezone:scarApprovalTimezone(),p_attested:attested});if(error)throw error;await dispatchScarUpdate(tenantId,scarId);
   setFeedback("");setNotes("");setNextDue("");setAttested(false);setDecision("accepted");await load();await onRefresh();
  }catch(e:any){setMessage(e?.message||"Review could not be saved. Refresh the SCAR.");}finally{setBusy(false);}
 }
 return <div style={{borderTop:"1px solid #d1d5db",marginTop:20,paddingTop:16}}>
  <header style={{display:"flex",justifyContent:"space-between",alignItems:"center",gap:12}}><h3>Initial Response and Investigation</h3><button disabled={busy} onClick={async()=>{await load();await onRefresh();}}>Refresh</button></header>
  {state&&phase&&<p>{v2Editable(state.stage,phase)?"Awaiting supplier":"Awaiting owner review"} — {v2PhaseLabel(phase)} · <strong>Due By:</strong> {v2Due(state,phase)}</p>}
  {state?.implementation_due_date&&<p><strong>Implementation Due By:</strong> {state.implementation_due_date}</p>}
  {state?.history.map(s=><article key={s.id} style={{border:"1px solid #e2e8f0",borderRadius:8,padding:16,marginTop:12}}>
   <ScarV2ResponseSnapshot submission={s}/><ScarSubmittedEvidence tenantId={tenantId} scarId={scarId} submissionId={s.id}/>
   {s.reviewed_by&&<p><strong>Reviewed by:</strong> {s.reviewed_by} — {s.review_signature_meaning}</p>}
   {s.internal_notes&&<p style={{whiteSpace:"pre-wrap",overflowWrap:"anywhere"}}><strong>Confidential internal review notes:</strong> {s.internal_notes}</p>}
   {current?.id===s.id&&canReview&&<div style={{borderTop:"1px solid #e2e8f0",display:"grid",gap:12,paddingTop:12}}>
    <h4>Signed Review Decision</h4>
    <label>Decision<select style={input} value={decision} disabled={busy} onChange={e=>{setDecision(e.target.value as "accepted"|"returned"|"withdrawn");setNextDue("");setAttested(false);}}>{!v2Disputed(s.response)&&<option value="accepted">{s.phase==="initial_response"?"Accept Initial Response":"Approve Corrective Action Proposal"}</option>}<option value="returned">{v2Disputed(s.response)?"Uphold SCAR — Return for Response":"Return for Revision"}</option>{v2Disputed(s.response)&&canWithdraw&&<option value="withdrawn">Accept Dispute — Withdraw SCAR</option>}</select></label>
    {decision!=="withdrawn"&&<label>{v2NextDueLabel(s.phase,decision)}<input style={input} type="date" value={nextDue} disabled={busy} onChange={e=>{setNextDue(e.target.value);setAttested(false);}} required/></label>}
    <label>{decision==="withdrawn"?"Withdrawal justification (required)":v2Disputed(s.response)?"Reason for upholding SCAR (required)":"Feedback to Supplier"+(decision==="returned"?" (required)":"")}<textarea rows={4} style={input} value={feedback} maxLength={6000} disabled={busy} onChange={e=>{setFeedback(e.target.value);setAttested(false);}}/></label>
    <label>Internal Notes (confidential)<textarea rows={3} style={input} value={notes} maxLength={6000} disabled={busy} onChange={e=>{setNotes(e.target.value);setAttested(false);}}/></label>
    {decision==="accepted"&&s.phase==="investigation"&&<p>Approval moves the SCAR to the supplier effectiveness-check proposal stage. Implementation cannot begin until the effectiveness plan is agreed.</p>}
    <ScarV2Signature actor={actor} email={signature} date={signatureDate} attested={attested} setEmail={setSignature} setDate={setSignatureDate} setAttested={setAttested} disabled={busy} meaning={decision==="withdrawn"?"I electronically sign withdrawal of this SCAR based on the documented dispute and justification.":"I electronically sign this decision and the selected Due By date."}/>
    <button style={{justifySelf:"start"}} disabled={busy||!scarApprovalSignatureValid(actor,signature,signatureDate,attested)||decision==="withdrawn"&&!canWithdraw||decision==="accepted"&&v2Disputed(s.response)||decision!=="withdrawn"&&!v2ValidDate(nextDue)||decision!=="accepted"&&!feedback.trim()} onClick={review}>Sign {decision==="accepted"?"Approval":decision==="withdrawn"?"Withdrawal":"Return"}</button>
   </div>}
  </article>)}
  {message&&<p role="status">{message}</p>}
 </div>;
}
const input:React.CSSProperties={display:"block",padding:8,border:"1px solid #cbd5e1",borderRadius:6,width:"100%",boxSizing:"border-box",fontFamily:"inherit"};
