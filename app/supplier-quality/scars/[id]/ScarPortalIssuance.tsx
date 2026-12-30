"use client";
import { useEffect,useState } from "react";
import ScarPortalPlanReview from "./ScarPortalPlanReview";
import ScarPortalImplementationReview from "./ScarPortalImplementationReview";
import ScarPortalFinalization from "./ScarPortalFinalization";
import { supabase } from "../../../../lib/supabaseClient";
import { fetchScarAccess, hasScarPermission, deniedScarAccess } from "../../../../lib/scarAccess";

type PortalState = { owner_email: string | null; stage: string | null; plan_due_date: string | null;
  issued_at: string | null; recipient_email: string | null; recipient_name: string | null; delivery_status: string | null };
export default function ScarPortalIssuance({scar,onRecordRefresh,onPortalStage}:{scar:any;onRecordRefresh?:()=>Promise<void>;onPortalStage?:(stage:string|null)=>void}){
  const [access,setAccess]=useState(deniedScarAccess);
  const [state,setState]=useState<PortalState|null>(null);
  const [actor,setActor]=useState("");
  const [ready,setReady]=useState(false);
  const [owner,setOwner]=useState("");
  const [email,setEmail]=useState("");
  const [name,setName]=useState("");
  const [due,setDue]=useState("");
  const [busy,setBusy]=useState(false);
  const [message,setMessage]=useState("");
  const tenantId=String(scar.tenant_id||"");
  async function load(){
    setReady(false);
    try{
      if(!tenantId||window.localStorage.getItem("qualisphere_active_tenant_id")!==tenantId)return;
      const [a,u]=await Promise.all([fetchScarAccess(tenantId),supabase.auth.getUser()]);
      const current=String(u.data.user?.email||"").toLowerCase();
      setAccess(a);setActor(current);
      if(!a.enforced||!hasScarPermission(a,"scar.view")||!current){onPortalStage?.(null);return;}
      const {data,error}=await supabase.rpc("qualisphere_scar_portal_internal_state",{p_tenant_id:tenantId,p_scar_id:scar.id});
      if(error||!data){setMessage("Unable to load SCAR portal state.");return;}
      setState(data);
      onPortalStage?.(data.stage||null);
      setOwner(data.owner_email||"");
      setEmail(data.recipient_email||scar.assigned_supplier_contact||"");
      setName(data.recipient_name||"");
      setDue(data.plan_due_date||scar.response_due_date||"");
      setReady(true);
    }catch{setMessage("Unable to verify SCAR access.");}
  }
  useEffect(()=>{void load();},[scar.id,tenantId]);
  if(!ready||!access.enforced||!hasScarPermission(access,"scar.view"))return null;
  const closed=scar.status==="closed"||scar.scar_status==="closed"||state?.stage==="closed";
  const coordinator=hasScarPermission(access,"scar.coordinate");
  const canAssign=!closed&&hasScarPermission(access,"scar.own")&&(coordinator||(!state?.owner_email&&String(scar.initiated_by||scar.created_by||"").toLowerCase()===actor));
  const canSend=!!state?.owner_email&&hasScarPermission(access,"scar.own")&&hasScarPermission(access,"scar.issue")&&(coordinator||state.owner_email===actor);
  const canIssue=!closed&&canSend;
  const canResendClosed=state?.stage==="closed"&&!!state.recipient_email&&!!state.plan_due_date&&canSend;
  async function assign(){
    if(!canAssign||busy||!owner.trim())return;
    setBusy(true);setMessage("");
    try{
      const {error}=await supabase.rpc("qualisphere_scar_assign_owner",{p_tenant_id:tenantId,p_scar_id:scar.id,p_owner_email:owner.trim().toLowerCase()});
      if(error)throw error;
      await load();setMessage("SCAR Owner assigned.");
    }catch(e:any){setMessage(e?.message||"Owner assignment failed.");}finally{setBusy(false);}
  }
  async function issue(){
    if((!canIssue&&!canResendClosed)||busy)return;
    const recipient=canResendClosed?state?.recipient_email:email.trim();
    const deadline=canResendClosed?state?.plan_due_date:due;
    if(!recipient||!deadline)return;
    const replacement=!canResendClosed&&!!state?.recipient_email&&recipient.toLowerCase()!==state.recipient_email;
    if(!window.confirm(canResendClosed?"Send a read-only access link to the existing supplier contact?":replacement?"Reassign this SCAR and revoke the previous supplier contact's access?":"Send a secure supplier invitation?"))return;
    setBusy(true);setMessage("");
    try{
      const {data}=await supabase.auth.getSession();
      if(!data.session?.access_token)throw new Error("Please sign in again.");
      const result=await fetch("/api/scar/issue",{method:"POST",headers:{"Content-Type":"application/json",Authorization:"Bearer "+data.session.access_token},
        body:JSON.stringify({tenantId,scarId:scar.id,recipientEmail:recipient,recipientName:canResendClosed?state?.recipient_name:name.trim(),planDueDate:deadline})});
      const reply=await result.json();
      if(!result.ok)throw new Error(reply.error||"Invitation failed.");
      await load();setMessage(reply.message+(reply.deliveryRecorded?"":" Delivery recording requires follow-up."));
    }catch(e:any){setMessage(e?.message||"Invitation failed.");}finally{setBusy(false);}
  }
  return <section style={{border:"1px solid #d1d5db",borderRadius:10,padding:16,marginTop:16,background:"white"}}>
    <h2>SCAR Ownership & Supplier Issuance</h2>
    <p><strong>SCAR Owner:</strong> {state?.owner_email||"Not assigned"}</p>
    {canAssign&&<div style={{display:"flex",gap:8,flexWrap:"wrap",alignItems:"end"}}>
      <label>SCAR Owner Email<input type="email" value={owner} onChange={e=>setOwner(e.target.value)} style={field}/></label>
      <button disabled={busy||!owner.trim()} onClick={assign}>Assign Owner</button>
    </div>}
    {state?.issued_at&&<><p><strong>Issued:</strong> {new Date(state.issued_at).toLocaleString()}</p><p><strong>Invitation delivery:</strong> {state.delivery_status||"Pending"}</p></>}
    {canIssue?<div style={{display:"grid",gap:8,marginTop:12}}>
      <label>Supplier Contact Name<input value={name} onChange={e=>setName(e.target.value)} style={field}/></label>
      <label>Supplier Contact Email<input type="email" autoComplete="off" value={email} onChange={e=>setEmail(e.target.value)} style={field}/></label>
      <label>Plan Response Due Date<input type="date" value={due} disabled={!!state?.issued_at} onChange={e=>setDue(e.target.value)} style={field}/></label>
      <button disabled={busy||!email.trim()||!due} onClick={issue} style={{justifySelf:"start",background:"#2563eb",color:"white",padding:"8px 14px",border:0,borderRadius:6}}>{state?.issued_at?(state.recipient_email!==email.trim().toLowerCase()?"Reassign & Send Invitation":"Resend Invitation"):"Issue SCAR"}</button>
    </div>:state?.recipient_email&&<p><strong>Supplier Contact Email:</strong> {state.recipient_email}</p>}
    {canResendClosed&&<button disabled={busy} onClick={issue} style={{background:"#2563eb",color:"white",padding:"8px 14px",border:0,borderRadius:6}}>Send Read-Only Access Link</button>}
    {state?.issued_at&&<ScarPortalPlanReview tenantId={tenantId} scarId={scar.id}
      canReview={!closed&&hasScarPermission(access,"scar.own")&&hasScarPermission(access,"scar.review")&&(coordinator||state.owner_email===actor)}
      onRefresh={load}/>}
    {state?.issued_at&&state.stage&&["implementation_pending","implementation_review","effectiveness_pending","closure_review","closed"].includes(state.stage)&&
      <ScarPortalImplementationReview tenantId={tenantId} scarId={scar.id}
        canReview={!closed&&hasScarPermission(access,"scar.own")&&hasScarPermission(access,"scar.review")&&(coordinator||state.owner_email===actor)}
        onRefresh={load}/>}
    {state?.issued_at&&state.stage&&["implementation_pending","implementation_review","effectiveness_pending","closure_review","closed"].includes(state.stage)&&
      <ScarPortalFinalization tenantId={tenantId} scarId={scar.id} ownerEmail={state.owner_email} actor={actor} access={access}
        onRefresh={async()=>{await load();await onRecordRefresh?.();}}/>}
    {message&&<p role="status">{message}</p>}
  </section>;
}
const field:React.CSSProperties={display:"block",padding:8,border:"1px solid #cbd5e1",borderRadius:6,width:"100%",boxSizing:"border-box",maxWidth:480};
