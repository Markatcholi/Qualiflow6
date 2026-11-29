"use client";

import Link from "next/link";
import { useEffect, useState } from "react";
import TrainingMethodsManager from "../../components/TrainingMethodsManager";
import { supabase } from "../../lib/supabaseClient";

const coordinatorRoles = [
  { code: "audit_coordinator", module: "audit_management", title: "Audit Coordinators" },
  { code: "capa_coordinator", module: "capa", title: "CAPA Coordinators" },
  { code: "change_control_coordinator", module: "change_control", title: "Change Control Coordinators" },
  { code: "complaint_coordinator", module: "complaints", title: "Complaint Coordinators" },
  { code: "document_control_coordinator", module: "controlled_documents", title: "Document Control Coordinators" },
  { code: "equipment_coordinator", module: "equipment", title: "Equipment Coordinators" },
  { code: "ncmr_coordinator", module: "ncmr", title: "NCMR Coordinators" },
  { code: "oos_oot_coordinator", module: "oos_oot", title: "OOS/OOT Coordinators" },
  { code: "scar_coordinator", module: "scar", title: "SCAR Coordinators" },
  { code: "training_coordinator", module: "training", title: "Training Coordinators" },
] as const;
type Authority = "qms_administrator" | typeof coordinatorRoles[number]["code"];
type Assignment = { user_email: string; role_code: Authority };

export default function QmsAdministrationPage() {
  const [tenantId, setTenantId] = useState("");
  const [companyAdmin, setCompanyAdmin] = useState(false);
  const [qmsAdmin, setQmsAdmin] = useState(false);
  const [enabledModules, setEnabledModules] = useState<string[]>([]);
  const [employees, setEmployees] = useState<string[]>([]);
  const [assignments, setAssignments] = useState<Assignment[]>([]);
  const [selected, setSelected] = useState<Partial<Record<Authority, string>>>({});
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState("");

  const loadAssignments = async (tenant: string) => {
    const result = await supabase.from("qms_authority_assignments")
      .select("user_email,role_code").eq("tenant_id", tenant).order("user_email");
    if (result.error) throw result.error;
    setAssignments((result.data || []) as Assignment[]);
  };

  useEffect(() => {
    const initialize = async () => {
      const tenant = window.localStorage.getItem("qualisphere_active_tenant_id");
      if (!tenant) throw new Error("Select a company in My Workspace.");
      const [company, qms, members, modules, internal] = await Promise.all([
        supabase.rpc("qualisphere_is_company_admin", { p_tenant_id: tenant }),
        supabase.rpc("qualisphere_has_qms_authority", { p_tenant_id: tenant, p_role_code: "qms_administrator" }),
        supabase.rpc("qualisphere_list_qms_assignment_candidates", { p_tenant_id: tenant }),
        supabase.from("tenant_module_access").select("module_code").eq("tenant_id", tenant).eq("is_enabled", true),
        supabase.from("tenants").select("is_internal").eq("id", tenant).maybeSingle(),
      ]);
      const error = [company, qms, members, modules, internal].find(result => result.error)?.error;
      if (error) throw error;
      if (!company.data && !qms.data) throw new Error("Company Administrator or QMS Administrator access is required.");
      setCompanyAdmin(company.data === true);
      setQmsAdmin(qms.data === true);
      setEnabledModules(internal.data?.is_internal === true
        ? coordinatorRoles.map(role => role.module)
        : (modules.data || []).map(row => String(row.module_code)));
      setEmployees((members.data || []).map((member: {user_email: string}) => member.user_email).sort());
      await loadAssignments(tenant);
      setTenantId(tenant);
    };
    void initialize()
      .catch(error => setMessage(error?.message || "Unable to load QMS Administration."))
      .finally(() => setLoading(false));
  }, []);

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
      setMessage(grant ? "Role assigned." : "Role removed.");
    } catch (error) {
      setMessage((error as { message?: string })?.message || "Unable to update the role.");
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

  return (
    <main style={{ padding: 20 }}>
      <h1>QMS Administration</h1>
      <Link href="/workspace">Back to My Workspace</Link>
      <p>New assignments are active in Training. You can prepare coordinator assignments for the other modules here.</p>
      {loading && <p>Loading QMS Administration…</p>}
      {message && <p role="status">{message}</p>}
      {tenantId && companyAdmin && renderAssignments("qms_administrator", "QMS Administrators")}
      {tenantId && qmsAdmin && coordinatorRoles.filter(role => enabledModules.includes(role.module))
        .map(role => <details key={role.code}><summary>{role.title}</summary>
          {renderAssignments(role.code, role.title)}
        </details>)}
      {tenantId && qmsAdmin && enabledModules.includes("training") && <TrainingMethodsManager tenantId={tenantId} />}
    </main>
  );
}
