import { supabase } from "./supabaseClient";

export type AuditFunctionalAccess = { enforced: boolean; permissions: string[] };
export const deniedAuditAccess: AuditFunctionalAccess = { enforced: true, permissions: [] };

export function hasAuditPermission(access: AuditFunctionalAccess, permission: string) {
  return !access.enforced || (access.permissions.includes("audit.view") && access.permissions.includes(permission));
}

export function canManageAudit(access: AuditFunctionalAccess, ownerEmail: string | null | undefined, actorEmail: string) {
  return !access.enforced || (hasAuditPermission(access, "audit.own") &&
    (hasAuditPermission(access, "audit.coordinate") ||
      (!!actorEmail.trim() && String(ownerEmail || "").trim().toLowerCase() === actorEmail.trim().toLowerCase())));
}

export async function fetchAuditAccess(tenantId: string): Promise<AuditFunctionalAccess> {
  const { data, error } = await supabase.rpc("qualisphere_audit_access", { p_tenant_id: tenantId });
  if (error || !data || typeof data.enforced !== "boolean" || !Array.isArray(data.permissions)) {
    throw new Error(error?.message || "Unable to verify Audit permissions.");
  }
  return { enforced: data.enforced, permissions: data.permissions };
}

export async function fetchEligibleAuditOwners(tenantId: string): Promise<string[]> {
  const { data, error } = await supabase.rpc("qualisphere_audit_eligible_owners", { p_tenant_id: tenantId });
  if (error) throw new Error(error.message);
  return (data || []).map((row: { email: string }) => row.email);
}

export function canRespondToAuditFinding(access: AuditFunctionalAccess, ownerEmail: string | null | undefined, actorEmail: string, status: string | null | undefined) {
  const assigned = !!actorEmail.trim() && String(ownerEmail || "").trim().toLowerCase() === actorEmail.trim().toLowerCase();
  return assigned && (!access.enforced ? status !== "closed" :
    hasAuditPermission(access, "audit.respond") && ["open", "returned_for_action"].includes(String(status || "")));
}

export async function fetchEligibleAuditFindingOwners(tenantId: string, auditId: string): Promise<string[]> {
  const { data, error } = await supabase.rpc("qualisphere_audit_eligible_finding_owners", { p_tenant_id: tenantId, p_audit_id: auditId });
  if (error) throw new Error(error.message);
  return (data || []).map((row: { email: string }) => row.email);
}

export async function submitAuditFindingResponse(tenantId: string, auditId: string, findingId: string, taskId: string | null, response: { auditee_response: string; correction: string; corrective_action: string }) {
  const { error } = await supabase.rpc("qualisphere_submit_audit_finding_response", {
    p_tenant_id: tenantId, p_audit_id: auditId, p_finding_id: findingId, p_task_id: taskId,
    p_response: response.auditee_response, p_correction: response.correction, p_corrective_action: response.corrective_action || null,
  });
  if (error) throw new Error(error.message);
}

export function canVerifyAuditFinding(access: AuditFunctionalAccess, leadEmail: string | null | undefined, actorEmail: string, status: string | null | undefined) {
  return status === "response_submitted" && (!access.enforced ||
    (hasAuditPermission(access,"audit.verify") && !!actorEmail.trim() &&
      String(leadEmail || "").trim().toLowerCase() === actorEmail.trim().toLowerCase()));
}

export async function decideAuditFindingVerification(tenantId:string,auditId:string,findingId:string,taskId:string|null,decision:"accept"|"return",notes:string) {
  const {error}=await supabase.rpc("qualisphere_decide_audit_finding_verification",{
    p_tenant_id:tenantId,p_audit_id:auditId,p_finding_id:findingId,p_task_id:taskId,p_decision:decision,p_notes:notes
  });
  if(error) throw new Error(error.message);
}

export type AuditEscalationOptions = {capa_allowed:boolean;scar_allowed:boolean;capa_owners:string[]};
export const deniedAuditEscalation:AuditEscalationOptions={capa_allowed:false,scar_allowed:false,capa_owners:[]};

export async function fetchAuditEscalationOptions(tenantId:string,auditId:string):Promise<AuditEscalationOptions> {
  const {data,error}=await supabase.rpc("qualisphere_audit_escalation_options",{p_tenant_id:tenantId,p_audit_id:auditId});
  if(error||!data||!Array.isArray(data.capa_owners)) throw new Error(error?.message||"Unable to verify escalation permissions.");
  return {capa_allowed:data.capa_allowed===true,scar_allowed:data.scar_allowed===true,capa_owners:data.capa_owners};
}

export async function createAuditFindingEscalation(tenantId:string,auditId:string,findingId:string,kind:"capa"|"scar",owner:string|null) {
  const {data,error}=await supabase.rpc("qualisphere_create_audit_finding_escalation",{
    p_tenant_id:tenantId,p_audit_id:auditId,p_finding_id:findingId,p_kind:kind,p_capa_owner:owner
  });
  if(error||!data) throw new Error(error?.message||"Unable to create linked escalation record.");
  return data;
}

export function canSubmitAuditClosure(access:AuditFunctionalAccess,audit:any,actorEmail:string) {
  return !access.enforced || (hasAuditPermission(access,"audit.submit") && !!actorEmail.trim() &&
    (hasAuditPermission(access,"audit.coordinate") || String(audit?.owner_email||"").trim().toLowerCase()===actorEmail.trim().toLowerCase()));
}

