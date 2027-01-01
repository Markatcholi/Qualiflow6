"use client";
import {useEffect,useState} from "react";
import {V2_SUPPLIER_CHECK_FIELDS,proposalComplete,currentAgreement,v2EffectivenessVisible,type V2EffectivenessState,type V2EffectivenessProposal} from "../../lib/scarV2Effectiveness";
import {ProposalSnapshot,AgreementSnapshot} from "../components/ScarV2EffectivenessSnapshot";
import SupplierEvidence,{type EvidenceStatus} from "./SupplierEvidence";
export default function SupplierV2Effectiveness({recipientEmail,stage,onRefresh}:{recipientEmail:string;stage:string;onRefresh:()=>Promise<void>}){
 const [state,setState]=useState<V2EffectivenessState|null>(null),[protocol,setProtocol]=useState<V2EffectivenessProposal>({}),[signer,setSigner]=useState(""),[attested,setAttested]=useState(false),[comments,setComments]=useState(""),[decision,setDecision]=useState<"accepted"|"returned">("accepted"),[busy,setBusy]=useState(true),[message,setMessage]=useState("");
 const [evidence,setEvidence]=useState<EvidenceStatus>({ready:0,pending:0,available:false,busy:true});
 async function load(){
  setBusy(true);try{const r=await fetch("/supplier-portal/v2-effectiveness",{cache:"no-store"}),b=await r.json();if(!r.ok)throw new Error(b.error||"Unable to load effectiveness plan.");setState(b.state);setProtocol(b.state.draft||{});setSigner("");setAttested(false);setComments("");setDecision("accepted");}
  catch(e:any){setState(null);setMessage(e?.message||"Unable to load effectiveness plan.");}finally{setBusy(false);}
 }
 useEffect(()=>{void load();},[stage]);
 const editable=state?.stage==="v2_effectiveness_proposal_pending",cycle=state?.proposal_cycle||0,agreement=currentAgreement(state);
 useEffect(()=>{setEvidence({ready:0,pending:0,available:false,busy:true});},[cycle,editable]);
 const signed=!!signer.trim()&&attested,canSubmit=!!state&&proposalComplete(protocol,state.implementation_due_date)&&signed&&evidence.available&&!evidence.busy&&evidence.pending===0;
 async function post(action:"save_proposal"|"submit_proposal"|"sign_agreement"){
  if(busy||!state)return;
  if(action==="submit_proposal"&&(!editable||!canSubmit))return;
  if(action==="save_proposal"&&!editable)return;
  if(action==="sign_agreement"&&(!agreement||!signed||decision==="returned"&&!comments.trim()))return;
  if(action!=="save_proposal"&&!window.confirm(action==="sign_agreement"?"Electronically sign your decision on this exact protocol version?":"Electronically sign and submit your proposal?"))return;
  setBusy(true);setMessage("");
  try{
   const body=action==="sign_agreement"?{action,agreementId:agreement!.id,version:agreement!.version,decision,comments,signerName:signer,attested}:{action,cycle,protocol,signerName:signer,attested};
   const r=await fetch("/supplier-portal/v2-effectiveness",{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify(body)}),b=await r.json();
   if(!r.ok)throw new Error(b.error||"Unable to save effectiveness response.");
   if(action==="save_proposal")setMessage("Draft saved.");else{await load();await onRefresh();setMessage("Signed response submitted.");}
  }catch(e:any){setMessage(e?.message||"Unable to save effectiveness response.");}finally{setBusy(false);}
 }
 function signature(label:string){return <div style={{display:"grid",gap:10}}><h3>Electronic Signature</h3><p>Signed in as {recipientEmail}.</p><label>Signer full name<input style={field} value={signer} disabled={busy} maxLength={200} onChange={e=>{setSigner(e.target.value);setAttested(false);}}/></label><label><input type="checkbox" disabled={busy} checked={attested} onChange={e=>setAttested(e.target.checked)}/> {label}</label></div>;}
 if(!v2EffectivenessVisible(stage)&&!state?.agreements.length&&!state?.proposals.length&&!message)return null;
 return <section style={card}>
  <header style={{display:"flex",alignItems:"center",justifyContent:"space-between",gap:12}}><h2>Effectiveness Verification Plan</h2><button disabled={busy} onClick={async()=>{if(editable&&!window.confirm("Refresh from saved draft? Unsaved changes will be lost."))return;await load();await onRefresh();}}>Refresh status</button></header>
  {state?.implementation_due_date&&<p><strong>Implementation Due By:</strong> {state.implementation_due_date}</p>}
  {state?.effectiveness_due_date&&<p><strong>Agreed Effectiveness Due By:</strong> {state.effectiveness_due_date}</p>}
  {state?.stage==="v2_effectiveness_proposal_review"&&<p>Awaiting SCAR owner review of the supplier proposal.</p>}
  {state?.stage==="v2_effectiveness_agreement_review"&&<p>Awaiting the owner's revised agreement.</p>}
  {editable&&state&&<div style={{display:"grid",gap:12}}>
   <p>Propose how you will demonstrate that the approved corrective action remains effective after implementation.</p>
   {V2_SUPPLIER_CHECK_FIELDS.map(([key,label])=><label key={key} style={{display:"grid",gap:6,fontWeight:600}}>{label}
    {key==="check_due_date"?<input type="date" min={state.implementation_due_date||undefined} style={field} disabled={busy} value={protocol[key]||""} onChange={e=>{setProtocol(p=>({...p,[key]:e.target.value}));setAttested(false);}}/>:<textarea rows={4} style={field} disabled={busy} maxLength={6000} value={protocol[key]||""} onChange={e=>{setProtocol(p=>({...p,[key]:e.target.value}));setAttested(false);}}/>}
   </label>)}
   <SupplierEvidence phase="effectiveness_proposal" cycle={cycle} editable disabled={busy} onStatus={setEvidence}/>
   {signature("I confirm and electronically submit this proposed effectiveness verification plan.")}
   <div style={{display:"flex",gap:8}}><button disabled={busy} onClick={()=>post("save_proposal")}>Save Draft</button><button style={button} disabled={busy||!canSubmit} onClick={()=>post("submit_proposal")}>Submit Signed Proposal</button></div>
  </div>}
  {state?.agreements.map(a=><article key={a.id} style={history}><AgreementSnapshot agreement={a}/>
   {agreement?.id===a.id&&<div style={{display:"grid",gap:12,borderTop:"1px solid #cbd5e1",paddingTop:12}}>
    <h4>Review and Sign This Exact Version</h4>
    <label>Decision<select value={decision} style={field} disabled={busy} onChange={e=>{setDecision(e.target.value==="returned"?"returned":"accepted");setAttested(false);}}><option value="accepted">Accept effectiveness agreement</option><option value="returned">Return to SCAR owner for revision</option></select></label>
    <label>Comments{decision==="returned"?" (required)":""}<textarea disabled={busy} style={field} value={comments} maxLength={6000} rows={4} onChange={e=>{setComments(e.target.value);setAttested(false);}}/></label>
    {signature(decision==="accepted"?"I accept the exact owner-signed protocol above, including the agreed criteria and Due By date.":"I electronically return this protocol with the comments above.")}
    <button style={{...button,justifySelf:"start"}} disabled={busy||!signed||decision==="returned"&&!comments.trim()} onClick={()=>post("sign_agreement")}>Sign {decision==="accepted"?"Agreement":"Return"}</button>
   </div>}
  </article>)}
  {state?.proposals.map(p=><article key={p.id} style={history}><ProposalSnapshot proposal={p}/><SupplierEvidence phase="effectiveness_proposal" cycle={p.cycle}/></article>)}
  {busy&&!state&&<p>Loading effectiveness plan…</p>}{message&&<p role="status">{message}</p>}
 </section>;
}
const field:React.CSSProperties={display:"block",width:"100%",boxSizing:"border-box",border:"1px solid #cbd5e1",borderRadius:6,padding:8,fontFamily:"inherit"};
const card:React.CSSProperties={border:"1px solid #cbd5e1",borderRadius:10,padding:20,marginTop:20};
const history:React.CSSProperties={borderTop:"1px solid #cbd5e1",paddingTop:12,marginTop:16};
const button:React.CSSProperties={background:"#2563eb",color:"white",border:0,borderRadius:6,padding:"9px 14px",fontWeight:600};
