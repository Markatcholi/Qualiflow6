"use client";

import Link from "next/link";
import { useEffect, useState } from "react";
import TrainingMethodsManager from "../../components/TrainingMethodsManager";
import { supabase } from "../../lib/supabaseClient";

type Authority = "qms_administrator" | "training_coordinator";
type Assignment = { user_email: string; role_code: Authority };

export default function QmsAdministrationPage() {
  const [tenantId, setTenantId] = useState("");
  const [companyAdmin, setCompanyAdmin] = useState(false);
  const [qmsAdmin, setQmsAdmin] = useState(false);
  const [trainingEnabled, setTrainingEnabled] = useState(false);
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
        supabase.from("tenant_memberships").select("user_email").eq("tenant_id", tenant).eq("membership_status", "active").order("user_email"),
        supabase.from("tenant_module_access").select("module_code").eq("tenant_id", tenant).eq("is_enabled", true),
        supabase.from("tenants").select("is_internal").eq("id", tenant).maybeSingle(),
      ]);
      const error = [company, qms, members, modules, internal].find(result => result.error)?.error;
      if (error) throw error;
      if (!company.data && !qms.data) throw new Error("Company Administrator or QMS Administrator access is required.");
      setCompanyAdmin(company.data === true);
      setQmsAdmin(qms.data === true);
      setTrainingEnabled(internal.data?.is_internal === true || !!modules.data?.some(row => row.module_code === "training"));
      setEmployees((members.data || []).map(member => String(member.user_email).trim().toLowerCase()));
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
      {loading && <p>Loading QMS Administration…</p>}
      {message && <p role="status">{message}</p>}
      {tenantId && companyAdmin && renderAssignments("qms_administrator", "QMS Administrators")}
      {tenantId && qmsAdmin && trainingEnabled && <>
        {renderAssignments("training_coordinator", "Training Coordinators")}
        <TrainingMethodsManager tenantId={tenantId} />
      </>}
    </main>
  );
}
