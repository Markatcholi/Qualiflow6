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
