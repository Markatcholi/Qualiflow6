const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs'),vm=require('node:vm'),ts=require('typescript');
const read=p=>fs.readFileSync(p,'utf8');
const h={};vm.runInNewContext(ts.transpileModule(read('lib/scarV2Response.ts'),{compilerOptions:{module:ts.ModuleKind.CommonJS}}).outputText,{exports:h});
const sql=read('docs/staged/scar-portal-v2-acknowledgement-dispute.sql');
const supplier=read('app/supplier-portal/SupplierV2Response.tsx'),internal=read('app/supplier-quality/scars/[id]/ScarPortalV2ResponseReview.tsx');
const owner={supplier_owner_name:'Supplier QE',supplier_owner_email:'qe@example.test'};
test('accepted initial response requires owner and all three containment fields',()=>{
 const response=h.normalizeV2Response('initial_response',{...owner,supplier_decision:'accepted',containment:'hold',immediate_correction:'sort',affected_scope:'lot 2',dispute_rationale:'unused'});
 assert.equal(response.dispute_rationale,'');assert.equal(h.v2ResponseComplete('initial_response',response),true);
 for(const field of ['supplier_decision','supplier_owner_name','supplier_owner_email','containment','immediate_correction','affected_scope'])assert.equal(h.v2ResponseComplete('initial_response',{...response,[field]:''}),false,field);
 assert.equal(h.normalizeV2Response('initial_response',{...response,supplier_owner_email:'wrong'}),null);
});
test('signed dispute requires only rationale without acceptance-only details',()=>{
 const response=h.normalizeV2Response('initial_response',{supplier_decision:'disputed',dispute_rationale:'Supplier shipment conforms'});
 assert.equal(h.v2ResponseComplete('initial_response',response),true);
 assert.equal(h.v2ResponseComplete('initial_response',{...response,dispute_rationale:'  '}),false);
 assert.equal(h.v2ResponseComplete('initial_response',{...response,supplier_owner_email:''}),true);
 assert.equal(h.normalizeV2Response('initial_response',{...response,supplier_decision:'unknown'}),null);
 assert.match(supplier,/v2VisibleField\(phase,field,response\)/);
 for(const field of ["supplier_owner_name","supplier_owner_email","containment","immediate_correction","affected_scope"]){assert.equal(h.v2VisibleField("initial_response",field,response),false);assert.equal(h.v2RequiredField("initial_response",field,response),false);}
 assert.match(supplier,/Entering an email does not grant or transfer portal access/);
});
test('database independently enforces signed acceptance / dispute and preserves grant identity',()=>{
 assert.match(sql,/p_submit and \(cleaned->>'supplier_decision'=''/);
 assert.match(sql,/cleaned->>'supplier_decision'='disputed' and cleaned->>'dispute_rationale'=''/);
 assert.match(sql,/lock_response_context\(p_session_digest\)/);
 assert.match(sql,/p_attested is distinct from true/);
 assert.match(sql,/cleaned,x.out_email,signer/);
 assert.doesNotMatch(sql,/\b(?:insert into|update|delete from) qualisphere_supplier_portal\.(?:recipient_grants|sessions|access_challenges)\b/);
});
test('dispute cannot advance; uphold returns to revised initial response; withdrawal requires approved signed decision',()=>{
 assert.match(sql,/disputed and p_decision='accepted'/);
 assert.match(sql,/p_decision='withdrawn' and \(not disputed or not \(perms @> array\['scar.approve'\]/);
 assert.match(sql,/p_decision in \('returned','withdrawn'\) and feedback is null/);
 assert.match(sql,/p_decision='withdrawn' and p_next_due_date is not null/);
 assert.match(sql,/initial_response_cycle=initial_response_cycle\+1,initial_response_due_date=p_next_due_date/);
 assert.match(sql,/withdrawal_submission_id=s.id,closed_at=stamp,closed_by=actor/);
 assert.match(sql,/closure_write_context\(transaction_id,scar_id,tenant_id,actor_id\)/);
 assert.match(sql,/update public.scars set status='closed',scar_status='closed'/);
 assert.match(internal,/Accept Dispute — Withdraw SCAR/);
 assert.match(internal,/Uphold SCAR — Return for Response/);
 assert.match(internal,/p_next_due_date:decision==="withdrawn"\?null:nextDue/);
});
test('withdrawal is distinct in register, metrics and notified read-only outcome',()=>{
 assert.match(sql,/then 'withdrawn' else coalesce\(c.stage,'draft'\) end/);
 assert.match(sql,/'closed_count',\(select count\(\*\) from cases where stage='closed' and withdrawal_submission_id is null\)/);
 assert.match(sql,/'withdrawn_count',\(select count\(\*\) from cases where withdrawal_submission_id is not null\)/);
 assert.match(sql,/when 'v2_initial_response_withdrawn' then 'withdrawn'/);
 assert.match(sql,/\(n\).kind='withdrawn' and c.withdrawal_submission_id is not null/);
 assert.match(sql,/withdrawal_submission_id uuid/);
 assert.equal((sql.match(/\bas (\$\$|\$function\$)/gi)||[]).length,8);
 assert.match(sql,/commit;\s*$/);
});
