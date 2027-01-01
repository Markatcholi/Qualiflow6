import {V2_DELIVERY_FIELDS,deliveryPhaseLabel,type V2DeliverySubmission,type V2DeliveryState} from "../../lib/scarV2Delivery";
export function DeliveryContext({state:s}:{state:V2DeliveryState}){
 return <div>
  {s.agreement_version&&<p><strong>Agreed effectiveness protocol:</strong> Version {s.agreement_version}</p>}
  {s.approved_corrective_actions&&<p style={value}><strong>Approved corrective actions:</strong> {s.approved_corrective_actions}</p>}
  {s.implementation_completed_on&&<p><strong>Accepted implementation completed on:</strong> {s.implementation_completed_on}</p>}
  {s.supplier_protocol&&<div style={{border:"1px solid #e2e8f0",borderRadius:6,padding:12}}>
   <h4>Agreed Supplier Effectiveness Check</h4>
   <p style={value}><strong>Method:</strong> {s.supplier_protocol.supplier_method}</p>
   <p style={value}><strong>Measurable criteria:</strong> {s.supplier_protocol.supplier_criteria}</p>
   <p style={value}><strong>Monitoring scope:</strong> {s.supplier_protocol.supplier_scope}</p>
   <p style={value}><strong>Evidence required:</strong> {s.supplier_protocol.supplier_evidence}</p>
   <p><strong>Check Due By:</strong> {s.supplier_protocol.check_due_date}</p>
  </div>}
  {s.current_review_feedback&&<p style={value}><strong>Current supplier feedback:</strong> {s.current_review_feedback}</p>}
 </div>;
}
export function DeliverySnapshot({submission:s,internal=false}:{submission:V2DeliverySubmission;internal?:boolean}){
 return <div>
  <h4>{deliveryPhaseLabel(s.phase)} · Response {s.cycle}</h4>
  <p><strong>Due By:</strong> {s.due_date}</p>
  {V2_DELIVERY_FIELDS[s.phase].map(([key,label])=><div key={key}><strong>{label}</strong><p style={value}>{key==="outcome"?(s.response[key]==="effective"?"Effective":"Ineffective"):s.response[key]||"—"}</p></div>)}
  <p><strong>Signed by:</strong> {s.signer_name} ({s.signed_by}) · {new Date(s.submitted_at).toLocaleString()}</p><p>{s.signature_meaning}</p>
  {s.decision&&<><p><strong>Implementation review:</strong> {s.decision==="accepted"?"Accepted":"Returned for revision"}{s.reviewed_at?" · "+new Date(s.reviewed_at).toLocaleString():""}</p>
   {s.return_to&&<p><strong>Return to:</strong> {s.return_to==="investigation"?"Investigation and corrective action proposal":s.next_stage==="v2_effectiveness_proposal_pending"?"Effectiveness proposal and renewed agreement":"Implementation"}</p>}
   {s.next_due_date&&<p><strong>Next Due By:</strong> {s.next_due_date}</p>}
   {s.supplier_feedback&&<p style={value}><strong>Supplier feedback:</strong> {s.supplier_feedback}</p>}</>}
  {internal&&s.reviewed_by&&<p><strong>Reviewed by:</strong> {s.reviewed_by} — {s.review_signature_meaning}</p>}
  {internal&&s.internal_notes&&<p style={value}><strong>Confidential internal review notes:</strong> {s.internal_notes}</p>}
 </div>;
}
const value:React.CSSProperties={whiteSpace:"pre-wrap",overflowWrap:"anywhere"};
