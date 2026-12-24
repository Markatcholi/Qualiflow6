"use client";

import { useEffect, useState } from "react";
import { useParams } from "next/navigation";
import { supabase } from "../../../../../lib/supabaseClient";
import {fetchDocumentAccess,documentPermission} from "../../../../../lib/documentAccess";
import DocumentTrainingAssignment from "../../../../../components/DocumentTrainingAssignment";
import { prepareControlledCopyPdf, prepareDciIdentificationPdf } from "../../../../../services/controlledCopyService";
import { buildControlledDocumentStoragePath, CONTROLLED_DOCUMENT_BUCKET, resolveControlledDocumentFileUrl } from "../../../../../lib/controlledDocumentStorage";

type DocumentRow = { id:string; document_number:string; revision:string; title:string; file_path:string|null; file_url:string|null; release_pdf_file_path:string|null; release_pdf_file_url:string|null; status:string; effective_date:string|null };
type Requirement = { id:string; document_id:string; training_methods: { release_blocking:boolean; label:string } | { release_blocking:boolean; label:string }[] | null };
type Assignment = { id:string; document_id:string; training_requirement_id:string|null; status:string; release_blocking:boolean };
const card:React.CSSProperties={border:"1px solid #d9e0e8",borderRadius:10,padding:18,marginBottom:16,background:"#fff"};
const cell:React.CSSProperties={padding:"10px 8px",borderBottom:"1px solid #e2e8f0",textAlign:"left",verticalAlign:"top"};
export default function DciReleaseReadinessPage(){
 const {id}=useParams<{id:string}>();
 const [dci,setDci]=useState<{dci_number:string;status:string;release_strategy:string}|null>(null);
 const [docs,setDocs]=useState<DocumentRow[]>([]);
 const [requirements,setRequirements]=useState<Requirement[]>([]);
 const [assignments,setAssignments]=useState<Assignment[]>([]);
 const [tasks,setTasks]=useState<{task_type:string;status:string;implementation_verification_status:string|null}[]>([]);
 const [links,setLinks]=useState<Record<string,string|null>>({});
 const [pdfLinks,setPdfLinks]=useState<Record<string,string|null>>({});
 const [pdfFiles,setPdfFiles]=useState<Record<string,File|null>>({});
 const [uploading,setUploading]=useState<string|null>(null);
 const [uploadMessage,setUploadMessage]=useState("");
 const [pdfVerifications,setPdfVerifications]=useState<{document_id:string;pdf_storage_path:string;verified_by_email:string;verified_at:string}[]>([]);
 const [verificationComments,setVerificationComments]=useState<Record<string,string>>({});
 const [verifying,setVerifying]=useState<string|null>(null);
 const [loading,setLoading]=useState(true);
 const [error,setError]=useState("");
 const [coordinatorEmail,setCoordinatorEmail]=useState("");
 const [tenantId,setTenantId]=useState("");
 const [selectedTrainingDoc,setSelectedTrainingDoc]=useState<string|null>(null);
 const [effectiveDate,setEffectiveDate]=useState(new Date().toISOString().slice(0,10));
 const [preparing,setPreparing]=useState<string|null>(null);
 const [previewError,setPreviewError]=useState("");
 const [identifying,setIdentifying]=useState<string|null>(null);
 const [releasing,setReleasing]=useState(false);
 const [releaseMessage,setReleaseMessage]=useState("");
 useEffect(()=>{let active=true;async function load(){
  setLoading(true);setError("");
  try{
   const auth=await supabase.auth.getUser();
   const email=String(auth.data.user?.email||"").trim().toLowerCase();
   if(!email)throw new Error("Document Control Coordinator sign-in required.");
   const d=await supabase.from("document_change_initiations").select("dci_number,status,release_strategy,tenant_id").eq("id",id).single();
   if(d.error)throw d.error;
   const membership=await supabase.from("tenant_memberships").select("user_email").eq("tenant_id",d.data.tenant_id).eq("user_email",email).eq("membership_status","active").maybeSingle();
   if(membership.error)throw membership.error;
   if(!membership.data)throw new Error("Access denied: active company membership required.");
   const [assigned,explicit,internal]=await Promise.all([
    supabase.from("tenant_user_role_assignments").select("customer_roles!inner(role_name,is_active)").eq("tenant_id",d.data.tenant_id).eq("user_email",email).eq("is_active",true),
    supabase.rpc("qualisphere_can_coordinate_module", { p_tenant_id: d.data.tenant_id, p_module_code: "controlled_documents" }),
    supabase.from("user_security_roles").select("role_code").eq("user_email",email).eq("role_code","document_control_coordinator")
   ]);
   const customerCoordinator=!assigned.error&&(assigned.data||[]).some((row:any)=>{const role=Array.isArray(row.customer_roles)?row.customer_roles[0]:row.customer_roles;return role?.is_active!==false&&String(role?.role_name||"").toLowerCase()==="document control coordinator";});
   const internalCoordinator=!internal.error&&(internal.data||[]).length>0;
   const access=await fetchDocumentAccess(d.data.tenant_id);
   if(access.enforced?!documentPermission(access,"document.coordinate"):(!customerCoordinator&&!internalCoordinator&&explicit.data!==true))throw new Error("Access denied: Document Control coordination permission required.");
   if(active){setCoordinatorEmail(email);setTenantId(d.data.tenant_id);}
   const linkResult=await supabase.from("document_change_initiation_documents").select("document_id").eq("dci_id",id).order("sequence_no");
   if(linkResult.error)throw linkResult.error;
   const ids=(linkResult.data||[]).map(x=>x.document_id);
   const [docResult,reqResult,assignmentResult,taskResult,verificationResult]=await Promise.all([
    ids.length?supabase.from("controlled_documents").select("id,document_number,revision,title,file_path,file_url,release_pdf_file_path,release_pdf_file_url,status,effective_date").in("id",ids):Promise.resolve({data:[],error:null}),
    ids.length?supabase.from("document_training_requirements").select("id,document_id,training_methods(label,release_blocking)").in("document_id",ids):Promise.resolve({data:[],error:null}),
    ids.length?supabase.from("training_assignments").select("id,document_id,training_requirement_id,status,release_blocking").in("document_id",ids):Promise.resolve({data:[],error:null}),
    supabase.from("approval_tasks").select("task_type,status,implementation_verification_status,created_at").eq("entity_type","document_change_initiation").eq("entity_id",id).in("task_type",["dci_administrative_review","dci_formal_approval","dci_post_approval_coordination","dci_post_approval_action"]).neq("status","cancelled"),
    supabase.from("dci_pdf_verifications").select("document_id,pdf_storage_path,verified_by_email,verified_at").eq("dci_id",id)
   ]);
   for(const result of [docResult,reqResult,assignmentResult,taskResult,verificationResult])if(result.error)throw result.error;
   const records=(docResult.data||[]) as DocumentRow[];
   const urls:Record<string,string|null>={};
   const pdfUrls:Record<string,string|null>={};
   await Promise.all(records.map(async doc=>{urls[doc.id]=await resolveControlledDocumentFileUrl({filePath:doc.file_path,legacyUrl:doc.file_url}).catch(()=>null);pdfUrls[doc.id]=await resolveControlledDocumentFileUrl({filePath:doc.release_pdf_file_path,legacyUrl:doc.release_pdf_file_url}).catch(()=>null);}));
   if(active){setDci(d.data);setDocs(ids.map(docId=>records.find(x=>x.id===docId)).filter((x):x is DocumentRow=>Boolean(x)));setRequirements((reqResult.data||[]) as Requirement[]);setAssignments((assignmentResult.data||[]) as Assignment[]);const allTasks=taskResult.data||[];const roundStart=allTasks.filter(t=>t.task_type==="dci_administrative_review").map(t=>Date.parse(t.created_at)).filter(Number.isFinite).reduce((latest,date)=>Math.max(latest,date),0);setTasks(allTasks.filter(t=>t.task_type!=="dci_formal_approval"||!roundStart||Date.parse(t.created_at)>=roundStart));setPdfVerifications(verificationResult.data||[]);setLinks(urls);setPdfLinks(pdfUrls);}
  }catch(e:any){if(active)setError(e.message||"Unable to load release readiness.");}
  finally{if(active)setLoading(false);}
 }if(id)void load();return()=>{active=false};},[id]);
 const uploadPdf=async(doc:DocumentRow)=>{
  const file=pdfFiles[doc.id];
  if(!file)return setUploadMessage("Choose a PDF file first.");
  if(!file.name.toLowerCase().endsWith(".pdf")||file.type&&file.type!=="application/pdf")return setUploadMessage("Only PDF files are accepted.");
  if(dci?.status!=="release_ready")return setUploadMessage("DCI must be release ready.");
  if(doc.release_pdf_file_path||doc.release_pdf_file_url)return setUploadMessage("A final PDF already exists. Replacement requires a controlled revision process.");
  setUploading(doc.id);setUploadMessage("");
  let path:string|null=null;
  try{
   const bytes=new Uint8Array(await file.slice(0,5).arrayBuffer());
   if(String.fromCharCode(...bytes)!=="%PDF-")throw new Error("The selected file is not a valid PDF.");
   path=await buildControlledDocumentStoragePath({documentNumber:doc.document_number,revision:doc.revision,area:"release-pdfs",fileName:`${crypto.randomUUID()}_${file.name.replace(/[^a-zA-Z0-9._-]/g,"_")}`});
   const upload=await supabase.storage.from(CONTROLLED_DOCUMENT_BUCKET).upload(path,file,{contentType:"application/pdf",upsert:false});
   if(upload.error)throw upload.error;
   const update=await supabase.from("controlled_documents").update({release_pdf_file_name:file.name,release_pdf_file_path:path,release_pdf_file_url:null,updated_at:new Date().toISOString()}).eq("id",doc.id).eq("tenant_id",tenantId).is("release_pdf_file_path",null).select("id");
   if(update.error)throw update.error;
   if(!update.data?.length)throw new Error("The PDF was not linked to the document. Check permissions or whether another PDF was attached.");
   setDocs(previous=>previous.map(d=>d.id===doc.id?{...d,release_pdf_file_path:path,release_pdf_file_url:null}:d));
   setPdfLinks(previous=>({...previous,[doc.id]:null}));
   setPdfFiles(previous=>({...previous,[doc.id]:null}));
   setUploadMessage(`PDF stored for ${doc.document_number} Rev ${doc.revision}. Open and inspect it before proceeding. Upload alone is not verification.`);
  }catch(e:any){
   if(path)await supabase.storage.from(CONTROLLED_DOCUMENT_BUCKET).remove([path]).catch(()=>{});
   setUploadMessage(e.message||"PDF upload failed.");
  }finally{setUploading(null);}
 };
 const verifyPdf=async(doc:DocumentRow)=>{
  if(!doc.release_pdf_file_path)return setUploadMessage("A stored final PDF is required.");
  setVerifying(doc.id);setUploadMessage("");
  const result=await supabase.rpc("qualisphere_verify_dci_pdf",{p_dci_id:id,p_document_id:doc.id,p_pdf_path:doc.release_pdf_file_path,p_comment:verificationComments[doc.id]||""});
  if(result.error)setUploadMessage(result.error.message);
  else{setPdfVerifications(p=>[...p.filter(v=>v.document_id!==doc.id),{document_id:doc.id,pdf_storage_path:doc.release_pdf_file_path!,verified_by_email:coordinatorEmail,verified_at:new Date().toISOString()}]);setUploadMessage(`PDF verification recorded for ${doc.document_number} Rev ${doc.revision}.`);}
  setVerifying(null);
 };
 const prepareIdentifiedPdf=async(doc:DocumentRow)=>{
  if(!doc.release_pdf_file_path||verifiedPdf(doc))return setUploadMessage("Only an unverified uploaded PDF can be prepared.");
  if(dci?.status!=="release_ready")return setUploadMessage("DCI must be release ready.");
  setIdentifying(doc.id);setUploadMessage("");
  let newPath:string|null=null;
  try{
   const current=await supabase.from("controlled_documents").select("release_pdf_file_path,tenant_id").eq("id",doc.id).eq("tenant_id",tenantId).single();
   if(current.error)throw current.error;
   if(current.data.release_pdf_file_path!==doc.release_pdf_file_path)throw new Error("The source PDF changed. Refresh first.");
   const downloaded=await supabase.storage.from(CONTROLLED_DOCUMENT_BUCKET).download(doc.release_pdf_file_path);
   if(downloaded.error||!downloaded.data)throw new Error(downloaded.error?.message||"Cannot read PDF.");
   const bytes=await prepareDciIdentificationPdf({sourcePdfBytes:await downloaded.data.arrayBuffer(),documentNumber:doc.document_number,revision:doc.revision,title:doc.title});
   const buffer=new ArrayBuffer(bytes.byteLength);new Uint8Array(buffer).set(bytes);
   const name=doc.document_number+"_Rev_"+doc.revision+"_Identified.pdf";
   newPath=await buildControlledDocumentStoragePath({documentNumber:doc.document_number,revision:doc.revision,area:"release-pdfs",fileName:crypto.randomUUID()+"_"+name});
   const uploaded=await supabase.storage.from(CONTROLLED_DOCUMENT_BUCKET).upload(newPath,new Blob([buffer],{type:"application/pdf"}),{contentType:"application/pdf",upsert:false});
   if(uploaded.error)throw uploaded.error;
   const updated=await supabase.from("controlled_documents").update({release_pdf_file_name:name,release_pdf_file_path:newPath,release_pdf_file_url:null,updated_at:new Date().toISOString()}).eq("id",doc.id).eq("tenant_id",tenantId).eq("release_pdf_file_path",doc.release_pdf_file_path).select("id");
   if(updated.error)throw updated.error;
   if(!updated.data?.length)throw new Error("PDF reference changed concurrently or update permission denied.");
   setDocs(prev=>prev.map(x=>x.id===doc.id?{...x,release_pdf_file_path:newPath,release_pdf_file_url:null}:x));
   setPdfVerifications(prev=>prev.filter(x=>x.document_id!==doc.id));
   setPdfLinks(prev=>({...prev,[doc.id]:null}));
   setUploadMessage("Identification applied to "+doc.document_number+" Rev "+doc.revision+". Open the newly prepared PDF and inspect before verifying. The source PDF remains stored.");
  }catch(e:any){if(newPath)await supabase.storage.from(CONTROLLED_DOCUMENT_BUCKET).remove([newPath]);setUploadMessage(e.message||"PDF preparation failed.");}
  finally{setIdentifying(null);}
 };
 const previewControlledCopy=async(doc:DocumentRow)=>{
  if(!doc.release_pdf_file_path||!verifiedPdf(doc))return setPreviewError("A verified final PDF is required.");
  if(!effectiveDate)return setPreviewError("Select a proposed effective date.");
  setPreparing(doc.id);setPreviewError("");
  try{
   const current=await supabase.from("controlled_documents").select("release_pdf_file_path").eq("id",doc.id).eq("tenant_id",tenantId).single();
   if(current.error)throw current.error;
   if(current.data.release_pdf_file_path!==doc.release_pdf_file_path)throw new Error("The final PDF has changed. Refresh this page.");
   const download=await supabase.storage.from(CONTROLLED_DOCUMENT_BUCKET).download(doc.release_pdf_file_path);
   if(download.error||!download.data)throw new Error(download.error?.message||"Unable to read verified PDF.");
   const tenant=await supabase.from("tenants").select("company_name").eq("id",tenantId).single();
   if(tenant.error)throw tenant.error;
   const prepared=await prepareControlledCopyPdf({
    sourcePdfBytes:await download.data.arrayBuffer(),
    document:{id:doc.id,tenant_id:tenantId,document_number:doc.document_number,title:doc.title,revision:doc.revision,effective_date:effectiveDate},
    companyName:tenant.data.company_name||"QualiSphere"
   });
   const buffer=new ArrayBuffer(prepared.bytes.byteLength);
   new Uint8Array(buffer).set(prepared.bytes);
   const url=URL.createObjectURL(new Blob([buffer],{type:"application/pdf"}));
   const anchor=document.createElement("a");anchor.href=url;anchor.download="PREVIEW_"+prepared.fileName;document.body.appendChild(anchor);anchor.click();anchor.remove();
   window.setTimeout(()=>URL.revokeObjectURL(url),60000);
  }catch(e:any){setPreviewError(e.message||"Unable to prepare controlled copy preview.");}
  finally{setPreparing(null);}
 };
 const releasePackage=async()=>{
  if(!allReady||!tenantId||!effectiveDate||releasing)return;
  if(!window.confirm((docs.length===1?"Release "+docs[0].document_number+" in ":"Release ALL "+docs.length+" documents in ")+dci?.dci_number+" effective "+effectiveDate+"? This supersedes prior revisions and cannot be undone."))return;
  setReleasing(true);setReleaseMessage("");
  const staged:string[]=[];
  try{
   const tenant=await supabase.from("tenants").select("company_name").eq("id",tenantId).single();
   if(tenant.error)throw tenant.error;
   const manifest:{document_id:string;document_number:string;revision:string;source_path:string;path:string;file_name:string}[]=[];
   for(const doc of docs){
    if(!doc.release_pdf_file_path||!verifiedPdf(doc))throw new Error("Verified PDF missing: "+doc.document_number);
    const fresh=await supabase.from("controlled_documents").select("release_pdf_file_path").eq("id",doc.id).eq("tenant_id",tenantId).single();
    if(fresh.error)throw fresh.error;
    if(fresh.data.release_pdf_file_path!==doc.release_pdf_file_path)throw new Error("PDF changed. Refresh and revalidate "+doc.document_number);
    const download=await supabase.storage.from(CONTROLLED_DOCUMENT_BUCKET).download(doc.release_pdf_file_path);
    if(download.error||!download.data)throw new Error(download.error?.message||"Unable to read PDF");
    const prepared=await prepareControlledCopyPdf({sourcePdfBytes:await download.data.arrayBuffer(),document:{id:doc.id,tenant_id:tenantId,document_number:doc.document_number,title:doc.title,revision:doc.revision,effective_date:effectiveDate},companyName:tenant.data.company_name||"QualiSphere"});
    const path=await buildControlledDocumentStoragePath({documentNumber:doc.document_number,revision:doc.revision,area:"controlled-copies",fileName:crypto.randomUUID()+"_"+prepared.fileName});
    const buffer=new ArrayBuffer(prepared.bytes.byteLength);new Uint8Array(buffer).set(prepared.bytes);
    const upload=await supabase.storage.from(CONTROLLED_DOCUMENT_BUCKET).upload(path,new Blob([buffer],{type:"application/pdf"}),{contentType:"application/pdf",upsert:false});
    if(upload.error)throw upload.error;
    staged.push(path);
    manifest.push({document_id:doc.id,document_number:doc.document_number,revision:doc.revision,source_path:doc.release_pdf_file_path,path,file_name:prepared.fileName});
   }
   const result=await supabase.rpc("qualisphere_release_dci_coordinated",{p_dci_id:id,p_effective_date:effectiveDate,p_manifest:manifest});
   if(result.error)throw result.error;
   setDci(previous=>previous?{...previous,status:"released"}:previous);
   setReleaseMessage(docs.length===1?"Document release completed. Refresh to view the released record.":"Coordinated release completed for all "+docs.length+" documents. Refresh to view the released records.");
  }catch(e:any){
   if(staged.length)await supabase.storage.from(CONTROLLED_DOCUMENT_BUCKET).remove(staged);
   setReleaseMessage("Release was not completed: "+(e.message||"Unknown error")+". No document status changes should have been committed.");
  }finally{setReleasing(false);}
 };
 const verifiedPdf=(doc:DocumentRow)=>pdfVerifications.find(v=>Boolean(doc.release_pdf_file_path)&&v.document_id===doc.id&&v.pdf_storage_path===doc.release_pdf_file_path);
 const approved=tasks.filter(t=>t.task_type==="dci_formal_approval");
 const actions=tasks.filter(t=>t.task_type==="dci_post_approval_action");
 const coordination=tasks.filter(t=>t.task_type==="dci_post_approval_coordination");
 const governanceReady=Boolean(dci?.status==="release_ready"&&approved.length>0&&approved.every(t=>t.status==="approved")&&coordination.some(t=>t.status==="completed")&&actions.every(t=>t.status==="completed"&&t.implementation_verification_status==="verified"));
 const check=(doc:DocumentRow)=>{
  const reqs=requirements.filter(r=>r.document_id===doc.id&&Boolean((Array.isArray(r.training_methods)?r.training_methods[0]:r.training_methods)?.release_blocking));
  const blocking=assignments.filter(a=>a.document_id===doc.id&&a.release_blocking);
  const unassigned=reqs.filter(r=>!blocking.some(a=>a.training_requirement_id===r.id)).length;
  const incomplete=blocking.filter(a=>!["completed","waived"].includes(a.status)).length;
  const master=Boolean(doc.file_path||doc.file_url);
  const pdf=Boolean(doc.release_pdf_file_path||doc.release_pdf_file_url);
  return {master,pdf,unassigned,incomplete,ready:master&&pdf&&Boolean(verifiedPdf(doc))&&unassigned===0&&incomplete===0};
 };
 const independentMultiple=dci?.release_strategy==="independent"&&docs.length>1;
 const allReady=governanceReady&&!independentMultiple&&docs.length>0&&docs.every(d=>check(d).ready);
 return <main style={{padding:28,maxWidth:1300,margin:"0 auto",fontFamily:"Arial, sans-serif"}}>
  <a href={`/documents/changes/${id}`}>← Back to DCI</a>
  <h1>DCI Release Readiness</h1>
  {loading?<p>Loading release package...</p>:error?<p role="alert">{error}</p>:<><p><strong>{dci?.dci_number}</strong> · {dci?.status.replaceAll("_"," ")} · {dci?.release_strategy} release</p>
   <section style={card}><h2>Package governance</h2><p>{governanceReady?"Complete — formal approvals and post-approval verification recorded.":"Not ready — release-ready status, formal approvals, and completed verified post-approval activities are required."}</p></section>
   <section style={card}><h2>Controlled documents and training</h2><div style={{overflowX:"auto"}}><table style={{width:"100%",borderCollapse:"collapse"}}><thead><tr>{["Document","Working master","Final PDF","Blocking training","Effective date","Readiness"].map(x=><th key={x} style={cell}>{x}</th>)}</tr></thead><tbody>{docs.map(doc=>{const c=check(doc);return <tr key={doc.id}><td style={cell}><strong>{doc.document_number} Rev {doc.revision}</strong><div>{doc.title}</div></td><td style={cell}>{c.master?<a href={links[doc.id]||`/documents/${doc.id}`} target="_blank" rel="noreferrer">View working master</a>:"Missing"}</td><td style={cell}>{c.pdf?(verifiedPdf(doc)?"Verified":"Verification pending"):"Not yet attached / generated"}</td><td style={cell}>{c.unassigned===0&&c.incomplete===0?"Satisfied":`${c.unassigned} unassigned; ${c.incomplete} incomplete`}</td><td style={cell}>{doc.effective_date||"To be set at release"}</td><td style={cell}>{c.ready?"Ready":"Action required"}</td></tr>})}</tbody></table></div></section>
   <section style={card}><h2>Training assignment management</h2><p>Assign required training through the existing Training module workflow. Blocking training must be completed or formally waived before release.</p>{docs.map(doc=><div key={doc.id} style={{marginBottom:14}}><button type="button" onClick={()=>setSelectedTrainingDoc(selectedTrainingDoc===doc.id?null:doc.id)} style={{padding:"8px 12px",cursor:"pointer"}}>{selectedTrainingDoc===doc.id?"Close training assignments":"Manage training — "+doc.document_number+" Rev "+doc.revision}</button>{selectedTrainingDoc===doc.id&&tenantId&&coordinatorEmail?<div style={{marginTop:12}}><DocumentTrainingAssignment documentId={doc.id} tenantId={tenantId} documentNumber={doc.document_number} revision={doc.revision} userEmail={coordinatorEmail} canCoordinate={true}/><p style={{fontSize:13}}>After assigning training, refresh this page to update the readiness summary.</p></div>:null}</div>)}</section>
   <section style={card}><h2>Final PDF preparation</h2><p>Upload the final PDF prepared from the approved working master. The original master remains unchanged. Automatic Office conversion is not yet enabled. After uploading, use Apply document number and revision if the source PDF lacks identification. Open the prepared PDF and verify it before proceeding. This preparation is explicitly UNRELEASED; the RELEASED stamp and effective date are added only at actual release.</p>{uploadMessage?<p role="status">{uploadMessage}</p>:null}{docs.map(doc=><div key={doc.id} style={{borderTop:"1px solid #e2e8f0",padding:"12px 0"}}><strong>{doc.document_number} Rev {doc.revision}</strong> — {doc.title}<div style={{marginTop:8}}>{doc.release_pdf_file_path||doc.release_pdf_file_url?<><span>PDF uploaded. </span>{pdfLinks[doc.id]?<a href={pdfLinks[doc.id]||"#"} target="_blank" rel="noreferrer">Review PDF</a>:<button type="button" onClick={async()=>{const url=await resolveControlledDocumentFileUrl({filePath:doc.release_pdf_file_path,legacyUrl:doc.release_pdf_file_url});if(url)setPdfLinks(p=>({...p,[doc.id]:url}));else setUploadMessage("Unable to open the PDF.");}}>Open PDF</button>}{!verifiedPdf(doc)&&doc.release_pdf_file_path?<button type="button" disabled={identifying!==null||uploading!==null} onClick={()=>void prepareIdentifiedPdf(doc)} style={{marginLeft:8}}>{identifying===doc.id?"Preparing...":"Apply document number and revision"}</button>:null}{verifiedPdf(doc)?<span> · Verified by {verifiedPdf(doc)?.verified_by_email} on {new Date(verifiedPdf(doc)!.verified_at).toLocaleString()}</span>:<div style={{marginTop:8}}><label>Verification notes (confirm content, document number, revision and formatting) <input aria-label={`PDF verification notes for ${doc.document_number}`} value={verificationComments[doc.id]||""} onChange={e=>setVerificationComments(p=>({...p,[doc.id]:e.target.value}))} style={{width:"min(100%,550px)",padding:6}}/></label><button type="button" disabled={verifying!==null||(verificationComments[doc.id]||"").trim().length<8} onClick={()=>void verifyPdf(doc)} style={{marginLeft:8}}>{verifying===doc.id?"Recording...":"Verify final PDF"}</button></div>}</>:<><input aria-label={`Final PDF for ${doc.document_number}`} type="file" accept="application/pdf,.pdf" onChange={e=>setPdfFiles(p=>({...p,[doc.id]:e.target.files?.[0]||null}))}/><button type="button" disabled={uploading!==null||!pdfFiles[doc.id]} onClick={()=>void uploadPdf(doc)}>{uploading===doc.id?"Uploading...":"Upload final PDF"}</button></>}</div></div>)}</section>
   <section style={card}><h2>Controlled-copy stamp preview</h2><p>Preview the existing RELEASED stamp, document number, revision, and effective date on each verified PDF. This creates a local download only; it does not publish, store, or release a controlled copy.</p><label>Proposed effective date <input type="date" value={effectiveDate} onChange={e=>setEffectiveDate(e.target.value)}/></label>{previewError?<p role="alert">{previewError}</p>:null}<div>{docs.map(doc=><div key={doc.id} style={{marginTop:10}}><button type="button" disabled={preparing!==null||!Boolean(verifiedPdf(doc))||!effectiveDate} onClick={()=>void previewControlledCopy(doc)}>{preparing===doc.id?"Preparing...":"Preview stamped copy — "+doc.document_number+" Rev "+doc.revision}</button></div>)}</div></section>
   <section style={card}><h2>Release decision</h2><p><strong>{allReady?"Preliminary checks passed":"Release is not yet authorized"}</strong></p><p>{independentMultiple?"This DCI requires individual document release, which is not yet available. No documents will be released as a group.":docs.length===1?"The document will be released after server-side revalidation of approvals, training, PDF verification, and its stamped controlled copy. The release transaction also supersedes the prior revision.":"All documents will be released together after server-side revalidation of approvals, training, PDF verification, and staged stamped controlled copies. The release transaction also supersedes prior revisions."}</p><button type="button" disabled={!allReady||releasing||!effectiveDate||dci?.status!=="release_ready"} onClick={()=>void releasePackage()} style={{padding:"10px 16px",fontWeight:700}}>{releasing?"Preparing and releasing...":docs.length===1?"Release Document":"Release all documents together"}</button>{releaseMessage?<p role="status">{releaseMessage}</p>:null}</section>
  </>}
 </main>;
}
