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
