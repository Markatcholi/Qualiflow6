const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs'),vm=require('node:vm'),ts=require('typescript');
const read=p=>fs.readFileSync(p,'utf8');
const lib='lib/scarV2Signature.ts',dir='app/supplier-quality/scars/[id]/';
const exportsObj={};
vm.runInNewContext(ts.transpileModule(read(lib),{compilerOptions:{module:ts.ModuleKind.CommonJS}}).outputText,{
 exports:exportsObj,require:()=>({signatureMatches:(actor,email,attested)=>!!actor.trim()&&actor.trim().toLowerCase()===email.trim().toLowerCase()&&attested===true}),Date,Intl});
const sql=read('docs/staged/scar-portal-v2-consistent-internal-signatures.sql');
const functions=['qualisphere_scar_review_v2_response','qualisphere_scar_sign_v2_effectiveness_agreement','qualisphere_scar_review_v2_implementation','qualisphere_scar_complete_v2_effectiveness','qualisphere_scar_decide_v2_closure'];
test('explicit current approval date, matching authenticated email and attestation are all required',()=>{
 const now=new Date(2027,0,2,23,15),today=exportsObj.scarApprovalToday(now),valid=exportsObj.scarApprovalSignatureValid;
 assert.equal(today,'2027-01-02');
 assert.equal(valid('owner@example.test',' OWNER@example.test ',today,true,now),true);
 for(const [actor,email,date,attested] of [['owner@example.test','',today,true],['owner@example.test','other@example.test',today,true],['','',today,true],['owner@example.test','owner@example.test','',true],['owner@example.test','owner@example.test','2027-01-01',true],['owner@example.test','owner@example.test','2027-01-03',true],['owner@example.test','owner@example.test',today,false]]){
  assert.equal(valid(actor,email,date,attested,now),false);
 }
});
test('one shared signature component is wired in all six internal phases with date and email in all five RPCs',()=>{
 const shared=read(dir+'ScarV2Signature.tsx');
 assert.match(shared,/Approver Email<input type="email"/);assert.match(shared,/Approval Date<input type="date" required min=\{today\} max=\{today\}/);
 assert.match(shared,/setEmail\(e.target.value\);setAttested\(false\)/);
 assert.match(shared,/setDate\(e.target.value\);setAttested\(false\)/);
 const files=['ScarPortalV2ResponseReview.tsx','ScarPortalV2EffectivenessReview.tsx','ScarPortalV2DeliveryReview.tsx','ScarPortalV2Finalization.tsx'];
 let forms=0,rpcs=0;
 for(const f of files){
  const c=read(dir+f);forms+=(c.match(/<ScarV2Signature /g)||[]).length;
  rpcs+=(c.match(/p_signature_email:signature.trim\(\),p_signature_date:signatureDate,p_signature_timezone:scarApprovalTimezone\(\),p_attested:attested/g)||[]).length;
  assert.match(c,/scarApprovalSignatureValid\(actor,signature,signatureDate,attested\)/);
 }
 assert.equal(forms,5);assert.equal(rpcs,5);
 const parent=read(dir+'ScarPortalIssuance.tsx');
 for(const component of ['ScarPortalV2ResponseReview','ScarPortalV2EffectivenessReview','ScarPortalV2DeliveryReview'])assert.match(parent,new RegExp('<'+component+'[^>]*actor=\\{actor\\}'));
});
test('database enforces signature using authenticated identity and trusted clock; no employee bypass of prior overloads',()=>{
 assert.match(sql,/auth.users u where u.id=auth.uid\(\)/);
 assert.match(sql,/lower\(trim\(p_signature_email\)\) is distinct from actor/);
 assert.match(sql,/p_attested is distinct from true/);
 assert.match(sql,/pg_catalog.pg_timezone_names/);
 assert.match(sql,/p_signature_date is distinct from pg_catalog.timezone\(p_signature_timezone,now\(\)\)::date/);
 for(const n of functions){
  assert.match(sql,new RegExp('revoke all on function public\\.'+n+'\\([^\\n]+\\) from public,anon,authenticated,service_role;'));
  const f=sql.slice(sql.indexOf('create function public.'+n+'('));
  const body=f.slice(0,f.indexOf('end $$;'));
  assert.match(body,/scar_validate_internal_signature\(p_signature_email,p_signature_date,p_signature_timezone,p_attested\)/);
  assert.match(body,new RegExp('result:=public\\.'+n+'\\('));
  assert.match(body,/scar_record_internal_signature\(/);
  assert.match(f,new RegExp('grant execute on function public\\.'+n+'\\([^\\n]+\\) to authenticated;'));
 }
 assert.match(sql,/'v2_internal_signature_confirmed'/);assert.match(sql,/'approval_date',p_signature_date/);assert.match(sql,/'signed_at',now\(\)/);
 assert.doesNotMatch(sql,/update public.scars|update qualisphere_supplier_portal.scar_cases|update qualisphere_supplier_portal.supplier_submissions|insert into public.scar_permission_activation|alter table/i);
});
