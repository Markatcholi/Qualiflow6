// Presentation only: scope the editor by role category, never authorization.
export function permissionEditorModule(category: string, roleCode = ""): string | null {
  if (roleCode.startsWith("ncmr_")) return "ncmr";
  if (roleCode.startsWith("capa_")) return "capa";
  if (roleCode.startsWith("equipment_")) return "equipment";
  if (roleCode.startsWith("audit_")) return "audit_management";
  if (roleCode.startsWith("scar_")) return "scar";
  if (roleCode.startsWith("training_")) return "training";
  if (roleCode.startsWith("document_control_")) return "controlled_documents";
  if (["receiving_inspector", "supply_chain_specialist", "supplier_coordinator"].includes(roleCode)) return "suppliers";
  const normalized = category.trim().toLowerCase().replace(/[\s_-]+/g, " ");
  if (["equipment", "equipment management"].includes(normalized)) return "equipment";
  if (["audit", "audit management"].includes(normalized)) return "audit_management";
  if (["scar", "supplier corrective action", "supplier corrective action request", "supplier corrective action requests"].includes(normalized)) return "scar";
  if (["training", "training management"].includes(normalized)) return "training";
  if (["document control", "controlled documents", "controlled document", "document management"].includes(normalized)) return "controlled_documents";
  if (["capa", "corrective and preventive action", "corrective preventive action", "corrective action preventive action"].includes(normalized)) return "capa";
  if (["ncmr", "nonconformance", "non conformance", "nonconformance management"].includes(normalized)) return "ncmr";
  if (["supplier", "suppliers", "supplier management", "receiving inspection", "supply chain"].includes(normalized)) return "suppliers";
  return null;
}

export function visibleRolePermissions<T extends { code: string; module_code: string }>(
  catalog: T[], moduleCode: string | null, selected: string[], showAll = false,
): T[] {
  if (showAll || !moduleCode) return catalog;
  // Keep previously assigned permissions visible and editable, even if outside the role category.
  return catalog.filter(p => p.module_code === moduleCode || selected.includes(p.code));
}
