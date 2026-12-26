import { supabase } from "./supabaseClient";

export type EquipmentFunctionalAccess = { enforced: boolean; permissions: string[] };
export const deniedEquipmentAccess: EquipmentFunctionalAccess = { enforced: true, permissions: [] };

export function hasEquipmentPermission(access: EquipmentFunctionalAccess, permission: string) {
  return !access.enforced || (access.permissions.includes("equipment.view") && access.permissions.includes(permission));
}

export async function fetchEquipmentAccess(tenantId: string): Promise<EquipmentFunctionalAccess> {
  const { data, error } = await supabase.rpc("qualisphere_equipment_access", { p_tenant_id: tenantId });
  if (error || !data || typeof data.enforced !== "boolean" || !Array.isArray(data.permissions)) {
    throw new Error(error?.message || "Unable to verify Equipment permissions.");
  }
  return { enforced: data.enforced, permissions: data.permissions };
}

export async function resolveEquipmentTenant() {
  const { data, error } = await supabase.auth.getUser();
  if (error || !data.user?.email) throw new Error("Sign in to access Equipment.");
  const email = data.user.email.trim().toLowerCase();
  const activeCompanyId = window.localStorage.getItem("qualisphere_active_tenant_id") || "";
  let query = supabase.from("tenant_memberships").select("tenant_id,tenants!inner(status)")
    .eq("user_email", email).eq("membership_status", "active").eq("tenants.status", "active");
  if (activeCompanyId) query = query.eq("tenant_id", activeCompanyId);
  const { data: memberships, error: membershipError } = await query;
  if (membershipError || memberships?.length !== 1) throw new Error("Select an active Company Account in My Workspace.");
  return memberships[0].tenant_id as string;
}

export async function equipmentOwnerEligible(tenantId: string, email: string) {
  const { data, error } = await supabase.rpc("qualisphere_equipment_owner_assignment_allowed", {
    p_tenant_id: tenantId, p_email: email.trim().toLowerCase()
  });
  if (error) throw new Error(error.message);
  return data === true;
}
