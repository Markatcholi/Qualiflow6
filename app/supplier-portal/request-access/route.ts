import { NextRequest, NextResponse } from "next/server";
import { supplierPortalDb, portalDigest, randomPortalToken, portalSiteOrigin } from "../../../lib/supplierPortalServer";
import { SCAR_RECOVERY_MESSAGE, validScarRecoveryRequest, scarInviteReferenceSuffix, scarReturnLink } from "../../../lib/scarReturnAccess";

export const runtime="nodejs";
function reply(body:Record<string,unknown>,status=200){
 return NextResponse.json(body,{status,headers:{"Cache-Control":"no-store","Referrer-Policy":"no-referrer"}});
}
const generic=()=>reply({message:SCAR_RECOVERY_MESSAGE});
export async function POST(request:NextRequest){
 try{
  const origin=portalSiteOrigin();
  if(request.headers.get("origin")!==origin)return reply({error:"Request not permitted."},403);
  if(Number(request.headers.get("content-length")||0)>2048||!request.headers.get("content-type")?.includes("application/json"))return generic();
  const body=await request.json().catch(()=>null);
  if(!validScarRecoveryRequest(body?.reference,body?.email))return generic();
  const apiKey=process.env.RESEND_API_KEY,from=process.env.RESEND_FROM_EMAIL;
  if(!apiKey||!from)return reply({error:"Access link service unavailable. Please retry later."},503);
  const db=supplierPortalDb(),token=randomPortalToken();
  const {data:access,error}=await db.rpc("qualisphere_supplier_request_access",{
   p_reference:body.reference,p_email:body.email.trim(),p_token_digest:portalDigest(token),
  });
  // Do not reveal existence, recipient details, rate limit status or database
  // errors. Never send to the address supplied by the caller; use the locked
  // current grant returned by the service-only RPC.
  if(error||!access?.challenge_id)return generic();
  const link=origin+"/supplier-portal#invite="+token+scarInviteReferenceSuffix(access.recovery_reference);
  const returnLink=scarReturnLink(origin,access.recovery_reference);
  let sent=false;
  try{
   const response=await fetch("https://api.resend.com/emails",{
    method:"POST",headers:{Authorization:"Bearer "+apiKey,"Content-Type":"application/json","Idempotency-Key":"scar-recovery-"+access.challenge_id},
    body:JSON.stringify({from,to:[access.recipient],subject:"QualiSphere — Secure supplier access link",
     text:access.company_name+" — "+access.scar_number+"\n\nYour requested secure supplier portal link:\n"+link+
      "\n\nThis link expires in 24 hours and can only be used once."+
      (returnLink?"\n\nTo request another link later: "+returnLink:"")}),
    signal:AbortSignal.timeout(8000),
   });
   sent=response.ok;
  }catch{/* Generic response; attempt remains rate limited. */}
  await db.rpc("qualisphere_scar_invitation_delivery",{p_challenge_id:access.challenge_id,p_sent:sent});
  return generic();
 }catch{
  // A malformed request or transient backend failure must not disclose whether
  // the reference/email pair exists.
  return generic();
 }
}
