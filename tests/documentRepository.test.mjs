import { test } from "node:test";
import assert from "node:assert/strict";
import { repositoryGroup, repositoryFile, missingRepositoryFileLabel, repositoryMasterFile, canReviseRepositoryDocument } from "../lib/documentRepository.ts";

test("repository separates released, historical and workflow revisions", () => {
  for (const status of ["release", "effective"]) assert.equal(repositoryGroup(status), "released");
  for (const status of ["superseded", "obsolete", "withdrawn"]) assert.equal(repositoryGroup(status), "historical");
  for (const status of ["draft", "collaboration", "formal_review", "approved", "release_ready", "rejected"]) assert.equal(repositoryGroup(status), "in_workflow");
});

test("released and historical copies never fall back to working or unstamped release files", () => {
  for (const status of ["release", "effective", "superseded", "obsolete", "withdrawn"]) {
    const doc = { status, file_path: "tenant/company/master.docx", file_url: "master", release_pdf_file_path: "unstamped.pdf" };
    assert.equal(repositoryFile(doc), null);
    assert.equal(missingRepositoryFileLabel(status), "Controlled copy unavailable");
    const target = repositoryFile({ ...doc, controlled_copy_file_path: "tenant/company/controlled.pdf", controlled_copy_file_url: "controlled" });
    assert.equal(target?.filePath, "tenant/company/controlled.pdf");
    assert.equal(target?.legacyUrl, "controlled");
    assert.equal(target?.label, repositoryGroup(status) === "historical" ? "Open Historical Copy" : "Open Controlled PDF");
  }
});

test("workflow opens only the explicitly labeled working copy; controlled legacy URLs remain supported", () => {
  assert.deepEqual(repositoryFile({ status: "draft", file_url: "working", controlled_copy_file_url: "old controlled" }), { filePath: undefined, legacyUrl: "working", label: "Open Working Copy" });
  assert.equal(repositoryFile({ status: "release", controlled_copy_file_url: "legacy controlled" })?.legacyUrl, "legacy controlled");
  assert.equal(repositoryFile({ status: "draft", controlled_copy_file_url: "controlled" }), null);
});

test("master access uses an authorized capability and revision requires DCI creation; controlled copies remain available", () => {
  const doc = { status: "release", file_path: "master.docx", controlled_copy_file_path: "controlled.pdf" };
  assert.equal(repositoryMasterFile(doc, false), null);
  assert.equal(canReviseRepositoryDocument(doc.status, false), false);
  assert.equal(repositoryFile(doc)?.filePath, "controlled.pdf");
  assert.equal(repositoryMasterFile(doc, true)?.filePath, "master.docx");
  assert.equal(canReviseRepositoryDocument(doc.status, true), true);
  assert.equal(canReviseRepositoryDocument("effective", true), true);
  for (const status of ["draft", "approved", "rejected", "superseded", "obsolete", "withdrawn"]) {
    assert.equal(canReviseRepositoryDocument(status, true), false);
  }
  assert.equal(repositoryMasterFile({ ...doc, status: "draft" }, true), null);
  assert.equal(repositoryMasterFile({ ...doc, status: "obsolete" }, true)?.filePath, "master.docx");
  assert.equal(repositoryMasterFile({ ...doc, status: "obsolete" }, false), null);
});

test("register is restricted to the explicit coordination and viewing capabilities", async () => {
  const {canViewDocumentRegister}=await import("../lib/documentRepository.ts");
  assert.equal(canViewDocumentRegister(null),false);
  assert.equal(canViewDocumentRegister({permissions:["document.view","document.create","document.own"]}),false);
  assert.equal(canViewDocumentRegister({permissions:["document.coordinate"]}),false);
  assert.equal(canViewDocumentRegister({permissions:["document.view","document.coordinate"]}),true);
});
test("default search includes released and superseded but not closed-out or in-progress revisions", async () => {
  const {searchLifecycleStatuses,hasDocumentSearchCriteria}=await import("../lib/documentRepository.ts");
  assert.deepEqual(searchLifecycleStatuses("released_superseded"),["release","effective","superseded"]);
  assert.deepEqual(searchLifecycleStatuses("release"),["release","effective"]);
  assert.equal(hasDocumentSearchCriteria({query:" ",revision:"",department:""}),false);
  assert.equal(hasDocumentSearchCriteria({query:"SOP-0001",revision:"",department:""}),true);
  assert.equal(hasDocumentSearchCriteria({query:"",revision:"",department:"Quality"}),true);
});
test("search groups revisions by document number and lists released before superseded",async()=>{
  const {sortDocumentSearchResults}=await import("../lib/documentRepository.ts");
  const docs=[
    {document_number:"SOP-0010",revision:"A",status:"release",effective_date:"2026-01-01"},
    {document_number:"SOP-0001",revision:"A",status:"superseded",effective_date:"2025-01-01"},
    {document_number:"SOP-0001",revision:"C",status:"release",effective_date:"2026-02-01"},
    {document_number:"SOP-0001",revision:"B",status:"superseded",effective_date:"2025-08-01"}
  ];
  assert.deepEqual(sortDocumentSearchResults(docs).map(d=>[d.document_number,d.revision]),[["SOP-0001","C"],["SOP-0001","B"],["SOP-0001","A"],["SOP-0010","A"]]);
});

test("case-insensitive duplicate released records cannot be treated as confirmed current revisions", async()=>{
  const {conflictingReleasedDocumentNumbers,documentNumberKey}=await import("../lib/documentRepository.ts");
  const conflicts=conflictingReleasedDocumentNumbers([
    {document_number:"SPEC-0002",status:"release"},
    {document_number:"Spec-0002",status:"release"},
    {document_number:"SPEC-0002",status:"draft"},
    {document_number:"SOP-0001",status:"release"},
    {document_number:"SOP-0001",status:"superseded"}
  ]);
  assert.deepEqual([...conflicts],["spec-0002"]);
  assert.equal(canReviseRepositoryDocument("release",true,conflicts.has(documentNumberKey("SPEC-0002"))),false);
  assert.equal(canReviseRepositoryDocument("release",true,conflicts.has(documentNumberKey("SOP-0001"))),true);
  assert.equal(canReviseRepositoryDocument("superseded",true),false);
});
