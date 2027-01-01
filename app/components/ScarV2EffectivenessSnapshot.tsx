import {V2_SUPPLIER_CHECK_FIELDS,V2_CUSTOMER_CHECK_FIELDS,type V2Agreement,type V2EffectivenessProposal,type V2EffectivenessProtocol,type V2ProposalSnapshot} from "../../lib/scarV2Effectiveness";
export function ProtocolFields({protocol,customer=false}:{protocol:V2EffectivenessProposal|V2EffectivenessProtocol;customer?:boolean}){
 return <div>
  <h4>Supplier Process Verification</h4>
  {V2_SUPPLIER_CHECK_FIELDS.map(([key,label])=><div key={key}><strong>{label}</strong><p style={value}>{String(protocol[key]||"—")}</p></div>)}
  {customer&&<><h4>Customer Verification</h4>
   {protocol.customer_required===true?V2_CUSTOMER_CHECK_FIELDS.map(([key,label])=><div key={key}><strong>{label}</strong><p style={value}>{String(protocol[key]||"—")}</p></div>):<p style={value}><strong>Not applicable:</strong> {String(protocol.customer_na_reason||"—")}</p>}
  </>}
 </div>;
}
export function ProposalSnapshot({proposal:p}:{proposal:V2ProposalSnapshot}){
 return <div><h3>Supplier Effectiveness Proposal · Cycle {p.cycle}</h3><ProtocolFields protocol={p.protocol}/>
  <p><strong>Signed by:</strong> {p.signer_name} ({p.signed_by}) · {new Date(p.submitted_at).toLocaleString()}</p><p>{p.signature_meaning}</p></div>;
}
export function AgreementSnapshot({agreement:a,internal=false}:{agreement:V2Agreement;internal?:boolean}){
 return <div><h3>Effectiveness Agreement · Version {a.version}</h3>
  <p><strong>Implementation Due By:</strong> {a.implementation_due_date_snapshot}</p><ProtocolFields protocol={a.protocol} customer/>
  {a.owner_summary&&<p style={value}><strong>Owner comments:</strong> {a.owner_summary}</p>}
  <p><strong>Owner signature:</strong> {a.owner_signed_by} · {new Date(a.owner_signed_at).toLocaleString()}</p><p>{a.owner_signature_meaning}</p>
  <p><strong>Supplier decision:</strong> {a.decision==="accepted"?"Accepted":a.decision==="returned"?"Returned for revision":"Awaiting signed agreement"}{a.supplier_signed_at?" · "+new Date(a.supplier_signed_at).toLocaleString():""}</p>
  {a.supplier_signer_name&&<p><strong>Supplier signature:</strong> {a.supplier_signer_name} ({a.supplier_signed_by}) — {a.supplier_signature_meaning}</p>}
  {a.supplier_comments&&<p style={value}><strong>Supplier comments:</strong> {a.supplier_comments}</p>}
  {internal&&a.internal_notes&&<p style={value}><strong>Confidential internal notes:</strong> {a.internal_notes}</p>}
 </div>;
}
const value:React.CSSProperties={whiteSpace:"pre-wrap",overflowWrap:"anywhere"};
