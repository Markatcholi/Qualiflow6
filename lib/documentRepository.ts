export type RepositoryGroup = "released" | "in_workflow" | "historical";

export function repositoryGroup(status: string): RepositoryGroup {
  if (status === "release" || status === "effective") return "released";
  if (status === "superseded" || status === "obsolete" || status === "withdrawn") return "historical";
  return "in_workflow";
}

type RepositoryDocument = {
  status: string;
  controlled_copy_file_path?: string | null;
  controlled_copy_file_url?: string | null;
  file_path?: string | null;
  file_url?: string | null;
};

export function repositoryFile(doc: RepositoryDocument) {
  const group = repositoryGroup(doc.status);
  const controlled = group !== "in_workflow";
  const filePath = controlled ? doc.controlled_copy_file_path : doc.file_path;
  const legacyUrl = controlled ? doc.controlled_copy_file_url : doc.file_url;
  if (!filePath && !legacyUrl) return null;
  return {
    filePath,
    legacyUrl,
    label: group === "historical" ? "Open Historical Copy" : controlled ? "Open Controlled PDF" : "Open Working Copy",
  };
}

export function missingRepositoryFileLabel(status: string) {
  return repositoryGroup(status) === "in_workflow" ? "No working copy" : "Controlled copy unavailable";
}

/** Master access uses the authorized capability for the entry point. */
export function repositoryMasterFile(doc: RepositoryDocument, canOpenMasterCopy: boolean) {
  if (!canOpenMasterCopy || repositoryGroup(doc.status) === "in_workflow") return null;
  if (!doc.file_path && !doc.file_url) return null;
  return { filePath: doc.file_path, legacyUrl: doc.file_url, label: "Open Master Copy" };
}

export function canReviseRepositoryDocument(status: string, canCreateDci: boolean, hasReleaseConflict = false) {
  return canCreateDci && repositoryGroup(status) === "released" && !hasReleaseConflict;
}

export function documentNumberKey(number: string): string {
  return number.trim().toLowerCase();
}

/** Do not infer a current revision from the date when two released records share a number. */
export function conflictingReleasedDocumentNumbers(documents: {document_number: string; status: string}[]): Set<string> {
  const counts = new Map<string, number>();
  for (const doc of documents) {
    if (repositoryGroup(doc.status) !== "released") continue;
    const key = documentNumberKey(doc.document_number);
    if (key) counts.set(key, (counts.get(key) || 0) + 1);
  }
  return new Set([...counts].filter(([,count]) => count > 1).map(([key]) => key));
}

/** The full register requires the assigned coordination capability, not a role name or legacy bypass. */
export function canViewDocumentRegister(access: { permissions: string[] } | null): boolean {
  return !!access && access.permissions.includes("document.view") && access.permissions.includes("document.coordinate");
}

export function searchLifecycleStatuses(filter: string): string[] | null {
  if (filter === "released_superseded") return ["release", "effective", "superseded"];
  if (filter === "release") return ["release", "effective"];
  if (filter === "historical") return ["superseded", "obsolete", "withdrawn"];
  return null;
}

export function hasDocumentSearchCriteria(criteria: { query: string; revision: string; department: string }): boolean {
  return Object.values(criteria).some(value => value.trim().length > 0);
}

type SearchRevision = { document_number: string; status: string; revision: string; effective_date?: string | null; created_at?: string | null };

export function sortDocumentSearchResults<T extends SearchRevision>(documents: T[]): T[] {
  const priority = (status: string) => repositoryGroup(status) === "released" ? 0 : status === "superseded" ? 1 : 2;
  return [...documents].sort((a, b) =>
    a.document_number.localeCompare(b.document_number, undefined, { sensitivity: "base", numeric: true }) ||
    priority(a.status) - priority(b.status) ||
    String(b.effective_date || "").localeCompare(String(a.effective_date || "")) ||
    String(b.created_at || "").localeCompare(String(a.created_at || "")) ||
    b.revision.localeCompare(a.revision, undefined, { numeric: true })
  );
}
