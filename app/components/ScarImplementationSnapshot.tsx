import { SCAR_IMPLEMENTATION_FIELDS, type ScarImplementationSubmission } from "../../lib/scarImplementation";

export default function ScarImplementationSnapshot({submission}:{submission:ScarImplementationSubmission}) {
  return <div style={{display:"grid",gap:10}}>
    <div style={{display:"flex",flexWrap:"wrap",alignItems:"center",justifyContent:"space-between",gap:8}}>
      <strong>Implementation submission {submission.cycle}</strong>
      <span style={{padding:"4px 9px",borderRadius:6,background:submission.decision==="accepted"?"#dcfce7":submission.decision==="returned"?"#fef3c7":"#e0f2fe"}}>
        {submission.decision==="accepted"?"Accepted":submission.decision==="returned"?"Returned for revision":"Awaiting review"}
      </span>
    </div>
    {SCAR_IMPLEMENTATION_FIELDS.map(({key,label})=><div key={key}>
      <strong>{label}</strong>
      <p style={{whiteSpace:"pre-wrap",overflowWrap:"anywhere",margin:"4px 0",color:"#334155"}}>{submission.response[key]||"—"}</p>
    </div>)}
    <div style={{borderTop:"1px solid #e2e8f0",paddingTop:10,fontSize:14,color:"#475569"}}>
      <div><strong>Electronically submitted by:</strong> {submission.signer_name ? submission.signer_name + " (" + submission.signed_by + ")" : submission.signed_by}</div>
      <div><strong>Signature meaning:</strong> {submission.signature_meaning}</div>
      <div><strong>Submitted:</strong> {new Date(submission.submitted_at).toLocaleString()}</div>
      {submission.reviewed_at&&<div><strong>Reviewed:</strong> {new Date(submission.reviewed_at).toLocaleString()}</div>}
    </div>
    {submission.supplier_feedback&&<div style={{background:"#f8fafc",padding:12,borderRadius:6}}>
      <strong>Feedback to supplier</strong><p style={{whiteSpace:"pre-wrap",overflowWrap:"anywhere",marginBottom:0}}>{submission.supplier_feedback}</p>
    </div>}
  </div>;
}
