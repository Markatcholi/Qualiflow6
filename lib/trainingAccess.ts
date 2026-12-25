import { supabase } from "./supabaseClient";

export type TrainingAccess = { enforced: boolean; permissions: string[] };

export async function fetchTrainingAccess(tenantId: string): Promise<TrainingAccess> {
  const {data,error} = await supabase.rpc("qualisphere_training_access", {p_tenant_id:tenantId});
  if(error || !data || typeof data.enforced !== "boolean" || !Array.isArray(data.permissions)) {
    return {enforced:true,permissions:[]};
  }
  return {enforced:data.enforced,permissions:data.permissions};
}

export async function trainingCan(tenantId: string, permission: string): Promise<boolean> {
  const access=await fetchTrainingAccess(tenantId);
  if(permission==="training.complete_own") return !access.enforced || access.permissions.includes(permission);
  if(access.enforced) return access.permissions.includes("training.view") && access.permissions.includes(permission);
  const {data,error}=await supabase.rpc("qualisphere_training_is_coordinator",{p_tenant:tenantId});
  return !error && data===true;
}
