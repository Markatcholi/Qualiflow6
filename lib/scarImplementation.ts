export const SCAR_IMPLEMENTATION_TEXT_LIMIT = 6000;
export const SCAR_IMPLEMENTATION_FIELDS = [
  { key: "completed_actions", label: "Completed corrective actions and actual implementation dates" },
  { key: "actual_completion_date", label: "Actual implementation completion date" },
] as const;
export type ScarImplementationField = typeof SCAR_IMPLEMENTATION_FIELDS[number]["key"];
export type ScarImplementationResponse = Record<ScarImplementationField, string>;
export const emptyScarImplementation: ScarImplementationResponse = {
  completed_actions: "", actual_completion_date: "",
};
export type ScarImplementationSubmission = {
  id: string; cycle: number; response: ScarImplementationResponse; signed_by: string; signer_name: string | null;
  signature_meaning: string; submitted_at: string; decision: "accepted" | "returned" | null;
  supplier_feedback: string | null; reviewed_at: string | null;
};
export type InternalScarImplementationSubmission = ScarImplementationSubmission & { internal_notes: string | null; reviewed_by: string | null };
export type ScarImplementationState<T extends ScarImplementationSubmission = ScarImplementationSubmission> = {
  stage: string; cycle: number; draft?: ScarImplementationResponse | null; history: T[];
  implementation_due_date?: string | null;
  accepted_actions?: string | null;
  rework_feedback?: string | null;
};
export function normalizeScarImplementation(value: unknown): ScarImplementationResponse | null {
  if (!value || typeof value !== "object" || Array.isArray(value)) return null;
  const input = value as Record<string, unknown>;
  const allowed = new Set<string>(SCAR_IMPLEMENTATION_FIELDS.map(f => f.key));
  if (Object.keys(input).some(k => !allowed.has(k))) return null;
  const result = { ...emptyScarImplementation };
  for (const { key } of SCAR_IMPLEMENTATION_FIELDS) {
    const field = input[key] ?? "";
    if (typeof field !== "string" || field.length > SCAR_IMPLEMENTATION_TEXT_LIMIT) return null;
    result[key] = field.trim();
  }
  if (result.actual_completion_date && !/^\d{4}-\d{2}-\d{2}$/.test(result.actual_completion_date)) return null;
  return result;
}
export function implementationIsComplete(response: ScarImplementationResponse): boolean {
  return SCAR_IMPLEMENTATION_FIELDS.every(({ key }) => response[key].trim().length > 0);
}
