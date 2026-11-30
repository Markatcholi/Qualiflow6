"use client";

import { useEffect, useState } from "react";
import { supabase } from "../lib/supabaseClient";

export const coordinatorRoles = [
  { code: "audit_coordinator", module: "audit_management", title: "Audit Coordinators" },
  { code: "capa_coordinator", module: "capa", title: "CAPA Coordinators" },
  { code: "change_control_coordinator", module: "change_control", title: "Change Control Coordinators" },
  { code: "complaint_coordinator", module: "complaints", title: "Complaint Coordinators" },
  { code: "document_control_coordinator", module: "controlled_documents", title: "Document Control Coordinators" },
  { code: "equipment_coordinator", module: "equipment", title: "Equipment Coordinators" },
  { code: "ncmr_coordinator", module: "ncmr", title: "NCMR Coordinators" },
  { code: "oos_oot_coordinator", module: "oos_oot", title: "OOS/OOT Coordinators" },
  { code: "scar_coordinator", module: "scar", title: "SCAR Coordinators" },
  { code: "supplier_coordinator", module: "suppliers", title: "Supplier Coordinators" },
  { code: "training_coordinator", module: "training", title: "Training Coordinators" },
] as const;
type Authority = "qms_administrator" | typeof coordinatorRoles[number]["code"];
type Assignment = { user_email: string; role_code: Authority };

type ModuleRole = { value: string; label: string };
type Props = {
  tenantId: string;
  otherRoles?: ModuleRole[];
  otherEmployees?: string[];
  assignOtherRole?: (email: string, role: string) => Promise<void>;
  onModuleAssignmentChanged?: () => Promise<void>;
};

