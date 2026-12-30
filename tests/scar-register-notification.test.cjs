const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const vm=require('node:vm');
const ts=require('typescript');
const read=p=>fs.readFileSync(p,'utf8');
const guard=read('docs/staged/scar-portal-register-enforcement.sql');
const mail=read('docs/staged/scar-portal-notification-delivery.sql');
const worker=read('lib/scarNotificationServer.ts');
const page=read('app/supplier-quality/scars/[id]/page.tsx');
const issue=read('app/supplier-quality/scars/[id]/ScarPortalIssuance.tsx');
const ncmr=read('app/ncmrs/[id]/page.tsx');
const audit=read('app/audits/[id]/page.tsx');
const out={};
vm.runInNewContext(ts.transpileModule(read('lib/scarNotificationContent.ts'),{compilerOptions:{module:ts.ModuleKind.CommonJS}}).outputText,{exports:out});
test('staged migrations cannot activate or silently convert existing records',()=>{
 for(const sql of [guard,mail]){
  assert.match(sql,/if exists\(select 1 from public.scar_permission_activation\) or exists\(select 1 from qualisphere_supplier_portal.scar_cases\)/);
  assert.doesNotMatch(sql,/insert into public\.scar_permission_activation/i);
  assert.doesNotMatch(sql,/\bas \$(?!\$)\s*$/im);
  assert.doesNotMatch(sql.replace(/\$(?:guard|function)\$/g,''),/(?<!\$)\$;\s*$/m);
  assert.equal((sql.match(/\bas \$\$/g)||[]).length,(sql.match(/\$\$;/g)||[]).length);
  assert.equal((sql.match(/\$function\$/g)||[]).length%2,0);
  assert.equal((sql.match(/\$guard\$/g)||[]).length,2);
 }
 assert.match(guard,/alter table public.scars add column portal_managed boolean not null default false/);
 assert.match(guard,/new.portal_managed:=exists\(select 1 from public.scar_permission_activation/);
});
test('new draft creation all paths requires stable view/create and same-company links',()=>{
 assert.match(guard,/perms @> array\['scar.view','scar.create'\]/);
 assert.match(guard,/Same-company supplier required/);
 assert.match(guard,/Same-company NCMR required/);
 assert.match(guard,/Same-company linked Audit finding required/);
 assert.match(guard,/new.status:='draft';new.scar_status:='draft'/);
 assert.match(guard,/new.initiated_by:=actor;new.created_by:=actor/);
 assert.match(guard,/new.root_cause:=null;new.corrective_action:=null/);
 assert.match(guard,/create trigger scar_00_prepare_insert before insert/);
 assert.match(guard,/revoke execute on function public.generate_scar_number\(\) from public,anon,authenticated/);
 assert.match(ncmr,/fetchScarAccess\(String\(record\?\.tenant_id/);
 assert.match(ncmr,/destination.enforced\?"|destination.enforced \? null : rootCause/);
 assert.match(audit,/fetchScarAccess\(audit.tenant_id\)/);
});
test('role enforced RLS and portal register bypass blocked even for unassigned draft',()=>{
 assert.match(guard,/scar_activated_view on public.scars as restrictive/);
 assert.match(guard,/scar_activated_insert on public.scars as restrictive/);
 assert.match(guard,/scar_activated_update on public.scars as restrictive/);
 assert.match(guard,/scar_activated_delete on public.scars as restrictive/);
 assert.match(guard,/if old.portal_managed or c.scar_id is not null then/);
 assert.match(guard,/Direct portal record edits are prohibited/);
 assert.match(guard,/closure_write_context w/);
 assert.match(guard,/draft_write_context w/);
 assert.match(guard,/new.closed_by=c.closed_by and new.closed_at=c.closed_at/);
 assert.match(guard,/not s.portal_managed/);
 assert.match(guard,/Legacy SCAR identity and closed history are read-only/);
 assert.match(page,/const portalManaged=scar.portal_managed===true\|\|!!portalStage/);
 assert.match(page,/if\(portalStage\|\|scar\?\.portal_managed\|\|!legacyCanEdit\)return/);
});
test('linked draft supplier selection clears manual email and requires assigned owner or coordinator',()=>{
 assert.match(guard,/s.supplier_id is distinct from p_expected_supplier_id/);
 assert.match(guard,/Issued SCAR supplier cannot be changed/);
 assert.match(guard,/assigned_supplier_contact=null/);
 assert.match(guard,/select \* into sp from public.suppliers where id=p_supplier_id and tenant_id=p_tenant_id/);
 assert.match(guard,/scar_portal_assign_owner:1/);
 assert.match(guard,/and not s.portal_managed/);
 assert.match(issue,/select a supplier|Select a supplier before sending an invitation/);
 assert.match(issue,/setEmail\(""\);setName\(""\)/);
});
test('outbox transaction event routing and authorized current-stage/recipient verification',()=>{
 assert.match(mail,/unique\(grant_id,dedupe_key\)/);
 assert.match(mail,/create trigger scar_route_portal_event after insert/);
 assert.match(mail,/g.revoked_at is null/);
 assert.match(mail,/c.stage=\(n\).expected_stage/);
 assert.match(mail,/\(n\).expected_cycle=case c.stage/);
 assert.match(mail,/t.status='active'/);
 assert.match(mail,/qualisphere_supplier_portal.notification_current\(n\)/);
 assert.match(mail,/target_permission.*text/);
 assert.match(mail,/insert into public.notifications\(user_email/);
 assert.match(mail,/workspace_visible/);
 assert.match(mail,/on conflict\(deduplication_key\) where related_module='scar'/);
});
test('reminder offsets and bounded retries; secret only on trusted server',()=>{
 assert.match(mail,/\(d.deadline-current_date\) in \(7,3,1,0,-1,-3,-7\)/);
 assert.match(mail,/for update skip locked/);
 assert.match(mail,/n.attempts<3/);
 assert.match(mail,/interval '23 hours'/);
 assert.match(mail,/interval '10 minutes'/);
 assert.match(mail,/ch.token_digest is distinct from p_token_digest/);
 assert.match(mail,/interval '24 hours'/);
 assert.match(worker,/import "server-only"/);
 assert.match(worker,/createHmac\("sha256",key\)/);
 assert.match(worker,/"Idempotency-Key":"scar-notification-"\+job.id/);
 assert.match(worker,/portalDigest\(token\)/);
 assert.match(worker,/\/supplier-portal#invite=/);
 assert.doesNotMatch(mail,/raw_token|access_token text/);
});
test('email content is generic and does not contain internal notes or findings',()=>{
 const link="https://example.test/supplier-portal#invite=TOKEN";
 const row={kind:'closure_rework',company_name:'Test Company',scar_number:'SCAR0000001',due_date:'2027-01-10',internal_notes:'SECRET INTERNAL',findings:'SECRET FINDINGS'};
 const a=out.scarNotificationEmail(row,link),b=out.scarNotificationEmail(row,link);
 assert.equal(a.text,b.text);
 assert.match(a.text,/2027-01-10/);
 assert.ok(a.text.includes(link));
 assert.doesNotMatch(a.text,/SECRET INTERNAL|SECRET FINDINGS/);
 const closed=out.scarNotificationEmail({...row,kind:'closed',due_date:null},link);
 assert.match(closed.text,/read-only/);
 assert.throws(()=>out.scarNotificationEmail({...row,kind:'bogus'},link));
});
test('dispatch route authenticates employee and cron before any server operation',()=>{
 const route=read('app/api/scar/notifications/route.ts'),cron=read('app/api/cron/scar-notifications/route.ts');
 assert.match(route,/db.auth.getUser\(bearer.slice\(7\)\)/);
 assert.match(route,/actor:auth.user.email/);
 assert.doesNotMatch(route,/body.recipient|body.actor/);
 assert.match(cron,/request.headers.get\("authorization"\)!==`Bearer \$\{secret\}`/);
 for(const file of ['ScarPortalPlanReview.tsx','ScarPortalImplementationReview.tsx','ScarPortalFinalization.tsx']){
  assert.match(read('app/supplier-quality/scars/[id]/'+file),/if\(error\)throw error;\s*await dispatchScarUpdate\(tenantId,scarId\)/);
 }
});
test('cleanup only targets aged unsigned abandoned metadata in dedicated bucket',()=>{
 assert.match(mail,/a.submission_id is null and a.state in \('pending','ready'\)/);
 assert.match(mail,/a.verification_id is null and a.state in \('pending','ready'\)/);
 assert.match(mail,/a.state='abandoned' and a.submission_id is null and a.storage_deleted_at is null/);
 assert.match(mail,/a.state='abandoned' and a.verification_id is null and a.storage_deleted_at is null/);
 assert.match(mail,/interval '1 hour'/);
 assert.match(mail,/set storage_deleted_at=now\(\)/);
 assert.match(worker,/db.storage.from\("scar-portal-evidence"\).remove\(\[row.object_key\]\)/);
 assert.match(worker,/evidenceKey.test\(row.object_key\)/);
});
