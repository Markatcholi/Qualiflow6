"use client";

import { useEffect,useState } from "react";
import ScarPlanSnapshot from "../components/ScarPlanSnapshot";
import SupplierEvidence,{type EvidenceStatus} from "./SupplierEvidence";
import { emptyScarPlan, SCAR_PLAN_FIELDS, SCAR_PLAN_TEXT_LIMIT, planIsComplete, type ScarPlanResponse, type ScarPlanState } from "../../lib/scarPlan";

export default function SupplierPlan({recipientEmail,onRefresh}:{recipientEmail:string;onRefresh:()=>Promise<void>}) {
  const [state,setState]=useState<ScarPlanState|null>(null);
  const [response,setResponse]=useState<ScarPlanResponse>({...emptyScarPlan});
  const [signer,setSigner]=useState("");
  const [attested,setAttested]=useState(false);
  const [busy,setBusy]=useState(true);
  const [message,setMessage]=useState("");
  const [evidence,setEvidence]=useState<EvidenceStatus>({ready:0,pending:0,available:false,busy:true});
  async function load() {
    setBusy(true);
    try {
      const result=await fetch("/supplier-portal/plan",{cache:"no-store"});
      const body=await result.json();
      if(!result.ok){setState(null);setMessage(body.error||"Unable to load plan.");return;}
      const plan:ScarPlanState=body.plan;
      setState(plan);
      const previous=plan.history.find(s=>s.cycle===plan.cycle-1&&s.decision==="returned");
      setResponse({...emptyScarPlan,...(plan.draft||previous?.response||{})});
      setSigner("");setAttested(false);
    } catch {setState(null);setMessage("Supplier portal unavailable.");}
    finally {setBusy(false);}
  }
  useEffect(()=>{void load();},[recipientEmail]);
  async function write(action:"save"|"submit"){
    if(busy||!state||state.stage!=="plan_pending")return;
    if(action==="submit"&&(!planIsComplete(response)||!signer.trim()||!attested||!evidence.available||evidence.busy||evidence.pending>0))return;
    setBusy(true);setMessage("");
    try{
      const result=await fetch("/supplier-portal/plan",{method:"POST",headers:{"Content-Type":"application/json"},
        body:JSON.stringify({action,cycle:state.cycle,response,signerName:signer,attested})});
      const body=await result.json();
      if(!result.ok){
        if(result.status===409||result.status===401)await load();
        setMessage(body.error||"Plan could not be saved.");return;
      }
      if(action==="submit"){
        await load();await onRefresh();setMessage("Corrective action plan submitted for review.");
      }else {
        setResponse(Object.fromEntries(Object.entries(response).map(([k,v])=>[k,v.trim()])) as ScarPlanResponse);
        setMessage("Draft saved.");
      }
    }catch{setMessage("Supplier portal unavailable.");}
    finally{setBusy(false);}
  }
  return <section style={{border:"1px solid #cbd5e1",borderRadius:10,padding:20,marginTop:20,background:"white"}}>
    <div style={{display:"flex",justifyContent:"space-between",alignItems:"center",gap:12,flexWrap:"wrap"}}>
      <h2 style={{margin:0}}>Investigation and Corrective Action Plan</h2>
      <button disabled={busy} onClick={async()=>{setMessage("");await load();await onRefresh();}}>Refresh status</button>
    </div>
    {busy&&!state&&<p>Loading plan…</p>}
    {state?.stage==="plan_pending"&&<div style={{display:"grid",gap:14,marginTop:16}}>
      {state.cycle>1&&<p style={{margin:0,background:"#fef3c7",borderRadius:6,padding:12}}>Revise and submit the plan for cycle {state.cycle}. Previous submissions and feedback remain read-only below.</p>}
      {SCAR_PLAN_FIELDS.map(({key,label})=><label key={key} style={{display:"grid",gap:6,fontWeight:600}}>
        {label} <span style={{fontSize:12,fontWeight:400,color:"#64748b"}}>Required to submit</span>
        {key==="planned_completion_date"?
          <input type="date" value={response[key]} onChange={e=>setResponse(v=>({...v,[key]:e.target.value}))} disabled={busy} style={field}/>:
          <textarea rows={5} maxLength={SCAR_PLAN_TEXT_LIMIT} value={response[key]} onChange={e=>setResponse(v=>({...v,[key]:e.target.value}))} disabled={busy} style={field}/>}
      </label>)}
      <SupplierEvidence key={"plan-"+state.cycle} phase="plan" cycle={state.cycle} editable disabled={busy} onStatus={setEvidence}/>
      <div style={{borderTop:"1px solid #e2e8f0",paddingTop:14,display:"grid",gap:10}}>
        <h3 style={{margin:0}}>Electronic Submission</h3>
        <p style={{margin:0}}>Signed in as {recipientEmail}. Submitting locks this plan and sends it to the issuing company's SCAR owner for review.</p>
        <label style={{display:"grid",gap:6,fontWeight:600}}>Signer full name<input value={signer} maxLength={200} disabled={busy} onChange={e=>setSigner(e.target.value)} style={field}/></label>
        <label style={{display:"flex",alignItems:"flex-start",gap:8}}>
          <input type="checkbox" checked={attested} disabled={busy} onChange={e=>setAttested(e.target.checked)}/>
          I confirm the accuracy of this proposed corrective action plan and electronically submit it for review.
        </label>
      </div>
      <div style={{display:"flex",gap:10,flexWrap:"wrap"}}>
        <button disabled={busy} onClick={()=>write("save")} style={secondary}>Save Draft</button>
        <button disabled={busy||!planIsComplete(response)||!signer.trim()||!attested||!evidence.available||evidence.busy||evidence.pending>0} onClick={()=>write("submit")} style={primary}>Submit Signed Plan</button>
      </div>
    </div>}
    {state?.stage==="plan_review"&&<p>Plan submitted. Awaiting review by the issuing company.</p>}
    {state&&["implementation_pending","implementation_review","effectiveness_pending","closure_review","closed"].includes(state.stage)&&<p>Corrective action plan accepted. The submitted plan is read-only.</p>}
    {state?.history.map(submission=><article key={submission.id} style={{border:"1px solid #e2e8f0",borderRadius:8,padding:16,marginTop:16}}>
      <ScarPlanSnapshot submission={submission}/>
      <SupplierEvidence phase="plan" cycle={submission.cycle}/>
    </article>)}
    {message&&<p role="status">{message}</p>}
  </section>;
}
const field:React.CSSProperties={boxSizing:"border-box",width:"100%",border:"1px solid #cbd5e1",borderRadius:6,padding:10,fontFamily:"inherit",fontSize:14};
const secondary:React.CSSProperties={background:"white",border:"1px solid #94a3b8",color:"#334155",borderRadius:6,padding:"10px 16px",fontWeight:600};
const primary:React.CSSProperties={background:"#2563eb",border:0,color:"white",borderRadius:6,padding:"10px 16px",fontWeight:600};
