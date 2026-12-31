const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const vm=require('node:vm');
const ts=require('typescript');
const out={};
vm.runInNewContext(ts.transpileModule(fs.readFileSync('lib/scarIssue.ts','utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS}}).outputText,{exports:out});
const read=p=>fs.readFileSync(p,'utf8');
test('description required, existing compatible title and issue summary derived from one input',()=>{
 assert.equal(out.buildScarIssueFields(' \n\t '),null);
 const fields=out.buildScarIssueFields('  Dimensional criteria failed.\nSecond detail.  ');
 assert.equal(fields.description,'Dimensional criteria failed.\nSecond detail.');
 assert.equal(fields.issue_summary,fields.description);
 assert.equal(fields.title,'Dimensional criteria failed. Second detail.');
 const long='🧪'.repeat(300);
 const f=out.buildScarIssueFields(long);
 assert.equal(f.description,long);
 assert.equal(Array.from(f.title).length,160);
 assert.equal(f.title.at(-1),'…');
});
test('description precedence and historic fallback; distinct summaries retained and duplicates hidden',()=>{
 assert.equal(out.scarIssueDescription({description:' Description ',issue_summary:'Summary',issue_description:'Prior',title:'Title'}),'Description');
 assert.equal(out.scarIssueDescription({description:' ',issue_summary:'Summary'}),'Summary');
 assert.equal(out.scarIssueDescription({issue_description:'Historical issue'}),'Historical issue');
 assert.equal(out.scarIssueDescription({title:'Historic title'}),'Historic title');
 assert.equal(out.scarIssueDescription({scar_title:'Legacy title'}),'Legacy title');
 assert.equal(out.distinctScarIssueSummary({description:' Same ',issue_summary:'Same'}),'');
 assert.equal(out.distinctScarIssueSummary({description:' Full detail ',issue_summary:'Old summary'}),'Old summary');
 assert.equal(out.distinctScarIssueSummary({issue_summary:'Summary only'}),'');
});
test('initiation has no separate title input and requires description before insert',()=>{
 const form=read('app/supplier-quality/scars/new/page.tsx');
 assert.doesNotMatch(form,/label="Title"|setTitle\(|SCAR title is required/);
 assert.match(form,/const issue = buildScarIssueFields\(description\)/);
 assert.match(form,/if \(!issue\) return alert\("Description is required."\)/);
 assert.match(form,/\.insert\(\{[\s\S]*?\.\.\.issue,/);
 assert.match(form,/label="Description"><textarea required/);
 assert.match(form,/setDescription\(ncmr.issue_description \|\| ncmr.title \|\| ""\)/);
 assert.match(form,/assigned_supplier_contact: contactEmail \|\| null/);
});
test('register and portal detail show one description and number, preserving distinct legacy summary',()=>{
 const register=read('app/supplier-quality/scars/page.tsx'),detail=read('app/supplier-quality/scars/[id]/page.tsx'),portal=read('app/supplier-portal/page.tsx');
 assert.match(register,/<th style=\{thStyle\}>Description<\/th>/);
 assert.match(register,/scarIssuePreview\(scarIssueDescription\(scar\)\)/);
 assert.match(detail,/!portalManaged && scar.title/);
 assert.match(detail,/const issueDescription=scarIssueDescription\(scar\)/);
 assert.match(detail,/historicalSummary&&<FieldRow label="Issue Summary"/);
 assert.match(portal,/<h2>\{record.scar_number\|\|"SCAR"\}<\/h2>/);
});
