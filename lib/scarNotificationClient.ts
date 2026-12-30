import { supabase } from "./supabaseClient";
// Best-effort kick after a successful workflow transaction. The daily cron
// independently processes pending outbox jobs if the browser disconnects.
export async function dispatchScarUpdate(tenantId:string,scarId:string):Promise<boolean>{
 try{
  const {data}=await supabase.auth.getSession();
  if(!data.session?.access_token)return false;
  const response=await fetch("/api/scar/notifications",{method:"POST",
   headers:{"Content-Type":"application/json",Authorization:"Bearer "+data.session.access_token},
   body:JSON.stringify({tenantId,scarId}),signal:AbortSignal.timeout(25000)});
  return response.ok;
 }catch{return false;}
}
