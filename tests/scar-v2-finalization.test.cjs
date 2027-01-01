const {test}=require('node:test'),assert=require('node:assert/strict');
const fs=require('node:fs'),vm=require('node:vm'),ts=require('typescript');
const read=p=>fs.readFileSync(p,'utf8');
function load(p,deps={}){const h={};vm.runInNewContext(ts.transpileModule(read(p),{compilerOptions:{module:ts.ModuleKind.CommonJS}}).outputText,{exports:h,require:n=>deps[n]});return h;}
const h=load('lib/scarV2Finalization.ts',{'./scarV2Response':load('lib/scarV2Response.ts')});
const sql=read('docs/staged/scar-portal-v2-finalization.sql'),route=read('app/supplier-portal/v2-finalization/route.ts'),owner=read('app/supplier-quality/scars/[id]/ScarPortalV2Finalization.tsx');
function fn(name){const i=sql.toLowerCase().indexOf('function '+name+'(');assert.ok(i>=0,name);const sub=sql.slice(i),marker=sub.match(/AS (\$\$|\$function\$)/i)?.[1];assert.ok(marker,name);const start=sub.indexOf(marker);return sub.slice(0,sub.indexOf(marker,start+marker.length)+marker.length);}
test('customer applicability and supplier result must both allow an effective determination',()=>{
 for(const [supplier,customer,required,expected] of [
 ['effective','effective',true,true],['effective','not_applicable',false,true],['ineffective','effective',true,false],
 ['effective','ineffective',true,false],['effective','not_applicable',true,false],['effective','effective',false,false],
 ['ineffective','not_applicable',false,false],[null,'effective',true,false],['effective','effective',null,false]
 ]) assert.equal(h.v2OverallEffectiveAllowed(supplier,customer,required),expected);
 assert.equal(h.v2VerificationDateValid('2027-01-15','2027-01-15'),true);
 assert.equal(h.v2VerificationDateValid('2027-01-14','2027-01-15'),false);
 assert.equal(h.v2VerificationDateValid('2027-02-30','2027-01-15'),false);
 assert.equal(h.v2VerificationDateValid('2027-01-15',null),false);
});
test('return routes retain the agreement only for repeat internal verification or unchanged implementation due date',()=>{
 assert.equal(h.v2ReworkRoute('effectiveness','2027-01-30','2027-02-01'),'v2_customer_effectiveness_pending');
 assert.equal(h.v2ReworkRoute('implementation','2027-01-30','2027-01-30'),'v2_implementation_pending');
 assert.equal(h.v2ReworkRoute('implementation','2027-01-30','2027-02-01'),'v2_effectiveness_proposal_pending');
 assert.equal(h.v2ReworkRoute('investigation','2027-01-30','2027-02-01'),'v2_investigation_pending');
 assert.equal(h.v2FinalizationVisible('closed'),true);assert.equal(h.v2FinalizationVisible('v2_initial_pending'),false);
});
test('verification signs exact current records, result review, applicability, actual date and required objective evidence',()=>{
 const f=fn('public.qualisphere_scar_complete_v2_effectiveness');
 assert.match(f,/lock_verification_case\(p_tenant_id,p_scar_id,p_cycle\)/);
 assert.match(f,/p_agreement_id is distinct from protocol_id or p_supplier_result_id is distinct from result_id/);
 assert.match(f,/v2_accepted_implementation/);assert.match(f,/p_attested is distinct from true/);
 assert.match(f,/p_verified_on>current_date/);assert.match(f,/earliest:=s.submitted_at::date/);assert.match(f,/p_verified_on<earliest/);
 assert.match(f,/s.response_snapshot->>'outcome' is distinct from 'effective'/);
 assert.match(f,/p_customer_outcome not in \('effective','not_applicable'\)/);
 assert.match(f,/needs_customer and jsonb_array_length\(manifest\)=0/);
 assert.match(f,/v2_agreement_id,supplier_effectiveness_submission_id,v2_signer_user_id/);
 assert.match(f,/a.id,s.id,auth.uid\(\)/);assert.match(f,/set verification_id=vid/);
 assert.match(f,/v2_restart_investigation/);assert.match(f,/v2_restart_implementation/);
 assert.match(owner,/evidence.ready>0/);assert.match(owner,/p_signature_email:signature.trim\(\)/);
});
test('closure is a separately assigned approval gated on exact effective current verification and atomically mirrored',()=>{
 const gate=fn('qualisphere_supplier_portal.v2_current_effective_verification'),f=fn('public.qualisphere_scar_decide_v2_closure');
 assert.match(gate,/v.cycle=c.effectiveness_cycle and v.outcome='effective'/);
 assert.match(gate,/v.v2_agreement_id=a.id/);assert.match(gate,/v.implementation_submission_id=qualisphere_supplier_portal.v2_accepted_implementation/);
 assert.match(gate,/v.supplier_effectiveness_submission_id=s.id and s.response_snapshot->>'outcome'='effective'/);
 assert.match(gate,/v.customer_required=\(a.protocol->>'customer_required'\)::boolean/);
 assert.match(gate,/v.customer_outcome='effective' and jsonb_array_length\(v.evidence_manifest\)>0/);
 assert.match(f,/scar.view','scar.approve/);assert.match(f,/c.closure_approver_email is distinct from actor/);
 assert.match(f,/p_verification_id is distinct from expected_verification/);
 assert.match(f,/p_attested is distinct from true/);assert.match(f,/set stage='closed',closed_at=stamp,closed_by=actor/);
 assert.match(f,/insert into qualisphere_supplier_portal.closure_write_context/);assert.match(f,/update public.scars set status='closed',scar_status='closed'/);
 assert.match(f,/delete from qualisphere_supplier_portal.closure_write_context/);
});
test('repeat internal verification starts fresh cycles but never changes supplier agreement, submitted results or deadline',()=>{
 const f=fn('public.qualisphere_scar_decide_v2_closure');
 const i=f.indexOf("elsif p_return_to='effectiveness' then"),j=f.indexOf('else\n  if p_return_to',i),branch=f.slice(i,j);
 assert.ok(i>0&&j>i);assert.match(branch,/effectiveness_cycle=effectiveness_cycle\+1,closure_cycle=closure_cycle\+1/);
 assert.match(branch,/customer_verification_due_date=null/);assert.doesNotMatch(branch,/agreed_effectiveness_id|supplier_effectiveness_cycle|implementation_cycle|effectiveness_due_date\s*=/);
 assert.match(f,/v2_restart_investigation/);assert.match(f,/v2_restart_implementation/);
});
test('V2 defaults to eligible owner; delegated internal due date cannot rewrite supplier signed due date; V1 remains guarded',()=>{
 const a=fn('public.qualisphere_scar_assign_finalization'),d=fn('qualisphere_supplier_portal.default_finalization_owner'),l=fn('qualisphere_supplier_portal.lock_verification_case');
 assert.match(d,/new.stage in \('effectiveness_pending','v2_customer_effectiveness_pending'\)/);
 assert.match(d,/new.stage in \('closure_review','v2_closure_review'\)/);
 assert.match(d,/new.owner_email,'scar.verify'/);assert.match(d,/new.owner_email,'scar.approve'/);
 assert.match(a,/effectiveness_due_date=case when c.workflow_version=1 then p_due_date else c.effectiveness_due_date end/);
 assert.match(a,/customer_verification_due_date=case when c.workflow_version=2 then p_due_date/);
 assert.match(l,/c.effectiveness_owner_email is distinct from actor/);assert.match(l,/v2_current_supplier_result/);
 assert.match(fn('public.qualisphere_scar_complete_effectiveness'),/c.workflow_version<>1/);
 assert.match(fn('public.qualisphere_scar_verification_evidence_list'),/v2_customer_effectiveness_pending/);
 assert.match(fn('public.qualisphere_scar_verification_evidence_download'),/v2_customer_effectiveness_pending/);
});
test('supplier read-only projection is current grant scoped, no customer private details, and requires server session',()=>{
 const f=fn('public.qualisphere_supplier_v2_finalization_state');
 assert.match(f,/plan_session_context\(p_session_digest\)/);
 assert.equal((f.match(/sr.grant_id=x.grant_id/g)||[]).length,2);
 assert.match(f,/supplier_feedback/);assert.doesNotMatch(f,/customer_findings|customer_na_reason|evidence_manifest|signed_by|verifier_email|approver_email|comments|supplier_result_review/);
 assert.match(route,/request.cookies.get\(PORTAL_COOKIE\)/);assert.match(route,/p_session_digest:portalDigest\(token\)/);
 assert.doesNotMatch(route,/p_tenant_id|p_scar_id|p_grant_id/);
 assert.match(sql,/grant execute on function public.qualisphere_supplier_v2_finalization_state\(text\) to service_role/);
 assert.match(sql,/public.qualisphere_scar_v2_finalization_internal_state\(uuid,uuid\) to authenticated/);
 assert.doesNotMatch(sql,/insert into public.scar_permission_activation|set workflow_version\s*=/i);
});
