import { NextRequest, NextResponse } from "next/server";
import { createHash } from "node:crypto";
import { supplierPortalDb, portalDigest, validPortalToken, portalSiteOrigin, PORTAL_COOKIE } from "../../../lib/supplierPortalServer";
import { SCAR_EVIDENCE_BUCKET, SCAR_EVIDENCE_LIMIT, SCAR_UUID, evidenceMediaType, isEvidencePhase, validEvidenceCycle } from "../../../lib/scarEvidence";
import { downloadScarEvidence } from "../../../lib/scarEvidenceServer";

export const runtime="nodejs";
function reply(body:Record<string,unknown>,status=200){return NextResponse.json(body,{status,headers:{"Cache-Control":"no-store","Referrer-Policy":"no-referrer"}});}
function sameOrigin(request:NextRequest){try{return request.headers.get("origin")===portalSiteOrigin();}catch{return false;}}
function sessionDigest(request:NextRequest){const token=request.cookies.get(PORTAL_COOKIE)?.value;return validPortalToken(token)?portalDigest(token):null;}

export async function GET(request:NextRequest){
  const digest=sessionDigest(request);
  if(!digest)return reply({error:"Supplier session unavailable."},401);
  try{
    const db=supplierPortalDb(),params=request.nextUrl.searchParams,id=params.get("id");
    if(id){
      if(!SCAR_UUID.test(id))return reply({error:"Evidence unavailable."},404);
      const {data,error}=await db.rpc("qualisphere_supplier_evidence_download",{p_session_digest:digest,p_attachment_id:id});
      if(error||!data)return reply({error:"Evidence unavailable."},404);
      return await downloadScarEvidence(data);
    }
    const phase=params.get("phase"),cycle=Number(params.get("cycle"));
    if(!isEvidencePhase(phase)||!validEvidenceCycle(cycle))return reply({error:"Valid response cycle required."},400);
    const {data,error}=await db.rpc("qualisphere_supplier_evidence_list",{p_session_digest:digest,p_phase:phase,p_cycle:cycle});
    if(error)return reply({error:"Unable to load evidence."},503);
    if(!data)return reply({error:"Supplier session unavailable."},401);
    return reply({files:data});
  }catch{return reply({error:"Evidence unavailable."},503);}
}

export async function POST(request:NextRequest){
  if(!sameOrigin(request))return reply({error:"Request not permitted."},403);
  const digest=sessionDigest(request);
  if(!digest)return reply({error:"Supplier session unavailable."},401);
  const contentLength=Number(request.headers.get("content-length")||0);
  if(contentLength>SCAR_EVIDENCE_LIMIT+128*1024)return reply({error:"Maximum file size is 3 MB."},413);
  let reservedId:string|null=null;
  let db:ReturnType<typeof supplierPortalDb>;
  try{db=supplierPortalDb();}catch{return reply({error:"Evidence service unavailable."},503);}
  async function abandon(){
    if(!reservedId)return;
    try{
      const {data,error}=await db.rpc("qualisphere_supplier_discard_evidence",{p_session_digest:digest,p_attachment_id:reservedId});
      // Never delete a file unless the database has confirmed it is unsigned and
      // marked abandoned. A lost finalize response might have produced a ready file.
      if(!error&&typeof data==="string")await db.storage.from(SCAR_EVIDENCE_BUCKET).remove([data]);
    }catch{/* inaccessible reservation is retained for later cleanup */}
  }
  try{
    const form=await request.formData(),phase=form.get("phase"),cycle=Number(form.get("cycle")),file=form.get("file");
    if(!isEvidencePhase(phase)||!validEvidenceCycle(cycle)||!(file instanceof File)||file.size<1||file.size>SCAR_EVIDENCE_LIMIT)
      return reply({error:"Select a valid evidence file of up to 3 MB."},400);
    const buffer=Buffer.from(await file.arrayBuffer()),media=evidenceMediaType(file.name,buffer);
    if(!media)return reply({error:"Select a valid PDF, PNG, JPEG, DOCX or XLSX file."},400);
    const {data:reservation,error}=await db.rpc("qualisphere_supplier_reserve_evidence",{
      p_session_digest:digest,p_phase:phase,p_cycle:cycle,p_name:file.name,p_media_type:media,
      p_byte_size:buffer.length,p_sha256:createHash("sha256").update(buffer).digest("hex")
    });
    if(error||!reservation?.id||!reservation.object_key)return reply({error:"Evidence cannot be added. Check the current response cycle and ten-file limit."},409);
    reservedId=reservation.id;
    const upload=await db.storage.from(SCAR_EVIDENCE_BUCKET).upload(reservation.object_key,buffer,{contentType:media,upsert:false,cacheControl:"0"});
    if(upload.error){await abandon();return reply({error:"Evidence upload failed. Try again."},503);}
    const completion=await db.rpc("qualisphere_supplier_finalize_evidence",{p_session_digest:digest,p_attachment_id:reservedId});
    if(completion.error||completion.data!==true){
      // If completion's outcome is uncertain, leave the reservation; refresh
      // shows whether it is ready or pending. Do not discard a valid signed file.
      return reply({error:"Upload could not be confirmed. Refresh evidence and remove or retry the pending upload."},409);
    }
    return reply({uploaded:true});
  }catch{await abandon();return reply({error:"Evidence upload failed."},503);}
}

export async function DELETE(request:NextRequest){
  if(!sameOrigin(request))return reply({error:"Request not permitted."},403);
  const digest=sessionDigest(request),id=request.nextUrl.searchParams.get("id");
  if(!digest)return reply({error:"Supplier session unavailable."},401);
  if(!id||!SCAR_UUID.test(id))return reply({error:"Evidence unavailable."},404);
  try{
    const db=supplierPortalDb();
    const {data,error}=await db.rpc("qualisphere_supplier_discard_evidence",{p_session_digest:digest,p_attachment_id:id});
    if(error||typeof data!=="string")return reply({error:"Only unsigned evidence in the current response can be removed."},409);
    const result=await db.storage.from(SCAR_EVIDENCE_BUCKET).remove([data]);
    return reply({removed:true,cleanupPending:!!result.error});
  }catch{return reply({error:"Evidence could not be removed."},503);}
}
