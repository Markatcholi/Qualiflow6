"use client";
import {useId} from "react";
import {scarApprovalToday,scarApprovalSignatureIssues} from "../../../../lib/scarV2Signature";
type Props={actor:string;email:string;date:string;attested:boolean;disabled:boolean;meaning:string;
 setEmail:(value:string)=>void;setDate:(value:string)=>void;setAttested:(value:boolean)=>void};
export default function ScarV2Signature({actor,email,date,attested,disabled,meaning,setEmail,setDate,setAttested}:Props){
 const now=new Date(),today=scarApprovalToday(now);
 const issues=scarApprovalSignatureIssues(actor,email,date,attested,now);
 const id=useId(),emailInvalid=!!email.trim()&&!!issues.email,dateInvalid=!!date&&!!issues.date;
 return <fieldset style={{border:0,borderTop:"1px solid #e2e8f0",padding:"12px 0 0",margin:0,display:"grid",gap:8}} disabled={disabled}>
  <legend style={{fontWeight:600,padding:0}}>Electronic Signature</legend>
  <span>Signed in as {actor}</span>
  <label>Approver Email<input type="email" autoComplete="off" required value={email} aria-invalid={emailInvalid} aria-describedby={id+"-email"} style={emailInvalid?invalidField:field} onChange={e=>{setEmail(e.target.value);setAttested(false);}}/></label>
  <span id={id+"-email"} aria-live="polite" style={emailInvalid?error:hint}>{issues.email||""}</span>
  <label>Approval Date<input type="date" required min={today} max={today} value={date} aria-invalid={dateInvalid} aria-describedby={id+"-date"} style={dateInvalid?invalidField:field} onChange={e=>{setDate(e.target.value);setAttested(false);}}/></label>
  <span id={id+"-date"} aria-live="polite" style={dateInvalid?error:hint}>{issues.date||"The system records the actual signing time."}</span>
  <label style={{display:"flex",alignItems:"start",gap:8}}><input type="checkbox" checked={attested} aria-describedby={id+"-attestation"} onChange={e=>setAttested(e.target.checked)}/>{meaning}</label>
  <span id={id+"-attestation"} aria-live="polite" style={hint}>{issues.attestation||""}</span>
 </fieldset>;
}
const field:React.CSSProperties={display:"block",width:"100%",boxSizing:"border-box",border:"1px solid #cbd5e1",borderRadius:6,padding:8,fontFamily:"inherit"};
const invalidField:React.CSSProperties={...field,borderColor:"#b91c1c"};
const error:React.CSSProperties={fontSize:13,color:"#b91c1c",fontWeight:500};
const hint:React.CSSProperties={fontSize:13,color:"#475569"};
