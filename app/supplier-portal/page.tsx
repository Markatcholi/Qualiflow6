"use client";

import { useEffect, useState } from "react";
import SupplierPlan from "./SupplierPlan";
import SupplierImplementation from "./SupplierImplementation";

type SupplierRecord = {
  scar_number: string | null; company_name: string; supplier_name: string | null;
  title: string | null; description: string | null; severity: string | null;
  stage: string; plan_due_date: string | null; implementation_due_date: string | null;
  recipient_email: string; closed_at?: string | null;
};
const labels: Record<string,string> = {
  plan_pending: "Corrective Action Plan Pending", plan_review: "Corrective Action Plan Under Review",
  implementation_pending: "Implementation Pending", implementation_review: "Implementation Under Review",
  effectiveness_pending: "Effectiveness Verification", closure_review: "Closure Review", closed: "Closed",
};
export default function SupplierPortalPage() {
  const [invite,setInvite]=useState("");
  const [record,setRecord]=useState<SupplierRecord|null>(null);
  const [busy,setBusy]=useState(true);
  const [message,setMessage]=useState("");
  async function load() {
    const result=await fetch("/supplier-portal/session",{cache:"no-store"});
    const body=await result.json();
    setRecord(result.ok?body.record:null);
    if(!result.ok)setMessage(body.error||"Supplier invitation required.");
    else setMessage("");
  }
  useEffect(()=>{
    const token=new URLSearchParams(window.location.hash.slice(1)).get("invite")||"";
    if (window.location.hash) window.history.replaceState(window.history.state,"",window.location.pathname);
    setInvite(token);
    if(token){setBusy(false);return;}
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
      setRecord(null);setMessage("Signed out. Contact the issuing company for a new secure invitation.");
    }catch{setMessage("Sign-out unavailable. Try again.");}finally{setBusy(false);}
  }
  return <main style={{maxWidth:900,margin:"32px auto",padding:24,fontFamily:"Arial,sans-serif"}}>
    <header style={{display:"flex",justifyContent:"space-between",alignItems:"center",gap:16}}>
      <h1>QualiSphere Supplier Portal</h1>
      {record&&<button disabled={busy} onClick={signOut}>Sign Out</button>}
    </header>
    {invite&&!record&&<section style={card}><h2>Open Supplier Corrective Action Request</h2>
      <button disabled={busy} onClick={signIn} style={button}>{busy?"Verifying…":"Open Assigned SCAR"}</button></section>}
    {record&&<section style={card}>
      <h2>{record.scar_number||"SCAR"} — {record.title||"Supplier Corrective Action Request"}</h2>
      <p><strong>Issuing Company:</strong> {record.company_name}</p>
      <p><strong>Supplier:</strong> {record.supplier_name||"—"}</p>
      <p><strong>Assigned Contact:</strong> {record.recipient_email}</p>
      <p><strong>Status:</strong> {labels[record.stage]||record.stage}</p>
      {record.stage==="closed"&&record.closed_at&&<p><strong>Closed:</strong> {new Date(record.closed_at).toLocaleString()}</p>}
      <p><strong>Severity:</strong> {record.severity||"—"}</p>
      <p><strong>Plan Response Due:</strong> {record.plan_due_date||"—"}</p>
      {record.implementation_due_date&&<p><strong>Implementation Due:</strong> {record.implementation_due_date}</p>}
      <h3>Supplier Issue</h3><p style={{whiteSpace:"pre-wrap"}}>{record.description||"—"}</p>
    </section>}
    {record&&<SupplierPlan key={record.scar_number+"|"+record.recipient_email} recipientEmail={record.recipient_email} onRefresh={load}/>}
    {record&&["implementation_pending","implementation_review","effectiveness_pending","closure_review","closed"].includes(record.stage)&&
      <SupplierImplementation key={record.scar_number+"|"+record.recipient_email+"|implementation"} recipientEmail={record.recipient_email} onRefresh={load}/>}
    {busy&&!invite&&!record&&<p>Loading…</p>}
    {message&&<p role="status">{message}</p>}
  </main>;
}
const card:React.CSSProperties={border:"1px solid #cbd5e1",borderRadius:10,padding:20,marginTop:20,background:"white"};
const button:React.CSSProperties={background:"#2563eb",color:"white",border:0,borderRadius:6,padding:"10px 16px",fontWeight:600,cursor:"pointer"};
