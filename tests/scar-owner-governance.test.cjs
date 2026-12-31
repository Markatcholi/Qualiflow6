const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const sql=fs.readFileSync('docs/staged/scar-portal-owner-governance.sql','utf8');
const ui=fs.readFileSync('app/supplier-quality/scars/[id]/ScarPortalFinalization.tsx','utf8');
function body(name){
 const start=sql.indexOf('create or replace function '+name+'(');
 assert.ok(start>=0,name);
 return sql.slice(start,sql.indexOf('$$;',start)+3);
}
test('preactivation guard and revised stable starter/internal permissions, no customer or employee grants',()=>{
 assert.match(sql,/if exists\(select 1 from public.scar_permission_activation\)/);
 assert.match(sql,/or exists\(select 1 from qualisphere_supplier_portal.scar_cases\)/);
 assert.match(sql,/or exists\(select 1 from public.scars where portal_managed\)/);
 for(const table of ['starter_role_functional_permissions','internal_role_functional_permissions']){
  const grant=sql.slice(sql.indexOf('insert into public.'+table),sql.indexOf('on conflict',sql.indexOf('insert into public.'+table)));
  assert.match(grant,/'scar_owner','scar.approve'/);
  assert.match(grant,/'scar_coordinator','scar.approve'/);
 }
 assert.doesNotMatch(sql,/(?:insert into|update|delete from) public\.(?:customer_role_permissions|tenant_user_role_assignments|user_security_roles|scar_permission_activation)\b/i);
});
test('automatic owner-held verification and closure tasks on stage entry or owner handoff, only if eligible',()=>{
 const trigger=body('qualisphere_supplier_portal.default_finalization_owner');
 assert.match(trigger,/new.stage='effectiveness_pending'/);
 assert.match(trigger,/new.stage='closure_review'/);
 assert.match(trigger,/old.stage is distinct from new.stage or old.effectiveness_cycle is distinct from new.effectiveness_cycle/);
 assert.match(trigger,/old.stage is distinct from new.stage or old.closure_cycle is distinct from new.closure_cycle/);
 for(const [column,permission] of [['effectiveness_owner_email','verify'],['closure_approver_email','approve']]){
  assert.ok(trigger.includes('old.'+column+' is null or old.'+column+'=old.owner_email'));
  assert.ok(trigger.includes("public.qualisphere_scar_assignee_eligible(new.tenant_id,new.owner_email,'scar."+permission+"')"));
  assert.ok(trigger.includes('new.'+column+':=case when'));
 }
 assert.match(trigger,/qualisphere_scar_assignee_eligible\(new.tenant_id,new.owner_email,'scar.own'\)/);
 assert.match(trigger,/then new.owner_email else null end/);
 assert.match(trigger,/verification_id is null and uploader_email is distinct from new.effectiveness_owner_email/);
 assert.match(sql,/before update of stage,owner_email on qualisphere_supplier_portal.scar_cases/);
});
test('same owner may close while verified implementation, active permission, assigned actor and signature remain enforced',()=>{
 const eligible=body('qualisphere_supplier_portal.closure_approver_eligible');
 const closure=body('public.qualisphere_scar_decide_closure');
 assert.match(eligible,/c.scar_id=p_scar_id and c.tenant_id=p_tenant_id/);
 assert.match(eligible,/qualisphere_scar_assignee_eligible\(c.tenant_id,lower\(trim\(p_email\)\),'scar.approve'\)/);
 assert.doesNotMatch(eligible,/owner_email|reviewed_by/);
 assert.match(closure,/c.closure_approver_email is distinct from actor or not qualisphere_supplier_portal.closure_approver_eligible/);
 assert.match(closure,/permi[s]+ions\(p_tenant_id\) @> array\['scar.view','scar.approve'\]/);
 assert.match(closure,/lower\(trim\(p_signature_email\)\) is distinct from actor or p_attested is distinct from true/);
 assert.match(closure,/cycle=c.effectiveness_cycle and outcome='effective'/);
 assert.match(closure,/r.decision='accepted'/);
 assert.match(closure,/i.id=v.implementation_submission_id/);
 assert.doesNotMatch(closure,/v.verifier_email=actor|independent SCAR Approver/);
 assert.match(closure,/update public.scars set status='closed',scar_status='closed'/);
 assert.match(closure,/insert into qualisphere_supplier_portal.closure_write_context/);
});
test('default task has no artificial deadline; explicit delegation uses due date, reason and expected assignee',()=>{
 assert.match(sql,/effectiveness_verifications alter column assigned_due_date drop not null/);
 assert.match(sql,/closure_decisions alter column assigned_due_date drop not null/);
 const lock=body('qualisphere_supplier_portal.lock_verification_case');
 assert.match(lock,/actor is null or c.effectiveness_owner_email is distinct from actor/);
 assert.match(lock,/p_cycle is distinct from c.effectiveness_cycle/);
 assert.doesNotMatch(lock,/c.effectiveness_due_date is null/);
 const close=body('public.qualisphere_scar_decide_closure');
 assert.doesNotMatch(close,/c.closure_due_date is null/);
 const assign=body('public.qualisphere_scar_assign_finalization');
 assert.match(assign,/p_due_date is null or p_due_date<current_date or reason is null/);
 assert.match(assign,/p_expected_email is distinct from previous/);
 assert.match(assign,/c.owner_email is distinct from actor and not \(perms @> array\['scar.coordinate'\]/);
 assert.match(assign,/qualisphere_scar_assignee_eligible\(c.tenant_id,target,'scar.verify'\)/);
 assert.match(assign,/closure_approver_eligible\(c.tenant_id,c.scar_id,target\)/);
});
test('workspace actionable assigned task and notifications use new routing',()=>{
 const workspace=body('public.qualisphere_scar_workspace');
 assert.match(workspace,/c.effectiveness_owner_email=actor and perms @> array\['scar.verify'\]/);
 assert.match(workspace,/c.closure_approver_email=actor and perms @> array\['scar.approve'\]/);
 assert.match(workspace,/qualisphere_scar_assignee_eligible\(c.tenant_id,c.effectiveness_owner_email,'scar.verify'\)/);
 assert.match(workspace,/qualisphere_supplier_portal.closure_approver_eligible/);
 assert.doesNotMatch(workspace,/c.effectiveness_due_date is not null|c.closure_due_date is not null/);
 assert.match(workspace,/from routed r where r.actionable/);
 const route=body('qualisphere_supplier_portal.route_portal_event');
 assert.match(route,/when c.effectiveness_owner_email is not null then 'Complete effectiveness verification'/);
 assert.match(route,/when c.closure_approver_email is not null then 'Approve SCAR closure'/);
 assert.match(route,/when c.effectiveness_owner_email is not null then 'Repeat effectiveness verification'/);
 assert.match(ui,/state.closure_approver_email===actor&&hasScarPermission\(access,"scar.approve"\)/);
 assert.match(ui,/state.effectiveness_owner_email===actor&&hasScarPermission\(access,"scar.verify"\)/);
 assert.doesNotMatch(ui,/independent SCAR Approver|Independent Closure Approver/);
});
test('SQL functions have paired delimiters, explicit private privileges and no public execution grants',()=>{
 const defs=[...sql.matchAll(/create or replace function\s+([\w.]+)\(([\s\S]*?)\)\s*returns\s/gi)];
 assert.equal(defs.length,7);
 assert.equal((sql.match(/\bas \$\$/g)||[]).length,7);
 assert.equal((sql.match(/\$\$;/g)||[]).length,7);
 for(const d of defs){
  const sig=d[2].trim()?d[2].split(',').map(x=>x.trim().split(/\s+/).at(-1)).join(','):'';
  assert.ok(sql.includes('revoke all on function '+d[1]+'('+sig+') from public,anon,authenticated,service_role'));
 }
 assert.doesNotMatch(sql,/grant execute[^;]+ to (?:public|anon|service_role)/i);
 assert.match(sql,/commit;\s*$/);
});
