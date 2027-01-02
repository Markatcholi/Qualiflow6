const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const vm=require('node:vm');
const ts=require('typescript');
const h={};
const read=p=>fs.readFileSync(p,'utf8');
vm.runInNewContext(ts.transpileModule(read('lib/scarReturnAccess.ts'),{compilerOptions:{module:ts.ModuleKind.CommonJS}}).outputText,{exports:h});
const sql=read('docs/staged/scar-portal-access-renewal.sql');
const route=read('app/supplier-portal/request-access/route.ts');
const page=read('app/supplier-portal/page.tsx');
const invite=read('app/api/scar/issue/route.ts');
const ref='a26d88d1-7943-4b01-8244-6648c2220841';
function fn(name){const i=sql.indexOf('create or replace function '+name+'(');assert.ok(i>=0);return sql.slice(i,sql.indexOf('$$;',i)+3);}
test('opaque reference and assigned email validation, no authentication credential derived from locator',()=>{
 assert.equal(h.scarReturnLink('https://example.test',ref),'https://example.test/supplier-portal#request='+ref);
 assert.equal(h.scarInviteReferenceSuffix(ref),'&request='+ref);
 assert.equal(h.scarReturnLink('https://example.test','bad'),null);
 assert.equal(h.scarInviteReferenceSuffix(null),'');
 assert.equal(h.validScarRecoveryRequest(ref,' supplier@example.test '),true);
 assert.equal(h.validScarRecoveryRequest(ref,'malformed'),false);
 assert.equal(h.validScarRecoveryRequest('bad','supplier@example.test'),false);
});
test('invitation emails need only one URL; expired or used credential retains recovery locator',()=>{
 for(const validity of ['30 days','24 hours']){
  const instructions=h.scarInvitationInstructions(validity,ref);
  assert.ok(instructions.includes(validity));
  assert.match(instructions,/can only be used once/);
  assert.match(instructions,/open the same portal link above and select Request a New Secure Access Link/);
  assert.doesNotMatch(instructions,/https?:\/\//);
 }
 assert.match(h.scarInvitationInstructions('24 hours',null),/contact the issuing company/);
 assert.doesNotMatch(h.scarInvitationInstructions('24 hours',null),/Request a New Secure Access Link/);
 for(const source of [invite,route]){
  assert.match(source,/\/supplier-portal#invite=/);
  assert.match(source,/scarInviteReferenceSuffix\(/);
  assert.match(source,/scarInvitationInstructions\(/);
  assert.doesNotMatch(source,/scarReturnLink|const returnLink/);
 }
 const session=read('app/supplier-portal/session/route.ts');
 assert.match(session,/Invitation invalid, used or expired\. Select Request a New Secure Access Link/);
 assert.match(page,/if\(scarRecoveryReference\(ref\)\)setReference\(ref\)/);
 assert.match(page,/setInvite\(""\);\s*if\(!result.ok\)/);
 assert.match(page,/!record&&!busy&&reference&&/);
 assert.match(page,/Copy SCAR Return Link/);
});
test('initial recipient invite is thirty days; existing expiry and session rules untouched',()=>{
 const f=fn('public.qualisphere_scar_prepare_invitation');
 assert.match(f,/valid_days integer:=1/);
 assert.match(f,/new_grant:=true;valid_days:=30/);
 assert.match(f,/now\(\)\+make_interval\(days=>valid_days\)/);
 assert.match(f,/'valid_days',valid_days,'recovery_reference',g.recovery_reference/);
 assert.match(invite,/invitation.valid_days === 30 \? "30 days" : "24 hours"/);
 assert.doesNotMatch(sql,/update qualisphere_supplier_portal.access_challenges\s+set expires_at|create or replace function public.qualisphere_supplier_exchange/);
 assert.doesNotMatch(sql,/insert into public.scar_permission_activation/);
});
test('renewal matches current grant/reference/email and active company/module without modifying grant or sessions',()=>{
 const f=fn('public.qualisphere_supplier_request_access');
 assert.match(f,/rg.recovery_reference=p_reference and rg.recipient_email=email_normalized and rg.revoked_at is null/);
 assert.match(f,/t.status='active'/);
 assert.match(f,/c.issued_at is not null and c.stage<>'draft'/);
 assert.match(f,/public.scar_permission_activation/);
 assert.match(f,/m.module_code='scar' and m.is_enabled/);
 assert.match(f,/for update of rg/);
 assert.match(f,/pg_advisory_xact_lock/);
 assert.match(f,/interval '5 minutes'/);
 assert.match(f,/>=6/);
 assert.match(f,/>=12/);
 assert.match(f,/now\(\)\+interval '24 hours','recovery'/);
 assert.doesNotMatch(f,/\b(?:insert into|update|delete from) qualisphere_supplier_portal\.(?:recipient_grants|sessions)\b/);
 assert.doesNotMatch(f,/update qualisphere_supplier_portal.access_challenges/);
 assert.doesNotMatch(f,/plan_due_date|implementation_due_date/);
});
test('service route validates origin and only emails database-authorized recipient, generic response',()=>{
 assert.match(route,/request.headers.get\("origin"\)!==origin/);
 assert.match(route,/validScarRecoveryRequest\(body\?\.reference,body\?\.email\)/);
 assert.match(route,/p_token_digest:portalDigest\(token\)/);
 assert.match(route,/to:\[access.recipient\]/);
 assert.doesNotMatch(route,/to:\[body.email\]|return reply\(access\)|return reply\(\{token/);
 assert.match(route,/if\(error\|\|!access\?\.challenge_id\)return generic\(\)/);
 assert.match(route,/qualisphere_scar_invitation_delivery/);
 assert.match(route,/AbortSignal.timeout\(8000\)/);
 assert.match(sql,/revoke all on function public.qualisphere_supplier_request_access\(uuid,text,text\) from public,anon,authenticated,service_role/);
 assert.match(sql,/grant execute on function public.qualisphere_supplier_request_access\(uuid,text,text\) to service_role/);
});
test('return references only reach authorized sessions or email; existing notification retries remain payload-stable',()=>{
 const f=fn('public.qualisphere_supplier_session_view');
 assert.match(f,/'recovery_reference',g.recovery_reference/);
 assert.match(f,/se.token_digest=p_session_digest and se.revoked_at is null and se.expires_at>now/);
 assert.match(f,/g.revoked_at is null/);
 const n=fn('public.qualisphere_scar_prepare_notification');
 assert.match(n,/case when ch.purpose='notification' then g.recovery_reference else null end/);
 assert.match(n,/interval '24 hours','notification'/);
 assert.match(page,/params.get\("request"\)/);
 assert.match(page,/window.history.replaceState/);
 assert.match(page,/validScarRecoveryRequest\(reference,returnEmail\)/);
 assert.match(page,/Copy SCAR Return Link/);
});
test('staged functions replaced with exact service-only grants; no destructive data or pilot activation',()=>{
 assert.equal((sql.match(/\bas \$\$/g)||[]).length,4);
 assert.equal((sql.match(/\$\$;/g)||[]).length,4);
 assert.doesNotMatch(sql,/grant execute[^;]+ to (?:anon|authenticated|public)\b/i);
 assert.doesNotMatch(sql,/\bdelete from|drop table|drop column|update public.scars/i);
 assert.match(sql,/commit;\s*$/);
});
