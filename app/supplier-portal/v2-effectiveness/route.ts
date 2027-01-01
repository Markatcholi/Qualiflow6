import {NextRequest,NextResponse} from "next/server";
import {supplierPortalDb,portalDigest,validPortalToken,portalSiteOrigin,PORTAL_COOKIE} from "../../../lib/supplierPortalServer";
import {normalizeV2EffectivenessProposal,V2_SUPPLIER_CHECK_FIELDS} from "../../../lib/scarV2Effectiveness";
import {SCAR_UUID,validEvidenceCycle} from "../../../lib/scarEvidence";
export const runtime="nodejs";
function reply(body:Record<string,unknown>,status=200){return NextResponse.json(body,{status,headers:{"Cache-Control":"no-store","Referrer-Policy":"no-referrer"}});}
function sameOrigin(request:NextRequest){try{return request.headers.get("origin")===portalSiteOrigin();}catch{return false;}}
function digest(request:NextRequest){const token=request.cookies.get(PORTAL_COOKIE)?.value;return validPortalToken(token)?portalDigest(token):null;}
export async function GET(request:NextRequest){
 const session=digest(request);if(!session)return reply({error:"Supplier session unavailable."},401);
 try{const {data,error}=await supplierPortalDb().rpc("qualisphere_supplier_v2_effectiveness_state",{p_session_digest:session});if(error)return reply({error:"Unable to load effectiveness plan."},503);if(!data)return reply({error:"Effectiveness plan unavailable for this session."},401);return reply({state:data});}
 catch{return reply({error:"Supplier portal unavailable."},503);}
}
export async function POST(request:NextRequest){
 if(!sameOrigin(request))return reply({error:"Request not permitted."},403);
 const session=digest(request);if(!session)return reply({error:"Supplier session unavailable."},401);
 try{
  const raw=await request.text();if(raw.length>100000)return reply({error:"Response exceeds size limit."},413);
  let body:any;try{body=JSON.parse(raw);}catch{return reply({error:"Valid response required."},400);}
  if(!body||typeof body!=="object"||Array.isArray(body))return reply({error:"Valid response required."},400);
  const signer=typeof body.signerName==="string"?body.signerName.trim():"";
  const db=supplierPortalDb();let result;
  if(body.action==="save_proposal"||body.action==="submit_proposal"){
   const protocol=normalizeV2EffectivenessProposal(body.protocol),submit=body.action==="submit_proposal";
   if(!validEvidenceCycle(body.cycle)||!protocol||(submit&&(!signer||signer.length>200||body.attested!==true||!V2_SUPPLIER_CHECK_FIELDS.every(([k])=>!!protocol[k]))))return reply({error:"Complete proposal fields and signature."},400);
   result=await db.rpc("qualisphere_supplier_write_v2_effectiveness_proposal",{p_session_digest:session,p_cycle:body.cycle,p_protocol:protocol,p_submit:submit,p_signer_name:submit?signer:null,p_attested:submit&&body.attested===true});
  }else if(body.action==="sign_agreement"){
   const comments=typeof body.comments==="string"?body.comments.trim():"";
   if(typeof body.agreementId!=="string"||!SCAR_UUID.test(body.agreementId)||!validEvidenceCycle(body.version)||!["accepted","returned"].includes(body.decision)||!signer||signer.length>200||body.attested!==true||comments.length>6000||(body.decision==="returned"&&!comments))return reply({error:"Valid signed decision and return comments required."},400);
   result=await db.rpc("qualisphere_supplier_sign_v2_effectiveness_agreement",{p_session_digest:session,p_agreement_id:body.agreementId,p_version:body.version,p_decision:body.decision,p_comments:comments||null,p_signer_name:signer,p_attested:true});
  }else return reply({error:"Valid effectiveness action required."},400);
  if(result.error){
   if(result.error.code==="42501")return reply({error:"Supplier session unavailable or expired."},401);
   if(["55000","23505"].includes(result.error.code))return reply({error:"Stage or agreement version changed, or an evidence upload is pending. Refresh."},409);
   if(["22023","22007","22008"].includes(result.error.code))return reply({error:"Complete the required fields, signature and effectiveness Due By (on or after Implementation Due By)."},400);
   return reply({error:"Unable to save effectiveness response."},503);
  }
  return reply({result:result.data});
 }catch{return reply({error:"Supplier portal unavailable."},503);}
}
