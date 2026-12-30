import { NextRequest,NextResponse } from "next/server";
import { createClient } from "@supabase/supabase-js";
import { createHash } from "node:crypto";
import { supplierPortalDb } from "../../../../lib/supplierPortalServer";
import { SCAR_EVIDENCE_BUCKET,SCAR_EVIDENCE_LIMIT,SCAR_UUID,evidenceMediaType,validEvidenceCycle } from "../../../../lib/scarEvidence";
import { downloadScarEvidence } from "../../../../lib/scarEvidenceServer";
export const runtime="nodejs";
function reply(body:Record<string,unknown>,status=200){return NextResponse.json(body,{status,headers:{"Cache-Control":"no-store","Referrer-Policy":"no-referrer"}});}
function validId(v:unknown):v is string{return typeof v==="string"&&SCAR_UUID.test(v);}
async function employeeClient(request:NextRequest){
 const auth=request.headers.get("authorization"),url=process.env.NEXT_PUBLIC_SUPABASE_URL,anon=process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY;
 if(!auth?.startsWith("Bearer ")||!url||!anon)return null;
 const db=createClient(url,anon,{auth:{persistSession:false,autoRefreshToken:false},global:{headers:{Authorization:auth}}});
 const {data,error}=await db.auth.getUser(auth.slice(7));
 return error||!data.user?null:db;
}
export async function GET(request:NextRequest){
 const p=request.nextUrl.searchParams,tenant=p.get("tenantId"),scar=p.get("scarId"),id=p.get("id");
 if(!validId(tenant)||!validId(scar)||!validId(id))return reply({error:"Evidence unavailable."},404);
 try{
  const employee=await employeeClient(request);if(!employee)return reply({error:"Sign in required."},401);
  const {data,error}=await employee.rpc("qualisphere_scar_verification_evidence_download",{p_tenant_id:tenant,p_scar_id:scar,p_attachment_id:id});
  if(error||!data)return reply({error:"Evidence unavailable."},404);
  return await downloadScarEvidence(data);
 }catch{return reply({error:"Evidence unavailable."},503);}
}
export async function POST(request:NextRequest){
 if(Number(request.headers.get("content-length")||0)>SCAR_EVIDENCE_LIMIT+128*1024)return reply({error:"Maximum file size is 3 MB."},413);
 try{
  const employee=await employeeClient(request);if(!employee)return reply({error:"Sign in required."},401);
  const db=supplierPortalDb(),form=await request.formData(),tenant=form.get("tenantId"),scar=form.get("scarId"),cycle=Number(form.get("cycle")),file=form.get("file");
  if(!validId(tenant)||!validId(scar)||!validEvidenceCycle(cycle)||!(file instanceof File)||file.size<1||file.size>SCAR_EVIDENCE_LIMIT)
   return reply({error:"Select a valid evidence file of up to 3 MB."},400);
  const buffer=Buffer.from(await file.arrayBuffer()),media=evidenceMediaType(file.name,buffer);
  if(!media)return reply({error:"Select a valid PDF, PNG, JPEG, DOCX or XLSX file."},400);
  const target={p_tenant_id:tenant,p_scar_id:scar,p_cycle:cycle};
  const {data:reservation,error}=await employee.rpc("qualisphere_scar_reserve_verification_evidence",{
   ...target,p_name:file.name,p_media_type:media,p_byte_size:buffer.length,p_sha256:createHash("sha256").update(buffer).digest("hex")
  });
  if(error||!reservation?.id||!reservation.object_key)return reply({error:"Only the assigned verifier may attach evidence to the current unsigned cycle (ten-file limit)."},409);
  const upload=await db.storage.from(SCAR_EVIDENCE_BUCKET).upload(reservation.object_key,buffer,{contentType:media,upsert:false,cacheControl:"0"});
  if(upload.error){
   const discard=await employee.rpc("qualisphere_scar_discard_verification_evidence",{...target,p_attachment_id:reservation.id});
   if(!discard.error&&typeof discard.data==="string")await db.storage.from(SCAR_EVIDENCE_BUCKET).remove([discard.data]);
   return reply({error:"Evidence upload failed."},503);
  }
  const finish=await employee.rpc("qualisphere_scar_finalize_verification_evidence",{...target,p_attachment_id:reservation.id});
  if(finish.error||finish.data!==true)return reply({error:"Upload could not be confirmed. Refresh evidence and remove or retry the pending upload."},409);
  return reply({uploaded:true});
 }catch{return reply({error:"Evidence upload unavailable."},503);}
}
export async function DELETE(request:NextRequest){
 const p=request.nextUrl.searchParams,tenant=p.get("tenantId"),scar=p.get("scarId"),id=p.get("id"),cycle=Number(p.get("cycle"));
 if(!validId(tenant)||!validId(scar)||!validId(id)||!validEvidenceCycle(cycle))return reply({error:"Evidence unavailable."},404);
 try{
  const employee=await employeeClient(request);if(!employee)return reply({error:"Sign in required."},401);
  const {data,error}=await employee.rpc("qualisphere_scar_discard_verification_evidence",{p_tenant_id:tenant,p_scar_id:scar,p_cycle:cycle,p_attachment_id:id});
  if(error||typeof data!=="string")return reply({error:"Only the assigned verifier may remove unsigned evidence."},409);
  const result=await supplierPortalDb().storage.from(SCAR_EVIDENCE_BUCKET).remove([data]);
  return reply({removed:true,cleanupPending:!!result.error});
 }catch{return reply({error:"Unable to remove evidence."},503);}
}
