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

/** Master and revision shortcuts share the DCI creation permission gate. */
export function repositoryMasterFile(doc: RepositoryDocument, canCreateDci: boolean) {
  if (!canCreateDci || repositoryGroup(doc.status) === "in_workflow") return null;
  if (!doc.file_path && !doc.file_url) return null;
  return { filePath: doc.file_path, legacyUrl: doc.file_url, label: "Open Master Copy" };
}

export function canReviseRepositoryDocument(status: string, canCreateDci: boolean) {
  return canCreateDci && repositoryGroup(status) === "released";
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

export function hasDocumentSearchCriteria(criteria: { query: string; owner: string; revision: string; docType: string; department: string }): boolean {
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
