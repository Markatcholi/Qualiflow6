"use client";

import { useEffect,useState } from "react";
import { supabase } from "../../../../lib/supabaseClient";
import { dispatchScarUpdate } from "../../../../lib/scarNotificationClient";
import { SCAR_IMPLEMENTATION_TEXT_LIMIT, type InternalScarImplementationSubmission, type ScarImplementationState } from "../../../../lib/scarImplementation";
import ScarImplementationSnapshot from "../../../components/ScarImplementationSnapshot";
import ScarSubmittedEvidence from "./ScarSubmittedEvidence";

export default function ScarPortalImplementationReview({tenantId,scarId,canReview,onRefresh}:{
  tenantId:string;scarId:string;canReview:boolean;onRefresh:()=>Promise<void>;
}) {
  const [state,setState]=useState<ScarImplementationState<InternalScarImplementationSubmission>|null>(null);
  const [feedback,setFeedback]=useState("");
  const [notes,setNotes]=useState("");
  const [busy,setBusy]=useState(false);
  const [message,setMessage]=useState("");
  async function load(){
    setBusy(true);setMessage("");
    try {
      const {data,error}=await supabase.rpc("qualisphere_scar_implementation_internal_state",{p_tenant_id:tenantId,p_scar_id:scarId});
      if(error) throw error;
      setState(data);
    }catch{setState(null);setMessage("Unable to load the submitted supplier implementation.");}
    finally{setBusy(false);}
  }
  useEffect(()=>{void load();},[tenantId,scarId]);
  const current=state?.stage==="implementation_review"?state.history.find(s=>s.cycle===state.cycle&&!s.decision):null;
  async function review(decision:"accepted"|"returned"){
    if(!current||!canReview||busy||(decision==="returned"&&!feedback.trim()))return;
    if(!window.confirm(decision==="accepted"?"Accept completed implementation and proceed to effectiveness verification?":"Return implementation to the supplier for revision?"))return;
    setBusy(true);setMessage("");
    try{
      const {error}=await supabase.rpc("qualisphere_scar_review_implementation",{
        p_tenant_id:tenantId,p_scar_id:scarId,p_submission_id:current.id,p_decision:decision,
        p_supplier_feedback:feedback.trim()||null,p_internal_notes:notes.trim()||null,
      });
      if(error)throw error;
      await dispatchScarUpdate(tenantId,scarId);
      setFeedback("");setNotes("");
      await load();await onRefresh();
    }catch(e:any){setMessage(e?.message||"Review could not be saved. Refresh the SCAR and try again.");}
    finally{setBusy(false);}
  }
  return <div style={{borderTop:"1px solid #d1d5db",marginTop:20,paddingTop:16}}>
    <div style={{display:"flex",alignItems:"center",justifyContent:"space-between",gap:12,flexWrap:"wrap"}}>
      <h3 style={{margin:0}}>Supplier Corrective Action Implementation</h3>
      <button disabled={busy} onClick={async()=>{await load();await onRefresh();}}>Refresh</button>
    </div>
    {busy&&!state&&<p>Loading implementation response…</p>}
    {state?.stage==="implementation_pending"&&<p>Awaiting supplier implementation submission (cycle {state.cycle}).</p>}
    {state?.stage==="implementation_review"&&<p>Supplier implementation submitted for internal review.</p>}
    {state?.implementation_due_date&&<p><strong>Implementation due:</strong> {state.implementation_due_date}</p>}
    {state?.history.map(submission=><article key={submission.id} style={{border:"1px solid #e2e8f0",borderRadius:8,padding:16,marginTop:16}}>
      <ScarImplementationSnapshot submission={submission}/>
      <ScarSubmittedEvidence tenantId={tenantId} scarId={scarId} submissionId={submission.id}/>
      {submission.reviewed_by&&<p style={{fontSize:14}}><strong>Reviewed by:</strong> {submission.reviewed_by}</p>}
      {submission.internal_notes&&<div style={{background:"#f1f5f9",padding:12,borderRadius:6}}>
        <strong>Confidential internal review notes</strong><p style={{whiteSpace:"pre-wrap",overflowWrap:"anywhere",marginBottom:0}}>{submission.internal_notes}</p>
      </div>}
      {current?.id===submission.id&&canReview&&<div style={{borderTop:"1px solid #e2e8f0",marginTop:16,paddingTop:16,display:"grid",gap:12}}>
        <h4 style={{margin:0}}>Implementation Review</h4>
        <label style={{display:"grid",gap:6,fontWeight:600}}>Feedback to Supplier (required to return)
          <textarea rows={4} value={feedback} maxLength={SCAR_IMPLEMENTATION_TEXT_LIMIT} disabled={busy} onChange={e=>setFeedback(e.target.value)} style={field}/>
        </label>
        <label style={{display:"grid",gap:6,fontWeight:600}}>Internal Review Notes (confidential)
          <textarea rows={4} value={notes} maxLength={SCAR_IMPLEMENTATION_TEXT_LIMIT} disabled={busy} onChange={e=>setNotes(e.target.value)} style={field}/>
        </label>
        <div style={{display:"flex",gap:10,flexWrap:"wrap"}}>
          <button disabled={busy} onClick={()=>review("accepted")} style={{...button,background:"#166534"}}>Accept Implementation</button>
          <button disabled={busy||!feedback.trim()} onClick={()=>review("returned")} style={{...button,background:"#92400e"}}>Return for Revision</button>
        </div>
      </div>}
    </article>)}
    {message&&<p role="status">{message}</p>}
  </div>;
}
const field:React.CSSProperties={width:"100%",boxSizing:"border-box",border:"1px solid #cbd5e1",borderRadius:6,padding:8,fontFamily:"inherit"};
const button:React.CSSProperties={color:"white",border:0,borderRadius:6,padding:"8px 14px",fontWeight:600};
