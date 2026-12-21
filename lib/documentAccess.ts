import { supabase } from "./supabaseClient";

export type DocumentAccess = { enforced: boolean; permissions: string[] };

export async function fetchDocumentAccess(tenantId?: string | null): Promise<DocumentAccess> {
  const { data, error } = await supabase.rpc("qualisphere_document_access", { p_tenant_id: tenantId || null });
  if (error || !data || typeof data.enforced !== "boolean" || !Array.isArray(data.permissions)) {
    return { enforced: true, permissions: [] };
  }
  return { enforced: data.enforced, permissions: data.permissions };
}

export function documentPermission(access: DocumentAccess | null, permission: string): boolean {
  return !!access && (!access.enforced || (access.permissions.includes("document.view") && access.permissions.includes(permission)));
}
