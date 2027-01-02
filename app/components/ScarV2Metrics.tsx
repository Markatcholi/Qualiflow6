"use client";
import {SCAR_METRIC_LABELS,type ScarV2Metrics} from "../../lib/scarWorkflowPresentation";
export default function ScarV2MetricsPanel({metrics}:{metrics:ScarV2Metrics|null}){
 if(!metrics||metrics.case_count===0)return null;
 return <section style={{border:"1px solid #d1d5db",borderRadius:10,padding:16,marginBottom:20,background:"white"}}>
  <h2 style={{marginTop:0}}>SCAR Response Performance</h2>
  <div style={{display:"flex",gap:12,flexWrap:"wrap",marginBottom:16}}>
   <Metric label="Supplier actions pending" value={metrics.supplier_pending_count}/>
   <Metric label="Supplier actions overdue" value={metrics.supplier_overdue_count} warning={metrics.supplier_overdue_count>0}/>
   <Metric label="Internal actions overdue" value={metrics.internal_overdue_count} warning={metrics.internal_overdue_count>0}/>
   <Metric label="Closed SCARs" value={metrics.closed_count}/>
   {metrics.withdrawn_count!==undefined&&<Metric label="Withdrawn SCARs" value={metrics.withdrawn_count}/>}
   <Metric label="Average days to close" value={metrics.average_closure_days??"—"}/>
  </div>
  <div style={{overflowX:"auto"}}><table style={{width:"100%",borderCollapse:"collapse",textAlign:"left"}}>
   <thead><tr>{["Phase","Signed cycles","On time","Late","Currently pending","Currently overdue"].map(label=><th key={label} style={cell}>{label}</th>)}</tr></thead>
   <tbody>{metrics.phases.map(p=><tr key={p.phase}><td style={cell}>{SCAR_METRIC_LABELS[p.phase]}</td><td style={cell}>{p.signed_count}</td><td style={cell}>{p.on_time_count}</td><td style={cell}>{p.late_count}</td><td style={cell}>{p.pending_count}</td><td style={{...cell,color:p.overdue_count?"#b91c1c":undefined,fontWeight:p.overdue_count?700:400}}>{p.overdue_count}</td></tr>)}</tbody>
  </table></div>
  <p style={{fontSize:13,color:"#475569",marginBottom:0}}>Enhanced workflow only. Signed response cycles are measured against their own Due By date, including historical returns. Pending and overdue counts refer to the current action; proposal and agreement steps have no default due date. Closure duration excludes withdrawn SCARs and is measured from issuance.</p>
 </section>;
}
function Metric({label,value,warning}:{label:string;value:number|string;warning?:boolean}){
 return <div style={{flex:"1 1 135px",border:"1px solid #e2e8f0",borderRadius:8,padding:12}}><div style={{color:"#475569",fontSize:13}}>{label}</div><strong style={{display:"block",fontSize:24,color:warning?"#b91c1c":"#1e293b"}}>{value}</strong></div>;
}
const cell:React.CSSProperties={borderBottom:"1px solid #e2e8f0",padding:"8px 10px",whiteSpace:"nowrap"};
