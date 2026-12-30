"use client";

import { useEffect, useState } from "react";
import { useParams, useSearchParams } from "next/navigation";
import Link from "next/link";
import { supabase } from "../../../../../../lib/supabaseClient";
import { canRespondToAuditFinding, decideAuditFindingVerification, deniedAuditAccess, deniedAuditEscalation, fetchAuditEscalationOptions, createAuditFindingEscalation, fetchAuditAccess, hasAuditPermission, submitAuditFindingResponse } from "../../../../../../lib/auditAccess";

export default function AuditFindingTaskPage() {
  const params = useParams<{ id: string; findingId: string }>();
  const search = useSearchParams();
  const taskId = search.get("taskId") || "";
  const [audit,setAudit]=useState<any>(null);
  const [finding,setFinding]=useState<any>(null);
  const [task,setTask]=useState<any>(null);
  const [email,setEmail]=useState("");
  const [response,setResponse]=useState({auditee_response:"",correction:"",corrective_action:""});
  const [message,setMessage]=useState("");
  const [verificationNotes,setVerificationNotes]=useState("");
  const [escalationJustification,setEscalationJustification]=useState("");
  const [escalationOptions,setEscalationOptions]=useState(deniedAuditEscalation);
  const [capaOwner,setCapaOwner]=useState("");
  const [escalationBusy,setEscalationBusy]=useState(false);
  const [submitting,setSubmitting]=useState(false);
  const [uploading,setUploading]=useState(false);
  const [responseSaveState,setResponseSaveState]=useState("");
  const [verificationSaveState,setVerificationSaveState]=useState("");
  const [loaded,setLoaded]=useState(false);
  const [access,setAccess]=useState(deniedAuditAccess);
  const unlocked=!!audit && (!access.enforced || (!audit.is_locked && audit.status!=="closed" && audit.closure_approval_status!=="pending"));
  const canRespond=unlocked && task?.task_type==="audit_finding_response" && task?.status==="pending" &&
    String(task.assigned_to_email||"").trim().toLowerCase()===email && canRespondToAuditFinding(access,finding?.finding_owner,email,finding?.finding_status) && ["open","returned_for_action"].includes(finding?.finding_status) && Number(task.audit_response_cycle||1)===Number(finding?.response_cycle||1);
  const canVerify=unlocked && task?.task_type==="audit_finding_verification" && task?.status==="pending" &&
    (!access.enforced || (hasAuditPermission(access,"audit.verify") && String(audit?.lead_auditor_email||"").trim().toLowerCase()===email && String(task.assigned_to_email||"").trim().toLowerCase()===email && finding?.finding_status==="response_submitted"));

  const uploadResponseEvidence=async(files:FileList|null)=>{
    if(!files?.length||!finding||!audit||!canRespond) return;
    setUploading(true);
    try {
      const existing=Array.isArray(finding.response_attachments)?finding.response_attachments:[];
      const added:any[]=[];
      for(const file of Array.from(files)){
        const safe=file.name.replace(/[^a-zA-Z0-9._-]/g,"_");
        const path=`tenant/${finding.tenant_id}/audits/${audit.id}/findings/${finding.id}/response/${Date.now()}-${safe}`;
        const {error:ue}=await supabase.storage.from("audit-evidence").upload(path,file,{upsert:false});
        if(ue) throw ue;
        added.push({file_name:file.name,storage_path:path,uploaded_by:email,uploaded_at:new Date().toISOString(),category:"finding_response"});
      }
      const next=[...existing,...added];
      const {error}=await supabase.from("audit_findings").update({response_attachments:next}).eq("id",finding.id).eq("tenant_id",finding.tenant_id);
      if(error) throw error;
      await supabase.rpc("qualisphere_add_audit_log",{p_entity_type:"audit_finding",p_entity_id:finding.id,p_action:"audit_finding_response_evidence_uploaded",p_details:`${added.length} response evidence attachment(s) uploaded by ${email}.`});
      setFinding((current:any)=>current?{...current,response_attachments:next}:current);
      setMessage(`${added.length} response evidence attachment(s) uploaded. Your response draft has been preserved.`);
    } catch(e:any){setMessage(e?.message||"Evidence upload failed.");} finally {setUploading(false);}
  };
  const openAttachment=async(a:any)=>{
    const {data,error}=await supabase.storage.from("audit-evidence").createSignedUrl(a.storage_path,300);
    if(error)return setMessage(error.message);
    window.open(data.signedUrl,"_blank","noopener,noreferrer");
  };

  const load=async()=>{
    setLoaded(false);
    const {data:user}=await supabase.auth.getUser();
    const current=String(user?.user?.email||"").toLowerCase(); setEmail(current);
    if(!current||!taskId) return setMessage("A valid signed-in task assignment is required.");
    const tenantId=window.localStorage.getItem("qualisphere_active_tenant_id")||"";
    if(!tenantId) return setMessage("Select an active Company Account.");
    let verifiedAccess;
    try { verifiedAccess=await fetchAuditAccess(tenantId); if(!hasAuditPermission(verifiedAccess,"audit.view")) throw new Error("Audit view permission is required."); }
    catch(e:any){setAccess(deniedAuditAccess);setTask(null);setAudit(null);setFinding(null);return setMessage(e?.message||"Unable to verify Audit permissions.");}
    setAccess(verifiedAccess);
    const {data:t,error:te}=await supabase.from("approval_tasks").select("*").eq("id",taskId).eq("entity_type","audit_finding").eq("entity_id",params.findingId).eq("assigned_to_email",current).maybeSingle();
    if(te||!t||!["audit_finding_response","audit_finding_verification"].includes(t.task_type)) {setTask(null);return setMessage("This Audit Finding task is not assigned to the logged-in user.");}
    setTask(t);
    const {data:f,error:fe}=await supabase.from("audit_findings").select("*").eq("id",params.findingId).eq("audit_id",params.id).eq("tenant_id",tenantId).maybeSingle();
    if(fe||!f) {setFinding(null);return setMessage("Audit Finding is not available in your active company.");}
    setFinding(f);
    setResponse({auditee_response:f.auditee_response||"",correction:f.correction||"",corrective_action:f.corrective_action||""});
    setVerificationNotes(f.verification_draft_notes||""); setEscalationJustification(f.escalation_justification||"");
    const {data:a,error:ae}=await supabase.from("audits").select("id,audit_number,audit_title,audit_type,audit_scope,audit_criteria,lead_auditor,lead_auditor_email,tenant_id,status,is_locked,closure_approval_status").eq("id",params.id).eq("tenant_id",f.tenant_id).maybeSingle();
    if(ae||!a){setAudit(null);return setMessage("Audit record is not available.");}
    setAudit(a);setLoaded(true);
    setEscalationOptions(deniedAuditEscalation);
    if(verifiedAccess.enforced && t.task_type==="audit_finding_response" && t.status==="pending" && canRespondToAuditFinding(verifiedAccess,f.finding_owner,current,f.finding_status)){
      try {setEscalationOptions(await fetchAuditEscalationOptions(tenantId,a.id));}
      catch(e:any){setMessage(e?.message||"Unable to load escalation permissions.");}
    }
  };
  useEffect(()=>{void load();},[params.id,params.findingId,taskId]);

  useEffect(()=>{
    if(!loaded||!finding||!canRespond)return;
    setResponseSaveState("Saving…");
    const timer=window.setTimeout(async()=>{
      const {error}=await supabase.from("audit_findings").update({
        auditee_response:response.auditee_response,
        correction:response.correction,
        corrective_action:response.corrective_action||null,
        response_draft_updated_at:new Date().toISOString()
      }).eq("id",finding.id).eq("tenant_id",finding.tenant_id);
      setResponseSaveState(error?`Save failed: ${error.message}`:"Saved");
    },700);
    return()=>window.clearTimeout(timer);
  },[response.auditee_response,response.correction,response.corrective_action,loaded,canRespond]);

  useEffect(()=>{
    if(!loaded||!finding||!canVerify)return;
    setVerificationSaveState("Saving…");
    const timer=window.setTimeout(async()=>{
      const {error}=await supabase.from("audit_findings").update({
        verification_draft_notes:verificationNotes,
        verification_draft_updated_at:new Date().toISOString()
      }).eq("id",finding.id).eq("tenant_id",finding.tenant_id);
      setVerificationSaveState(error?`Save failed: ${error.message}`:"Saved");
    },700);
    return()=>window.clearTimeout(timer);
  },[verificationNotes,loaded,canVerify]);

  const submit=async()=>{
    if(!canRespond || submitting || uploading || escalationBusy) return setMessage("Assigned pending Finding Owner response permission is required.");
    if(task.task_type!=="audit_finding_response") return setMessage("This task is not a Finding Response assignment.");
    if(!response.auditee_response.trim()||!response.correction.trim()) return setMessage("Auditee Response and Correction / Immediate Action are required.");
    if(finding.finding_severity!=="observation"&&!response.corrective_action.trim()) return setMessage("Corrective Action is required for Minor and Major Findings.");
    if(finding.finding_severity==="major" && !finding.linked_capa_id && !finding.linked_scar_id && !escalationJustification.trim()) return setMessage("Complete the major-finding escalation evaluation before submitting the response.");
    setSubmitting(true);
    try {
    if(escalationJustification.trim()!==String(finding.escalation_justification||"").trim()){
      if(!await saveEscalationJustification()) return;
    }
    if(access.enforced){
      try {await submitAuditFindingResponse(finding.tenant_id,audit.id,finding.id,task.id,response);setMessage("Response submitted for Lead Auditor verification.");await load();}
      catch(e:any){setMessage(e?.message||"Response submission failed.");}
      return;
    }
    const now=new Date().toISOString();
    const cycle=Number(finding.response_cycle||1);
    const snapshot={cycle,auditee_response:response.auditee_response.trim(),correction:response.correction.trim(),corrective_action:response.corrective_action.trim()||null,response_attachments:Array.isArray(finding.response_attachments)?finding.response_attachments:[],escalation_justification:escalationJustification.trim()||null,linked_capa_id:finding.linked_capa_id||null,linked_scar_id:finding.linked_scar_id||null,submitted_by:email,submitted_at:now};
    const {error}=await supabase.from("audit_findings").update({auditee_response:response.auditee_response.trim(),correction:response.correction.trim(),corrective_action:response.corrective_action.trim()||null,finding_status:"response_submitted"}).eq("id",finding.id).eq("tenant_id",finding.tenant_id);
    if(error)return setMessage(error.message);
    await supabase.from("approval_tasks").update({status:"completed",completed_by:email,completed_at:now,completion_comment:"Finding response submitted for Lead Auditor verification.",audit_response_snapshot:snapshot,audit_response_cycle:cycle}).eq("id",task.id).eq("assigned_to_email",email);
    const verifier=String(audit?.lead_auditor_email||"").toLowerCase();
    if(!verifier)return setMessage("Response saved, but Lead Auditor Email is missing. Contact the Audit Owner.");
    const {data:existing}=await supabase.from("approval_tasks").select("id").eq("entity_type","audit_finding").eq("entity_id",finding.id).eq("task_type","audit_finding_verification").eq("status","pending").maybeSingle();
    if(!existing){const {error:ve}=await supabase.from("approval_tasks").insert({entity_type:"audit_finding",entity_id:finding.id,task_type:"audit_finding_verification",required_function:"Lead Auditor",assigned_to_email:verifier,assigned_by_email:email,status:"pending",due_date:finding.response_due_date||null,record_number:audit.audit_number,task_title:`Audit Finding Response Verification — ${audit.audit_number}`,task_instructions:`Review response cycle ${cycle}, correction, corrective action, evidence, and escalation evaluation for finding: ${finding.finding_title}.`,audit_response_snapshot:snapshot,audit_response_cycle:cycle});if(ve)return setMessage(ve.message);}
    await supabase.rpc("qualisphere_add_audit_log",{p_entity_type:"audit_finding",p_entity_id:finding.id,p_action:"audit_finding_response_submitted",p_details:`Finding response submitted by assigned Finding Owner ${email} for Lead Auditor verification.`});
    setTask((current:any)=>current?{...current,status:"completed",audit_response_snapshot:snapshot,audit_response_cycle:cycle}:current);
    setFinding((current:any)=>current?{...current,auditee_response:response.auditee_response.trim(),correction:response.correction.trim(),corrective_action:response.corrective_action.trim()||null,finding_status:"response_submitted"}:current);
    setMessage("Response submitted for Lead Auditor verification.");
    } finally {setSubmitting(false);}
  };

  const saveEscalationJustification=async()=>{
    if(!canRespond){setMessage("Only the assigned Finding Owner can update escalation evaluation.");return false;}
    const justification=escalationJustification.trim()||null;
    const {error}=await supabase.from("audit_findings").update({escalation_justification:justification,
      ...(!finding.linked_scar_id?{scar_evaluation_outcome:justification?"not_opened_with_justification":null}:{}),
      ...(!finding.linked_capa_id?{capa_evaluation_outcome:justification?"not_opened_with_justification":null}:{})
    }).eq("id",finding.id).eq("tenant_id",finding.tenant_id);
    if(error){setMessage(error.message);return false;}
    await supabase.rpc("qualisphere_add_audit_log",{p_entity_type:"audit_finding",p_entity_id:finding.id,p_action:"audit_finding_escalation_evaluation_updated",p_details:`Escalation evaluation updated by assigned Finding Owner ${email}.`});
    setFinding((current:any)=>current?{...current,escalation_justification:justification}:current);
    setMessage("Escalation evaluation saved.");
    return true;
  };
  const createEscalation=async(kind:"capa"|"scar")=>{
    if(!canRespond || escalationBusy || submitting || !access.enforced || !(kind==="capa"?escalationOptions.capa_allowed && escalationOptions.capa_owners.includes(capaOwner):escalationOptions.scar_allowed))return;
    if(!window.confirm(`Create a linked ${kind.toUpperCase()} from this finding?`))return;
    setEscalationBusy(true);
    try {
      const child=await createAuditFindingEscalation(finding.tenant_id,audit.id,finding.id,kind,kind==="capa"?capaOwner:null);
      setFinding((current:any)=>({...current,[kind==="capa"?"linked_capa_id":"linked_scar_id"]:child}));
      setMessage(`Linked ${kind.toUpperCase()} created.`);
    }catch(e:any){setMessage(e?.message||"Linked escalation creation failed.");}finally{setEscalationBusy(false);}
  };

  const verify=async(decision:"accept"|"return")=>{
    if(!canVerify) return setMessage("Assigned pending Lead Auditor verification permission is required.");
    if(finding.finding_status!=="response_submitted") return setMessage("A submitted Finding Response is required before response verification.");
    const notes=verificationNotes.trim(); if(!notes)return setMessage("Verification Notes are required.");
    const escalationComplete=!!finding.linked_scar_id||!!finding.linked_capa_id||!!String(finding.escalation_justification||"").trim();
    if(decision==="accept"&&finding.finding_severity==="major"&&!escalationComplete)return setMessage("Major Finding requires linked CAPA/SCAR or a saved risk-based justification before response verification.");
    if(access.enforced){
      try {await decideAuditFindingVerification(finding.tenant_id,audit.id,finding.id,task.id,decision,notes);setMessage(decision==="accept"?"Finding response verified and finding closed.":"Finding returned to the Finding Owner for additional action.");await load();}
      catch(e:any){setMessage(e?.message||"Finding verification failed.");}
      return;
    }
    const now=new Date().toISOString();
    const update=decision==="accept"?{verification_notes:notes,verification_draft_notes:null,verification_draft_updated_at:null,verified_by:email,verified_at:now,finding_status:"closed",closed_at:now}:{verification_draft_notes:null,verification_draft_updated_at:null,verified_by:null,verified_at:null,finding_status:"returned_for_action",closed_at:null};
    const {error}=await supabase.from("audit_findings").update(update).eq("id",finding.id).eq("tenant_id",finding.tenant_id); if(error)return setMessage(error.message);
    const {error:taskError}=await supabase.from("approval_tasks").update({status:decision==="accept"?"completed":"rejected",approver_comment:notes,signed_by:email,signed_at:now,signature_meaning:decision==="accept"?"Audit finding response verified and accepted.":"Audit finding response returned for additional action."}).eq("id",task.id).eq("assigned_to_email",email); if(taskError)return setMessage(taskError.message);
    if(decision==="return"){
      const nextCycle=Math.max(Number(finding.response_cycle||1),Number(task.audit_response_cycle||1))+1;
      const prior=task.audit_response_snapshot||{auditee_response:finding.auditee_response,correction:finding.correction,corrective_action:finding.corrective_action,response_attachments:finding.response_attachments};
      const {error:cycleError}=await supabase.from("audit_findings").update({response_cycle:nextCycle,auditee_response:prior.auditee_response||finding.auditee_response||"",correction:prior.correction||finding.correction||"",corrective_action:prior.corrective_action||finding.corrective_action||null,response_attachments:Array.isArray(prior.response_attachments)?prior.response_attachments:(Array.isArray(finding.response_attachments)?finding.response_attachments:[]),response_draft_updated_at:null}).eq("id",finding.id).eq("tenant_id",finding.tenant_id);
      if(cycleError)return setMessage(`Finding was returned, but the new response cycle could not be opened: ${cycleError.message}`);
      setFinding((current:any)=>current?{...current,response_cycle:nextCycle,auditee_response:prior.auditee_response||current.auditee_response||"",correction:prior.correction||current.correction||"",corrective_action:prior.corrective_action||current.corrective_action||null,response_attachments:Array.isArray(prior.response_attachments)?prior.response_attachments:(current.response_attachments||[])}:current);
      const owner=String(finding.finding_owner||"").trim().toLowerCase();
      if(!owner)return setMessage("Finding returned, but Finding Owner email is missing.");
      const {data:existing,error:existingError}=await supabase.from("approval_tasks").select("id").eq("entity_type","audit_finding").eq("entity_id",finding.id).eq("task_type","audit_finding_response").eq("status","pending").maybeSingle();
      if(existingError)return setMessage(`Finding was returned, but QualiSphere could not check the Finding Owner task: ${existingError.message}`);
      if(existing){
        const {error:existingUpdateError}=await supabase.from("approval_tasks").update({audit_response_cycle:nextCycle,task_instructions:`Finding returned by Lead Auditor for additional action. A new Response Cycle ${nextCycle} has been opened. Previous submitted response has been carried forward as the editable starting point for revision; the prior submitted cycle remains preserved in history. Response Verification Notes: ${notes}`}).eq("id",existing.id);
        if(existingUpdateError)return setMessage(`Finding was returned, but the existing Finding Owner task could not be moved to Response Cycle ${nextCycle}: ${existingUpdateError.message}`);
      } else {
        const {error:re}=await supabase.from("approval_tasks").insert({entity_type:"audit_finding",entity_id:finding.id,task_type:"audit_finding_response",required_function:"Finding Owner",assigned_to_email:owner,assigned_by_email:email,status:"pending",due_date:finding.response_due_date||null,record_number:audit.audit_number,task_title:`Audit Finding Response — ${audit.audit_number}`,task_instructions:`Finding returned by Lead Auditor for additional action. A new Response Cycle ${nextCycle} has been opened. Previous submitted response has been carried forward as the editable starting point for revision; the prior submitted cycle remains preserved in history. Response Verification Notes: ${notes}`,audit_response_cycle:nextCycle});
        if(re)return setMessage(`Finding was returned, but the Finding Owner Workspace task could not be created: ${re.message}`);
      }
    }
    await supabase.rpc("qualisphere_add_audit_log",{p_entity_type:"audit_finding",p_entity_id:finding.id,p_action:decision==="accept"?"audit_finding_verified_closed":"audit_finding_returned_for_action",p_details:decision==="accept"?`Finding response verified and finding closed by ${email}. Verification: ${notes}`:`Finding returned for additional action by ${email}. Verification: ${notes}`});
    setMessage(decision==="accept"?"Finding response verified and finding closed.":"Finding returned to the Finding Owner for additional action."); await load();
  };

  if(!task||!finding||!audit)return <main style={page}><h1>Audit Finding Task</h1><p>{message||"Loading assigned finding..."}</p></main>;
  const responseTask=task.task_type==="audit_finding_response";
  const priorSnapshot=task.audit_response_snapshot||null;
  const showEscalation=canRespond?finding:(priorSnapshot && Object.prototype.hasOwnProperty.call(priorSnapshot,"escalation_justification")?priorSnapshot:finding);
  const escalationSection=<section style={card}><h2>Escalation Evaluation</h2>
    <p><b>Linked SCAR:</b> {showEscalation.linked_scar_id||"Not opened"}</p>
    <p><b>Linked CAPA:</b> {showEscalation.linked_capa_id||"Not opened"}</p>
    {canRespond?<>{access.enforced?<div style={{display:"flex",gap:8,flexWrap:"wrap",alignItems:"center"}}>
      {!finding.linked_scar_id&&escalationOptions.scar_allowed&&<button disabled={escalationBusy||submitting} onClick={()=>void createEscalation("scar")}>Create Linked SCAR</button>}
      {!finding.linked_capa_id&&escalationOptions.capa_allowed&&<><label>CAPA Owner <select value={capaOwner} onChange={e=>setCapaOwner(e.target.value)}><option value="">Select CAPA Owner</option>{escalationOptions.capa_owners.map(owner=><option key={owner} value={owner}>{owner}</option>)}</select></label><button disabled={escalationBusy||submitting||!capaOwner} onClick={()=>void createEscalation("capa")}>Create Linked CAPA</button></>}
    </div>:<p><Link href={`/audits/${audit.id}`}>Open Audit to create a linked CAPA or SCAR</Link></p>}
    <label>Risk-Based Justification if SCAR/CAPA is Not Opened</label><textarea style={field} rows={4} disabled={submitting||escalationBusy} value={escalationJustification} onChange={e=>setEscalationJustification(e.target.value)}/>
    <button type="button" disabled={submitting||escalationBusy} onClick={async()=>{setEscalationBusy(true);try{await saveEscalationJustification();}finally{setEscalationBusy(false);}}}>Save Escalation Justification</button>
    {finding.finding_severity==="major"&&<p>Major findings require a linked CAPA/SCAR or risk-based justification before submission.</p>}</>:<p><b>Risk-Based Justification:</b> {showEscalation.escalation_justification||"N/A"}</p>}
  </section>;
  return <main style={page}>
    <Link href="/workspace">← Back to My Workspace</Link>
    <h1>Audit Finding Task</h1>
    <section style={card}><h2>{audit.audit_number} — {audit.audit_title}</h2><p><b>Audit Type:</b> {audit.audit_type||"N/A"}</p><p><b>Audit Scope:</b> {audit.audit_scope||"N/A"}</p><p><b>Audit Criteria:</b> {audit.audit_criteria||"N/A"}</p><p><b>Lead Auditor:</b> {audit.lead_auditor||"N/A"}</p></section>
    <section style={card}><h2>{finding.finding_title}</h2><p><b>Classification:</b> {finding.finding_severity}</p><p><b>Requirement / Clause:</b> {finding.clause_reference}</p><p><b>Objective Evidence:</b> {finding.evidence}</p><p><b>Finding Objective Evidence Attachments:</b></p>{Array.isArray(finding.finding_attachments)&&finding.finding_attachments.length>0?finding.finding_attachments.map((a:any,i:number)=><div key={i}><button type="button" onClick={()=>openAttachment(a)}>{a.file_name||"Open attachment"}</button></div>):<p>N/A</p>}<p><b>Finding:</b> {finding.finding_description}</p><p><b>Finding Owner:</b> {finding.finding_owner}</p><p><b>Response Due:</b> {finding.response_due_date||"N/A"}</p>{task.task_instructions&&<><p><b>Task Instructions:</b></p><div style={instructionBox}>{task.task_instructions}</div></>}</section>
    {responseTask?<><section style={card}><h2>Finding Response / Corrective Action — Cycle {task.audit_response_cycle||finding.response_cycle||1}</h2>{String(task.task_instructions||"").includes("Finding returned by Lead Auditor")&&<p style={{background:"#eff6ff",padding:10,borderRadius:8}}><b>Revision cycle:</b> Update the carried-forward response below using the Lead Auditor instructions. The prior submitted cycle remains preserved in history.</p>}<label>Auditee Response</label><textarea style={field} rows={4} disabled={!canRespond} value={response.auditee_response} onChange={e=>setResponse({...response,auditee_response:e.target.value})}/><label>Correction / Immediate Action</label><textarea style={field} rows={4} disabled={!canRespond} value={response.correction} onChange={e=>setResponse({...response,correction:e.target.value})}/><label>Corrective Action{finding.finding_severity==="observation"?" (Optional for Observation)":""}</label><textarea style={field} rows={4} disabled={!canRespond} value={response.corrective_action} onChange={e=>setResponse({...response,corrective_action:e.target.value})}/>
      <label><b>Response / Corrective Action Evidence</b></label>
      {Array.isArray(finding.response_attachments)&&finding.response_attachments.length>0?<div style={instructionBox}>{finding.response_attachments.map((a:any,i:number)=><div key={i}><button type="button" onClick={()=>openAttachment(a)}>{a.file_name||"Open attachment"}</button></div>)}</div>:<p>No response evidence attached.</p>}
      {canRespond&&<input type="file" multiple disabled={uploading} onChange={e=>void uploadResponseEvidence(e.target.files)}/>}
      {uploading&&<p>Uploading evidence...</p>}<p style={{fontSize:13,color:responseSaveState.startsWith("Save failed")?"#b91c1c":"#475569"}}>{responseSaveState}</p>
      </section>{escalationSection}{canRespond?<button onClick={submit} disabled={submitting||uploading||escalationBusy} style={{...button,marginTop:16}}>Submit Response for Verification</button>:<p><b>Status:</b> {task.status}</p>}</>:<><section style={card}><h2>Submitted Finding Response</h2><p><b>Auditee Response:</b> {finding.auditee_response||"N/A"}</p><p><b>Correction / Immediate Action:</b> {finding.correction||"N/A"}</p><p><b>Corrective Action:</b> {finding.corrective_action||"N/A"}</p><p><b>Response / Corrective Action Evidence:</b></p>{Array.isArray(finding.response_attachments)&&finding.response_attachments.length>0?finding.response_attachments.map((a:any,i:number)=><div key={i}><button type="button" onClick={()=>openAttachment(a)}>{a.file_name||"Open attachment"}</button></div>):<p>N/A</p>}</section>{escalationSection}<section style={card}><h2>Response Verification</h2>{task.task_type==="audit_finding_verification"&&task.task_instructions?.includes("Response Verification Notes:")&&<><p><b>Previous Response Verification / Return Reason:</b></p><div style={instructionBox}>{task.task_instructions.split("Response Verification Notes:").slice(1).join("Response Verification Notes:").trim()}</div></>}<label>Verification Notes</label><textarea style={field} rows={4} disabled={!canVerify} value={verificationNotes} onChange={e=>setVerificationNotes(e.target.value)}/><p style={{fontSize:13,color:verificationSaveState.startsWith("Save failed")?"#b91c1c":"#475569"}}>{verificationSaveState}</p>{canVerify?<div style={{display:"flex",gap:8,flexWrap:"wrap"}}><button onClick={()=>verify("accept")} style={button}>Accept & Close Finding</button><button onClick={()=>verify("return")}>Return for Additional Action</button></div>:<p><b>Status:</b> {task.status}</p>}</section></>}
    {message&&<p><b>{message}</b></p>}
  </main>;
}
const page:React.CSSProperties={maxWidth:1000,margin:"0 auto",padding:24,fontFamily:"Arial, sans-serif"};
const card:React.CSSProperties={border:"1px solid #dbe3ee",borderRadius:12,padding:18,marginTop:16,background:"#fff"};
const field:React.CSSProperties={display:"block",width:"100%",boxSizing:"border-box",padding:10,margin:"6px 0 14px",border:"1px solid #cbd5e1",borderRadius:8};
const instructionBox:React.CSSProperties={whiteSpace:"pre-wrap",background:"#f8fafc",border:"1px solid #cbd5e1",borderRadius:8,padding:12,marginTop:6,marginBottom:8};
const button:React.CSSProperties={background:"#2563eb",color:"#fff",border:0,borderRadius:8,padding:"10px 14px",fontWeight:800,cursor:"pointer"};
