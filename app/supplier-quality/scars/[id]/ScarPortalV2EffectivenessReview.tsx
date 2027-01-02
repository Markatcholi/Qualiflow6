"use client";
import {dispatchScarUpdate} from "../../../../lib/scarNotificationClient";
import {useEffect,useState} from "react";
import {supabase} from "../../../../lib/supabaseClient";
import {V2_SUPPLIER_CHECK_FIELDS,V2_CUSTOMER_CHECK_FIELDS,normalizeV2EffectivenessProtocol,previousReturnedAgreement,v2EffectivenessVisible,type V2EffectivenessState} from "../../../../lib/scarV2Effectiveness";
import {AgreementSnapshot,ProposalSnapshot} from "../../../components/ScarV2EffectivenessSnapshot";
import ScarSubmittedEvidence from "./ScarSubmittedEvidence";
import ScarV2Signature from "./ScarV2Signature";
import {scarApprovalSignatureValid,scarApprovalTimezone} from "../../../../lib/scarV2Signature";
export default function ScarPortalV2EffectivenessReview({tenantId,scarId,actor,stage,canReview,onRefresh}:{tenantId:string;scarId:string;actor:string;stage:string;canReview:boolean;onRefresh:()=>Promise<void>}){
 const [state,setState]=useState<V2EffectivenessState|null>(null),[protocol,setProtocol]=useState<Record<string,string|boolean>>({}),[summary,setSummary]=useState(""),[notes,setNotes]=useState(""),[signature,setSignature]=useState(""),[signatureDate,setSignatureDate]=useState(""),[attested,setAttested]=useState(false),[busy,setBusy]=useState(true),[message,setMessage]=useState("");
 async function load(){
  setBusy(true);
  try{const {data,error}=await supabase.rpc("qualisphere_scar_v2_effectiveness_internal_state",{p_tenant_id:tenantId,p_scar_id:scarId});if(error||!data)throw new Error("Unable to load effectiveness plan.");
   const next=data as V2EffectivenessState,prior=previousReturnedAgreement(next),proposal=next.proposals.find(p=>p.cycle===next.proposal_cycle);
   setState(next);setProtocol(prior?{...prior.protocol}:proposal?{...proposal.protocol}:{});setSummary("");setNotes("");setAttested(false);setSignature("");setSignatureDate("");
  }catch(e:any){setState(null);setMessage(e?.message||"Unable to load effectiveness plan.");}finally{setBusy(false);}
 }
 useEffect(()=>{void load();},[tenantId,scarId,stage]);
 const prior=previousReturnedAgreement(state),proposal=state?.proposals.find(p=>p.cycle===state.proposal_cycle);
 const editable=!!state&&!!proposal&&canReview&&(state.stage==="v2_effectiveness_proposal_review"||state.stage==="v2_effectiveness_agreement_review"&&!!prior);
 const cleaned=state?normalizeV2EffectivenessProtocol(protocol,state.implementation_due_date):null;
 function edit(key:string,value:string|boolean){setProtocol(p=>({...p,[key]:value}));setAttested(false);}
 async function sign(){
  if(!editable||!state||!proposal||!cleaned||!scarApprovalSignatureValid(actor,signature,signatureDate,attested)||busy||prior&&!summary.trim())return;
  if(!window.confirm("Electronically sign this protocol version and submit it to the supplier for agreement? Implementation remains blocked until they accept."))return;
  setBusy(true);setMessage("");
  try{
   const {error}=await supabase.rpc("qualisphere_scar_sign_v2_effectiveness_agreement",{p_tenant_id:tenantId,p_scar_id:scarId,p_proposal_id:proposal.id,p_version:state.agreement_version,p_previous_agreement_id:prior?.id||null,p_protocol:cleaned,p_owner_summary:summary.trim()||null,p_internal_notes:notes.trim()||null,p_signature_email:signature.trim(),p_signature_date:signatureDate,p_signature_timezone:scarApprovalTimezone(),p_attested:attested});
   if(error)throw error;await dispatchScarUpdate(tenantId,scarId);await load();await onRefresh();
  }catch(e:any){setMessage(e?.message||"Unable to sign effectiveness protocol. Refresh the SCAR.");}finally{setBusy(false);}
 }
 const renderFields=(fields:ReadonlyArray<readonly [string,string]>)=>fields.map(([key,label])=><label key={key} style={{display:"grid",gap:6,fontWeight:600}}>{label}
  {key==="check_due_date"?<input type="date" min={state?.implementation_due_date||undefined} style={field} value={String(protocol[key]||"")} disabled={busy} onChange={e=>edit(key,e.target.value)}/>:<textarea rows={4} style={field} disabled={busy} maxLength={6000} value={String(protocol[key]||"")} onChange={e=>edit(key,e.target.value)}/>}
 </label>);
 if(!v2EffectivenessVisible(stage)&&!state?.agreements.length&&!state?.proposals.length&&!message)return null;
 return <div style={{borderTop:"1px solid #d1d5db",marginTop:20,paddingTop:16}}>
  <header style={{display:"flex",alignItems:"center",justifyContent:"space-between",gap:12}}><h3>Effectiveness Verification Plan</h3><button disabled={busy} onClick={async()=>{if(editable&&!window.confirm("Refresh plan? Unsaved edits will be lost."))return;await load();await onRefresh();}}>Refresh</button></header>
  {state?.implementation_due_date&&<p><strong>Implementation Due By:</strong> {state.implementation_due_date}</p>}
  {state?.effectiveness_due_date&&<p><strong>Agreed Effectiveness Due By:</strong> {state.effectiveness_due_date}</p>}
  {state?.stage==="v2_effectiveness_proposal_pending"&&<p>Awaiting supplier effectiveness-check proposal.</p>}
  {state?.stage==="v2_effectiveness_agreement_pending"&&<p>Awaiting supplier agreement to the owner-signed protocol. Implementation remains blocked.</p>}
  {state?.proposals.map(p=><article key={p.id} style={history}><ProposalSnapshot proposal={p}/><ScarSubmittedEvidence tenantId={tenantId} scarId={scarId} submissionId={p.id}/></article>)}
  {state?.agreements.map(a=><article key={a.id} style={history}><AgreementSnapshot agreement={a} internal/></article>)}
  {editable&&state&&<div style={{display:"grid",gap:12,...history}}>
   <h3>{prior?"Revise Returned Agreement":"Review Supplier Proposal and Establish Agreement"} · Version {state.agreement_version}</h3>
   {prior?.supplier_comments&&<p style={{whiteSpace:"pre-wrap"}}><strong>Supplier requested revisions:</strong> {prior.supplier_comments}</p>}
   <p>Confirm or revise the supplier-side terms, and add customer-side verification when applicable. The selected check date must be on or after the implementation deadline.</p>
   {renderFields(V2_SUPPLIER_CHECK_FIELDS)}
   <label>Customer-side verification<select style={field} disabled={busy} value={typeof protocol.customer_required==="boolean"?String(protocol.customer_required):""} onChange={e=>{if(e.target.value===""){setProtocol(p=>{const q={...p};delete q.customer_required;return q;});setAttested(false);}else edit("customer_required",e.target.value==="true");}}><option value="">Select applicability</option><option value="true">Applicable — define customer verification</option><option value="false">Not applicable — document rationale</option></select></label>
   {protocol.customer_required===true&&renderFields(V2_CUSTOMER_CHECK_FIELDS)}
   {protocol.customer_required===false&&<label>Customer-side verification not applicable — rationale<textarea rows={3} style={field} disabled={busy} maxLength={6000} value={String(protocol.customer_na_reason||"")} onChange={e=>edit("customer_na_reason",e.target.value)}/></label>}
   <label>Comments to Supplier{prior?" (required for revision)":""}<textarea style={field} rows={3} disabled={busy} maxLength={6000} value={summary} onChange={e=>{setSummary(e.target.value);setAttested(false);}}/></label>
   <label>Confidential Internal Notes<textarea style={field} rows={3} disabled={busy} maxLength={6000} value={notes} onChange={e=>{setNotes(e.target.value);setAttested(false);}}/></label>
   <ScarV2Signature actor={actor} email={signature} date={signatureDate} attested={attested} setEmail={setSignature} setDate={setSignatureDate} setAttested={setAttested} disabled={busy} meaning="I electronically approve this effectiveness protocol version and submit it for supplier agreement."/>
   <button disabled={busy||!scarApprovalSignatureValid(actor,signature,signatureDate,attested)||!cleaned||!!prior&&!summary.trim()} style={{justifySelf:"start"}} onClick={sign}>Sign &amp; Request Supplier Agreement</button>
  </div>}
  {busy&&!state&&<p>Loading effectiveness plan…</p>}{message&&<p role="status">{message}</p>}
 </div>;
}
const field:React.CSSProperties={display:"block",width:"100%",boxSizing:"border-box",border:"1px solid #cbd5e1",borderRadius:6,padding:8,fontFamily:"inherit"};
const history:React.CSSProperties={border:"1px solid #e2e8f0",borderRadius:8,padding:16,marginTop:12};
