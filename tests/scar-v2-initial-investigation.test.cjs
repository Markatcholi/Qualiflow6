const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs'),vm=require('node:vm'),ts=require('typescript');
const h={};
const read=p=>fs.readFileSync(p,'utf8');
vm.runInNewContext(ts.transpileModule(read('lib/scarV2Response.ts'),{compilerOptions:{module:ts.ModuleKind.CommonJS}}).outputText,{exports:h});
const sql=read('docs/staged/scar-portal-v2-initial-investigation.sql');
const route=read('app/supplier-portal/v2-response/route.ts');
const portal=read('app/supplier-portal/page.tsx');
const internal=read('app/supplier-quality/scars/[id]/ScarPortalIssuance.tsx');
function fn(name){const i=sql.toLowerCase().indexOf('function '+name+'(');assert.ok(i>=0);const sub=sql.slice(i);const marker=sub.match(/AS (\$\$|\$function\$)/i)?.[1];assert.ok(marker);const start=sub.indexOf(marker);return sub.slice(0,sub.indexOf(marker,start+marker.length)+marker.length);}
test('separate required response fields and strict actual calendar dates',()=>{
 const a=h.normalizeV2Response('initial_response',{supplier_decision:'accepted',supplier_owner_name:'Supplier Owner',supplier_owner_email:'owner@example.test',containment:' hold ',immediate_correction:'inspect',affected_scope:'lot 2'});
 assert.equal(a.containment,'hold');assert.equal(h.v2ResponseComplete('initial_response',a),true);
 assert.equal(h.v2ResponseComplete('initial_response',h.normalizeV2Response('initial_response',{containment:'hold'})),false);
 assert.equal(h.normalizeV2Response('initial_response',{root_cause:'wrong phase'}),null);
 assert.equal(h.normalizeV2Response('investigation',{proposed_completion_date:'2027-02-30'}),null);
 assert.equal(h.v2ValidDate('2028-02-29'),true);assert.equal(h.v2ValidDate('2027-02-29'),false);
 assert.equal(h.v2ResponseComplete('investigation',h.normalizeV2Response('investigation',{investigation:'review',root_cause:'fixture',corrective_actions:'replace',proposed_completion_date:'2027-03-01'})),true);
 assert.equal(h.normalizeV2Response('initial_response',{containment:42}),null);
 assert.equal(h.normalizeV2Response('initial_response',{containment:'x'.repeat(6001)}),null);
});
test('phase/cycle and owner deadline labels are independent; no fixed duration',()=>{
 const state={stage:'v2_initial_pending',initial_response_cycle:2,investigation_cycle:1,initial_response_due_date:'2027-01-15',investigation_due_date:'2027-02-14'};
 assert.equal(h.v2ActivePhase(state.stage),'initial_response');
 assert.equal(h.v2Cycle(state,'initial_response'),2);
 assert.equal(h.v2Due(state,'investigation'),'2027-02-14');
 assert.equal(h.v2Editable('v2_initial_review','initial_response'),false);
 assert.equal(h.v2Editable('v2_investigation_pending','initial_response'),false);
 assert.equal(h.v2NextDueLabel('initial_response','accepted'),'Investigation Due By');
 assert.equal(h.v2NextDueLabel('investigation','accepted'),'Implementation Due By');
 assert.equal(h.v2NextDueLabel('investigation','returned'),'Revised Investigation Due By');
});
test('existing version remains default, activation or conversion is not performed',()=>{
 assert.match(sql,/workflow_version smallint not null default 1/);
 assert.match(sql,/workflow_version=1 and stage in \('draft','plan_pending'/);
 assert.match(sql,/workflow_version=2 and stage in \('draft','v2_initial_pending'/);
 assert.doesNotMatch(sql,/insert into public.scar_permission_activation|set workflow_version\s*=|update public.scars/i);
 const issue=fn('public.qualisphere_scar_prepare_invitation');
 assert.match(issue,/case c.workflow_version when 2 then 'v2_initial_pending' else 'plan_pending' end/);
 assert.match(issue,/initial_response_due_date=case when c.workflow_version=2 then p_plan_due_date else null end/);
 assert.match(issue,/new_grant:=true;valid_days:=30/);
 assert.match(portal,/record.workflow_version!==2&&<SupplierPlan/);
 assert.match(internal,/state.workflow_version!==2&&<ScarPortalPlanReview/);
});
test('supplier mutation derives case and grant from locked session, signs exact cycle with due date and evidence',()=>{
 const f=fn('public.qualisphere_supplier_write_v2_response');
 assert.match(f,/lock_response_context\(p_session_digest\)/);
 assert.match(f,/v2_response_editable\(c.scar_id,c.tenant_id,p_phase,p_cycle\)/);
 assert.match(f,/p_attested is distinct from true/);
 assert.match(f,/insert into qualisphere_supplier_portal.supplier_submissions/);
 assert.match(f,/signature_meaning,response_due_date/);
 assert.match(f,/x.out_grant,p_phase,p_cycle,cleaned,x.out_email,signer/);
 assert.match(f,/where scar_id=c.scar_id and tenant_id=c.tenant_id and grant_id=x.out_grant/);
 assert.doesNotMatch(f,/update qualisphere_supplier_portal.supplier_submissions|delete from qualisphere_supplier_portal.supplier_submissions|due<current_date/);
 assert.match(route,/request.headers.get\("origin"\)===portalSiteOrigin/);
 assert.match(route,/p_session_digest:session/);
 assert.doesNotMatch(route,/p_scar_id:body|p_tenant_id:body|p_grant_id:body/);
});
test('owner approval or return requires signed decision and explicit date; investigation cannot skip agreement',()=>{
 const f=fn('public.qualisphere_scar_review_v2_response');
 assert.match(f,/auth.uid\(\)/);
 assert.match(f,/scar.view','scar.own','scar.review/);
 assert.match(f,/c.owner_email is distinct from actor and not \(perms @> array\['scar.coordinate'\]/);
 assert.match(f,/p_next_due_date is null or not isfinite\(p_next_due_date\) or p_next_due_date<current_date/);
 assert.match(f,/p_attested is distinct from true/);
 assert.match(f,/p_decision='returned' and feedback is null/);
 assert.match(f,/supplier_submissions.phase=response_phase and supplier_submissions.cycle=response_cycle/);
 assert.match(f,/next_due_date,signature_meaning/);
 assert.match(f,/initial_response_cycle=initial_response_cycle\+1/);
 assert.match(f,/investigation_cycle=investigation_cycle\+1/);
 assert.match(f,/next_stage:='v2_effectiveness_proposal_pending'/);
 assert.doesNotMatch(f,/next_stage:='implementation_pending'/);
});
test('supplier projection is limited to current grant, no internal notes; evidence checks exact editable cycle',()=>{
 const history=fn('qualisphere_supplier_portal.v2_response_history'),state=fn('public.qualisphere_supplier_v2_response_state');
 assert.match(history,/p_internal or s.grant_id=p_grant/);
 assert.match(history,/case when p_internal then jsonb_build_object\('internal_notes'/);
 assert.match(state,/v2_response_history\(c.scar_id,c.tenant_id,x.grant_id,false\)/);
 assert.match(state,/d.grant_id=x.grant_id/);
 for(const name of ['reserve_evidence','finalize_evidence','discard_evidence','evidence_list','evidence_download']){
  assert.match(fn('public.qualisphere_supplier_'+name),/v2_response_editable/);
 }
 assert.match(fn('qualisphere_supplier_portal.v2_response_editable'),/workflow_version=2/);
 assert.match(sql,/grant execute on function public.qualisphere_supplier_v2_response_state\(text\),public.qualisphere_supplier_write_v2_response\(text,text,integer,jsonb,boolean,text,boolean\) to service_role/);
 assert.match(sql,/grant execute on function public.qualisphere_scar_v2_response_internal_state\(uuid,uuid\),public.qualisphere_scar_review_v2_response\(uuid,uuid,uuid,text,date,text,text,boolean\) to authenticated/);
});
