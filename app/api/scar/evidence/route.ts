import { NextRequest, NextResponse } from "next/server";
import { createClient } from "@supabase/supabase-js";
import { SCAR_UUID } from "../../../../lib/scarEvidence";
import { downloadScarEvidence } from "../../../../lib/scarEvidenceServer";

export const runtime="nodejs";
function reply(status:number){return NextResponse.json({error:"Evidence unavailable."},{status,headers:{"Cache-Control":"no-store"}});}
export async function GET(request:NextRequest){
  const auth=request.headers.get("authorization");
  if(!auth?.startsWith("Bearer "))return reply(401);
  const p=request.nextUrl.searchParams,tenant=p.get("tenantId"),scar=p.get("scarId"),id=p.get("id");
  if(!tenant||!scar||!id||![tenant,scar,id].every(x=>SCAR_UUID.test(x)))return reply(404);
  try{
    const url=process.env.NEXT_PUBLIC_SUPABASE_URL,anon=process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY;
    if(!url||!anon)return reply(503);
    // Execute the authorization RPC as the verified internal employee, not as
    // service_role and never trust an employee identity supplied by the caller.
    const employee=createClient(url,anon,{auth:{persistSession:false,autoRefreshToken:false},global:{headers:{Authorization:auth}}});
    const {data:user,error:authError}=await employee.auth.getUser(auth.slice(7));
    if(authError||!user.user)return reply(401);
    const {data,error}=await employee.rpc("qualisphere_scar_evidence_download",{p_tenant_id:tenant,p_scar_id:scar,p_attachment_id:id});
    if(error||!data)return reply(404);
    return await downloadScarEvidence(data);
  }catch{return reply(503);}
}
