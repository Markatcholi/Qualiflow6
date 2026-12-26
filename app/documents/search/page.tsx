"use client";
import {useEffect,useState} from "react";
import {supabase} from "../../../lib/supabaseClient";
import {resolveControlledDocumentFileUrl} from "../../../lib/controlledDocumentStorage";
import {fetchDocumentAccess,documentPermission,type DocumentAccess} from "../../../lib/documentAccess";
import {repositoryGroup,repositoryFile,missingRepositoryFileLabel,repositoryMasterFile,canReviseRepositoryDocument,canViewDocumentRegister,searchLifecycleStatuses,hasDocumentSearchCriteria,sortDocumentSearchResults,documentNumberKey} from "../../../lib/documentRepository";

type Doc={id:string;document_number:string;title:string;revision:string;status:string;department:string|null;effective_date:string|null;created_at:string|null;controlled_copy_file_path:string|null;controlled_copy_file_url:string|null;file_path:string|null;file_url:string|null};
const fields="id,document_number,title,revision,status,department,effective_date,created_at,controlled_copy_file_path,controlled_copy_file_url,file_path,file_url";
const escapeLike=(value:string)=>value.trim().replace(/[\\%_]/g,character=>"\\"+character);
const contains=(value:string)=>"%"+escapeLike(value)+"%";

