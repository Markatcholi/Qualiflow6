import {NextRequest,NextResponse} from "next/server";
import {supplierPortalDb,portalDigest,validPortalToken,PORTAL_COOKIE} from "../../../lib/supplierPortalServer";
export const runtime="nodejs";
function reply(body:Record<string,unknown>,status=200){return NextResponse.json(body,{status,headers:{"Cache-Control":"no-store","Referrer-Policy":"no-referrer"}});}
export async function GET(request:NextRequest){
 const token=request.cookies.get(PORTAL_COOKIE)?.value;
 if(!validPortalToken(token))return reply({error:"Supplier session unavailable."},401);
 try{
  const {data,error}=await supplierPortalDb().rpc("qualisphere_supplier_v2_finalization_state",{p_session_digest:portalDigest(token)});
  if(error)return reply({error:"Unable to load SCAR verification status."},503);
  if(!data)return reply({error:"Verification status unavailable for this session."},401);
  return reply({state:data});
 }catch{return reply({error:"Supplier portal unavailable."},503);}
}
