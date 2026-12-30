import { NextRequest,NextResponse } from "next/server";
import { supplierPortalDb } from "../../../../lib/supplierPortalServer";
import { dispatchScarNotifications,scarUuid } from "../../../../lib/scarNotificationServer";

export const runtime="nodejs";
export const dynamic="force-dynamic";
export const maxDuration=60;
function reply(body:Record<string,unknown>,status=200){return NextResponse.json(body,{status,headers:{"Cache-Control":"no-store"}});}
export async function POST(request:NextRequest){
 try{
  const bearer=request.headers.get("authorization");
  if(!bearer?.startsWith("Bearer "))return reply({error:"Sign in required."},401);
  const db=supplierPortalDb();
  const {data:auth,error}=await db.auth.getUser(bearer.slice(7));
  if(error||!auth.user?.email)return reply({error:"Sign in required."},401);
  const body=await request.json();
  if(typeof body?.tenantId!=="string"||!scarUuid.test(body.tenantId)||typeof body?.scarId!=="string"||!scarUuid.test(body.scarId))return reply({error:"Valid SCAR and company required."},400);
  // No supplied email/notification body: the authorized DB outbox is the source.
  const result=await dispatchScarNotifications({tenantId:body.tenantId,scarId:body.scarId,actor:auth.user.email});
  return reply({processed:true,...result});
 }catch{return reply({error:"SCAR notification dispatch unavailable."},503);}
}
