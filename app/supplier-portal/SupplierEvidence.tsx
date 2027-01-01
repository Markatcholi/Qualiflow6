"use client";
import { useEffect,useState,useRef } from "react";
import { SCAR_EVIDENCE_ACCEPT,SCAR_EVIDENCE_LIMIT,SCAR_EVIDENCE_MAX_FILES,type ScarEvidence,type ScarEvidencePhase } from "../../lib/scarEvidence";

export type EvidenceStatus={ready:number;pending:number;available:boolean;busy:boolean};
export default function SupplierEvidence({phase,cycle,editable=false,required=false,disabled=false,onStatus}:{
 phase:ScarEvidencePhase;cycle:number;editable?:boolean;required?:boolean;disabled?:boolean;onStatus?:(status:EvidenceStatus)=>void;
}){
 const [files,setFiles]=useState<ScarEvidence[]>([]),[busy,setBusy]=useState(true),[available,setAvailable]=useState(false),[message,setMessage]=useState("");
 const input=useRef<HTMLInputElement>(null);
 const pending=files.filter(f=>f.state==="pending").length,ready=files.filter(f=>f.state==="ready").length;
 useEffect(()=>{onStatus?.({ready,pending,available,busy});},[ready,pending,available,busy]);
 async function load(){
  setBusy(true);
  try{
   const r=await fetch("/supplier-portal/evidence?phase="+phase+"&cycle="+cycle,{cache:"no-store"});
   const data=await r.json();
   if(!r.ok)throw new Error(data.error||"Unable to load evidence.");
   setFiles(data.files);setAvailable(true);
  }catch(e:any){setFiles([]);setAvailable(false);setMessage(e?.message||"Unable to load evidence.");}
  finally{setBusy(false);}
 }
 useEffect(()=>{setFiles([]);setAvailable(false);setMessage("");void load();},[phase,cycle]);
 async function upload(file:File){
  if(disabled||busy||!editable)return;
  if(file.size>SCAR_EVIDENCE_LIMIT){setMessage("Maximum file size is 3 MB.");return;}
  setBusy(true);setMessage("");
  try{
   const form=new FormData();form.set("phase",phase);form.set("cycle",String(cycle));form.set("file",file);
   const r=await fetch("/supplier-portal/evidence",{method:"POST",body:form});const data=await r.json();
   if(!r.ok)throw new Error(data.error||"Upload failed.");
   setMessage("Evidence attached.");
  }catch(e:any){setMessage(e?.message||"Upload failed.");}
  finally{if(input.current)input.current.value="";await load();}
 }
 async function remove(id:string){
  if(disabled||busy||!editable||!window.confirm("Remove this unsigned evidence?"))return;
  setBusy(true);setMessage("");
  try{
   const r=await fetch("/supplier-portal/evidence?id="+encodeURIComponent(id),{method:"DELETE"});const data=await r.json();
   if(!r.ok)throw new Error(data.error||"Removal failed.");
   setMessage("Evidence removed.");
  }catch(e:any){setMessage(e?.message||"Removal failed.");}finally{await load();}
 }
 return <div style={{padding:12,border:"1px solid #e2e8f0",borderRadius:8,display:"grid",gap:8}}>
  <strong>{required?(phase==="supplier_effectiveness"?"Effectiveness Evidence (required)":"Implementation Evidence (required)"):"Supporting Evidence"}</strong>
  {editable&&<><p style={{margin:0,fontSize:13,color:"#475569"}}>PDF, PNG, JPEG, DOCX or XLSX. Up to 3 MB each; maximum ten files per response cycle. Files become read-only when submitted.</p>
   <input ref={input} aria-label="Attach evidence file" type="file" accept={SCAR_EVIDENCE_ACCEPT} disabled={disabled||busy||!available||files.length>=SCAR_EVIDENCE_MAX_FILES}
    onChange={e=>{const file=e.target.files?.[0];if(file)void upload(file);}}/>
   <button type="button" disabled={disabled||busy} onClick={()=>{setMessage("");void load();}} style={{justifySelf:"start"}}>Refresh evidence</button></>}
  {busy&&<span>Updating evidence…</span>}
  {available&&!files.length&&!busy&&<span style={{color:"#64748b"}}>No attachments.</span>}
  {files.map(file=><div key={file.id} style={{display:"flex",alignItems:"center",justifyContent:"space-between",gap:8,flexWrap:"wrap"}}>
   {file.state==="ready"?<a href={"/supplier-portal/evidence?id="+encodeURIComponent(file.id)}>{file.name}</a>:<span>{file.name} — upload pending</span>}
   <span style={{fontSize:12,color:"#64748b"}}>{Math.ceil(file.byte_size/1024)} KB</span>
   {editable&&<button type="button" disabled={busy||disabled} onClick={()=>remove(file.id)}>Remove</button>}
  </div>)}
  {message&&<p role="status" style={{margin:0}}>{message}</p>}
 </div>;
}
