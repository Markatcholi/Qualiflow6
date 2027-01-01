"use client";
import {useEffect,useRef,useState} from "react";
import {supabase} from "../../../../lib/supabaseClient";
import {SCAR_EVIDENCE_ACCEPT,SCAR_EVIDENCE_LIMIT,SCAR_EVIDENCE_MAX_FILES,type ScarEvidence} from "../../../../lib/scarEvidence";
export type VerificationEvidenceStatus={ready:number;pending:number;available:boolean;busy:boolean};
export default function ScarVerificationEvidence({tenantId,scarId,cycle,editable=false,required=false,disabled=false,onStatus}:{
 tenantId:string;scarId:string;cycle:number;editable?:boolean;required?:boolean;disabled?:boolean;onStatus?:(value:VerificationEvidenceStatus)=>void
}){
 const [files,setFiles]=useState<ScarEvidence[]>([]),[available,setAvailable]=useState(false),[busy,setBusy]=useState(true),[message,setMessage]=useState("");
 const input=useRef<HTMLInputElement>(null);
 const ready=files.filter(f=>f.state==="ready").length,pending=files.filter(f=>f.state==="pending").length;
 useEffect(()=>{onStatus?.({ready,pending,available,busy});},[ready,pending,available,busy]);
 async function token(){const {data}=await supabase.auth.getSession();if(!data.session?.access_token)throw new Error("Sign in again.");return data.session.access_token;}
 async function load(){
  setBusy(true);
  try{
   const {data,error}=await supabase.rpc("qualisphere_scar_verification_evidence_list",{p_tenant_id:tenantId,p_scar_id:scarId,p_cycle:cycle});
   if(error)throw error;setFiles(data||[]);setAvailable(true);
  }catch{setFiles([]);setAvailable(false);setMessage("Unable to load verification evidence.");}finally{setBusy(false);}
 }
 useEffect(()=>{setFiles([]);setAvailable(false);setMessage("");void load();},[tenantId,scarId,cycle]);
 async function upload(file:File){
  if(busy||disabled||!editable)return;
  if(file.size>SCAR_EVIDENCE_LIMIT){setMessage("Maximum file size is 3 MB.");return;}
  setBusy(true);setMessage("");
  try{
   const form=new FormData();form.set("tenantId",tenantId);form.set("scarId",scarId);form.set("cycle",String(cycle));form.set("file",file);
   const r=await fetch("/api/scar/verification-evidence",{method:"POST",headers:{Authorization:"Bearer "+await token()},body:form});const data=await r.json();
   if(!r.ok)throw new Error(data.error||"Upload failed.");setMessage("Evidence attached.");
  }catch(e:any){setMessage(e?.message||"Upload failed.");}finally{if(input.current)input.current.value="";await load();}
 }
 async function remove(id:string){
  if(busy||disabled||!editable||!window.confirm("Remove unsigned verification evidence?"))return;
  setBusy(true);setMessage("");
  try{
   const p=new URLSearchParams({tenantId,scarId,cycle:String(cycle),id});
   const r=await fetch("/api/scar/verification-evidence?"+p,{method:"DELETE",headers:{Authorization:"Bearer "+await token()}});const data=await r.json();
   if(!r.ok)throw new Error(data.error||"Removal failed.");setMessage("Evidence removed.");
  }catch(e:any){setMessage(e?.message||"Removal failed.");}finally{await load();}
 }
 async function download(file:ScarEvidence){
  if(busy)return;setBusy(true);setMessage("");
  try{
   const p=new URLSearchParams({tenantId,scarId,id:file.id});
   const r=await fetch("/api/scar/verification-evidence?"+p,{headers:{Authorization:"Bearer "+await token()},cache:"no-store"});
   if(!r.ok)throw new Error("Evidence unavailable or integrity check failed.");
   const url=URL.createObjectURL(await r.blob()),a=document.createElement("a");a.href=url;a.download=file.name;document.body.appendChild(a);a.click();a.remove();setTimeout(()=>URL.revokeObjectURL(url),1000);
  }catch(e:any){setMessage(e?.message||"Download failed.");}finally{setBusy(false);}
 }
 return <div style={{border:"1px solid #e2e8f0",borderRadius:8,padding:12,display:"grid",gap:8,marginTop:8}}>
  <strong>{editable?(required?"Customer Verification Evidence (required)":"Verification Evidence (optional attachments)"):"Signed Verification Evidence"}</strong>
  {editable&&<><span style={{fontSize:13,color:"#475569"}}>PDF, PNG, JPEG, DOCX or XLSX, up to 3 MB each and ten files per cycle.</span>
   <input ref={input} type="file" aria-label="Attach verification evidence" accept={SCAR_EVIDENCE_ACCEPT} disabled={disabled||busy||!available||files.length>=SCAR_EVIDENCE_MAX_FILES}
    onChange={e=>{const file=e.target.files?.[0];if(file)void upload(file);}}/>
   <button disabled={disabled||busy} onClick={()=>{setMessage("");void load();}} style={{justifySelf:"start"}}>Refresh evidence</button></>}
  {busy&&<span>Updating evidence…</span>}
  {available&&!files.length&&!busy&&<span style={{color:"#64748b"}}>No attachments.</span>}
  {files.map(file=><div key={file.id} style={{display:"flex",alignItems:"center",gap:8,flexWrap:"wrap",justifyContent:"space-between"}}>
   {file.state==="ready"?<button disabled={busy} onClick={()=>download(file)} style={{background:"none",border:0,color:"#2563eb",textDecoration:"underline",padding:0,cursor:"pointer"}}>{file.name}</button>:<span>{file.name} — upload pending</span>}
   <span style={{fontSize:12,color:"#64748b"}}>{Math.ceil(file.byte_size/1024)} KB</span>
   {editable&&<button disabled={disabled||busy} onClick={()=>remove(file.id)}>Remove</button>}
  </div>)}
  {message&&<p role="status" style={{margin:0}}>{message}</p>}
 </div>;
}
