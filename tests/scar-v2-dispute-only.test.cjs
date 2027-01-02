const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs'),vm=require('node:vm'),ts=require('typescript');
const read=p=>fs.readFileSync(p,'utf8');
const h={};vm.runInNewContext(ts.transpileModule(read('lib/scarV2Response.ts'),{compilerOptions:{module:ts.ModuleKind.CommonJS}}).outputText,{exports:h});
const sql=read('docs/staged/scar-portal-v2-dispute-only.sql');
test('selecting dispute shows only decision and rationale; acceptance fields remain required on accept',()=>{
 const keys=h.V2_PHASE_FIELDS.initial_response.map(x=>x[0]);
 const dispute={supplier_decision:'disputed',dispute_rationale:'Test rationale'};
 assert.equal(JSON.stringify(keys.filter(k=>h.v2VisibleField('initial_response',k,dispute))),JSON.stringify(['supplier_decision','dispute_rationale']));
 assert.equal(h.v2ResponseComplete('initial_response',dispute),true);
 assert.equal(h.v2ResponseComplete('initial_response',{...dispute,dispute_rationale:'  '}),false);
 const accepted={supplier_decision:'accepted',supplier_owner_name:'Owner',supplier_owner_email:'owner@example.test',containment:'hold',immediate_correction:'inspect',affected_scope:'lot'};
 assert.equal(h.v2ResponseComplete('initial_response',accepted),true);
 for(const k of ['supplier_owner_name','supplier_owner_email','containment','immediate_correction','affected_scope']){
  assert.equal(h.v2VisibleField('initial_response',k,accepted),true);
  assert.equal(h.v2ResponseComplete('initial_response',{...accepted,[k]:''}),false);
 }
});
test('hidden acceptance details are cleared only in new dispute; historical signed data remains visible',()=>{
 const d={supplier_decision:'disputed',dispute_rationale:'Rationale',supplier_owner_name:'Prior owner',supplier_owner_email:'invalid',containment:'Prior hold'};
 const normalized=h.normalizeV2Response('initial_response',d);
 assert.ok(normalized);assert.equal(normalized.supplier_owner_name,'');assert.equal(normalized.supplier_owner_email,'');assert.equal(normalized.containment,'');
 assert.equal(h.v2SnapshotField('initial_response','supplier_owner_name',d),true);
 assert.equal(h.v2SnapshotField('initial_response','supplier_owner_name',normalized),false);
 assert.equal(h.v2SnapshotField('initial_response','dispute_rationale',normalized),true);
});
test('database independently clears hidden data and enforces required branch, exact session and signature',()=>{
 assert.match(sql,/cleaned->>'supplier_decision'='disputed' then/);
 assert.match(sql,/jsonb_build_object\('supplier_owner_name','','supplier_owner_email','','containment','','immediate_correction','','affected_scope',''\)/);
 assert.match(sql,/cleaned->>'supplier_decision'='disputed' and cleaned->>'dispute_rationale'=''/);
 assert.match(sql,/cleaned->>'supplier_decision'='accepted' and \(cleaned->>'supplier_owner_name'='' or cleaned->>'supplier_owner_email'=''/);
 assert.match(sql,/lock_response_context\(p_session_digest\)/);assert.match(sql,/p_attested is distinct from true/);
 assert.doesNotMatch(sql,/\b(?:alter table|update qualisphere_supplier_portal.supplier_submissions|delete from qualisphere_supplier_portal.supplier_submissions|update public.scars|update qualisphere_supplier_portal.recipient_grants)\b/i);
});
