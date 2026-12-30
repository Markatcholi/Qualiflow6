import { NextRequest,NextResponse } from "next/server";
import { processScarDailyMaintenance } from "../../../../lib/scarNotificationServer";
export const runtime="nodejs";
export const dynamic="force-dynamic";
export const maxDuration=60;
export async function GET(request:NextRequest){
 const secret=process.env.CRON_SECRET;
 if(!secret||request.headers.get("authorization")!==`Bearer ${secret}`)return NextResponse.json({error:"Unauthorized"},{status:401});
 try{
  const result=await processScarDailyMaintenance();
  return NextResponse.json(result,{status:result.deliveryAvailable?200:503,headers:{"Cache-Control":"no-store"}});
 }catch{return NextResponse.json({error:"SCAR maintenance unavailable."},{status:503});}
}
