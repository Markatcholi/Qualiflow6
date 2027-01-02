import { V2_PHASE_FIELDS,v2PhaseLabel,v2Disputed,type V2Submission } from "../../lib/scarV2Response";
export default function ScarV2ResponseSnapshot({submission:s}:{submission:V2Submission}){
 return <div>
  <h4>{v2PhaseLabel(s.phase)} · Response {s.cycle}</h4>
  <p><strong>Due By:</strong> {s.due_date}</p>
  {V2_PHASE_FIELDS[s.phase].filter(([field])=>field!=="dispute_rationale"||v2Disputed(s.response)).filter(([field])=>!["supplier_decision","supplier_owner_name","supplier_owner_email"].includes(field)||field in s.response).map(([field,label])=><div key={field}><strong>{label}</strong><p style={{whiteSpace:"pre-wrap",overflowWrap:"anywhere"}}>{field==="supplier_decision"?s.response[field]==="disputed"?"Rejected / Disputed":s.response[field]==="accepted"?"Accepted":"—":s.response[field]||"—"}</p></div>)}
  <p><strong>Signed by:</strong> {s.signer_name} ({s.signed_by})</p><p><strong>Submitted:</strong> {new Date(s.submitted_at).toLocaleString()}</p>
  <p><strong>Signature:</strong> {s.signature_meaning}</p>
  {s.decision&&<><p><strong>Decision:</strong> {s.decision==="accepted"?"Accepted":s.decision==="withdrawn"?"SCAR withdrawn — dispute accepted":v2Disputed(s.response)?"SCAR upheld — response returned":"Returned for revision"}{s.reviewed_at?" — "+new Date(s.reviewed_at).toLocaleString():""}</p>
    {s.next_due_date&&<p><strong>Next Due By:</strong> {s.next_due_date}</p>}
    {s.supplier_feedback&&<p style={{whiteSpace:"pre-wrap",overflowWrap:"anywhere"}}><strong>Supplier feedback:</strong> {s.supplier_feedback}</p>}</>}
 </div>;
}
