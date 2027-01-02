"use client";

import { useEffect, useState } from "react";
import SupplierPlan from "./SupplierPlan";
import SupplierV2Response from "./SupplierV2Response";
import SupplierV2Effectiveness from "./SupplierV2Effectiveness";
import SupplierV2Delivery from "./SupplierV2Delivery";
import SupplierV2Finalization from "./SupplierV2Finalization";
import {scarStageLabel} from "../../lib/scarWorkflowPresentation";
import SupplierImplementation from "./SupplierImplementation";
import { scarRecoveryReference, validScarRecoveryRequest, SCAR_RECOVERY_MESSAGE, scarReturnLink } from "../../lib/scarReturnAccess";

type SupplierRecord = {
  scar_number: string | null; company_name: string; supplier_name: string | null;
  title: string | null; description: string | null; severity: string | null;
  stage: string; withdrawn?:boolean; workflow_version?: number; initial_response_due_date?: string | null; investigation_due_date?: string | null; plan_due_date: string | null; implementation_due_date: string | null;
  current_supplier_deadline?:string|null; supplier_action_pending?:boolean; supplier_overdue?:boolean; effectiveness_due_date?:string|null;
  recipient_email: string; closed_at?: string | null; recovery_reference?: string | null;
};
export default function SupplierPortalPage() {
  const [invite,setInvite]=useState("");
  const [record,setRecord]=useState<SupplierRecord|null>(null);
  const [busy,setBusy]=useState(true);
  const [message,setMessage]=useState("");
  const [reference,setReference]=useState("");
  const [returnEmail,setReturnEmail]=useState("");
  const [requesting,setRequesting]=useState(false);
  const [requestMessage,setRequestMessage]=useState("");
  async function load() {
    const result=await fetch("/supplier-portal/session",{cache:"no-store"});
    const body=await result.json();
    setRecord(result.ok?body.record:null);
    if(result.ok&&scarRecoveryReference(body.record?.recovery_reference))setReference(body.record.recovery_reference);
    if(!result.ok)setMessage(body.error||"Supplier invitation required.");
    else setMessage("");
  }
  useEffect(()=>{
    const params=new URLSearchParams(window.location.hash.slice(1));
    const token=params.get("invite")||"";
    const ref=params.get("request");
    if(scarRecoveryReference(ref))setReference(ref);
    if (window.location.hash) window.history.replaceState(window.history.state,"",window.location.pathname);
    setInvite(token);
    if(token||scarRecoveryReference(ref)){setBusy(false);return;}
    void load().catch(()=>setMessage("Supplier portal unavailable.")).finally(()=>setBusy(false));
  },[]);
  async function signIn() {
    if(!invite||busy)return;
    setBusy(true);setMessage("");
    try{
      const result=await fetch("/supplier-portal/session",{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify({token:invite})});
      const body=await result.json();
      setInvite("");
      if(!result.ok){setMessage(body.error||"Invitation invalid or expired.");return;}
      await load();
    }catch{setMessage("Supplier portal unavailable.");}finally{setBusy(false);}
  }
  async function signOut(){
    setBusy(true);
    try{
      const result=await fetch("/supplier-portal/session",{method:"DELETE"});
      if(!result.ok){setMessage("Sign-out unavailable. Try again.");return;}
      setRecord(null);setInvite("");setReturnEmail("");setMessage("Signed out. Your saved response remains available through a new secure link.");
    }catch{setMessage("Sign-out unavailable. Try again.");}finally{setBusy(false);}
  }
  async function requestAccess(){
    if(requesting||!validScarRecoveryRequest(reference,returnEmail))return;
    setRequesting(true);setRequestMessage("");
    try{
      const response=await fetch("/supplier-portal/request-access",{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify({reference,email:returnEmail.trim()})});
      const body=await response.json();
      setRequestMessage(response.ok?SCAR_RECOVERY_MESSAGE:(body.error||"Access link service unavailable. Please retry later."));
    }catch{setRequestMessage("Access link service unavailable. Please retry later.");}finally{setRequesting(false);}
  }
  async function copyReturnLink(){
    const link=scarReturnLink(window.location.origin,record?.recovery_reference);
    if(!link)return;
    try{await navigator.clipboard.writeText(link);setMessage("Return link copied. Keep it with your SCAR correspondence.");}
    catch{setMessage("Reopen the portal link in your SCAR email to return.");}
  }
  return <main style={{maxWidth:900,margin:"32px auto",padding:24,fontFamily:"Arial,sans-serif"}}>
    <header style={{display:"flex",justifyContent:"space-between",alignItems:"center",gap:16}}>
      <h1>QualiSphere Supplier Portal</h1>
      {record&&<button disabled={busy} onClick={signOut}>Sign Out</button>}
    </header>
    {invite&&!record&&<section style={card}><h2>Open Supplier Corrective Action Request</h2>
      <button disabled={busy} onClick={signIn} style={button}>{busy?"Verifying…":"Open Assigned SCAR"}</button></section>}
    {!record&&!busy&&reference&&<section style={card}>
      <h2>Request a New Secure Access Link</h2>
      <p>Enter the assigned supplier contact email. A new one-time link lets you resume your saved SCAR response.</p>
      <label style={{display:"block"}}>Supplier Contact Email<input type="email" autoComplete="email" value={returnEmail} onChange={e=>setReturnEmail(e.target.value)} disabled={requesting} style={{display:"block",padding:10,width:"100%",maxWidth:440,boxSizing:"border-box",marginTop:6,marginBottom:12}} /></label>
      <button style={button} disabled={requesting||!validScarRecoveryRequest(reference,returnEmail)} onClick={requestAccess}>{requesting?"Requesting…":"Send Secure Access Link"}</button>
      {requestMessage&&<p role="status">{requestMessage}</p>}
    </section>}
    {!record&&!busy&&!invite&&!reference&&<section style={card}><h2>Return to Your SCAR</h2><p>Open the portal link from your SCAR email, or contact the issuing company for a new invitation.</p></section>}
    {record&&<section style={card}>
      <h2>{record.scar_number||"SCAR"}</h2>
      <p><strong>Issuing Company:</strong> {record.company_name}</p>
      <p><strong>Supplier:</strong> {record.supplier_name||"—"}</p>
      <p><strong>Assigned Contact:</strong> {record.recipient_email}</p>
      <p><strong>Status:</strong> {scarStageLabel(record.withdrawn?"withdrawn":record.stage)}</p>
      {record.stage==="closed"&&record.closed_at&&<p><strong>{record.withdrawn?"Withdrawn:":"Closed:"}</strong> {new Date(record.closed_at).toLocaleString()}</p>}
      <p><strong>Severity:</strong> {record.severity||"—"}</p>
      {record.workflow_version===2?record.supplier_action_pending?<p><strong>Current Supplier Due By:</strong> {record.current_supplier_deadline||"Not set"} {record.supplier_overdue&&<strong style={{color:"#b91c1c"}}> · Overdue</strong>}</p>:record.stage!=="closed"&&<p>No supplier action is currently required.</p>:<><p><strong>Plan Response Due:</strong> {record.plan_due_date||"—"}</p>{record.implementation_due_date&&<p><strong>Implementation Due:</strong> {record.implementation_due_date}</p>}</>}
      <h3>Supplier Issue</h3><p style={{whiteSpace:"pre-wrap"}}>{record.description?.trim()||record.title?.trim()||"—"}</p>
      {scarRecoveryReference(record.recovery_reference)&&<button onClick={copyReturnLink}>Copy SCAR Return Link</button>}
    </section>}
    {record&&record.workflow_version===2&&<SupplierV2Response key={record.scar_number+"|"+record.recipient_email+"|v2"} recipientEmail={record.recipient_email} onRefresh={load}/>}
    {record&&record.workflow_version===2&&!record.withdrawn&&<SupplierV2Effectiveness key={record.scar_number+"|"+record.recipient_email+"|v2-effectiveness"} recipientEmail={record.recipient_email} stage={record.stage} onRefresh={load}/>}
    {record&&record.workflow_version===2&&!record.withdrawn&&<SupplierV2Delivery key={record.scar_number+"|"+record.recipient_email+"|v2-delivery"} recipientEmail={record.recipient_email} stage={record.stage} onRefresh={load}/>}
    {record&&record.workflow_version===2&&!record.withdrawn&&<SupplierV2Finalization key={record.scar_number+"|"+record.recipient_email+"|v2-finalization"} stage={record.stage} onRefresh={load}/>}
    {record&&record.workflow_version!==2&&<SupplierPlan key={record.scar_number+"|"+record.recipient_email} recipientEmail={record.recipient_email} onRefresh={load}/>}
    {record&&record.workflow_version!==2&&["implementation_pending","implementation_review","effectiveness_pending","closure_review","closed"].includes(record.stage)&&
      <SupplierImplementation key={record.scar_number+"|"+record.recipient_email+"|implementation"} recipientEmail={record.recipient_email} onRefresh={load}/>}
    {busy&&!invite&&!record&&<p>Loading…</p>}
    {message&&<p role="status">{message}</p>}
  </main>;
}
const card:React.CSSProperties={border:"1px solid #cbd5e1",borderRadius:10,padding:20,marginTop:20,background:"white"};
const button:React.CSSProperties={background:"#2563eb",color:"white",border:0,borderRadius:6,padding:"10px 16px",fontWeight:600,cursor:"pointer"};
