// SCAR initiation captures one issue description. The legacy title/summary
// columns remain populated for register guards, workspace and older consumers.
type ScarIssue = {
  description?: string | null;
  issue_summary?: string | null;
  issue_description?: string | null;
  title?: string | null;
  scar_title?: string | null;
};

function clean(value?: string | null): string {
  return typeof value === "string" ? value.trim() : "";
}

export function scarIssueDescription(scar: ScarIssue): string {
  return clean(scar.description) || clean(scar.issue_summary) || clean(scar.issue_description)
    || clean(scar.title) || clean(scar.scar_title);
}

export function scarIssuePreview(value: string, maxLength=160): string {
  const compact = Array.from(value.trim().replace(/\s+/g," "));
  return compact.length > maxLength ? compact.slice(0,maxLength-1).join("")+"…" : compact.join("");
}

export function buildScarIssueFields(input: string) {
  const description=clean(input);
  if(!description) return null;
  return {description,issue_summary:description,title:scarIssuePreview(description)};
}

export function distinctScarIssueSummary(scar: ScarIssue): string {
  const summary=clean(scar.issue_summary);
  return summary && summary!==scarIssueDescription(scar) ? summary : "";
}
