"use client";
import {useEffect,useState} from "react";
import {V2_DELIVERY_FIELDS,activeDeliveryPhase,deliveryEditable,deliveryCycle,deliveryDue,deliveryPhaseLabel,earliestDeliveryDate,deliveryComplete,deliveryDateKey,type V2DeliveryResponse,type V2DeliveryState} from "../../lib/scarV2Delivery";
import {DeliveryContext,DeliverySnapshot} from "../components/ScarV2DeliverySnapshot";
import SupplierEvidence,{type EvidenceStatus} from "./SupplierEvidence";
export default function SupplierV2Delivery({recipientEmail,stage,onRefresh}:{recipientEmail:string;stage:string;onRefresh:()=>Promise<void>}){
 const [state,setState]=useState<V2DeliveryState|null>(null),[response,setResponse]=useState<V2DeliveryResponse>({}),[signer,setSigner]=useState(""),[attested,setAttested]=useState(false),[busy,setBusy]=useState(true),[message,setMessage]=useState("");
 const [evidence,setEvidence]=useState<EvidenceStatus>({ready:0,pending:0,available:false,busy:true});
 async function load(){
  setBusy(true);
  try{const r=await fetch("/supplier-portal/v2-delivery",{cache:"no-store"}),b=await r.json();if(!r.ok)throw new Error(b.error||"Unable to load response.");setState(b.state);setResponse(b.state.draft||{});setSigner("");setAttested(false);}
  catch(e:any){setState(null);setMessage(e?.message||"Unable to load response.");}finally{setBusy(false);}
 }
 useEffect(()=>{void load();},[stage]);
 const phase=state?activeDeliveryPhase(state.stage):null,cycle=state&&phase?deliveryCycle(state,phase):0,editable=!!state&&!!phase&&deliveryEditable(state.stage,phase);
 const earliest=state&&phase?earliestDeliveryDate(state,phase):null;
 useEffect(()=>{setEvidence({ready:0,pending:0,available:false,busy:true});},[phase,cycle]);
 const canSubmit=!!phase&&deliveryComplete(phase,response,earliest)&&!!signer.trim()&&attested&&evidence.available&&!evidence.busy&&evidence.ready>0&&evidence.pending===0;
 async function write(submit:boolean){
  if(!editable||!phase||busy||submit&&!canSubmit)return;
  if(submit&&!window.confirm("Electronically sign and submit this response and attached evidence? It will become read-only."))return;
  setBusy(true);setMessage("");
  try{
   const r=await fetch("/supplier-portal/v2-delivery",{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify({phase,cycle,response,action:submit?"submit":"save",signerName:signer,attested})}),b=await r.json();
   if(!r.ok)throw new Error(b.error||"Unable to save response.");
   if(submit){await load();await onRefresh();setMessage("Signed evidence submission sent for review.");}else setMessage("Draft saved.");
  }catch(e:any){setMessage(e?.message||"Unable to save response.");}finally{setBusy(false);}
 }
 if(!activeDeliveryPhase(stage)&&!state?.history.length&&!state?.current_review_feedback&&!message)return null;
 const title=phase?deliveryPhaseLabel(phase):"Implementation and Effectiveness History";
 return <section style={card}>
  <header style={{display:"flex",justifyContent:"space-between",alignItems:"center",gap:12}}><h2>{title}</h2><button disabled={busy} onClick={async()=>{if(editable&&!window.confirm("Refresh from saved draft? Unsaved changes will be lost."))return;await load();await onRefresh();}}>Refresh status</button></header>
  {state&&phase&&<p><strong>Due By:</strong> {deliveryDue(state,phase)||"—"}</p>}
  {state?.stage==="v2_implementation_review"&&<p>Awaiting owner review of signed implementation evidence.</p>}
  {state?.stage==="v2_customer_effectiveness_pending"&&<p>Awaiting customer effectiveness verification.</p>}
  {state&&(phase||state.current_review_feedback)&&<DeliveryContext state={state}/>}
  {editable&&state&&phase&&<div style={{display:"grid",gap:12}}>
   {V2_DELIVERY_FIELDS[phase].map(([key,label])=><label key={key} style={{display:"grid",gap:6,fontWeight:600}}>{label}
    {key===deliveryDateKey(phase)?<input type="date" min={earliest||undefined} style={field} disabled={busy} value={response[key]||""} onChange={e=>{setResponse(p=>({...p,[key]:e.target.value}));setAttested(false);}}/>:
     key==="outcome"?<select style={field} disabled={busy} value={response[key]||""} onChange={e=>{setResponse(p=>({...p,[key]:e.target.value}));setAttested(false);}}><option value="">Select outcome</option><option value="effective">Effective — agreed criteria met</option><option value="ineffective">Ineffective — criteria not met</option></select>:
     <textarea rows={4} style={field} maxLength={6000} disabled={busy} value={response[key]||""} onChange={e=>{setResponse(p=>({...p,[key]:e.target.value}));setAttested(false);}}/>}
   </label>)}
   <SupplierEvidence key={phase+":"+cycle} phase={phase} cycle={cycle} editable required disabled={busy} onStatus={setEvidence}/>
   <h3>Electronic Signature</h3><p>Signed in as {recipientEmail}. Submitted results and evidence cannot be edited.</p>
   <label>Signer full name<input style={field} value={signer} maxLength={200} disabled={busy} onChange={e=>{setSigner(e.target.value);setAttested(false);}}/></label>
   <label><input type="checkbox" checked={attested} disabled={busy} onChange={e=>setAttested(e.target.checked)}/> I confirm the accuracy of the completed work and attached evidence and electronically submit it for review.</label>
   <div style={{display:"flex",gap:8}}><button disabled={busy} onClick={()=>write(false)}>Save Draft</button><button style={button} disabled={busy||!canSubmit} onClick={()=>write(true)}>Submit Signed Evidence</button></div>
  </div>}
  {state?.history.map(s=><article key={s.id} style={history}><DeliverySnapshot submission={s}/><SupplierEvidence phase={s.phase} cycle={s.cycle}/></article>)}
  {busy&&!state&&<p>Loading response…</p>}{message&&<p role="status">{message}</p>}
 </section>;
}
const field:React.CSSProperties={display:"block",width:"100%",boxSizing:"border-box",border:"1px solid #cbd5e1",borderRadius:6,padding:8,fontFamily:"inherit"};
const card:React.CSSProperties={border:"1px solid #cbd5e1",borderRadius:10,padding:20,marginTop:20};
const history:React.CSSProperties={borderTop:"1px solid #cbd5e1",paddingTop:12,marginTop:16};
const button:React.CSSProperties={background:"#2563eb",color:"white",border:0,borderRadius:6,padding:"9px 14px",fontWeight:600};
