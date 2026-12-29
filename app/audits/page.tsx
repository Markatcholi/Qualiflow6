"use client";

import { useEffect, useState } from "react";
import { supabase } from "../../lib/supabaseClient";
import { canManageAudit, deniedAuditAccess, fetchAuditAccess, fetchEligibleAuditOwners, hasAuditPermission } from "../../lib/auditAccess";

type Audit = {
  id: string;
  tenant_id: string;
  audit_number: string | null;
  audit_title: string | null;
  audit_type: string | null;
  audit_scope: string | null;
  auditor: string | null;
  owner_email: string | null;
  is_locked: boolean | null;
  closure_approval_status: string | null;
  audit_date: string | null;
  status: string | null;
  created_at: string | null;
};

type AuditFinding = {
  id: string;
  tenant_id: string;
  audit_id: string | null;
  finding_title: string | null;
  finding_description: string | null;
  finding_severity: string | null;
  clause_reference: string | null;
  evidence: string | null;
  capa_required: boolean | null;
  capa_id: string | null;
  finding_status: string | null;
  created_at: string | null;
};

export default function AuditsPage() {
  const [audits, setAudits] = useState<Audit[]>([]);
  const [activeTenantId, setActiveTenantId] = useState("");
  const [access, setAccess] = useState(deniedAuditAccess);
  const [currentUserEmail, setCurrentUserEmail] = useState("");
  const [accessMessage, setAccessMessage] = useState("Checking Audit access...");
  const [findings, setFindings] = useState<AuditFinding[]>([]);

  const [auditTitle, setAuditTitle] = useState("");
  const [auditType, setAuditType] = useState("internal_audit");
  const [auditObjectives, setAuditObjectives] = useState("");
  const [auditScope, setAuditScope] = useState("");
  const [auditor, setAuditor] = useState("");
  const [auditUsers, setAuditUsers] = useState<string[]>([]);
  const [auditDate, setAuditDate] = useState("");


  const [auditSearch, setAuditSearch] = useState("");
  const [auditStatusFilter, setAuditStatusFilter] = useState("");
  const [auditTypeFilter, setAuditTypeFilter] = useState("");

  const resolveActiveTenantId = () => {
    if (typeof window === "undefined") return "";
    return window.localStorage.getItem("qualisphere_active_tenant_id") || "";
  };

  const fetchData = async () => {
    const tenantId = resolveActiveTenantId();
    setActiveTenantId(tenantId);
    setAccess(deniedAuditAccess);
    setAuditUsers([]);
    if (!tenantId) {
      setAudits([]);
      setFindings([]);
      setAccessMessage("Select a Company Account.");
      return;
    }

    let verifiedAccess;
    try {
      verifiedAccess = await fetchAuditAccess(tenantId);
      const { data: userData } = await supabase.auth.getUser();
      setCurrentUserEmail(String(userData?.user?.email || "").trim().toLowerCase());
      if (!hasAuditPermission(verifiedAccess, "audit.view")) throw new Error("You do not have permission to view audit records.");
      setAccess(verifiedAccess);
      setAccessMessage("");
    } catch (e: any) {
      setAudits([]); setFindings([]);
      setAccessMessage(e?.message || "Unable to verify Audit permissions.");
      return;
    }

    const auditRes = await supabase
      .from("audits")
      .select("*")
      .eq("tenant_id", tenantId)
      .order("created_at", { ascending: false });

    const findingRes = await supabase
      .from("audit_findings")
      .select("*")
      .eq("tenant_id", tenantId)
      .order("created_at", { ascending: false });

    if (auditRes.error) {
      alert(auditRes.error.message);
      return;
    }

    if (findingRes.error) {
      alert(findingRes.error.message);
      return;
    }

    setAudits((auditRes.data as Audit[]) || []);
    setFindings((findingRes.data as AuditFinding[]) || []);

    if (verifiedAccess.enforced) {
      if (hasAuditPermission(verifiedAccess, "audit.create")) {
        try { setAuditUsers(await fetchEligibleAuditOwners(tenantId)); }
        catch (e: any) { alert(e?.message || "Unable to load eligible Audit Owners."); }
      }
      return;
    }
    const membershipRes = await supabase
      .from("tenant_memberships")
      .select("user_email")
      .eq("tenant_id", tenantId)
      .eq("membership_status", "active")
      .order("user_email", { ascending: true });
    if (!membershipRes.error) setAuditUsers((membershipRes.data || []).map((u:any) => String(u.user_email || "").toLowerCase()).filter(Boolean));
  };

  const addAuditLog = async (
    entityType: string,
    entityId: string,
    action: string,
    details: string
  ) => {
    const { error } = await supabase.rpc("qualisphere_add_audit_log", {
      p_entity_type: entityType,
      p_entity_id: entityId,
      p_action: action,
      p_details: details,
    });

    if (error) {
      console.warn("Audit Management audit log failed:", error.message);
    }
  };

  const createAudit = async () => {
    const tenantId = resolveActiveTenantId();
    if (!tenantId) return alert("Select a Company Account before creating an audit.");
    if (tenantId !== activeTenantId || !hasAuditPermission(access, "audit.create")) return alert("Audit initiation permission is required.");
    if (!auditTitle) {
      alert("Audit title is required.");
      return;
    }

    if (!auditObjectives.trim()) { alert("Audit objectives are required."); return; }
    const ownerEmail = String(auditor || "").trim().toLowerCase();
    if (!ownerEmail) return alert("Audit Owner / Lead Auditor is required.");
    if (access.enforced && !auditUsers.includes(ownerEmail)) return alert("Select an eligible Audit Owner / Lead Auditor.");

    const { data, error } = await supabase
      .from("audits")
      .insert({
        tenant_id: tenantId,
        owner_email: ownerEmail,
        audit_title: auditTitle,
        audit_type: auditType,
        audit_objectives: auditObjectives,
        audit_scope: auditScope,
        auditor: ownerEmail,
        lead_auditor: ownerEmail,
        lead_auditor_email: ownerEmail,
        audit_date: auditDate || null,
        status: "open",
      })
      .select()
      .single();

    if (error) {
      alert(error.message);
      return;
    }

    await addAuditLog(
      "audit",
      data.id,
      "created",
      `Audit created: ${data.audit_number || ""} ${auditTitle}`
    );

    setAuditTitle("");
    setAuditType("internal_audit");
    setAuditObjectives("");
    setAuditScope("");
    setAuditor("");
    setAuditDate("");

    fetchData();
  };

  const updateAuditStatus = async (audit: Audit, status: string) => {
    if (audit.is_locked || audit.status === "cancelled" || (access.enforced && (!canManageAudit(access, audit.owner_email, currentUserEmail) || audit.status === "closed" || audit.closure_approval_status === "pending"))) return alert("This audit cannot be edited.");
    const { error } = await supabase
      .from("audits")
      .update({
        status,
        closed_at: null,
        closed_by: null,
        signed_by: null,
        signed_at: null,
        signature_email_entered: null,
        signature_meaning: null,
      })
      .eq("id", audit.id)
      .eq("tenant_id", activeTenantId);

    if (error) {
      alert(error.message);
      return;
    }

    await addAuditLog(
      "audit",
      audit.id,
      "status_changed",
      `Audit status changed to ${status}`
    );

    fetchData();
  };

  const closeFinding = async (finding: AuditFinding) => {
    if (access.enforced) return alert("Verify the finding through the assigned Audit Workflow task.");
    const { error } = await supabase
      .from("audit_findings")
      .update({
        finding_status: "closed",
        closed_at: new Date().toISOString(),
      })
      .eq("id", finding.id)
      .eq("tenant_id", activeTenantId);

    if (error) {
      alert(error.message);
      return;
    }

    await addAuditLog(
      "audit_finding",
      finding.id,
      "closed",
      `Audit finding closed: ${finding.finding_title}`
    );

    fetchData();
  };

  useEffect(() => {
    fetchData();
  }, []);

  const formatDate = (value: string | null) => {
    if (!value) return "N/A";
    const raw = String(value);
    const dateOnly = /^\d{4}-\d{2}-\d{2}$/.test(raw);
    const d = dateOnly ? new Date(raw + "T12:00:00Z") : new Date(raw);
    if (Number.isNaN(d.getTime())) return raw;
    const parts = new Intl.DateTimeFormat("en-US", {
      timeZone: dateOnly ? "UTC" : undefined,
      day: "2-digit",
      month: "short",
      year: "numeric",
    }).formatToParts(d);
    const get = (type: string) => parts.find((p) => p.type === type)?.value || "";
    return `${get("day")}-${get("month")}-${get("year")}`;
  };

  const workflowLabel = (value: string | null) => {
    const v = String(value || "");
    const labels: Record<string,string> = {
      internal_audit:"Internal Audit", supplier_audit:"Supplier Audit",
      process_audit:"Process Audit", qms_audit:"QMS Audit",
      regulatory_audit:"Regulatory Audit", in_progress:"In Progress",
      open:"Open", closed:"Closed", planned:"Planned", cancelled:"Cancelled",
      execution_complete:"Execution Complete"
    };
    return labels[v] || v.replace(/_/g," ").replace(/\b\w/g,(m)=>m.toUpperCase());
  };

  const findingsForAudit = (auditId: string) => {
    return findings.filter((f) => f.audit_id === auditId);
  };

  const filteredAudits = audits.filter((audit) => {
    const searchText = `${audit.audit_number || ""} ${audit.audit_title || ""} ${audit.auditor || ""} ${audit.audit_scope || ""}`.toLowerCase();
    const matchesSearch = searchText.includes(auditSearch.toLowerCase());
    const matchesStatus = auditStatusFilter ? audit.status === auditStatusFilter : true;
    const matchesType = auditTypeFilter ? audit.audit_type === auditTypeFilter : true;

    return matchesSearch && matchesStatus && matchesType;
  });

  const auditStatusColor = (status: string | null) => {
    if (status === "closed") return "#16a34a";
    if (status === "cancelled") return "#6b7280";
    if (status === "in_progress") return "#f59e0b";
    return "#2563eb";
  };

  const findingSeverityColor = (severity: string | null) => {
    if (severity === "critical") return "#dc2626";
    if (severity === "major") return "#f59e0b";
    return "#16a34a";
  };

  const badgeStyle: React.CSSProperties = {
    color: "white",
    padding: "4px 8px",
    borderRadius: "999px",
    fontSize: "12px",
    fontWeight: 600,
    display: "inline-block",
  };

  return (
    <main style={{ padding: "20px", fontFamily: "Arial, sans-serif" }}>
      <div
        style={{
          display: "flex",
          justifyContent: "space-between",
          alignItems: "center",
          flexWrap: "wrap",
          gap: "12px",
          marginBottom: "20px",
        }}
      >
        <h1 style={{ margin: 0 }}>Audit Module</h1>

        <div
          style={{
            display: "flex",
            gap: "10px",
            flexWrap: "wrap",
          }}
        >
          <a
            href="/audits/dashboard"
            style={{
              background: "#111827",
              color: "white",
              padding: "10px 16px",
              borderRadius: "8px",
              textDecoration: "none",
              fontWeight: 700,
            }}
          >
            Audit Intelligence Dashboard
          </a>
        </div>
      </div>

      {accessMessage && <p role="status">{accessMessage}</p>}
      {hasAuditPermission(access, "audit.create") && <section style={sectionStyle}>
        <h2>Create Audit</h2>

        <div style={rowStyle}>
          <label>Audit Title</label>
          <br />
          <input
            value={auditTitle}
            onChange={(e) => setAuditTitle(e.target.value)}
            placeholder="Example: Internal Audit Q2"
            style={fieldStyle}
          />
        </div>

        <div style={rowStyle}>
          <label>Audit Type</label>
          <br />
          <select
            value={auditType}
            onChange={(e) => setAuditType(e.target.value)}
            style={fieldStyle}
          >
            <option value="internal_audit">Internal Audit</option>
            <option value="supplier_audit">Supplier Audit</option>
            <option value="process_audit">Process Audit</option>
            <option value="qms_audit">QMS Audit</option>
            <option value="regulatory_audit">Regulatory Audit</option>
          </select>
        </div>

        <div style={rowStyle}>
          <label>Audit Objectives</label>
          <br />
          <textarea
            value={auditObjectives}
            onChange={(e) => setAuditObjectives(e.target.value)}
            placeholder="Purpose and intended outcomes of the audit"
            rows={3}
            style={textAreaStyle}
          />
        </div>

        <div style={rowStyle}>
          <label>Audit Scope</label>
          <br />
          <textarea
            value={auditScope}
            onChange={(e) => setAuditScope(e.target.value)}
            placeholder="Scope, area, process, supplier, or department"
            rows={3}
            style={textAreaStyle}
          />
        </div>

        <div style={rowStyle}>
          <label>Audit Owner / Lead Auditor</label>
          <br />
          <select value={auditor} onChange={(e) => setAuditor(e.target.value)} style={fieldStyle}>
            <option value="">Select responsible user</option>
            {auditUsers.map((email) => <option key={email} value={email}>{email}</option>)}
          </select>
        </div>

        <div style={rowStyle}>
          <label>Audit Date</label>
          <br />
          <input
            type="date"
            value={auditDate}
            onChange={(e) => setAuditDate(e.target.value)}
            style={fieldStyle}
          />
        </div>

        <button onClick={createAudit}>Create Audit</button>
      </section>}

      <section style={sectionStyle}>
        <h2>Existing Audits</h2>

        <div
          style={{
            border: "1px solid #d1d5db",
            borderRadius: "10px",
            padding: "14px",
            marginBottom: "20px",
            background: "#f9fafb",
          }}
        >
          <h3 style={{ marginTop: 0 }}>Filters</h3>

          <input
            placeholder="Search audit title, number, auditor, scope"
            value={auditSearch}
            onChange={(e) => setAuditSearch(e.target.value)}
            style={{ padding: "8px", marginRight: "8px", marginBottom: "8px", minWidth: "280px" }}
          />

          <select
            value={auditStatusFilter}
            onChange={(e) => setAuditStatusFilter(e.target.value)}
            style={{ padding: "8px", marginRight: "8px", marginBottom: "8px" }}
          >
            <option value="">All Status</option>
            <option value="open">Open</option>
            <option value="in_progress">In Progress</option>
            <option value="closed">Closed</option>
            <option value="cancelled">Cancelled</option>
          </select>

          <select
            value={auditTypeFilter}
            onChange={(e) => setAuditTypeFilter(e.target.value)}
            style={{ padding: "8px", marginRight: "8px", marginBottom: "8px" }}
          >
            <option value="">All Audit Types</option>
            <option value="internal_audit">Internal Audit</option>
            <option value="supplier_audit">Supplier Audit</option>
            <option value="process_audit">Process Audit</option>
            <option value="qms_audit">QMS Audit</option>
            <option value="regulatory_audit">Regulatory Audit</option>
          </select>

          <button
            onClick={() => {
              setAuditSearch("");
              setAuditStatusFilter("");
              setAuditTypeFilter("");
            }}
          >
            Clear Filters
          </button>

          <div style={{ marginTop: "10px", fontSize: "14px" }}>
            Showing {filteredAudits.length} of {audits.length} audits
          </div>
        </div>

        {filteredAudits.length === 0 ? (
          <p>No audits match the current filters.</p>
        ) : (
          <div style={{ display: "grid", gap: "16px" }}>
            {filteredAudits.map((audit) => {
              const auditFindings = findingsForAudit(audit.id);
              const openFindings = auditFindings.filter(
                (finding) => finding.finding_status !== "closed"
              );
              const capaRequiredFindings = auditFindings.filter(
                (finding) => finding.capa_required
              );

              return (
                <article
                  key={audit.id}
                  style={{
                    border: openFindings.length > 0 ? "2px solid #f59e0b" : "1px solid #d1d5db",
                    borderRadius: "12px",
                    padding: "16px",
                    background: "#fff",
                    boxShadow: "0 1px 3px rgba(0,0,0,0.08)",
                  }}
                >
                  <div
                    style={{
                      display: "flex",
                      justifyContent: "space-between",
                      gap: "12px",
                      alignItems: "flex-start",
                      flexWrap: "wrap",
                    }}
                  >
                    <div>
                      <h3 style={{ margin: "0 0 6px 0" }}>
                        {audit.audit_number || "AUD-PENDING"} — {audit.audit_title || "Untitled Audit"}
                      </h3>
                      <div style={{ color: "#4b5563", fontSize: "14px" }}>
                        {audit.audit_scope || "No audit scope provided."}
                      </div>
                    </div>

                    <div style={{ display: "flex", gap: "8px", flexWrap: "wrap" }}>
                      <span style={{ ...badgeStyle, background: auditStatusColor(audit.status) }}>
                        {workflowLabel(audit.status) || "Unknown"}
                      </span>
                      <span style={{ ...badgeStyle, background: "#2563eb" }}>
                        {workflowLabel(audit.audit_type) || "Type Not Set"}
                      </span>
                      {openFindings.length > 0 ? (
                        <span style={{ ...badgeStyle, background: "#f59e0b" }}>
                          Open Findings: {openFindings.length}
                        </span>
                      ) : null}
                      {capaRequiredFindings.length > 0 ? (
                        <span style={{ ...badgeStyle, background: "#dc2626" }}>
                          CAPA Required: {capaRequiredFindings.length}
                        </span>
                      ) : null}
                    </div>
                  </div>

                  <div
                    style={{
                      display: "grid",
                      gridTemplateColumns: "repeat(auto-fit, minmax(220px, 1fr))",
                      gap: "8px",
                      marginTop: "14px",
                      fontSize: "14px",
                    }}
                  >
                    <div><strong>Auditor:</strong> {audit.auditor || "N/A"}</div>
                    <div><strong>Audit Date:</strong> {formatDate(audit.audit_date)}</div>
                    <div><strong>Total Findings:</strong> {auditFindings.length}</div>
                    <div><strong>Open Findings:</strong> {openFindings.length}</div>
                  </div>

                  <div style={{ marginTop: "14px", display: "flex", gap: "8px", flexWrap: "wrap" }}>
                    <a
                      href={`/audits/${audit.id}`}
                      style={{
                        padding: "8px 14px",
                        background: "#111827",
                        color: "white",
                        borderRadius: "6px",
                        textDecoration: "none",
                        fontWeight: "600",
                        display: "inline-block",
                      }}
                    >
                      {audit.status === "closed" || audit.is_locked ? "View Workflow" : "Open Workflow"}
                    </a>

                    {audit.status !== "closed" && audit.status !== "cancelled" && !audit.is_locked && (!access.enforced || (canManageAudit(access, audit.owner_email, currentUserEmail) && !audit.is_locked && audit.closure_approval_status !== "pending")) ? (
                      <button
                        onClick={() => updateAuditStatus(audit, "in_progress")}
                      >
                        In Progress
                      </button>
                    ) : null}

                    <a
                      href={`/audits/${audit.id}/report`}
                      target="_blank"
                      rel="noreferrer"
                      style={{
                        padding: "8px 14px",
                        background:
                          audit.status === "closed"
                            ? "#16a34a"
                            : audit.status === "draft"
                            ? "#6b7280"
                            : "#2563eb",
                        color: "white",
                        borderRadius: "6px",
                        textDecoration: "none",
                        fontWeight: "600",
                        display: "inline-block",
                      }}
                    >
                      Audit Report
                    </a>
                  </div>

                  {auditFindings.length > 0 ? (
                    <div
                      style={{
                        marginTop: "14px",
                        padding: "12px",
                        background: "#f9fafb",
                        borderRadius: "10px",
                      }}
                    >
                      <strong>Findings</strong>
                      <div style={{ display: "grid", gap: "10px", marginTop: "10px" }}>
                        {auditFindings.map((finding) => (
                          <div
                            key={finding.id}
                            style={{
                              border: "1px solid #e5e7eb",
                              borderRadius: "8px",
                              padding: "10px",
                              background: "white",
                            }}
                          >
                            <div style={{ display: "flex", justifyContent: "space-between", flexWrap: "wrap", gap: "8px" }}>
                              <strong>{finding.finding_title}</strong>
                              <div style={{ display: "flex", gap: "6px", flexWrap: "wrap" }}>
                                <span style={{ ...badgeStyle, background: findingSeverityColor(finding.finding_severity) }}>
                                  {finding.finding_severity || "severity_not_set"}
                                </span>
                                <span style={{ ...badgeStyle, background: finding.finding_status === "closed" ? "#16a34a" : "#f59e0b" }}>
                                  {finding.finding_status || "open"}
                                </span>
                                {finding.capa_required ? (
                                  <span style={{ ...badgeStyle, background: "#dc2626" }}>CAPA Required</span>
                                ) : null}
                              </div>
                            </div>

                            <div style={{ marginTop: "8px", fontSize: "14px" }}>
                              <div><strong>Clause:</strong> {finding.clause_reference || "N/A"}</div>
                              <div><strong>Description:</strong> {finding.finding_description || "N/A"}</div>
                              <div><strong>Evidence:</strong> {finding.evidence || "N/A"}</div>
                            </div>

                            <div style={{ marginTop: "8px", display: "flex", gap: "8px", flexWrap: "wrap" }}>
                              {finding.capa_id ? (
                                <a href={`/capa/${finding.capa_id}`}>Open CAPA</a>
                              ) : null}

                              {!access.enforced && finding.finding_status !== "closed" ? (
                                <button onClick={() => closeFinding(finding)}>
                                  Close Finding
                                </button>
                              ) : null}
                            </div>
                          </div>
                        ))}
                      </div>
                    </div>
                  ) : null}
                </article>
              );
            })}
          </div>
        )}
      </section>
    </main>
  );
}

const sectionStyle: React.CSSProperties = {
  border: "1px solid #ccc",
  padding: "16px",
  marginBottom: "20px",
  borderRadius: "8px",
};

const rowStyle: React.CSSProperties = {
  marginBottom: "12px",
};

const fieldStyle: React.CSSProperties = {
  width: "100%",
  maxWidth: "500px",
  padding: "8px",
  marginTop: "4px",
};

const textAreaStyle: React.CSSProperties = {
  width: "100%",
  maxWidth: "800px",
  padding: "8px",
  marginTop: "4px",
};

const cardStyle: React.CSSProperties = {
  marginBottom: "18px",
  border: "1px solid #ddd",
  padding: "12px",
  borderRadius: "8px",
};
