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
