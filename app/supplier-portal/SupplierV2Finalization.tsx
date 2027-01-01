"use client";
import {useEffect,useState} from "react";
import {v2FinalizationVisible,v2ReturnLabel,type V2SupplierFinalizationState} from "../../lib/scarV2Finalization";
export default function SupplierV2Finalization({stage,onRefresh}:{stage:string;onRefresh:()=>Promise<void>}){
 const [state,setState]=useState<V2SupplierFinalizationState|null>(null),[busy,setBusy]=useState(true),[message,setMessage]=useState("");
 async function load(){
  setBusy(true);setMessage("");
  try{const r=await fetch("/supplier-portal/v2-finalization",{cache:"no-store"}),b=await r.json();if(!r.ok)throw new Error(b.error||"Unable to load verification status.");setState(b.state);}
  catch(e:any){setState(null);setMessage(e?.message||"Unable to load verification status.");}finally{setBusy(false);}
 }
 useEffect(()=>{void load();},[stage]);
 if(!v2FinalizationVisible(stage)&&!state?.verifications.length&&!state?.closure_decisions.length&&!message)return null;
 return <section style={{border:"1px solid #cbd5e1",borderRadius:10,padding:20,marginTop:20}}>
  <header style={{display:"flex",alignItems:"center",justifyContent:"space-between",gap:12}}><h2>Customer Verification and SCAR Closure</h2><button disabled={busy} onClick={async()=>{await load();await onRefresh();}}>Refresh status</button></header>
  {state?.stage==="v2_customer_effectiveness_pending"&&<p>The issuing company is reviewing the submitted effectiveness results.</p>}
  {state?.stage==="v2_closure_review"&&<p>Effectiveness verification is complete. Closure approval is pending.</p>}
  {state?.stage==="closed"&&<p style={{background:"#dcfce7",padding:12,borderRadius:6}}><strong>SCAR Closed.</strong> {state.closed_at?new Date(state.closed_at).toLocaleString():""} All authorized responses and evidence are read-only.</p>}
  {state?.verifications.map(v=><article key={v.id} style={history}>
   <h3>Effectiveness Decision · Cycle {v.cycle}</h3>
   <p><strong>Outcome:</strong> {v.outcome==="effective"?"Effective":"Ineffective — additional action required"}</p><p><strong>Signed:</strong> {new Date(v.signed_at).toLocaleString()}</p>
   {v.return_to&&<p><strong>Return to:</strong> {v2ReturnLabel(v.return_to,v.next_stage)}</p>}
   {v.next_due_date&&<p><strong>Revised Due By:</strong> {v.next_due_date}</p>}
   {v.supplier_feedback&&<p style={value}><strong>Supplier feedback:</strong> {v.supplier_feedback}</p>}
  </article>)}
  {state?.closure_decisions.map(d=><article key={d.id} style={history}>
   <h3>Closure Decision · Cycle {d.cycle}</h3><p><strong>Decision:</strong> {d.decision==="approved"?"Approved":"Returned for additional action"}</p>
   <p><strong>Signed:</strong> {new Date(d.signed_at).toLocaleString()}</p>
   {d.return_to&&<p><strong>Return to:</strong> {v2ReturnLabel(d.return_to,d.next_stage)}</p>}
   {d.next_due_date&&<p><strong>Revised Due By:</strong> {d.next_due_date}</p>}
   {d.supplier_feedback&&<p style={value}><strong>Supplier feedback:</strong> {d.supplier_feedback}</p>}
  </article>)}
  {busy&&!state&&<p>Loading verification status…</p>}{message&&<p role="status">{message}</p>}
 </section>;
}
const history:React.CSSProperties={borderTop:"1px solid #cbd5e1",paddingTop:12,marginTop:16};
const value:React.CSSProperties={whiteSpace:"pre-wrap",overflowWrap:"anywhere"};