export default function QmsRoleAssignments({ tenantId, otherRoles = [], otherEmployees = [], assignOtherRole, onModuleAssignmentChanged }: Props) {
  const [companyAdmin, setCompanyAdmin] = useState(false);
  const [qmsAdmin, setQmsAdmin] = useState(false);
  const [enabledModules, setEnabledModules] = useState<string[]>([]);
  const [employees, setEmployees] = useState<string[]>([]);
  const [assignments, setAssignments] = useState<Assignment[]>([]);
  const [selected, setSelected] = useState<Partial<Record<Authority, string>>>({});
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [moduleRole, setModuleRole] = useState("");
  const [moduleEmployee, setModuleEmployee] = useState("");
  const [message, setMessage] = useState("");

  const loadAssignments = async (tenant: string) => {
    const [admins, coordinators] = await Promise.all([
      supabase.from("qms_authority_assignments").select("user_email,role_code").eq("tenant_id", tenant).order("user_email"),
      supabase.rpc("qualisphere_list_module_coordinators", { p_tenant_id: tenant }),
    ]);
    if (admins.error || coordinators.error) throw admins.error || coordinators.error;
    setAssignments([...(admins.data || []), ...(coordinators.data || [])] as Assignment[]);
  };

  useEffect(() => {
    const initialize = async () => {
      const tenant = tenantId;
      const [company, qms, members, modules, internal] = await Promise.all([
        supabase.rpc("qualisphere_is_company_admin", { p_tenant_id: tenant }),
        supabase.rpc("qualisphere_has_qms_authority", { p_tenant_id: tenant, p_role_code: "qms_administrator" }),
        supabase.rpc("qualisphere_list_qms_assignment_candidates", { p_tenant_id: tenant }),
        supabase.from("tenant_module_access").select("module_code").eq("tenant_id", tenant).eq("is_enabled", true),
        supabase.from("tenants").select("is_internal").eq("id", tenant).maybeSingle(),
      ]);
      const error = [company, qms, members, modules, internal].find(result => result.error)?.error;
      if (error) throw error;
      if (!company.data && !qms.data) return;
      setCompanyAdmin(company.data === true);
      setQmsAdmin(qms.data === true);
      setEnabledModules(internal.data?.is_internal === true
        ? coordinatorRoles.map(role => role.module)
        : (modules.data || []).map(row => String(row.module_code)));
      setEmployees((members.data || []).map((member: {user_email: string}) => member.user_email).sort());
      await loadAssignments(tenant);
    };
    void initialize()
      .catch(error => setMessage(error?.message || "Unable to load QMS Administration."))
      .finally(() => setLoading(false));
  }, [tenantId]);

  const updateAssignment = async (role: Authority, email: string, grant: boolean) => {
    setBusy(true);
    setMessage("");
    try {
      const { error } = await supabase.rpc("qualisphere_set_qms_authority", {
        p_tenant_id: tenantId, p_user_email: email, p_role_code: role, p_grant: grant,
      });
      if (error) throw error;
      setSelected(current => ({ ...current, [role]: "" }));
      await loadAssignments(tenantId);
      if (role !== "qms_administrator") await onModuleAssignmentChanged?.();
      setMessage(grant ? "Role assigned." : "Role removed.");
      return true;
    } catch (error) {
      setMessage((error as { message?: string })?.message || "Unable to update the role.");
      return false;
    } finally {
      setBusy(false);
    }
  };

  const renderAssignments = (role: Authority, title: string) => {
    const rows = assignments.filter(row => row.role_code === role);
    return (
      <section>
        <h2>{title}</h2>
        <ul>{rows.map(row => <li key={row.user_email}>
          {row.user_email}{" "}
          <button type="button" disabled={busy} onClick={() => void updateAssignment(role, row.user_email, false)}>Remove</button>
        </li>)}</ul>
        <label>
          Employee{" "}
          <select value={selected[role] || ""} onChange={event => setSelected(current => ({ ...current, [role]: event.target.value }))}>
            <option value="">Select an active employee</option>
            {employees.filter(email => !rows.some(row => row.user_email === email))
              .map(email => <option key={email} value={email}>{email}</option>)}
          </select>
        </label>{" "}
        <button type="button" disabled={busy || !selected[role]} onClick={() => void updateAssignment(role, selected[role]!, true)}>Assign</button>
      </section>
    );
  };

  const availableCoordinators = qmsAdmin ? coordinatorRoles.filter(role => enabledModules.includes(role.module)) : [];
  const coordinator = availableCoordinators.find(role => role.code === moduleRole);
  const moduleOptions = [
    ...otherRoles,
    ...availableCoordinators.map(role => ({ value: role.code, label: role.title.slice(0, -1) })),
  ].sort((left, right) => left.label.localeCompare(right.label));
  const moduleCandidates = coordinator ? employees : otherEmployees;
  const coordinatorAssignments = assignments.filter(row => row.role_code !== "qms_administrator");
  const assignModuleRole = async () => {
    if (coordinator) {
      if (await updateAssignment(coordinator.code, moduleEmployee, true)) setModuleRole("");
    } else if (assignOtherRole) {
      setBusy(true);
      setMessage("");
      try {
        await assignOtherRole(moduleEmployee, moduleRole);
        setModuleRole("");
        setMessage("Role assigned.");
      } catch (error) {
        setMessage((error as { message?: string })?.message || "Unable to assign module access.");
      } finally {
        setBusy(false);
      }
    }
  };

  if (!loading && !companyAdmin && !qmsAdmin && !message && !moduleOptions.length) return null;

  return (
    <section style={{ padding: 16, border: "1px solid #cbd5e1", borderRadius: 8, marginBottom: 16 }}>
      <h3>QMS Role Assignments</h3>
      {loading && <p>Loading role assignments…</p>}
      {message && <p role="status">{message}</p>}
      {tenantId && companyAdmin && renderAssignments("qms_administrator", "QMS Administrators")}
      {moduleOptions.length > 0 && <section>
        <h3>Assign Module Access</h3>
        <label>Module access role{" "}
          <select value={moduleRole} onChange={event => { setModuleRole(event.target.value); setModuleEmployee(""); }}>
            <option value="">Select a role</option>
            {moduleOptions.map(option => <option key={option.value} value={option.value}>{option.label}</option>)}
          </select>
        </label>{" "}
        <label>Employee{" "}
          <select value={moduleEmployee} onChange={event => setModuleEmployee(event.target.value)}>
            <option value="">Select an employee</option>
            {moduleCandidates.map(email => <option key={email} value={email}>{email}</option>)}
          </select>
        </label>{" "}
        <button type="button" onClick={() => void assignModuleRole()} disabled={busy || !moduleEmployee || !moduleRole}>Assign Access</button>
        {coordinatorAssignments.length > 0 && <details>
          <summary>Coordinator assignments</summary>
          <ul>{coordinatorAssignments.map(row => <li key={row.role_code + ":" + row.user_email}>
            {row.user_email} · {coordinatorRoles.find(role => role.code === row.role_code)?.title.slice(0, -1)}{" "}
            <button type="button" disabled={busy} onClick={() => void updateAssignment(row.role_code, row.user_email, false)}>Remove</button>
          </li>)}</ul>
        </details>}
      </section>}
    </section>
  );
}
