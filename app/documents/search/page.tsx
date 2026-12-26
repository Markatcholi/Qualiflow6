"use client";
import {useEffect,useMemo,useState} from "react";
import {supabase} from "../../../lib/supabaseClient";
import {resolveControlledDocumentFileUrl} from "../../../lib/controlledDocumentStorage";
import {repositoryGroup, repositoryFile, missingRepositoryFileLabel} from "../../../lib/documentRepository";

type Doc={id:string;document_number:string;title:string;revision:string;status:string;document_type:string|null;owner_email:string|null;effective_date:string|null;controlled_copy_file_path:string|null;controlled_copy_file_url:string|null;file_path:string|null;file_url:string|null;release_pdf_file_path:string|null;release_pdf_file_url:string|null};
export default function SearchDocuments(){
 const [query,setQuery]=useState("");
 const [status,setStatus]=useState("release");
 const [owner,setOwner]=useState("");
 const [revision,setRevision]=useState("");
 const [docType,setDocType]=useState("");
 const [docs,setDocs]=useState<Doc[]>([]);
 const [loading,setLoading]=useState(true);
 const [error,setError]=useState("");
 const [opening,setOpening]=useState<string|null>(null);
 useEffect(()=>{let active=true;(async()=>{try{
  const auth=await supabase.auth.getUser();const email=String(auth.data.user?.email||"").toLowerCase();if(!email)throw new Error("Sign in to search controlled documents.");
  const tenant=await supabase.rpc("qualisphere_current_controlled_documents_tenant");
  if(tenant.error||!tenant.data)throw new Error(tenant.error?.message||"Select an active Company Account.");
  const tenantId=String(tenant.data);
  const response=await supabase.from("controlled_documents")
   .select("id,document_number,title,revision,status,document_type,owner_email,effective_date,controlled_copy_file_path,controlled_copy_file_url,file_path,file_url,release_pdf_file_path,release_pdf_file_url")
   .eq("tenant_id",tenantId).order("document_number");
  if(response.error)throw response.error;
  if(active)setDocs(response.data||[]);
 }catch(e:any){if(active)setError(e.message||"Unable to search documents.");}finally{if(active)setLoading(false);}})();return()=>{active=false};},[]);
 const results=useMemo(()=>docs.filter(d=>{
  if(status==="release"&&repositoryGroup(d.status)!=="released")return false;
  if(status==="nonrelease"&&repositoryGroup(d.status)!=="in_workflow")return false;
  if(status==="historical"&&repositoryGroup(d.status)!=="historical")return false;
  return (!query.trim()||(d.document_number+" "+d.title).toLowerCase().includes(query.trim().toLowerCase()))
  &&(!owner.trim()||String(d.owner_email||"").toLowerCase().includes(owner.trim().toLowerCase()))
  &&(!revision.trim()||d.revision.toLowerCase().includes(revision.trim().toLowerCase()))
  &&(!docType||d.document_type===docType);
 }),[docs,query,status,owner,revision,docType]);
 const open=async(doc:Doc)=>{
   const target=repositoryFile(doc);
   if(!target)return;
   setError("");
   const tab=window.open("about:blank","_blank");
   if(!tab){setError("Allow pop-ups to open the document.");return;}
   tab.opener=null;
   setOpening(doc.id);
   try{
     const url=await resolveControlledDocumentFileUrl(target);
     if(!url)throw new Error(missingRepositoryFileLabel(doc.status));
     tab.location.replace(url);
   }catch(e:any){tab.close();setError(e.message||"Unable to open document.");}finally{setOpening(null);}
 };
 const fieldStyle={padding:10,border:"1px solid #cbd5e1",borderRadius:7,width:"100%",boxSizing:"border-box" as const};
 return <main style={{maxWidth:1150,margin:"30px auto",padding:24,fontFamily:"Arial,sans-serif"}}>
 <a href="/workspace">← My Workspace</a><h1>Search Controlled Documents</h1>
 <p>Search documents by number, title, status, owner, revision and type. All document statuses are searchable. Viewing a document does not grant editing or approval authority.</p>
 <div style={{display:"grid",gridTemplateColumns:"repeat(auto-fit,minmax(220px,1fr))",gap:14}}>
  <label>Document Number / Title<input value={query} onChange={e=>setQuery(e.target.value)} placeholder="Document number or title" style={fieldStyle}/></label>
  <label>Status<select value={status} onChange={e=>setStatus(e.target.value)} style={fieldStyle}><option value="all">All statuses</option><option value="release">Current released</option><option value="nonrelease">In workflow</option><option value="historical">Historical (not current)</option></select></label>
  <label>Document Owner<input value={owner} onChange={e=>setOwner(e.target.value)} placeholder="Owner email" style={fieldStyle}/></label>
  <label>Revision<input value={revision} onChange={e=>setRevision(e.target.value)} placeholder="Revision" style={fieldStyle}/></label>
  <label>Document Type<select value={docType} onChange={e=>setDocType(e.target.value)} style={fieldStyle}><option value="">All types</option>{Array.from(new Set(docs.map(d=>d.document_type).filter((v):v is string=>Boolean(v)))).sort().map(v=><option key={v} value={v}>{v}</option>)}</select></label>
 </div>
 {error?<p role="alert" style={{color:"#b91c1c"}}>{error}</p>:null}
 {loading?<p>Loading documents...</p>:results.length===0?<p>No matching documents found.</p>:<div style={{overflowX:"auto",marginTop:22}}><p>{results.length} matching document(s)</p><table style={{width:"100%",borderCollapse:"collapse"}}><thead><tr>{["Document","Title","Owner","Status","Type","Effective Date","Action"].map(h=><th key={h} align="left">{h}</th>)}</tr></thead><tbody>{results.map(d=><tr key={d.id} style={{borderTop:"1px solid #e2e8f0"}}><td style={{padding:10}}>{d.document_number} Rev {d.revision}</td><td>{d.title}</td><td>{d.owner_email||"—"}</td><td>{d.status==="release"?"Released":d.status.replaceAll("_"," ")+(repositoryGroup(d.status)==="historical"?" (not current)":"")}</td><td>{d.document_type||"—"}</td><td>{d.effective_date||"—"}{repositoryGroup(d.status)==="released"&&d.effective_date&&d.effective_date.slice(0,10)>new Date().toLocaleDateString("en-CA")?<div style={{color:"#92400e",fontSize:12}}>Not yet effective</div>:null}</td><td>{repositoryFile(d)?<button type="button" disabled={opening!==null} onClick={()=>void open(d)}>{opening===d.id?"Opening...":repositoryFile(d)?.label}</button>:<><span>{missingRepositoryFileLabel(d.status)}</span>{" · "}<a href={`/documents?search=${encodeURIComponent(d.document_number)}`}>View in Repository</a></>}</td></tr>)}</tbody></table></div>}
 </main>;
}
