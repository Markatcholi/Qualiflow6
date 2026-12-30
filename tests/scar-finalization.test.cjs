const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const vm=require('node:vm');
const ts=require('typescript');
const out={};
vm.runInNewContext(ts.transpileModule(fs.readFileSync('lib/scarFinalization.ts','utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS}}).outputText,{exports:out});
const sql=fs.readFileSync('docs/staged/scar-portal-effectiveness-closure.sql','utf8');
test('electronic signature binds to authenticated employee with explicit attestation',()=>{
 assert.equal(out.signatureMatches('employee@example.com',' Employee@Example.com ',true),true);
 assert.equal(out.signatureMatches('employee@example.com','other@example.com',true),false);
 assert.equal(out.signatureMatches('employee@example.com','employee@example.com',false),false);
 assert.equal(out.signatureMatches('','',true),false);
});
test('supplier rework required only for ineffective result or supplier routing',()=>{
 assert.equal(out.needsSupplierRework('effective'),false);
 assert.equal(out.needsSupplierRework('ineffective'),true);
 assert.equal(out.needsSupplierRework('returned','effectiveness'),false);
 assert.equal(out.needsSupplierRework('returned','implementation'),true);
});
test('assignment checks stable permissions and independent approver',()=>{
 assert.match(sql,/qualisphere_scar_assignee_eligible\(c\.tenant_id,target,'scar.verify'\)/);
 assert.match(sql,/qualisphere_scar_assignee_eligible\(c\.tenant_id,lower\(trim\(p_email\)\),'scar.approve'\)/);
 assert.match(sql,/lower\(trim\(p_email\)\) is distinct from c.owner_email/);
 assert.match(sql,/lower\(trim\(p_email\)\) is distinct from c.effectiveness_owner_email/);
 assert.match(sql,/r.decision='accepted' and r.reviewed_by=lower\(trim\(p_email\)\)/);
 assert.match(sql,/c.closure_approver_email is distinct from actor or not qualisphere_supplier_portal.closure_approver_eligible/);
});
test('effectiveness depends on accepted implementation, correct cycle, verification evidence and signed identity',()=>{
 assert.match(sql,/p_cycle is distinct from c.effectiveness_cycle/);
 assert.match(sql,/s0.phase='implementation' and s0.cycle=c.implementation_cycle/);
 assert.match(sql,/p_verified_on<\(s.response_snapshot->>'actual_completion_date'\)::date/);
 assert.match(sql,/evidence_text is null/);
 assert.match(sql,/p_attested is distinct from true/);
 assert.match(sql,/lower\(trim\(p_signature_email\)\) is distinct from actor/);
 assert.match(sql,/next_stage:='closure_review'/);
});
test('ineffective and closure return increment appropriate cycles; approval gates and mirrors closure',()=>{
 const closure=sql.slice(sql.indexOf('create or replace function public.qualisphere_scar_decide_closure'),sql.indexOf('create or replace function public.qualisphere_scar_finalization_state'));
 assert.match(closure,/cycle=c.effectiveness_cycle and outcome='effective'/);
 assert.match(closure,/v.implementation_submission_id/);
 assert.match(closure,/v.verifier_email=actor/);
 assert.match(closure,/next_stage:='closed'/);
 assert.match(closure,/update public.scars set status='closed',scar_status='closed'/);
 assert.match(closure,/implementation_cycle=implementation_cycle\+1/);
 assert.match(closure,/effectiveness_cycle=effectiveness_cycle\+1,closure_cycle=closure_cycle\+1/);
 assert.match(closure,/next_stage:='effectiveness_pending'/);
 assert.match(sql,/revised implementation deadline/);
 assert.doesNotMatch(sql,/insert into public\.scar_permission_activation/i);
});
test('private verification evidence and signed history cannot be edited',()=>{
 assert.match(sql,/alter table qualisphere_supplier_portal\.verification_attachments enable row level security/);
 assert.match(sql,/signed SCAR history is immutable/i);
 assert.match(sql,/old.verification_id is not null/);
 assert.match(sql,/uploader_email=actor and a.state='ready' and a.verification_id is null/);
 assert.match(sql,/set verification_id=vid/);
 assert.match(sql,/verification_id is not null or \(c.stage='effectiveness_pending'/);
});
test('closure register guard permits only transaction-scoped signed closure',()=>{
 assert.match(sql,/closure_write_context w where w.transaction_id=txid_current\(\)/);
 assert.match(sql,/w.actor_id=auth.uid\(\)/);
 assert.match(sql,/Direct status or closure changes are prohibited/);
 assert.match(sql,/create trigger scar_portal_register_guard before update or delete on public.scars/);
 assert.match(sql,/insert into qualisphere_supplier_portal\.closure_write_context/);
});
test('supplier projection includes only explicit feedback and no internal findings or closure comments',()=>{
 const projection=sql.slice(sql.indexOf('create or replace function public.qualisphere_supplier_implementation_state'),sql.indexOf('create or replace function public.qualisphere_supplier_session_view'));
 assert.match(projection,/'rework_feedback'/);
 assert.match(projection,/v.supplier_feedback feedback/);
 assert.match(projection,/d.supplier_feedback feedback/);
 assert.doesNotMatch(projection,/internal_notes|reviewed_by|v\.findings|d\.comments|verification_attachments/);
});

test('staged migration has paired PostgreSQL dollar quotes and exact privilege signatures',()=>{
 const definitions=[...sql.matchAll(/create or replace function\s+([\w.]+)\(([\s\S]*?)\)\s*returns\s/gi)];
 assert.equal(definitions.length,16);
 for (let i=0;i<definitions.length;i++){
  const d=definitions[i];
  const body=sql.slice(d.index,definitions[i+1]?.index??sql.length);
  assert.match(body,/\bas \$\$/i,d[1]+' missing opening dollar quote');
  assert.match(body,/\$\$;/,d[1]+' missing closing dollar quote');
  const signature=d[2].split(',').map(x=>x.trim().split(/\s+/).at(-1)).join(',');
  assert.ok(sql.includes(d[1]+'('+signature+')'),d[1]+' privilege signature mismatch');
 }
 assert.doesNotMatch(sql,/\bas \$(?!\$)\s*$/im);
 assert.doesNotMatch(sql,/(?<!\$)\$;\s*$/m);
 assert.equal((sql.match(/\bas \$\$/g)||[]).length,(sql.match(/\$\$;/g)||[]).length);
});