export default function SearchDocuments(){
 const [query,setQuery]=useState("");
 const [status,setStatus]=useState("released_superseded");
 const [revision,setRevision]=useState("");
 const [department,setDepartment]=useState("");
 const [departments,setDepartments]=useState<string[]>([]);
 const [docs,setDocs]=useState<Doc[]>([]);
 const [releaseConflicts,setReleaseConflicts]=useState<Set<string>>(new Set());
 const [access,setAccess]=useState<DocumentAccess|null>(null);
 const [tenantId,setTenantId]=useState("");
 const [loading,setLoading]=useState(true);
 const [searching,setSearching]=useState(false);
 const [error,setError]=useState("");
 const [opening,setOpening]=useState<string|null>(null);
 const canCreateDci=documentPermission(access,"document.create")&&documentPermission(access,"document.own");
 const canViewRegister=canViewDocumentRegister(access);
 const showActions=canCreateDci||canViewRegister;
 const hasCriteria=hasDocumentSearchCriteria({query,revision,department});

 useEffect(()=>{let active=true;(async()=>{try{
  const auth=await supabase.auth.getUser();
  if(!auth.data.user?.email)throw new Error("Sign in to search controlled documents.");
  const tenant=await supabase.rpc("qualisphere_current_controlled_documents_tenant");
  if(tenant.error||!tenant.data)throw new Error(tenant.error?.message||"Select an active Company Account.");
  const id=String(tenant.data);
  const permissions=await fetchDocumentAccess(id);
  if(!active)return;
  setAccess(permissions);
  if(!documentPermission(permissions,"document.view"))throw new Error("Document view permission is required.");
  const initialSearch=new URLSearchParams(window.location.search).get("search");
  if(initialSearch)setQuery(initialSearch);
  setTenantId(id);
  // Load only filter choices on entry, not the document register or its file references.
  const options=await supabase.from("controlled_documents").select("department").eq("tenant_id",id);
  if(options.error)throw options.error;
  if(active){
    setDepartments(Array.from(new Set((options.data||[]).map(d=>d.department).filter((v):v is string=>Boolean(v)))).sort());
  }
 }catch(e:any){if(active)setError(e.message||"Unable to search documents.");}finally{if(active)setLoading(false);}})();return()=>{active=false};},[]);

 useEffect(()=>{
  if(!tenantId||!hasCriteria){setDocs([]);setReleaseConflicts(new Set());setSearching(false);return;}
  let active=true;
  setDocs([]);setReleaseConflicts(new Set());setSearching(true);setError("");
  const timer=window.setTimeout(async()=>{try{
    let numbers:string[]|null=null;
    // Match document families first, so a title change does not hide older revisions.
    if(query.trim()){
      const pattern=contains(query);
      const [byNumber,byTitle]=await Promise.all([
        supabase.from("controlled_documents").select("document_number").eq("tenant_id",tenantId).ilike("document_number",pattern),
        supabase.from("controlled_documents").select("document_number").eq("tenant_id",tenantId).ilike("title",pattern)
      ]);
      if(byNumber.error)throw byNumber.error;
      if(byTitle.error)throw byTitle.error;
      numbers=Array.from(new Set([...(byNumber.data||[]),...(byTitle.data||[])].map(d=>String(d.document_number)).filter(Boolean)));
      if(!numbers.length){if(active)setDocs([]);return;}
    }
    let request=supabase.from("controlled_documents").select(fields).eq("tenant_id",tenantId);
    if(numbers)request=request.in("document_number",numbers);
    const statuses=searchLifecycleStatuses(status);
    if(statuses)request=request.in("status",statuses);
    if(status==="nonrelease")request=request.not("status","in","(release,effective,superseded,obsolete,withdrawn)");
    if(revision.trim())request=request.ilike("revision",contains(revision));
    if(department)request=request.eq("department",department);
    const response=await request.order("document_number").order("effective_date",{ascending:false}).order("created_at",{ascending:false});
    if(response.error)throw response.error;
    const matches=(response.data||[]) as Doc[];
    // Check released siblings independently of the selected revision or department filter.
    const families=Array.from(new Set(matches.filter(d=>repositoryGroup(d.status)==="released").map(d=>documentNumberKey(d.document_number))));
    const conflicts=new Set<string>();
    for(let index=0;index<families.length;index+=8){
      const batch=families.slice(index,index+8);
      const counts=await Promise.all(batch.map(async number=>{
        const current=await supabase.from("controlled_documents").select("id").eq("tenant_id",tenantId).ilike("document_number",escapeLike(number)).in("status",["release","effective"]).limit(2);
        if(current.error)throw current.error;
        return [number,(current.data||[]).length] as const;
      }));
      if(!active)return;
      for(const [number,count] of counts)if(count>1)conflicts.add(number);
    }
    if(active){setReleaseConflicts(conflicts);setDocs(sortDocumentSearchResults(matches));}
  }catch(e:any){if(active)setError(e.message||"Unable to search documents.");}finally{if(active)setSearching(false);}},250);
  return()=>{active=false;window.clearTimeout(timer);};
 },[tenantId,hasCriteria,query,status,revision,department]);

 const open=async(doc:Doc,master=false)=>{
   const target=master?repositoryMasterFile(doc,canCreateDci):repositoryFile(doc);
   if(!target)return;
   setError("");
   const tab=window.open("about:blank","_blank");
   if(!tab){setError("Allow pop-ups to open the document.");return;}
   tab.opener=null;
   setOpening(`${doc.id}:${master?"master":"primary"}`);
   try{
     const url=await resolveControlledDocumentFileUrl(target);
     if(!url)throw new Error(master?"Master copy unavailable.":missingRepositoryFileLabel(doc.status));
     tab.location.replace(url);
   }catch(e:any){tab.close();setError(e.message||"Unable to open document.");}finally{setOpening(null);}
 };
 const fieldStyle={padding:10,border:"1px solid #cbd5e1",borderRadius:7,width:"100%",boxSizing:"border-box" as const};
 const numberStyle={background:"transparent",border:0,padding:0,color:"#2563eb",textDecoration:"underline",cursor:"pointer",font:"inherit",textAlign:"left" as const};
 const primaryStyle={background:"#2563eb",color:"white",border:0,borderRadius:7,padding:"9px 12px",fontWeight:700,cursor:"pointer",textDecoration:"none",display:"inline-block"};
 const rowActionStyle={...primaryStyle,fontFamily:"Arial, sans-serif",fontSize:13,fontWeight:400,lineHeight:"normal"};
 if(!loading&&!documentPermission(access,"document.view"))return <main style={{padding:24}}>{error||"Document view permission is required."}</main>;
 return <main style={{maxWidth:1150,margin:"30px auto",padding:24,fontFamily:"Arial,sans-serif"}}>
 <a href="/workspace">← My Workspace</a>
 <div style={{display:"flex",justifyContent:"space-between",alignItems:"center",gap:12,flexWrap:"wrap"}}>
  <h1>Search Controlled Documents</h1>
  {canCreateDci&&<a href="/documents/changes?intent=new" style={primaryStyle}>Create New Document</a>}
 </div>
 <p>Search documents by number, title, status, revision and department. Superseded revisions are not for current use.</p>
 <div style={{display:"grid",gridTemplateColumns:"repeat(auto-fit,minmax(220px,1fr))",gap:14}}>
  <label>Document Number / Title<input value={query} onChange={e=>setQuery(e.target.value)} placeholder="Document number or title" style={fieldStyle}/></label>
  <label>Status<select value={status} onChange={e=>setStatus(e.target.value)} style={fieldStyle}><option value="released_superseded">Released and Superseded</option><option value="release">Current released</option><option value="historical">Historical (not current)</option><option value="nonrelease">In workflow</option><option value="all">All statuses</option></select></label>
  <label>Revision<input value={revision} onChange={e=>setRevision(e.target.value)} placeholder="Revision" style={fieldStyle}/></label>
  <label>Department<select value={department} onChange={e=>setDepartment(e.target.value)} style={fieldStyle}><option value="">All departments</option>{departments.map(v=><option key={v} value={v}>{v}</option>)}</select></label>
 </div>
 {error?<p role="alert" style={{color:"#b91c1c"}}>{error}</p>:null}
 {loading?<p>Loading search filters...</p>:!hasCriteria?<p>Enter a search criterion to find documents.</p>:searching?<p>Searching documents...</p>:docs.length===0?<p>No matching documents found.</p>:<div style={{overflowX:"auto",marginTop:22}}>
  <p>{docs.length} matching document(s)</p>
  <table style={{width:"100%",borderCollapse:"collapse"}}>
   <thead><tr>{["Document","Title","Status","Effective Date",...(showActions?["Action"]:[])].map(h=><th key={h} align="left">{h}</th>)}</tr></thead>
   <tbody>{docs.map(d=>{
    const group=repositoryGroup(d.status),target=repositoryFile(d),master=repositoryMasterFile(d,canCreateDci);
    const hasReleaseConflict=group==="released"&&releaseConflicts.has(documentNumberKey(d.document_number));
    const revise=canReviseRepositoryDocument(d.status,canCreateDci,hasReleaseConflict);
    const historical=group==="historical";
    return <tr key={d.id} style={{borderTop:"1px solid #e2e8f0"}}>
      <td style={{padding:10}}>{target?<button title={target.label} type="button" disabled={opening!==null} onClick={()=>void open(d)} style={numberStyle}>{opening===`${d.id}:primary`?"Opening...":d.document_number+" Rev "+d.revision}</button>:<span title={missingRepositoryFileLabel(d.status)}>{d.document_number} Rev {d.revision}</span>}</td>
      <td>{d.title}</td>
      <td>{historical?<strong style={{color:"#991b1b"}}>{d.status.charAt(0).toUpperCase()+d.status.slice(1)} (not for current use)</strong>:d.status==="release"?"Released":d.status.replaceAll("_"," ")}{hasReleaseConflict&&<div style={{color:"#92400e",fontSize:12}}>Multiple released revisions — confirm current</div>}</td>
      <td>{d.effective_date||"—"}{group==="released"&&d.effective_date&&d.effective_date.slice(0,10)>new Date().toLocaleDateString("en-CA")?<div style={{color:"#92400e",fontSize:12}}>Not yet effective</div>:null}</td>
      {showActions&&<td><div style={{display:"flex",gap:6,flexWrap:"wrap",alignItems:"center"}}>
       {!target&&<span>{missingRepositoryFileLabel(d.status)}</span>}
       {!target&&canViewRegister&&<a href={`/documents?search=${encodeURIComponent(d.document_number)}`}>View in Repository</a>}
       {master&&<button type="button" disabled={opening!==null} onClick={()=>void open(d,true)} style={rowActionStyle}>{opening===`${d.id}:master`?"Opening...":master.label}</button>}
       {revise&&<a href={`/documents/changes?source_document_id=${encodeURIComponent(d.id)}`} style={rowActionStyle}>Revise</a>}
       {target&&!master&&!revise&&<span>—</span>}
      </div></td>}
    </tr>;
   })}</tbody>
  </table>
 </div>}
 </main>;
}
