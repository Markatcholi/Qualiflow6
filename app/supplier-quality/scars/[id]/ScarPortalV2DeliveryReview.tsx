"use client";
import {dispatchScarUpdate} from "../../../../lib/scarNotificationClient";
import {useEffect,useState} from "react";
import {supabase} from "../../../../lib/supabaseClient";
import {v2ValidDate} from "../../../../lib/scarV2Response";
import {activeDeliveryPhase,deliveryDue,deliveryPhaseLabel,currentImplementationReview,implementationReturnStage,type V2DeliveryState} from "../../../../lib/scarV2Delivery";
import {DeliveryContext,DeliverySnapshot} from "../../../components/ScarV2DeliverySnapshot";
import ScarSubmittedEvidence from "./ScarSubmittedEvidence";
import ScarV2Signature from "./ScarV2Signature";
import {scarApprovalSignatureValid,scarApprovalTimezone} from "../../../../lib/scarV2Signature";
export default function ScarPortalV2DeliveryReview({tenantId,scarId,actor,stage,canReview,onRefresh}:{tenantId:string;scarId:string;actor:string;stage:string;canReview:boolean;onRefresh:()=>Promise<void>}){
 const [state,setState]=useState<V2DeliveryState|null>(null),[decision,setDecision]=useState<"accepted"|"returned">("accepted"),[returnTo,setReturnTo]=useState<"implementation"|"investigation">("implementation"),[due,setDue]=useState(""),[feedback,setFeedback]=useState(""),[notes,setNotes]=useState(""),[signature,setSignature]=useState(""),[signatureDate,setSignatureDate]=useState(""),[attested,setAttested]=useState(false),[busy,setBusy]=useState(true),[message,setMessage]=useState("");
 async function load(){
  setBusy(true);
  try{const {data,error}=await supabase.rpc("qualisphere_scar_v2_delivery_internal_state",{p_tenant_id:tenantId,p_scar_id:scarId});if(error||!data)throw new Error("Unable to load implementation and supplier effectiveness results.");
   setState(data);setDecision("accepted");setReturnTo("implementation");setDue("");setFeedback("");setNotes("");setAttested(false);setSignature("");setSignatureDate("");
  }catch(e:any){setState(null);setMessage(e?.message||"Unable to load implementation and supplier effectiveness results.");}finally{setBusy(false);}
 }
 useEffect(()=>{void load();},[tenantId,scarId,stage]);
 const current=currentImplementationReview(state),phase=state?activeDeliveryPhase(state.stage):null;
 const returnStage=state&&decision==="returned"&&v2ValidDate(due)?implementationReturnStage(returnTo,state.implementation_due_date,due):null;
 const canSign=!!current&&canReview&&scarApprovalSignatureValid(actor,signature,signatureDate,attested)&&!busy&&(decision==="accepted"||!!feedback.trim()&&v2ValidDate(due));
 async function sign(){
  if(!canSign||!current)return;
  if(!window.confirm(decision==="accepted"?"Electronically accept implementation evidence and release supplier effectiveness results?":"Electronically return this signed implementation with the selected rework and Due By?"))return;
  setBusy(true);setMessage("");
  try{
   const {error}=await supabase.rpc("qualisphere_scar_review_v2_implementation",{p_tenant_id:tenantId,p_scar_id:scarId,p_submission_id:current.id,p_decision:decision,p_return_to:decision==="returned"?returnTo:null,p_next_due_date:decision==="returned"?due:null,p_supplier_feedback:feedback.trim()||null,p_internal_notes:notes.trim()||null,p_signature_email:signature.trim(),p_signature_date:signatureDate,p_signature_timezone:scarApprovalTimezone(),p_attested:attested});
   if(error)throw error;await dispatchScarUpdate(tenantId,scarId);await load();await onRefresh();
  }catch(e:any){setMessage(e?.message||"Implementation review could not be saved. Refresh the SCAR.");}finally{setBusy(false);}
 }
 if(!activeDeliveryPhase(stage)&&!state?.history.length&&!state?.current_review_feedback&&!message)return null;
 return <div style={{borderTop:"1px solid #d1d5db",marginTop:20,paddingTop:16}}>
  <header style={{display:"flex",justifyContent:"space-between",alignItems:"center",gap:12}}><h3>Implementation and Supplier Effectiveness Results</h3><button disabled={busy} onClick={async()=>{if(current&&!window.confirm("Refresh? Unsaved review edits will be lost."))return;await load();await onRefresh();}}>Refresh</button></header>
  {state&&phase&&<p>{state.stage==="v2_implementation_pending"||state.stage==="v2_supplier_effectiveness_pending"?"Awaiting supplier":"Awaiting internal review"} — {deliveryPhaseLabel(phase)} · <strong>Due By:</strong> {deliveryDue(state,phase)}</p>}
  {state&&(phase||state.current_review_feedback)&&<DeliveryContext state={state}/>}
  {state?.history.map(s=><article key={s.id} style={history}><DeliverySnapshot submission={s} internal/><ScarSubmittedEvidence tenantId={tenantId} scarId={scarId} submissionId={s.id}/>
   {current?.id===s.id&&canReview&&<div style={{display:"grid",gap:12,borderTop:"1px solid #e2e8f0",paddingTop:12}}>
    <h4>Signed Implementation Review</h4>
    <label>Decision<select style={field} disabled={busy} value={decision} onChange={e=>{setDecision(e.target.value==="returned"?"returned":"accepted");setDue("");setAttested(false);}}><option value="accepted">Accept Implementation Evidence</option><option value="returned">Return for Rework</option></select></label>
    {decision==="returned"&&<>
     <label>Return to<select style={field} disabled={busy} value={returnTo} onChange={e=>{setReturnTo(e.target.value==="investigation"?"investigation":"implementation");setDue("");setAttested(false);}}><option value="implementation">Complete the approved corrective actions</option><option value="investigation">Revise investigation and corrective action proposal</option></select></label>
     <label>{returnTo==="investigation"?"Revised Investigation Due By":"Revised Implementation Due By"}<input style={field} type="date" required value={due} disabled={busy} onChange={e=>{setDue(e.target.value);setAttested(false);}}/></label>
     {returnStage==="v2_effectiveness_proposal_pending"&&<p>The implementation deadline changed. The supplier must propose a new effectiveness plan and both parties must sign the new agreement before implementation resumes.</p>}
     {returnStage==="v2_investigation_pending"&&<p>A revised investigation requires a new approved action plan and effectiveness agreement.</p>}
    </>}
    {decision==="accepted"&&<p>Acceptance releases the supplier-side effectiveness check. It does not constitute final effectiveness approval.</p>}
    <label>Feedback to Supplier{decision==="returned"?" (required)":""}<textarea style={field} rows={4} value={feedback} maxLength={6000} disabled={busy} onChange={e=>{setFeedback(e.target.value);setAttested(false);}}/></label>
    <label>Confidential Internal Notes<textarea style={field} rows={3} value={notes} maxLength={6000} disabled={busy} onChange={e=>{setNotes(e.target.value);setAttested(false);}}/></label>
    <ScarV2Signature actor={actor} email={signature} date={signatureDate} attested={attested} setEmail={setSignature} setDate={setSignatureDate} setAttested={setAttested} disabled={busy} meaning="I electronically sign this implementation review decision."/>
    <button style={{justifySelf:"start"}} disabled={!canSign} onClick={sign}>Sign {decision==="accepted"?"Acceptance":"Return"}</button>
   </div>}
  </article>)}
  {busy&&!state&&<p>Loading response…</p>}{message&&<p role="status">{message}</p>}
 </div>;
}
const field:React.CSSProperties={display:"block",width:"100%",boxSizing:"border-box",border:"1px solid #cbd5e1",borderRadius:6,padding:8,fontFamily:"inherit"};
const history:React.CSSProperties={border:"1px solid #e2e8f0",borderRadius:8,padding:16,marginTop:12};