export function canApproveAuditClosure(access:AuditFunctionalAccess,audit:any,task:any,actorEmail:string) {
  const actor=actorEmail.trim().toLowerCase();
  const email=(value:any)=>String(value||"").trim().toLowerCase();
  if (!actor || !task || task.task_type!=="audit_closure_approval" || task.status!=="pending" ||
      email(task.assigned_to_email)!==actor || audit?.closure_approval_status!=="pending") return false;
  return !access.enforced || (hasAuditPermission(access,"audit.approve") &&
    email(audit.closure_approver_email)===actor && ![audit.owner_email,audit.lead_auditor_email,audit.closure_submitted_by].some(value=>email(value)===actor));
}

export async function fetchEligibleAuditClosureApprovers(tenantId:string,auditId:string):Promise<string[]> {
  const {data,error}=await supabase.rpc("qualisphere_audit_eligible_closure_approvers",{p_tenant_id:tenantId,p_audit_id:auditId});
  if(error) throw new Error(error.message);
  return (data||[]).map((row:{email:string})=>row.email);
}

export async function submitAuditClosure(tenantId:string,auditId:string,approverEmail:string,dueDate:string) {
  const {error}=await supabase.rpc("qualisphere_submit_audit_closure",{p_tenant_id:tenantId,p_audit_id:auditId,p_approver_email:approverEmail,p_due_date:dueDate});
  if(error) throw new Error(error.message);
}

export async function decideAuditClosureApproval(tenantId:string,auditId:string,taskId:string,decision:"approved"|"rejected",comment:string,signatureEmail:string) {
  const {error}=await supabase.rpc("qualisphere_decide_audit_closure",{p_tenant_id:tenantId,p_audit_id:auditId,p_task_id:taskId,p_decision:decision,p_comment:comment,p_signature_email:signatureEmail});
  if(error) throw new Error(error.message);
}

export function auditWorkspaceTaskAllowed(access:AuditFunctionalAccess,task:any,audit:any,finding:any,actorEmail:string) {
  const email=(v:any)=>String(v||"").trim().toLowerCase();
  const actor=email(actorEmail);
  if(!audit || !actor || email(task.assigned_to_email)!==actor || !hasAuditPermission(access,"audit.view")) return false;
  if(!access.enforced || task.status!=="pending") return true;
  const unlocked=!audit.is_locked && audit.status!=="closed" && audit.closure_approval_status!=="pending";
  switch(task.task_type) {
    case "audit_finding_response": return unlocked && !!finding && Number(task.audit_response_cycle||1)===Number(finding.response_cycle||1) &&
      canRespondToAuditFinding(access,finding.finding_owner,actor,finding.finding_status);
    case "audit_finding_verification": return unlocked && !!finding && Number(task.audit_response_cycle||1)===Number(finding.response_cycle||1) &&
      canVerifyAuditFinding(access,audit.lead_auditor_email,actor,finding.finding_status);
    case "audit_closure_approval": return canApproveAuditClosure(access,audit,task,actor);
    case "audit_closure_rework": return unlocked && audit.closure_approval_status==="rejected" && canSubmitAuditClosure(access,audit,actor);
    default: return false;
  }
}

export function auditWorkspaceOwnedAllowed(access:AuditFunctionalAccess,audit:any,tenantId:string,actorEmail:string) {
  if(audit.tenant_id!==tenantId) return false;
  if(!access.enforced) return true;
  return !!actorEmail.trim() && String(audit.owner_email||"").trim().toLowerCase()===actorEmail.trim().toLowerCase() &&
    hasAuditPermission(access,"audit.own") && !audit.is_locked && audit.status!=="closed" && audit.closure_approval_status!=="pending";
}

// Resolve parent records in the selected company, including for users belonging
// to more than one company. Missing/failed lookups fail closed for Audit only.
export async function filterAuditWorkspaceTasks(tenantId:string,access:AuditFunctionalAccess,tasks:any[],actorEmail:string):Promise<any[]> {
  const isFinding=(t:any)=>String(t.entity_type||"").toLowerCase()==="audit_finding";
  const isAudit=(t:any)=>String(t.entity_type||"").toLowerCase()==="audit";
  const auditTasks=tasks.filter(t=>isAudit(t)||isFinding(t));
  if(!auditTasks.length) return tasks;
  const other=tasks.filter(t=>!isAudit(t)&&!isFinding(t));
  if(!tenantId||!hasAuditPermission(access,"audit.view")) return other;
  const findingIds=[...new Set(auditTasks.filter(isFinding).map(t=>t.entity_id).filter(Boolean))];
  const findingRows=findingIds.length ? await supabase.from("audit_findings").select("id,audit_id,finding_owner,finding_status,response_cycle").eq("tenant_id",tenantId).in("id",findingIds) : {data:[],error:null};
  const findings=new Map<string,any>((findingRows.data||[]).map((f:any)=>[String(f.id),f]));
  const ids=[...new Set([...auditTasks.filter(isAudit).map(t=>t.entity_id),...Array.from(findings.values()).map(f=>f.audit_id)].filter(Boolean))];
  const auditRows=ids.length ? await supabase.from("audits").select("id,owner_email,lead_auditor_email,status,is_locked,closure_approval_status,closure_approver_email,closure_submitted_by").eq("tenant_id",tenantId).in("id",ids) : {data:[],error:null};
  const audits=new Map<string,any>((auditRows.data||[]).map((a:any)=>[String(a.id),a]));
  if(findingRows.error||auditRows.error) console.warn("Audit workspace record lookup failed; inaccessible tasks hidden.");
  return tasks.flatMap(t=>{
    if(!isAudit(t)&&!isFinding(t)) return [t];
    const f=isFinding(t)?findings.get(String(t.entity_id)):null;
    const a=audits.get(String(isFinding(t)?f?.audit_id:t.entity_id));
    return auditWorkspaceTaskAllowed(access,t,a,f,actorEmail)?[{...t,parent_audit_id:f?.audit_id}]:[];
  });
}
