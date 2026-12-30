import "server-only";
import { createHash } from "node:crypto";
import { NextResponse } from "next/server";
import { supplierPortalDb } from "./supplierPortalServer";
import { SCAR_EVIDENCE_BUCKET, SCAR_EVIDENCE_LIMIT, safeEvidenceName } from "./scarEvidence";

type EvidenceMeta={object_key:string;name:string;media_type:string;byte_size:number;sha256:string};
export async function downloadScarEvidence(meta:EvidenceMeta) {
  if(!meta||typeof meta.object_key!=="string"||!safeEvidenceName(meta.name)||!Number.isInteger(meta.byte_size)||meta.byte_size<1||meta.byte_size>SCAR_EVIDENCE_LIMIT)
    return NextResponse.json({error:"Evidence unavailable."},{status:404,headers:{"Cache-Control":"no-store"}});
  const {data,error}=await supplierPortalDb().storage.from(SCAR_EVIDENCE_BUCKET).download(meta.object_key);
  if(error||!data||data.size!==meta.byte_size)return NextResponse.json({error:"Evidence unavailable."},{status:404,headers:{"Cache-Control":"no-store"}});
  const bytes=await data.arrayBuffer();
  if(createHash("sha256").update(Buffer.from(bytes)).digest("hex")!==meta.sha256)
    return NextResponse.json({error:"Evidence integrity verification failed."},{status:409,headers:{"Cache-Control":"no-store"}});
  const encoded=encodeURIComponent(meta.name).replace(/['()*]/g,c=>"%"+c.charCodeAt(0).toString(16).toUpperCase());
  return new NextResponse(bytes,{headers:{"Content-Type":"application/octet-stream","Content-Disposition":"attachment; filename=\"evidence\"; filename*=UTF-8''"+encoded,
    "Cache-Control":"private, no-store","Referrer-Policy":"no-referrer","X-Content-Type-Options":"nosniff"}});
}
