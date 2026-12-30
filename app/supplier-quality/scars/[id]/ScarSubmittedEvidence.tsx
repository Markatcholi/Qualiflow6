"use client";
import {useEffect,useState} from "react";
import {supabase} from "../../../../lib/supabaseClient";
import type {ScarEvidence} from "../../../../lib/scarEvidence";
export default function ScarSubmittedEvidence({tenantId,scarId,submissionId}:{tenantId:string;scarId:string;submissionId:string}){
 const [files,setFiles]=useState<ScarEvidence[]|null>(null),[message,setMessage]=useState(""),[downloading,setDownloading]=useState(false);
 useEffect(()=>{
  let cancelled=false;setFiles(null);setMessage("");
  void (async()=>{
    try{
      const {data,error}=await supabase.rpc("qualisphere_scar_submission_evidence",{p_tenant_id:tenantId,p_scar_id:scarId,p_submission_id:submissionId});
      if(error)throw error;if(!cancelled)setFiles(data||[]);
    }catch{if(!cancelled)setMessage("Unable to load submitted evidence.");}
  })();
  return ()=>{cancelled=true;};
 },[tenantId,scarId,submissionId]);
 async function download(file:ScarEvidence){
  if(downloading)return;setDownloading(true);setMessage("");
  try{
   const {data}=await supabase.auth.getSession();const token=data.session?.access_token;
   if(!token)throw new Error("Sign in again.");
   const query=new URLSearchParams({tenantId,scarId,id:file.id});
   const r=await fetch("/api/scar/evidence?"+query.toString(),{headers:{Authorization:"Bearer "+token},cache:"no-store"});
   if(!r.ok)throw new Error("Evidence unavailable or integrity verification failed.");
   const url=URL.createObjectURL(await r.blob()),a=document.createElement("a");a.href=url;a.download=file.name;document.body.appendChild(a);a.click();a.remove();
   setTimeout(()=>URL.revokeObjectURL(url),1000);
  }catch(e:any){setMessage(e?.message||"Download failed.");}finally{setDownloading(false);}
 }
 return <div style={{padding:12,border:"1px solid #e2e8f0",borderRadius:8,marginTop:12}}>
  <strong>Submitted Evidence</strong>
  {files===null&&!message&&<p>Loading evidence…</p>}
  {files?.length===0&&<p style={{marginBottom:0}}>No attachments.</p>}
  {files?.map(file=><div key={file.id} style={{display:"flex",alignItems:"center",justifyContent:"space-between",gap:8,flexWrap:"wrap",marginTop:8}}>
   <button disabled={downloading} onClick={()=>download(file)} style={{color:"#2563eb",border:0,background:"none",cursor:"pointer",textDecoration:"underline",padding:0}}>{file.name}</button>
   <span style={{fontSize:12,color:"#64748b"}}>{Math.ceil(file.byte_size/1024)} KB</span>
  </div>)}
  {message&&<p role="status">{message}</p>}
 </div>;
}
