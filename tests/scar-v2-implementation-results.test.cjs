const {test}=require('node:test'),assert=require('node:assert/strict');
const fs=require('node:fs'),vm=require('node:vm'),ts=require('typescript');
const read=p=>fs.readFileSync(p,'utf8');
function load(p,deps={}){const h={};vm.runInNewContext(ts.transpileModule(read(p),{compilerOptions:{module:ts.ModuleKind.CommonJS}}).outputText,{exports:h,require:n=>deps[n]});return h;}
const h=load('lib/scarV2Delivery.ts',{'./scarV2Response':load('lib/scarV2Response.ts')});
const sql=read('docs/staged/scar-portal-v2-implementation-results.sql'),route=read('app/supplier-portal/v2-delivery/route.ts'),supplier=read('app/supplier-portal/SupplierV2Delivery.tsx'),owner=read('app/supplier-quality/scars/[id]/ScarPortalV2DeliveryReview.tsx');
function fn(name){const i=sql.toLowerCase().indexOf('function '+name+'(');assert.ok(i>=0,name);const sub=sql.slice(i),marker=sub.match(/AS (\$\$|\$function\$)/i)?.[1];assert.ok(marker,name);const start=sub.indexOf(marker);return sub.slice(0,sub.indexOf(marker,start+marker.length)+marker.length);}
test('implementation actual completion and evidence are distinct from signed effectiveness measurements',()=>{
 const a=h.normalizeV2Delivery('v2_implementation',{implemented_actions:'Installed revised fixture',actual_completion_date:'2027-01-10',evidence_summary:'Qualification and inspection report'});
 assert.equal(h.deliveryComplete('v2_implementation',a,'2027-01-10'),true);
 assert.equal(h.deliveryComplete('v2_implementation',a,'2027-01-11'),false);
 assert.equal(h.normalizeV2Delivery('v2_implementation',{outcome:'effective'}),null);
 assert.equal(h.normalizeV2Delivery('v2_implementation',{actual_completion_date:'2027-02-30'}),null);
 const b=h.normalizeV2Delivery('supplier_effectiveness',{actual_check_date:'2027-01-20',measured_results:'Three lots: no recurrence',outcome:'effective',evidence_summary:'Inspection reports'});
 assert.equal(h.deliveryComplete('supplier_effectiveness',b,'2027-01-10'),true);
 assert.equal(h.deliveryComplete('supplier_effectiveness',{...b,outcome:'ineffective'},'2027-01-10'),true);
 assert.equal(h.deliveryComplete('supplier_effectiveness',{...b,measured_results:''},'2027-01-10'),false);
 assert.equal(h.normalizeV2Delivery('supplier_effectiveness',{outcome:'unknown'}),null);
});
test('current implementation review and rework destinations are explicit',()=>{
 const s={stage:'v2_implementation_review',agreement_id:'current',implementation_cycle:3,history:[{id:'old',phase:'v2_implementation',cycle:2,agreement_id:'old'},{id:'wrong',phase:'v2_implementation',cycle:3,agreement_id:'old'},{id:'current',phase:'v2_implementation',cycle:3,agreement_id:'current'}]};
 assert.equal(h.currentImplementationReview(s).id,'current');
 assert.equal(h.currentImplementationReview({...s,stage:'v2_supplier_effectiveness_pending'}),undefined);
 assert.equal(h.implementationReturnStage('implementation','2027-01-31','2027-01-31'),'v2_implementation_pending');
 assert.equal(h.implementationReturnStage('implementation','2027-01-31','2027-02-05'),'v2_effectiveness_proposal_pending');
 assert.equal(h.implementationReturnStage('investigation','2027-01-31','2027-02-05'),'v2_investigation_pending');
});
test('exact current accepted agreement and implementation gate all supplier results and evidence',()=>{
 const a=fn('qualisphere_supplier_portal.v2_accepted_implementation'),b=fn('qualisphere_supplier_portal.v2_current_supplier_result'),e=fn('qualisphere_supplier_portal.v2_response_editable');
 assert.match(a,/r.decision='accepted'/);assert.match(a,/s.cycle=c.implementation_cycle/);assert.match(a,/s.effectiveness_agreement_id=qualisphere_supplier_portal.v2_agreed_effectiveness/);
 assert.match(a,/s.response_due_date=c.implementation_due_date and jsonb_array_length\(s.evidence_manifest\)>0/);
 assert.match(b,/s.cycle=c.supplier_effectiveness_cycle/);assert.match(b,/s.v2_implementation_submission_id=qualisphere_supplier_portal.v2_accepted_implementation/);
 assert.match(b,/s.response_due_date=c.effectiveness_due_date and jsonb_array_length\(s.evidence_manifest\)>0/);
 assert.match(e,/c.stage='v2_implementation_pending' and c.implementation_cycle=p_cycle/);
 assert.match(e,/c.stage='v2_supplier_effectiveness_pending' and c.supplier_effectiveness_cycle=p_cycle/);
 assert.match(e,/v2_accepted_implementation\(c.scar_id,c.tenant_id\) is not null/);
});
test('supplier signed exact cycles, due-date snapshots, actual date prerequisites and evidence',()=>{
 const f=fn('public.qualisphere_supplier_write_v2_delivery'),capture=fn('qualisphere_supplier_portal.capture_evidence_manifest');
 assert.match(f,/lock_response_context\(p_session_digest\)/);assert.match(f,/p_attested is distinct from true/);
 assert.match(f,/current_agreement_id:=qualisphere_supplier_portal.v2_agreed_effectiveness/);
 assert.match(f,/d.signed_at::date into earliest/);assert.match(f,/actual_completion_date'\)::date into earliest/);
 assert.match(f,/actual<earliest or actual>current_date/);assert.match(f,/response_due_date,effectiveness_agreement_id,v2_implementation_submission_id/);
 assert.match(f,/meaning,due,current_agreement_id,implementation_id/);assert.match(f,/next_stage:='v2_customer_effectiveness_pending'/);
 assert.match(capture,/new.phase in \('v2_implementation','supplier_effectiveness'\) and jsonb_array_length\(new.evidence_manifest\)=0/);
 assert.match(capture,/state='pending'/);assert.match(capture,/sha256/);assert.match(sql,/scar_v2_delivery_binding check/);
 assert.match(supplier,/evidence.ready>0&&evidence.pending===0/);assert.match(route,/request.headers.get\("origin"\)===portalSiteOrigin/);
 assert.doesNotMatch(route,/p_scar_id:body|p_tenant_id:body|p_grant_id:body/);
});
test('owner signed review accepts only current submitted evidence and requires explicit revised deadline on return',()=>{
 const f=fn('public.qualisphere_scar_review_v2_implementation');
 assert.match(f,/scar.view','scar.own','scar.review/);assert.match(f,/c.owner_email is distinct from actor/);
 assert.match(f,/c.stage<>'v2_implementation_review'/);assert.match(f,/phase='v2_implementation' and cycle=c.implementation_cycle/);
 assert.match(f,/p_attested is distinct from true/);assert.match(f,/p_next_due_date is null or not isfinite\(p_next_due_date\) or p_next_due_date<current_date or feedback is null/);
 assert.match(f,/effectiveness_agreement_id=qualisphere_supplier_portal.v2_agreed_effectiveness/);
 assert.match(f,/next_stage:='v2_supplier_effectiveness_pending';next_due:=c.effectiveness_due_date/);
 assert.match(f,/v2_restart_investigation/);assert.match(f,/v2_restart_implementation/);
 assert.match(f,/signature_meaning,v2_return_to,v2_next_stage/);assert.match(owner,/p_next_due_date:decision==="returned"\?due:null/);
});
test('changed implementation schedule or corrective actions invalidate protocol and increment all downstream cycles',()=>{
 const impl=fn('qualisphere_supplier_portal.v2_restart_implementation'),inv=fn('qualisphere_supplier_portal.v2_restart_investigation');
 assert.match(impl,/p_due is distinct from c.implementation_due_date/);
 assert.match(impl,/next_stage:='v2_effectiveness_proposal_pending'/);assert.match(impl,/effectiveness_proposal_cycle=effectiveness_proposal_cycle\+1,effectiveness_agreement_version=effectiveness_agreement_version\+1/);
 assert.match(impl,/agreed_effectiveness_id=null,effectiveness_due_date=null/);assert.match(impl,/next_stage:='v2_implementation_pending'/);
 assert.match(inv,/stage='v2_investigation_pending',investigation_due_date=p_due/);assert.match(inv,/investigation_cycle=investigation_cycle\+1/);
 assert.match(inv,/implementation_due_date=null,agreed_effectiveness_id=null,effectiveness_due_date=null/);
 for(const f of [impl,inv]){assert.match(f,/implementation_cycle=implementation_cycle\+1/);assert.match(f,/supplier_effectiveness_cycle=supplier_effectiveness_cycle\+1/);assert.match(f,/effectiveness_cycle=effectiveness_cycle\+1/);assert.match(f,/closure_cycle=closure_cycle\+1/);assert.doesNotMatch(f,/delete from|update qualisphere_supplier_portal.supplier_submissions/i);}
});
test('supplier history remains grant-scoped and V1 unchanged; private helpers not callable by browser roles',()=>{
 const f=fn('qualisphere_supplier_portal.v2_delivery_state');
 assert.match(f,/sd.grant_id=p_grant/);assert.match(f,/p_internal or s.grant_id=p_grant/);
 assert.match(f,/case when p_internal then jsonb_build_object\('internal_notes'/);
 assert.match(fn('public.qualisphere_supplier_v2_delivery_state'),/v2_delivery_state\(x.scar_id,x.tenant_id,x.grant_id,false\)/);
 assert.match(sql,/workflow_version=1 and stage in \('draft','plan_pending'/);
 assert.match(sql,/revoke all on function qualisphere_supplier_portal.v2_accepted_implementation\(uuid,uuid\),qualisphere_supplier_portal.v2_current_supplier_result\(uuid,uuid\)/);
 assert.doesNotMatch(sql,/insert into public.scar_permission_activation|set workflow_version\s*=|update public.scars/i);
 assert.equal((sql.match(/\$\$/g)||[]).length%2,0);
});
