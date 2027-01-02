"use client";
import {useEffect,useState} from "react";
import {V2_PHASE_FIELDS,v2ActivePhase,v2Cycle,v2Due,v2Editable,v2PhaseLabel,v2ResponseComplete,v2Disputed,v2RequiredField,v2VisibleField,type V2Response,type V2State} from "../../lib/scarV2Response";
import ScarV2ResponseSnapshot from "../components/ScarV2ResponseSnapshot";
import SupplierEvidence,{type EvidenceStatus} from "./SupplierEvidence";
export default function SupplierV2Response({recipientEmail,onRefresh}:{recipientEmail:string;onRefresh:()=>Promise<void>}){
 const [state,setState]=useState<V2State|null>(null),[response,setResponse]=useState<V2Response>({}),[signer,setSigner]=useState(""),[attested,setAttested]=useState(false),[busy,setBusy]=useState(true),[message,setMessage]=useState("");
 const [evidence,setEvidence]=useState<EvidenceStatus>({ready:0,pending:0,available:false,busy:true});
 async function load(){
  setBusy(true);
  try{const r=await fetch("/supplier-portal/v2-response",{cache:"no-store"});const b=await r.json();
   if(!r.ok)throw new Error(b.error||"Unable to load response.");
   setState(b.state);setResponse(b.state.draft||{});setSigner("");setAttested(false);
  }catch(e:any){setState(null);setMessage(e?.message||"Unable to load response.");}finally{setBusy(false);}
 }
 useEffect(()=>{void load();},[]);
 const phase=state?v2ActivePhase(state.stage):null,cycle=state&&phase?v2Cycle(state,phase):0,editable=!!state&&!!phase&&v2Editable(state.stage,phase);
 useEffect(()=>{setEvidence({ready:0,pending:0,available:false,busy:true});},[phase,cycle]);
 async function write(submit:boolean){
  if(!editable||!phase||busy||submit&&(!v2ResponseComplete(phase,response)||!signer.trim()||!attested||!evidence.available||evidence.pending>0||evidence.busy))return;
  if(submit&&!window.confirm("Electronically sign and submit this response for review? It will become read-only."))return;
  setBusy(true);setMessage("");
  try{const r=await fetch("/supplier-portal/v2-response",{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify({phase,cycle,response,action:submit?"submit":"save",signerName:signer,attested})}),b=await r.json();
   if(!r.ok)throw new Error(b.error||"Unable to save response.");
   if(submit){await load();await onRefresh();setMessage("Signed response submitted for review.");}
   else setMessage("Draft saved.");
  }catch(e:any){setMessage(e?.message||"Unable to save response.");}finally{setBusy(false);}
 }
 return <section style={{border:"1px solid #cbd5e1",borderRadius:10,padding:20,marginTop:20}}>
  <header style={{display:"flex",justifyContent:"space-between",gap:12,alignItems:"center"}}><h2>{phase?v2PhaseLabel(phase):"Supplier Responses"}</h2><button disabled={busy} onClick={async()=>{if(editable&&!window.confirm("Refresh from saved draft? Unsaved changes will be lost."))return;await load();await onRefresh();}}>Refresh status</button></header>
  {state&&phase&&<p><strong>Due By:</strong> {v2Due(state,phase)||"—"}</p>}
  {state&&phase&&!editable&&<p>Submitted response is awaiting internal review.</p>}
  {editable&&phase&&<div style={{display:"grid",gap:12}}>
   {V2_PHASE_FIELDS[phase].filter(([field])=>v2VisibleField(phase,field,response)).map(([field,label])=><label key={field} style={{fontWeight:600,display:"grid",gap:6}}>{label}{v2RequiredField(phase,field,response)?" (required)":" (optional)"}
    {field==="supplier_decision"?<select value={response[field]||""} disabled={busy} onChange={e=>{setResponse(r=>({...r,[field]:e.target.value,dispute_rationale:e.target.value==="accepted"?"":r.dispute_rationale||""}));setAttested(false);}} style={input}><option value="">Select decision</option><option value="accepted">Accept SCAR</option><option value="disputed">Reject / Dispute SCAR</option></select>:
     field==="supplier_owner_name"||field==="supplier_owner_email"?<input type={field==="supplier_owner_email"?"email":"text"} maxLength={field==="supplier_owner_email"?254:200} value={response[field]||""} disabled={busy} onChange={e=>{setResponse(r=>({...r,[field]:e.target.value}));setAttested(false);}} style={input}/>:
     field==="proposed_completion_date"?<input type="date" value={response[field]||""} disabled={busy} onChange={e=>{setResponse(r=>({...r,[field]:e.target.value}));setAttested(false);}} style={input}/>:<textarea rows={4} value={response[field]||""} disabled={busy} maxLength={6000} onChange={e=>{setResponse(r=>({...r,[field]:e.target.value}));setAttested(false);}} style={input}/>}
   </label>)}
   {phase==="initial_response"&&response.supplier_decision==="accepted"&&<p>The supplier SCAR owner is the accountable person. Entering an email does not grant or transfer portal access.</p>}
   {phase==="initial_response"&&v2Disputed(response)&&<p>Explain why you dispute the SCAR. You may attach supporting evidence. The issuing company will review the signed dispute before further action.</p>}
   <SupplierEvidence key={phase+":"+cycle} phase={phase} cycle={cycle} editable disabled={busy} onStatus={setEvidence}/>
   <h3>Electronic Submission</h3><p>Signed in as {recipientEmail}. Submitting locks this response and supporting evidence for the SCAR owner's review.</p>
   <label>Signer full name<input style={input} value={signer} maxLength={200} disabled={busy} onChange={e=>setSigner(e.target.value)}/></label>
   <label><input type="checkbox" checked={attested} disabled={busy} onChange={e=>setAttested(e.target.checked)}/> I confirm the accuracy of this response and electronically submit it for review.</label>
   <div style={{display:"flex",gap:8}}><button disabled={busy} onClick={()=>write(false)}>Save Draft</button><button style={button} disabled={busy||!attested||!signer.trim()||!v2ResponseComplete(phase,response)||!evidence.available||evidence.pending>0||evidence.busy} onClick={()=>write(true)}>Submit Signed Response</button></div>
  </div>}
  {state?.history.map(s=><article key={s.id} style={{borderTop:"1px solid #cbd5e1",marginTop:16,paddingTop:12}}>
   <ScarV2ResponseSnapshot submission={s}/><SupplierEvidence phase={s.phase} cycle={s.cycle}/>
  </article>)}
  {busy&&!state&&<p>Loading response…</p>}{message&&<p role="status">{message}</p>}
 </section>;
}
const input:React.CSSProperties={display:"block",width:"100%",boxSizing:"border-box",padding:8,border:"1px solid #cbd5e1",borderRadius:6,fontFamily:"inherit"};
const button:React.CSSProperties={background:"#2563eb",color:"white",border:0,borderRadius:6,padding:"9px 14px",fontWeight:600};
