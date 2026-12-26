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

test("master and revision shortcuts require DCI creation; controlled copies remain available", () => {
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
