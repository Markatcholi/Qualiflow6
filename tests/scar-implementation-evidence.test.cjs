const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const vm=require('node:vm');
const ts=require('typescript');
function load(path){
 const result={};
 vm.runInNewContext(ts.transpileModule(fs.readFileSync(path,'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS}}).outputText,{exports:result,TextDecoder});
 return result;
}
const ev=load('lib/scarEvidence.ts'),impl=load('lib/scarImplementation.ts');
const sql=fs.readFileSync('docs/staged/scar-portal-implementation-evidence.sql','utf8');
test('valid formats, size cap and safe names',()=>{
 assert.equal(ev.evidenceMediaType('report.pdf',Buffer.from('%PDF-1.7')),'application/pdf');
 assert.equal(ev.evidenceMediaType('photo.png',Buffer.from([137,80,78,71,13,10,26,10])),'image/png');
 assert.equal(ev.evidenceMediaType('photo.jpg',Buffer.from([255,216,255])),'image/jpeg');
 assert.equal(ev.evidenceMediaType('wrong.pdf',Buffer.from('<html>')),null);
 assert.equal(ev.evidenceMediaType('../report.pdf',Buffer.from('%PDF-')),null);
 assert.equal(ev.evidenceMediaType('report.pdf',Buffer.alloc(ev.SCAR_EVIDENCE_LIMIT+1)),null);
 assert.equal(ev.evidenceMediaType('generic.docx',Buffer.from('PK\x03\x04invalid')),null);
 assert.equal(ev.evidenceMediaType('record.docx',Buffer.from('PK\x03\x04[Content_Types].xmlword/document.xml')),'application/vnd.openxmlformats-officedocument.wordprocessingml.document');
 assert.equal(ev.evidenceMediaType('record.xlsx',Buffer.from('PK\x03\x04[Content_Types].xmlxl/workbook.xml')),'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
});
test('phase and cycle boundaries reject invalid values',()=>{
 assert.equal(ev.isEvidencePhase('plan'),true);
 assert.equal(ev.isEvidencePhase('implementation'),true);
 assert.equal(ev.isEvidencePhase('effectiveness'),false);
 for(const value of [0,-1,NaN,1.2,'1',2147483648])assert.equal(ev.validEvidenceCycle(value),false);
 assert.equal(ev.validEvidenceCycle(1),true);
});
test('implementation requires both action details and actual completion date',()=>{
 const draft=impl.normalizeScarImplementation({completed_actions:'  Implemented revised process.  '});
 assert.equal(draft.completed_actions,'Implemented revised process.');
 assert.equal(impl.implementationIsComplete(draft),false);
 const response=impl.normalizeScarImplementation({completed_actions:'Corrective action completed',actual_completion_date:'2026-12-30'});
 assert.equal(impl.implementationIsComplete(response),true);
 for(const input of [{stage:'closed'},{actual_completion_date:'tomorrow'},{completed_actions:1},null,[]])assert.equal(impl.normalizeScarImplementation(input),null);
});
test('private bucket, deny boundary and server-only attachment table',()=>{
 assert.match(sql,/values\('scar-portal-evidence','scar-portal-evidence',false,3145728/);
 assert.match(sql,/as restrictive for all to anon,authenticated/);
 assert.match(sql,/alter table qualisphere_supplier_portal\.supplier_attachments enable row level security/);
 assert.match(sql,/revoke all on qualisphere_supplier_portal\.supplier_attachments from public,anon,authenticated,service_role/);
 assert.match(sql,/a\.grant_id=x\.grant_id/);
});
test('implementation signature requires evidence and locks manifest transactionally',()=>{
 assert.match(sql,/new\.phase='implementation' and jsonb_array_length\(new\.evidence_manifest\)=0/);
 assert.match(sql,/before insert on qualisphere_supplier_portal\.supplier_submissions/);
 assert.match(sql,/after insert on qualisphere_supplier_portal\.supplier_submissions/);
 assert.match(sql,/old\.submission_id is not null then raise exception 'Submitted evidence is immutable.'/);
 assert.match(sql,/p_cycle is distinct from c\.implementation_cycle/);
 assert.match(sql,/p_attested is distinct from true/);
});
test('acceptance advances to effectiveness, return starts a new implementation cycle',()=>{
 assert.match(sql,/next_stage:='effectiveness_pending'/);
 assert.match(sql,/stage=next_stage,implementation_cycle=implementation_cycle\+1/);
 assert.match(sql,/p_decision='returned' and feedback is null/);
 assert.doesNotMatch(sql,/insert into public\.scar_permission_activation/i);
});
test('supplier and internal evidence authorization are separated; download checks content hash',()=>{
 const supplier=sql.slice(sql.indexOf('create or replace function public.qualisphere_supplier_implementation_state'),sql.indexOf('create or replace function public.qualisphere_supplier_write_implementation'));
 assert.doesNotMatch(supplier,/internal_notes|reviewed_by/);
 assert.match(supplier,/s\.grant_id=x\.grant_id/);
 const internal=sql.slice(sql.indexOf('create or replace function public.qualisphere_scar_evidence_download'),sql.indexOf('-- Attach ready evidence'));
 assert.match(internal,/auth\.uid\(\) is null/);
 assert.match(internal,/a\.submission_id is not null/);
 const route=fs.readFileSync('app/supplier-portal/evidence/route.ts','utf8');
 assert.match(route,/upsert:false/);
 assert.match(route,/qualisphere_supplier_finalize_evidence/);
 assert.match(fs.readFileSync('lib/scarEvidenceServer.ts','utf8'),/digest\("hex"\)!==meta\.sha256/);
});
