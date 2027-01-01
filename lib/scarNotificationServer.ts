import "server-only";
import { createHmac } from "node:crypto";
import { supplierPortalDb, portalDigest, portalSiteOrigin } from "./supplierPortalServer";
import { scarNotificationEmail } from "./scarNotificationContent";
import { scarReturnLink, scarInviteReferenceSuffix } from "./scarReturnAccess";

type Scope={tenantId:string;scarId:string;actor:string};
const uuid="[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}";
export const scarUuid=new RegExp("^"+uuid+"$","i");
const evidenceKey=new RegExp("^"+uuid+"/"+uuid+"/(?:"+uuid+"/(?:plan|implementation)|internal/effectiveness)/[1-9][0-9]*/"+uuid+"$","i");

function configuration(){
 const apiKey=process.env.RESEND_API_KEY,from=process.env.RESEND_FROM_EMAIL,origin=portalSiteOrigin();
 const separate=process.env.SCAR_NOTIFICATION_TOKEN_SECRET;
 const service=process.env.SUPABASE_SERVICE_ROLE_KEY,cron=process.env.CRON_SECRET;
 if(!apiKey||!from||!service||!cron)throw new Error("SCAR email delivery unavailable.");
 // A dedicated secret is preferred. Otherwise derive a separate HMAC key from
 // the existing server-only service credential and cron secret. Never persist or
 // return the key, and never use this deterministic scheme for manual invitations.
 if(separate&&separate.length<32)throw new Error("SCAR notification secret requires at least 32 characters.");
 const key=separate||createHmac("sha256",service).update("qualisphere/scar-notification/key/v1\0"+cron).digest("base64url");
 return {apiKey,from,origin,key};
}

export async function dispatchScarNotifications(scope?:Scope){
 const {apiKey,from,origin,key}=configuration(),db=supplierPortalDb();
 const {data,error}=await db.rpc("qualisphere_scar_claim_notifications",{
  p_tenant_id:scope?.tenantId||null,p_scar_id:scope?.scarId||null,p_actor:scope?.actor||null,p_limit:scope?5:12,
 });
 if(error||!Array.isArray(data))throw new Error("SCAR notification claims unavailable.");
 let sent=0,failed=0,skipped=0,unconfirmed=0;
 async function process(job:any){
  if(!scarUuid.test(String(job?.id||""))||!scarUuid.test(String(job?.lease_id||""))){skipped++;return;}
  let accepted=false;
  try {
   // Stable per-job token enables Resend idempotency on retry without storing a
   // recoverable raw token. DB rejects digest mismatch, expiry, revoked grants.
   const token=createHmac("sha256",key).update("qualisphere/scar-notification/link/v1\0"+job.id).digest("base64url");
   const {data:message,error:prepareError}=await db.rpc("qualisphere_scar_prepare_notification",{
    p_id:job.id,p_lease_id:job.lease_id,p_token_digest:portalDigest(token),
   });
   if(prepareError)throw new Error("Notification preparation failed.");
   if(!message?.challenge_id){skipped++;return;}
   const content=scarNotificationEmail(message,origin+"/supplier-portal#invite="+token+scarInviteReferenceSuffix(message.recovery_reference),scarReturnLink(origin,message.recovery_reference));
   const response=await fetch("https://api.resend.com/emails",{
    method:"POST",
    headers:{Authorization:"Bearer "+apiKey,"Content-Type":"application/json","Idempotency-Key":"scar-notification-"+job.id},
    body:JSON.stringify({from,to:[message.recipient],...content}),
    signal:AbortSignal.timeout(8000),
   });
   accepted=response.ok;
  }catch{accepted=false;}
  // If the provider acknowledgement or DB status write is uncertain, the lease
  // expires and the same provider idempotency key/payload is retried.
  const {data:recorded,error:finishError}=await db.rpc("qualisphere_scar_finish_notification",{
   p_id:job.id,p_lease_id:job.lease_id,p_sent:accepted,
  });
  if(finishError||recorded!==true){unconfirmed++;return;}
  if(accepted)sent++;else failed++;
 }
 for(let i=0;i<data.length;i+=4)await Promise.all(data.slice(i,i+4).map(process));
 return {claimed:data.length,sent,failed,skipped,unconfirmed};
}

export async function processScarDailyMaintenance(){
 const db=supplierPortalDb();
 const reminders=await db.rpc("qualisphere_scar_enqueue_due_reminders");
 if(reminders.error)throw new Error("SCAR reminder queue unavailable.");
 let delivery:Awaited<ReturnType<typeof dispatchScarNotifications>>|null=null;
 try{delivery=await dispatchScarNotifications();}catch{/* outbox remains pending; cleanup is independent */}
 const {data,error}=await db.rpc("qualisphere_scar_cleanup_candidates",{p_limit:40});
 if(error||!Array.isArray(data))throw new Error("SCAR cleanup candidates unavailable.");
 let cleaned=0,cleanupFailed=0;
 async function cleanup(row:any){
  if(!scarUuid.test(String(row?.id||""))||!["supplier","verification"].includes(row?.kind)||
    typeof row?.object_key!=="string"||!evidenceKey.test(row.object_key)||!row.object_key.endsWith("/"+row.id)){
   cleanupFailed++;return;
  }
  try{
   const removed=await db.storage.from("scar-portal-evidence").remove([row.object_key]);
   if(removed.error){cleanupFailed++;return;}
   const recorded=await db.rpc("qualisphere_scar_cleanup_record",{p_kind:row.kind,p_id:row.id,p_object_key:row.object_key});
   if(recorded.error||recorded.data!==true){cleanupFailed++;return;}
   cleaned++;
  }catch{cleanupFailed++;}
 }
 for(let i=0;i<data.length;i+=8)await Promise.all(data.slice(i,i+8).map(cleanup));
 return {reminders:reminders.data,delivery,deliveryAvailable:delivery!==null,cleaned,cleanupFailed};
}
