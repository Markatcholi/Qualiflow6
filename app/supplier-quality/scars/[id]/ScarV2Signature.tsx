"use client";
import {scarApprovalToday} from "../../../../lib/scarV2Signature";
type Props={actor:string;email:string;date:string;attested:boolean;disabled:boolean;meaning:string;
 setEmail:(value:string)=>void;setDate:(value:string)=>void;setAttested:(value:boolean)=>void};
export default function ScarV2Signature({actor,email,date,attested,disabled,meaning,setEmail,setDate,setAttested}:Props){
 const today=scarApprovalToday();
 return <fieldset style={{border:0,borderTop:"1px solid #e2e8f0",padding:"12px 0 0",margin:0,display:"grid",gap:8}} disabled={disabled}>
  <legend style={{fontWeight:600,padding:0}}>Electronic Signature</legend>
  <span>Signed in as {actor}</span>
  <label>Approver Email<input type="email" autoComplete="off" required value={email} style={field} onChange={e=>{setEmail(e.target.value);setAttested(false);}}/></label>
  <label>Approval Date<input type="date" required min={today} max={today} value={date} style={field} onChange={e=>{setDate(e.target.value);setAttested(false);}}/></label>
  <span style={{fontSize:13,color:"#475569"}}>Select today's date. The system records the actual signing time.</span>
  <label style={{display:"flex",alignItems:"start",gap:8}}><input type="checkbox" checked={attested} onChange={e=>setAttested(e.target.checked)}/>{meaning}</label>
 </fieldset>;
}
const field:React.CSSProperties={display:"block",width:"100%",boxSizing:"border-box",border:"1px solid #cbd5e1",borderRadius:6,padding:8,fontFamily:"inherit"};
