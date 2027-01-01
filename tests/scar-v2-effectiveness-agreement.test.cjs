const {test}=require('node:test'),assert=require('node:assert/strict');
const fs=require('node:fs'),vm=require('node:vm'),ts=require('typescript');
const read=p=>fs.readFileSync(p,'utf8');
function load(p,deps={}){const h={};vm.runInNewContext(ts.transpileModule(read(p),{compilerOptions:{module:ts.ModuleKind.CommonJS}}).outputText,{exports:h,require:n=>deps[n]});return h;}
const h=load('lib/scarV2Effectiveness.ts',{'./scarV2Response':load('lib/scarV2Response.ts')});
const sql=read('docs/staged/scar-portal-v2-effectiveness-agreement.sql'),route=read('app/supplier-portal/v2-effectiveness/route.ts'),supplier=read('app/supplier-portal/SupplierV2Effectiveness.tsx'),owner=read('app/supplier-quality/scars/[id]/ScarPortalV2EffectivenessReview.tsx');
function fn(name){const i=sql.toLowerCase().indexOf('function '+name+'(');assert.ok(i>=0,name);const sub=sql.slice(i),marker=sub.match(/AS (\$\$|\$function\$)/i)?.[1];assert.ok(marker,name);const start=sub.indexOf(marker);return sub.slice(0,sub.indexOf(marker,start+marker.length)+marker.length);}
const supplierTerms={supplier_method:'Inspect controlled process',supplier_criteria:'Zero nonconforming parts in selected lots',supplier_scope:'Three consecutive lots',supplier_evidence:'Inspection results',check_due_date:'2027-04-30'};
const implementationDue='2027-03-31';
test('supplier proposal has process method, criteria, sample/monitoring, evidence and selectable check Due By',()=>{
 const p=h.normalizeV2EffectivenessProposal(supplierTerms);
 assert.equal(h.proposalComplete(p,implementationDue),true);
 assert.equal(h.proposalComplete({...p,supplier_scope:''},implementationDue),false);
 assert.equal(h.proposalComplete({...p,check_due_date:'2027-03-01'},implementationDue),false);
 assert.equal(h.normalizeV2EffectivenessProposal({...p,check_due_date:'2027-02-30'}),null);
 assert.equal(h.normalizeV2EffectivenessProposal({...p,customer_required:true}),null);
 assert.equal(h.normalizeV2EffectivenessProposal({...p,supplier_method:42}),null);
 assert.equal(h.proposalComplete(h.normalizeV2EffectivenessProposal({supplier_method:'draft'}),implementationDue),false);
});
test('customer check explicitly applicable or N/A; all criteria and evidence required when applicable',()=>{
 assert.equal(h.normalizeV2EffectivenessProtocol(supplierTerms,implementationDue),null);
 assert.equal(h.normalizeV2EffectivenessProtocol({...supplierTerms,customer_required:false},implementationDue),null);
 const na=h.normalizeV2EffectivenessProtocol({...supplierTerms,customer_required:false,customer_na_reason:'No incoming inspection; supplier records reviewed',customer_method:'stale'},implementationDue);
 assert.equal(na.customer_required,false);assert.equal(na.customer_method,'');assert.ok(na.customer_na_reason);
 assert.equal(h.normalizeV2EffectivenessProtocol({...supplierTerms,customer_required:true,customer_method:'Incoming inspection'},implementationDue),null);
 const yes=h.normalizeV2EffectivenessProtocol({...supplierTerms,customer_required:true,customer_method:'Incoming inspection',customer_criteria:'No recurring defect',customer_scope:'Three lots',customer_evidence:'Receiving reports',customer_na_reason:'stale'},implementationDue);
 assert.equal(yes.customer_na_reason,'');assert.equal(yes.customer_method,'Incoming inspection');assert.equal(yes.customer_required,true);
});
test('current version only; proposal and old signed versions cannot be accepted as agreement',()=>{
 const prior={id:'prior',version:1,decision:'returned'},current={id:'latest',version:2,decision:null},s={stage:'v2_effectiveness_agreement_pending',agreement_version:2,agreements:[prior,current]};
 assert.equal(h.currentAgreement(s).id,'latest');
 assert.equal(h.currentAgreement({...s,agreement_version:3}),undefined);
 assert.equal(h.currentAgreement({...s,stage:'v2_effectiveness_agreement_review'}),undefined);
 assert.equal(h.previousReturnedAgreement({...s,stage:'v2_effectiveness_agreement_review'}).id,'prior');
 assert.equal(h.v2EffectivenessVisible('v2_investigation_review'),false);assert.equal(h.v2EffectivenessVisible('v2_implementation_pending'),true);
});
test('proposal bound to approved investigation and exact current grant and cycle; evidence remains private',()=>{
 const f=fn('public.qualisphere_supplier_write_v2_effectiveness_proposal');
 assert.match(f,/lock_response_context\(p_session_digest\)/);
 assert.match(f,/v2_response_editable\(c.scar_id,c.tenant_id,'effectiveness_proposal',p_cycle\)/);
 assert.match(f,/v2_approved_investigation\(c.scar_id,c.tenant_id\)/);
 assert.match(f,/p_attested is distinct from true/);
 assert.match(f,/x.out_grant,'effectiveness_proposal',p_cycle,cleaned,x.out_email,signer/);
 assert.match(f,/stage='v2_effectiveness_proposal_review'/);
 assert.match(fn('qualisphere_supplier_portal.v2_response_editable'),/c.stage='v2_effectiveness_proposal_pending' and c.effectiveness_proposal_cycle=p_cycle/);
 assert.match(sql,/grant execute on function public.qualisphere_supplier_write_v2_effectiveness_proposal/);
 assert.match(fn('qualisphere_supplier_portal.v2_clean_effectiveness_protocol'),/date_value<p_implementation_due/);
 assert.match(route,/request.headers.get\("origin"\)===portalSiteOrigin/);
 assert.doesNotMatch(route,/p_scar_id:body|p_tenant_id:body|p_grant_id:body/);
});
test('owner authenticates and signs exact version, preserves previous version on revision',()=>{
 const f=fn('public.qualisphere_scar_sign_v2_effectiveness_agreement');
 assert.match(f,/auth.uid\(\)/);assert.match(f,/scar.view','scar.own','scar.review/);
 assert.match(f,/c.owner_email is distinct from actor/);assert.match(f,/for update/);
 assert.match(f,/p_version is distinct from c.effectiveness_agreement_version/);
 assert.match(f,/phase='effectiveness_proposal' and cycle=c.effectiveness_proposal_cycle/);
 assert.match(f,/d.decision='returned'/);assert.match(f,/a.version=c.effectiveness_agreement_version-1/);
 assert.match(f,/summary is null/);assert.match(f,/v2_clean_effectiveness_protocol\(p_protocol,true,true,c.implementation_due_date\)/);
 assert.match(f,/insert into qualisphere_supplier_portal.v2_effectiveness_agreements/);
 assert.match(f,/stage='v2_effectiveness_agreement_pending'/);assert.doesNotMatch(f,/update qualisphere_supplier_portal.v2_effectiveness_agreements|stage='v2_implementation_pending'/);
 assert.match(owner,/normalizeV2EffectivenessProtocol\(protocol,state.implementation_due_date\)/);
});
test('supplier signs exact owner version, return increments version, accepted agreement alone opens implementation',()=>{
 const f=fn('public.qualisphere_supplier_sign_v2_effectiveness_agreement');
 assert.match(f,/lock_response_context\(p_session_digest\)/);
 assert.match(f,/c.stage<>'v2_effectiveness_agreement_pending'/);
 assert.match(f,/p_version is distinct from c.effectiveness_agreement_version/);
 assert.match(f,/id=p_agreement_id and scar_id=c.scar_id and tenant_id=c.tenant_id and version=p_version/);
 assert.match(f,/p_attested is distinct from true/);assert.match(f,/p_decision='returned' and comments is null/);
 assert.match(f,/insert into qualisphere_supplier_portal.v2_effectiveness_agreement_decisions/);
 assert.match(f,/next_stage:='v2_implementation_pending'/);
 assert.match(f,/agreed_effectiveness_id=a.id,effectiveness_due_date=a.check_due_date/);
 assert.match(f,/effectiveness_agreement_version=effectiveness_agreement_version\+1,agreed_effectiveness_id=null/);
 assert.doesNotMatch(f,/update qualisphere_supplier_portal.v2_effectiveness_agreement_decisions|update qualisphere_supplier_portal.v2_effectiveness_agreements/);
 const gate=fn('qualisphere_supplier_portal.v2_agreed_effectiveness');
 assert.match(gate,/d.decision='accepted'/);assert.match(gate,/a.investigation_submission_id=qualisphere_supplier_portal.v2_approved_investigation/);
 assert.match(gate,/a.implementation_due_date_snapshot=c.implementation_due_date and a.check_due_date=c.effectiveness_due_date/);
 assert.match(supplier,/agreementId:agreement!.id,version:agreement!.version/);
});
test('private immutable rows and supplier-visible terms: no other-grant comments or internal notes',()=>{
 const s=fn('qualisphere_supplier_portal.v2_effectiveness_state');
 assert.match(s,/d.grant_id=p_grant/);assert.match(s,/s.grant_id=p_grant/);
 assert.match(s,/case when p_internal then jsonb_build_object\('internal_notes'/);
 assert.match(s,/case when p_internal or d.grant_id=p_grant then jsonb_build_object\('supplier_signed_by'/);
 assert.match(fn('public.qualisphere_supplier_v2_effectiveness_state'),/v2_effectiveness_state\(x.scar_id,x.tenant_id,x.grant_id,false\)/);
 assert.match(sql,/v2_effectiveness_agreements enable row level security/);
 assert.match(sql,/v2_effectiveness_agreement_decisions enable row level security/);
 assert.match(sql,/revoke all on qualisphere_supplier_portal.v2_effectiveness_agreements,qualisphere_supplier_portal.v2_effectiveness_agreement_decisions from public,anon,authenticated,service_role/);
 assert.doesNotMatch(sql,/insert into public.scar_permission_activation|set workflow_version\s*=|update public.scars/i);
 assert.equal((sql.match(/\$\$/g)||[]).length%2,0);
});
