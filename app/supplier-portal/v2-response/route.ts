import { NextRequest,NextResponse } from "next/server";
import { supplierPortalDb,portalDigest,validPortalToken,portalSiteOrigin,PORTAL_COOKIE } from "../../../lib/supplierPortalServer";
import { isV2Phase,normalizeV2Response,v2ResponseComplete } from "../../../lib/scarV2Response";
import { validEvidenceCycle } from "../../../lib/scarEvidence";
export const runtime="nodejs";
function reply(body:Record<string,unknown>,status=200){return NextResponse.json(body,{status,headers:{"Cache-Control":"no-store","Referrer-Policy":"no-referrer"}});}
function sameOrigin(request:NextRequest){try{return request.headers.get("origin")===portalSiteOrigin();}catch{return false;}}
function digest(request:NextRequest){const token=request.cookies.get(PORTAL_COOKIE)?.value;return validPortalToken(token)?portalDigest(token):null;}
export async function GET(request:NextRequest){
 const session=digest(request);if(!session)return reply({error:"Supplier session unavailable."},401);
 try{
  const {data,error}=await supplierPortalDb().rpc("qualisphere_supplier_v2_response_state",{p_session_digest:session});
  if(error)return reply({error:"Unable to load SCAR response."},503);
  if(!data)return reply({error:"Response unavailable for this session."},401);
  return reply({state:data});
 }catch{return reply({error:"Supplier portal unavailable."},503);}
}
export async function POST(request:NextRequest){
 if(!sameOrigin(request))return reply({error:"Request not permitted."},403);
 const session=digest(request);if(!session)return reply({error:"Supplier session unavailable."},401);
 try{
  const raw=await request.text();if(raw.length>60000)return reply({error:"Response exceeds size limit."},413);
  let body:any;try{body=JSON.parse(raw);}catch{return reply({error:"Valid response required."},400);}
  if(!body||typeof body!=="object"||!isV2Phase(body.phase)||!validEvidenceCycle(body.cycle)||!["save","submit"].includes(body.action))return reply({error:"Valid phase, cycle and action required."},400);
  const response=normalizeV2Response(body.phase,body.response),submit=body.action==="submit",signer=typeof body.signerName==="string"?body.signerName.trim():"";
  if(!response||(submit&&(!v2ResponseComplete(body.phase,response)||!signer||signer.length>200||body.attested!==true)))return reply({error:"Complete the required response fields and electronic signature."},400);
  const {data,error}=await supplierPortalDb().rpc("qualisphere_supplier_write_v2_response",{p_session_digest:session,p_phase:body.phase,p_cycle:body.cycle,p_response:response,p_submit:submit,p_signer_name:submit?signer:null,p_attested:submit&&body.attested===true});
  if(error){
   if(error.code==="42501")return reply({error:"Supplier session unavailable or expired."},401);
   if(["55000","23505"].includes(error.code))return reply({error:"Response stage changed or evidence is pending. Refresh the SCAR."},409);
   if(["22023","22007","22008"].includes(error.code))return reply({error:"Check the required fields, date and signature."},400);
   return reply({error:"Unable to save the response."},503);
  }
  return reply({result:data});
 }catch{return reply({error:"Supplier portal unavailable."},503);}
}
