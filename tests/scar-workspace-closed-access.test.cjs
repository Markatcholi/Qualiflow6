const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const vm=require('node:vm');
const ts=require('typescript');
const out={};
vm.runInNewContext(ts.transpileModule(fs.readFileSync('lib/scarWorkspace.ts','utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS}}).outputText,{exports:out});
const sql=fs.readFileSync('docs/staged/scar-portal-workspace-closed-access.sql','utf8');
const workspace=fs.readFileSync('app/workspace/page.tsx','utf8');
const issuance=fs.readFileSync('app/supplier-quality/scars/[id]/ScarPortalIssuance.tsx','utf8');
const api=fs.readFileSync('app/api/scar/issue/route.ts','utf8');
test('workspace parser fails closed; unactivated legacy preserves existing workflow',()=>{
 assert.equal(out.normalizeScarWorkspace(null).enforced,true);
 assert.equal(out.normalizeScarWorkspace({enforced:true,can_view:true}).canView,false);
 assert.equal(out.normalizeScarWorkspace({enforced:false}).enforced,false);
 assert.equal(out.legacyScarTaskAllowed(out.legacyScarWorkspace,{entity_type:'scar',entity_id:'legacy'}),true);
 assert.equal(out.legacyScarTaskAllowed(out.deniedScarWorkspace,{entity_type:'scar',entity_id:'legacy'}),false);
 assert.equal(out.legacyScarTaskAllowed(out.deniedScarWorkspace,{entity_type:'capa',entity_id:'capa'}),true);
});
test('activated workspace keeps only tenant-authorized legacy entries and validated portal projections',()=>{
 const state=out.normalizeScarWorkspace({enforced:true,can_view:true,legacy_ids:['legacy',42],
  tasks:[{id:'case:plan:1',entity_id:'case',entity_type:'scar',scar_portal_task:true},{id:'bad',entity_type:'capa',scar_portal_task:true},null]});
 assert.equal(state.legacyIds.length,1);
 assert.equal(state.tasks.length,1);
 assert.equal(out.legacyScarTaskAllowed(state,{entity_type:'scar',entity_id:'legacy'}),true);
 assert.equal(out.legacyScarTaskAllowed(state,{entity_type:'scar',entity_id:'case'}),false);
 assert.equal(out.legacyScarTaskAllowed(state,{workspace_item_type:'owned_scar',id:'other'},true),false);
 assert.equal(out.legacyScarTaskAllowed(state,{workspace_item_type:'owned_scar',id:'legacy'},true),true);
});
test('workspace access derives current JWT actor and stable tenant permissions',()=>{
 assert.match(sql,/auth.uid\(\) is null/);
 assert.match(sql,/qualisphere_is_active_tenant_member\(p_tenant_id\)/);
 assert.match(sql,/qualisphere_tenant_module_enabled\(p_tenant_id,'scar'\)/);
 assert.match(sql,/qualisphere_scar_permissions\(p_tenant_id\)/);
 assert.match(sql,/where c.tenant_id=p_tenant_id and c.stage in/);
 assert.match(sql,/from public.scars s where s.tenant_id=p_tenant_id/);
 assert.match(sql,/not exists\(select 1 from qualisphere_supplier_portal.scar_cases/);
 assert.match(sql,/grant execute on function public.qualisphere_scar_workspace\(uuid\) to authenticated/);
});
test('one derived task per actionable case and cycle, assigned reviewer/verifier/approver',()=>{
 assert.match(sql,/c.stage in \('draft','plan_review','implementation_review','effectiveness_pending','closure_review'\)/);
 assert.match(sql,/c.effectiveness_owner_email=actor and perms @> array\['scar.verify'\]/);
 assert.match(sql,/c.closure_approver_email=actor and perms @> array\['scar.approve'\]/);
 assert.match(sql,/qualisphere_supplier_portal.closure_approver_eligible/);
 assert.match(sql,/c.owner_email=actor and c.owner_eligible and c.owner_can_review/);
 assert.match(sql,/r.scar_id::text\|\|':'\|\|r.task_type\|\|':'\|\|r.task_cycle::text/);
 assert.match(sql,/from routed r where r.actionable/);
 assert.doesNotMatch(sql,/insert into public.approval_tasks/i);
 assert.doesNotMatch(sql,/insert into public.scar_permission_activation/i);
 assert.match(workspace,/if\(item.scar_portal_task===true\)return false/);
 assert.match(workspace,/legacyScarTaskAllowed\(currentScarWorkspace,item,true\)/);
});
test('closed invitation allows same current grant only without creating or reassigning it',()=>{
 const closed=sql.slice(sql.indexOf("if c.stage='closed' then\n   if g.id"),sql.indexOf("elsif found and g.recipient_email"));
 assert.match(closed,/g.id is null or g.recipient_email is distinct from recipient/);
 assert.match(closed,/closed_invitation_resent/);
 assert.doesNotMatch(closed,/insert into|update qualisphere_supplier_portal.recipient_grants/);
 assert.match(sql,/if c.stage='draft' then\n   event_name:='scar_issued'/);
 assert.match(sql,/s.status is distinct from 'closed' or s.scar_status is distinct from 'closed'/);
 assert.match(sql,/for update/);
 assert.match(sql,/interval '60 seconds'/);
 assert.match(sql,/grant execute on function public.qualisphere_scar_prepare_invitation.* to service_role/);
});
test('draft send and subsequent resend use distinct, clear actions without changing issuance gates',()=>{
 assert.match(issuance,/state\?\.issued_at\?\(state\.recipient_email!==email\.trim\(\)\.toLowerCase\(\)\?"Reassign & Send Invitation":"Resend Invitation"\):"Send SCAR to Supplier"/);
 assert.match(issuance,/state\?\.issued_at\?"Resend the secure supplier invitation\?":"Send this SCAR to the supplier by secure email invitation\?"/);
 assert.match(issuance,/const canIssue=!closed&&canSend&&!!scar\.supplier_id/);
 assert.match(issuance,/if\(\(!canIssue&&!canResendClosed\)\|\|busy\)return/);
 assert.match(issuance,/fetch\("\/api\/scar\/issue"/);
});
test('closed invitation UI and email are read-only without recipient edit',()=>{
 assert.match(issuance,/const canIssue=!closed&&canSend/);
 assert.match(issuance,/const canResendClosed=state\?.stage==="closed"/);
 assert.match(issuance,/const recipient=canResendClosed\?state\?.recipient_email:email.trim\(\)/);
 assert.match(issuance,/Send Read-Only Access Link/);
 assert.match(api,/closed \? "QualiSphere — Closed SCAR access"/);
 assert.match(api,/invitation.stage === "closed"/);
 assert.match(api,/const link = origin \+ "\/supplier-portal#invite=" \+ token/);
});
test('staged SQL dollar delimiters and permission signatures remain valid',()=>{
 const definitions=[...sql.matchAll(/create or replace function\s+([\w.]+)\(([\s\S]*?)\)\s*returns\s/gi)];
 assert.equal(definitions.length,2);
 assert.equal((sql.match(/\bas \$\$/g)||[]).length,2);
 assert.equal((sql.match(/\$\$;/g)||[]).length,2);
 for(const d of definitions){
  const signature=d[2].split(',').map(x=>x.trim().split(/\s+/).at(-1)).join(',');
  assert.ok(sql.includes(d[1]+'('+signature+')'));
 }
 assert.doesNotMatch(sql,/\bas \$(?!\$)\s*$/im);
 assert.doesNotMatch(sql,/(?<!\$)\$;\s*$/m);
});
