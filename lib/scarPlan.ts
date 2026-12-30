export const SCAR_PLAN_TEXT_LIMIT = 6000;
export const SCAR_PLAN_FIELDS = [
  { key: "containment_correction", label: "Immediate containment and correction" },
  { key: "root_cause", label: "Investigation and root cause" },
  { key: "corrective_actions", label: "Proposed corrective actions" },
  { key: "planned_completion_date", label: "Planned implementation completion date" },
] as const;
export type ScarPlanField = typeof SCAR_PLAN_FIELDS[number]["key"];
export type ScarPlanResponse = Record<ScarPlanField, string>;
export const emptyScarPlan: ScarPlanResponse = {
  containment_correction: "", root_cause: "", corrective_actions: "", planned_completion_date: "",
};
export type ScarPlanSubmission = {
  id: string; cycle: number; response: ScarPlanResponse; signed_by: string; signer_name: string | null;
  signature_meaning: string; submitted_at: string; decision: "accepted" | "returned" | null;
  supplier_feedback: string | null; reviewed_at: string | null;
};
export type InternalScarPlanSubmission = ScarPlanSubmission & { internal_notes: string | null; reviewed_by: string | null };
export type ScarPlanState<T extends ScarPlanSubmission = ScarPlanSubmission> = {
  stage: string; cycle: number; draft?: ScarPlanResponse | null; history: T[];
  implementation_due_date?: string | null;
};
export function normalizeScarPlan(value: unknown): ScarPlanResponse | null {
  if (!value || typeof value !== "object" || Array.isArray(value)) return null;
  const input = value as Record<string, unknown>;
  const allowed = new Set<string>(SCAR_PLAN_FIELDS.map(f => f.key));
  if (Object.keys(input).some(k => !allowed.has(k))) return null;
  const result = { ...emptyScarPlan };
  for (const { key } of SCAR_PLAN_FIELDS) {
    const field = input[key] ?? "";
    if (typeof field !== "string" || field.length > SCAR_PLAN_TEXT_LIMIT) return null;
    result[key] = field.trim();
  }
  if (result.planned_completion_date && !/^\d{4}-\d{2}-\d{2}$/.test(result.planned_completion_date)) return null;
  return result;
}
export function planIsComplete(response: ScarPlanResponse): boolean {
  return SCAR_PLAN_FIELDS.every(({ key }) => response[key].trim().length > 0);
}
