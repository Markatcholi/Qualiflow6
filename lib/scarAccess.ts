import { supabase } from "./supabaseClient";

export const SCAR_PERMISSIONS = [
  "scar.view", "scar.coordinate", "scar.create", "scar.own", "scar.issue",
  "scar.review", "scar.verify", "scar.approve",
] as const;
export type ScarPermission = typeof SCAR_PERMISSIONS[number];
export type ScarAccess = { enforced: boolean; permissions: string[] };
export const deniedScarAccess: ScarAccess = { enforced: true, permissions: [] };

// Strict helper for the new workflow: an unactivated legacy tenant does not acquire
// any new SCAR capability by default, and role names never grant authority.
export function hasScarPermission(access: ScarAccess, permission: ScarPermission): boolean {
  return access.permissions.includes("scar.view") && access.permissions.includes(permission);
}

export async function fetchScarAccess(tenantId: string): Promise<ScarAccess> {
  if (!tenantId.trim()) throw new Error("Active Company Account is required.");
  const { data, error } = await supabase.rpc("qualisphere_scar_access", { p_tenant_id: tenantId });
  if (error || !data || typeof data.enforced !== "boolean" || !Array.isArray(data.permissions)) {
    throw new Error(error?.message || "Unable to verify SCAR permissions.");
  }
  return { enforced: data.enforced, permissions: data.permissions.filter((value: unknown): value is string => typeof value === "string") };
}
