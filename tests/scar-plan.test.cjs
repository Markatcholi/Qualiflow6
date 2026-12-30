const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const vm=require('node:vm');
const ts=require('typescript');
const exportsObject={};
vm.runInNewContext(ts.transpileModule(fs.readFileSync('lib/scarPlan.ts','utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS}}).outputText,{exports:exportsObject});
const {normalizeScarPlan,planIsComplete,emptyScarPlan}=exportsObject;

test('partial plan can be saved as a draft but cannot be signed',()=>{
 const draft=normalizeScarPlan({root_cause:'  Preliminary investigation  '});
 assert.equal(draft.root_cause,'Preliminary investigation');
 assert.equal(draft.corrective_actions,'');
 assert.equal(planIsComplete(draft),false);
});
test('complete proposed plan requires every agreed field',()=>{
 const complete=normalizeScarPlan({containment_correction:'Segregated affected lot',root_cause:'Investigation',corrective_actions:'Update process',planned_completion_date:'2027-01-15'});
 assert.equal(planIsComplete(complete),true);
 for(const key of Object.keys(emptyScarPlan))assert.equal(planIsComplete({...complete,[key]:'   '}),false,key);
});
test('reject extra confidential, identity and stage fields or non-text values',()=>{
 for(const value of [{internal_notes:'private'},{signed_by:'other@example.com'},{tenant_id:'other'},{stage:'plan_review'},{root_cause:123},{root_cause:'x'.repeat(6001)},{planned_completion_date:'tomorrow'},null,[]])
  assert.equal(normalizeScarPlan(value),null);
});
test('supplier projection never includes internal notes or another grant history',()=>{
 const sql=fs.readFileSync('docs/staged/scar-portal-plan.sql','utf8');
 const supplier=sql.slice(sql.indexOf('create or replace function public.qualisphere_supplier_plan_state'),sql.indexOf('create or replace function public.qualisphere_supplier_write_plan'));
 assert.match(supplier,/s\.grant_id=x\.grant_id/);
 assert.match(supplier,/d\.grant_id=x\.grant_id/);
 assert.doesNotMatch(supplier,/internal_notes|reviewed_by/);
 const internal=sql.slice(sql.indexOf('create or replace function public.qualisphere_scar_plan_internal_state'),sql.indexOf('create or replace function public.qualisphere_scar_review_plan'));
 assert.match(internal,/auth\.uid\(\) is null/);
 assert.match(internal,/'scar.view'/);
 assert.match(internal,/'internal_notes',r\.internal_notes/);
});
test('staged SQL uses authoritative current cycle, immutable submission and review decision',()=>{
 const sql=fs.readFileSync('docs/staged/scar-portal-plan.sql','utf8');
 assert.match(sql,/p_cycle is distinct from c\.plan_cycle/);
 assert.match(sql,/insert into qualisphere_supplier_portal\.supplier_submissions/);
 assert.doesNotMatch(sql,/update qualisphere_supplier_portal\.supplier_submissions/);
 assert.match(sql,/p_attested is distinct from true/);
 assert.match(sql,/stage=next_stage,plan_cycle=plan_cycle\+1/);
 assert.match(sql,/implementation_due_date=\(s\.response_snapshot->>'planned_completion_date'\)::date/);
 assert.match(sql,/where id=p_submission_id and scar_id=c\.scar_id and tenant_id=c\.tenant_id and phase='plan' and cycle=c\.plan_cycle/);
 assert.doesNotMatch(sql,/insert into public\.scar_permission_activation/i);
});
