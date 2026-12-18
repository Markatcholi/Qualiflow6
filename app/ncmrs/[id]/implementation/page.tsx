"use client";

import { useEffect, useMemo, useState } from "react";
import Link from "next/link";
import { useParams, useSearchParams } from "next/navigation";
import { supabase } from "../../../../lib/supabaseClient";

export default function NcmrImplementationWorkPackagePage() {
  const params = useParams<{ id: string }>();
  const searchParams = useSearchParams();

  const id = params.id;
  const taskId = searchParams.get("taskId") || "";

  const [userEmail, setUserEmail] = useState("");
  const [record, setRecord] = useState<any>(null);
  const [task, setTask] = useState<any>(null);
  const [completionComment, setCompletionComment] = useState("");
  const [signatureEmail, setSignatureEmail] = useState("");
  const [loading, setLoading] = useState(true);
  const [submitting, setSubmitting] = useState(false);
  const [completionFiles, setCompletionFiles] = useState<File[]>([]);

  const normalizeEmail = (value: any) =>
    String(value || "").trim().toLowerCase();

  const implementationLabel = useMemo(() => {
    return String(task?.task_type || "").toLowerCase() ===
      "corrective_action_task"
      ? "Corrective Action"
      : "Correction";
  }, [task]);

  const isValidImplementationTask = useMemo(() => {
    return (
      task?.entity_type === "ncmr" &&
      String(task?.entity_id || "") === String(id || "") &&
      ["correction_task", "corrective_action_task"].includes(
        String(task?.task_type || "").toLowerCase()
      )
    );
  }, [task, id]);

  const isAssignedUser = useMemo(() => {
    return (
      !!userEmail &&
      normalizeEmail(task?.assigned_to_email) === normalizeEmail(userEmail)
    );
  }, [task, userEmail]);

  const isPending = String(task?.status || "").toLowerCase() === "pending";

  const fetchPackage = async () => {
    setLoading(true);

    try {
      const { data: authData } = await supabase.auth.getUser();
      const currentEmail = normalizeEmail(authData?.user?.email);
      setUserEmail(currentEmail);

      if (!currentEmail) {
        throw new Error("You must be logged in to open this implementation task.");
      }

      if (!taskId) {
        throw new Error("The implementation task link is missing a taskId.");
      }

      const { data: taskData, error: taskError } = await supabase
        .from("approval_tasks")
        .select("*")
        .eq("id", taskId)
        .maybeSingle();

      if (taskError) throw new Error(taskError.message);
      if (!taskData) throw new Error("Implementation task not found.");

      setTask(taskData);
      setCompletionComment(
        taskData.completion_comment || taskData.approver_comment || ""
      );

      const { data: recordData, error: recordError } = await supabase
        .from("ncmrs")
        .select("*")
        .eq("id", id)
        .maybeSingle();

      if (recordError) throw new Error(recordError.message);
      if (!recordData) throw new Error("NCMR record not found.");

      setRecord(recordData);
    } catch (error: any) {
      alert(error?.message || "Unable to load implementation work package.");
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    fetchPackage();
  }, [id, taskId]);


  const uploadCompletionAttachments = async () => {
    if (completionFiles.length === 0) return Array.isArray(task?.task_attachments) ? task.task_attachments : [];
    const existingAttachments = Array.isArray(task?.task_attachments) ? task.task_attachments : [];
    const uploaded: any[] = [];
    for (let index = 0; index < completionFiles.length; index += 1) {
      const file = completionFiles[index];
      const safeName = file.name.trim().replace(/[^a-zA-Z0-9._-]+/g, "_").replace(/_+/g, "_");
      const storagePath = `ncmrs/${id}/implementation-tasks/${task.id}/${Date.now()}_${index + 1}_${safeName}`;
      const upload = await supabase.storage.from("evidence").upload(storagePath, file, { upsert: false, contentType: file.type || undefined });
      if (upload.error) throw new Error(`Unable to upload ${file.name}: ${upload.error.message}`);
      const publicUrl = supabase.storage.from("evidence").getPublicUrl(storagePath).data.publicUrl;
      uploaded.push({ name: file.name, url: publicUrl, storage_path: storagePath, uploaded_at: new Date().toISOString(), uploaded_by: userEmail });
    }
    return [...existingAttachments, ...uploaded];
  };

  const completeTask = async () => {
    if (!task || !record) return;

    if (!isValidImplementationTask) {
      alert("This task does not belong to this NCMR implementation package.");
      return;
    }

    if (!isAssignedUser) {
      alert("Only the assigned Implementation Owner can complete this task.");
      return;
    }

    if (!isPending) {
      alert("This implementation task has already been completed or is no longer active.");
      return;
    }

    if (!completionComment.trim()) {
      alert("Completion notes are required.");
      return;
    }

    if (!signatureEmail.trim()) {
      alert("Enter your email for electronic signature.");
      return;
    }

    if (normalizeEmail(signatureEmail) !== normalizeEmail(userEmail)) {
      alert("Electronic signature email does not match the logged-in user.");
      return;
    }

    const confirmed = window.confirm(
      `Electronic Signature\n\nI confirm that the assigned ${implementationLabel.toLowerCase()} implementation work has been completed as documented. My identity, timestamp, and completion notes will become part of the quality record.`
    );

    if (!confirmed) return;

    setSubmitting(true);

    try {
      const { error: eligibilityError } = await supabase.rpc(
        "qualisphere_validate_ncmr_implementation_completion",
        { p_task_id: task.id }
      );
      if (eligibilityError) throw new Error(eligibilityError.message);

      const now = new Date().toISOString();
      const signatureMeaning =
        `NCMR ${implementationLabel} Implementation: I confirm that the assigned work has been completed as documented.`;

      const taskAttachments = await uploadCompletionAttachments();

      const { data: updatedRows, error: taskError } = await supabase
        .from("approval_tasks")
        .update({
          status: "completed",
          completion_comment: completionComment.trim(),
          approver_comment: completionComment.trim(),
          signature_meaning: signatureMeaning,
          completed_by: userEmail,
          completed_at: now,
          signed_by: userEmail,
          signed_at: now,
          task_attachments: taskAttachments,
        })
        .eq("id", task.id)
        .eq("entity_type", "ncmr")
        .eq("entity_id", id)
        .eq("task_type", task.task_type)
        .eq("assigned_to_email", normalizeEmail(userEmail))
        .eq("status", "pending")
        .select("*");

      if (taskError) throw new Error(taskError.message);

      if (!updatedRows || updatedRows.length === 0) {
        throw new Error(
          "The task was not completed. It may have already been completed, reassigned, or changed by another user."
        );
      }

      const completedTask = updatedRows[0];
      setTask(completedTask);

      const { error: auditError } = await supabase.rpc("qualisphere_add_audit_log", {
        p_entity_type: "ncmr",
        p_entity_id: id,
        p_action: task.task_type === "corrective_action_task"
          ? "corrective_action_task_completed"
          : "correction_task_completed",
        p_details: `${implementationLabel} implementation task completed by ${userEmail}. Completion notes: ${completionComment.trim()}`,
      });
      if (auditError) console.warn("Implementation task audit log failed:", auditError.message);

      const ownerEmail = normalizeEmail(record?.owner || record?.owner_email);
      if (ownerEmail && ownerEmail !== normalizeEmail(userEmail)) {
        await supabase.from("notifications").insert({
          user_email: ownerEmail,
          assigned_role: "NCMR Owner",
          notification_type: "ncmr_implementation_completed",
          title: `${implementationLabel} implementation completed: ${record?.ncmr_number || "NCMR"}`,
          message:
            `${userEmail} completed the assigned ${implementationLabel.toLowerCase()} implementation task. ` +
            `Open the task verification section to review the completion comment and attached objective evidence.`,
          related_module: "ncmr",
          related_record_id: id,
          related_url: `/ncmrs/${id}#correction-implementation`,
          severity: "info",
          read_status: false,
        });
      }

      alert(
        `${implementationLabel} implementation task completed. The NCMR owner can now review the completion and record implementation verification.`
      );

      window.location.href = "/workspace";
    } catch (error: any) {
      alert(error?.message || "Unable to complete implementation task.");
      setSubmitting(false);
    }
  };

  if (loading) {
    return <main style={pageStyle}>Loading implementation work package...</main>;
  }

  if (!task || !record) {
    return (
      <main style={pageStyle}>
        <div style={errorPanelStyle}>
          Unable to load the implementation work package.
        </div>
        <Link href="/workspace">Return to My Workspace</Link>
      </main>
    );
  }

  if (!isValidImplementationTask) {
    return (
      <main style={pageStyle}>
        <div style={errorPanelStyle}>
          This task is not a valid Correction / Corrective Action implementation
          task for this NCMR.
        </div>
        <Link href="/workspace">Return to My Workspace</Link>
      </main>
    );
  }

  return (
    <main style={pageStyle}>
      <div style={topBarStyle}>
        <div>
          <div style={eyebrowStyle}>NCMR IMPLEMENTATION WORK PACKAGE</div>
          <h1 style={{ margin: "5px 0" }}>
            {implementationLabel} Implementation
          </h1>
          <p style={{ margin: 0, color: "#475569" }}>
            {record?.ncmr_number || "NCMR"} · Assigned work package
          </p>
        </div>

        <Link href="/workspace" style={workspaceLinkStyle}>
          Return to My Workspace
        </Link>
      </div>

      {!isAssignedUser ? (
        <div style={errorPanelStyle}>
          This task is assigned to <strong>{task.assigned_to_email}</strong>.
          You may review the package, but only the assigned Implementation Owner
          can complete it.
        </div>
      ) : null}

      <section style={cardStyle}>
        <h2 style={sectionTitleStyle}>1. NCMR Context</h2>
        <div style={gridStyle}>
          <ReadOnlyField label="NCMR Number" value={record.ncmr_number} />
          <ReadOnlyField label="Status" value={record.status || record.review_status} />
          <ReadOnlyField label="Severity" value={record.severity} />
          <ReadOnlyField label="Owner" value={record.owner || record.owner_email} />
        </div>

        <ReadOnlyField
          label="Issue Description"
          value={record.issue_description || record.problem_description}
          multiline
        />
        <ReadOnlyField
          label="Investigation / Root Cause Context"
          value={
            [record.investigation_summary, record.root_cause]
              .filter(Boolean)
              .join("\n\n") || null
          }
          multiline
        />
      </section>

      <section style={cardStyle}>
        <h2 style={sectionTitleStyle}>2. Assigned Implementation</h2>
        <div style={gridStyle}>
          <ReadOnlyField label="Implementation Type" value={implementationLabel} />
          <ReadOnlyField
            label="Assigned To"
            value={task.assigned_to_email}
          />
          <ReadOnlyField
            label="Assigned By"
            value={task.assigned_by_email}
          />
          <ReadOnlyField label="Due Date" value={formatIsoDate(task.due_date)} />
          <ReadOnlyField label="Task Status" value={task.status} />
        </div>

        <ReadOnlyField
          label="Implementation Instructions"
          value={task.task_instructions || task.comments}
          multiline
        />

        <div style={{ marginTop: "12px" }}>
          <div style={labelStyle}>Assignment Attachment(s)</div>
          {Array.isArray(task?.assignment_attachments) &&
          task.assignment_attachments.length > 0 ? (
            <div style={{ display: "grid", gap: "6px", marginTop: "6px" }}>
              {task.assignment_attachments.map((attachment: any, index: number) => (
                <a
                  key={`${attachment?.storage_path || attachment?.url || index}`}
                  href={attachment?.url}
                  target="_blank"
                  rel="noreferrer"
                  style={{
                    color: "#1d4ed8",
                    textDecoration: "none",
                    fontWeight: 700,
                  }}
                >
                  📎 {attachment?.name || `Assignment Attachment ${index + 1}`}
                </a>
              ))}
            </div>
          ) : (
            <div style={{ color: "#64748b", fontSize: "13px", marginTop: "5px" }}>
              No optional assignment attachment was provided.
            </div>
          )}
        </div>
      </section>

      <section style={cardStyle}>
        <h2 style={sectionTitleStyle}>3. Completion</h2>

        {isPending ? (
          <>
            <label style={labelStyle}>Completion Notes</label>
            <textarea
              value={completionComment}
              onChange={(event) => setCompletionComment(event.target.value)}
              rows={6}
              placeholder={`Document what was completed for this ${implementationLabel.toLowerCase()} task, including relevant results or evidence references.`}
              disabled={!isAssignedUser || submitting}
              style={textareaStyle}
            />

            <label style={labelStyle}>Completion Attachment (Optional)</label>
            <input type="file" multiple disabled={!isAssignedUser || submitting} onChange={(event) => { const files = Array.from(event.target.files || []) as File[]; setCompletionFiles((current) => { const keys = new Set(current.map((file) => `${file.name}:${file.size}:${file.lastModified}`)); return [...current, ...files.filter((file) => !keys.has(`${file.name}:${file.size}:${file.lastModified}`))]; }); event.currentTarget.value = ""; }} style={{ marginBottom: "10px" }} />
            {completionFiles.length > 0 ? <div style={{ display: "grid", gap: "6px", marginBottom: "14px" }}>{completionFiles.map((file, index) => <div key={`${file.name}-${file.size}-${file.lastModified}`} style={attachmentDraftStyle}><span>📎 {file.name}</span><button type="button" onClick={() => setCompletionFiles((current) => current.filter((_, i) => i !== index))} disabled={submitting}>Remove</button></div>)}</div> : <div style={{ color: "#64748b", fontSize: "13px", marginBottom: "14px" }}>Optional: attach training records, completed forms, photographs, test results, or other objective evidence.</div>}

            <label style={labelStyle}>Electronic Signature Email</label>
            <input
              type="email"
              value={signatureEmail}
              onChange={(event) => setSignatureEmail(event.target.value)}
              placeholder={userEmail || "your.email@company.com"}
              disabled={!isAssignedUser || submitting}
              style={inputStyle}
            />

            <div style={signatureHelpStyle}>
              Completing this task records your identity, timestamp, completion
              notes, and electronic signature in the approval task and NCMR audit
              trail. The NCMR owner remains responsible for reviewing the work and
              recording final implementation verification.
            </div>

            <button
              type="button"
              onClick={completeTask}
              disabled={!isAssignedUser || submitting}
              style={{
                ...completeButtonStyle,
                opacity: !isAssignedUser || submitting ? 0.55 : 1,
                cursor:
                  !isAssignedUser || submitting ? "not-allowed" : "pointer",
              }}
            >
              {submitting
                ? "Completing..."
                : `Complete ${implementationLabel} Task`}
            </button>
          </>
        ) : (
          <div style={completedPanelStyle}>
            <strong>{implementationLabel} task completed</strong>
            <div style={{ marginTop: "8px" }}>
              <strong>Completed By:</strong>{" "}
              {task.completed_by || task.signed_by || "N/A"}
            </div>
            <div>
              <strong>Completed At:</strong>{" "}
              {formatIsoDateTime(task.completed_at || task.signed_at)}
            </div>
            <div style={{ marginTop: "8px" }}>
              <strong>Completion Notes:</strong>{" "}
              {task.completion_comment || task.approver_comment || "N/A"}
            </div>
            <div style={{ marginTop: "10px" }}><strong>Completion Evidence:</strong>{Array.isArray(task?.task_attachments) && task.task_attachments.length > 0 ? <div style={{ display: "grid", gap: "6px", marginTop: "6px" }}>{task.task_attachments.map((attachment: any, index: number) => <a key={`${attachment?.storage_path || attachment?.url || index}`} href={attachment?.url} target="_blank" rel="noreferrer">📎 {attachment?.name || `Completion Attachment ${index + 1}`}</a>)}</div> : <div style={{ color: "#64748b", marginTop: "5px" }}>No optional completion attachment was provided.</div>}</div>
          </div>
        )}
      </section>
    </main>
  );
}

function ReadOnlyField({
  label,
  value,
  multiline = false,
}: {
  label: string;
  value: any;
  multiline?: boolean;
}) {
  const displayValue =
    value === null || value === undefined || value === "" ? "N/A" : String(value);

  return (
    <div style={fieldWrapStyle}>
      <div style={labelStyle}>{label}</div>
      <div
        style={{
          ...readOnlyValueStyle,
          whiteSpace: multiline ? "pre-wrap" : "normal",
          minHeight: multiline ? "72px" : undefined,
        }}
      >
        {displayValue}
      </div>
    </div>
  );
}

function formatDateTime(value: any) {
  if (!value) return "N/A";
  return new Date(value).toLocaleString();
}

const pageStyle: React.CSSProperties = {
  minHeight: "100vh",
  padding: "24px",
  fontFamily: "Arial, sans-serif",
  background: "#f8fafc",
  color: "#111827",
};

const topBarStyle: React.CSSProperties = {
  display: "flex",
  justifyContent: "space-between",
  alignItems: "flex-start",
  gap: "16px",
  flexWrap: "wrap",
  marginBottom: "18px",
};

const eyebrowStyle: React.CSSProperties = {
  color: "#2563eb",
  fontSize: "12px",
  fontWeight: 900,
  letterSpacing: "0.12em",
};

const workspaceLinkStyle: React.CSSProperties = {
  display: "inline-block",
  padding: "9px 12px",
  border: "1px solid #bfdbfe",
  borderRadius: "9px",
  background: "#ffffff",
  color: "#1d4ed8",
  textDecoration: "none",
  fontWeight: 800,
};

const cardStyle: React.CSSProperties = {
  background: "#ffffff",
  border: "1px solid #d1d5db",
  borderRadius: "14px",
  padding: "18px",
  marginBottom: "16px",
  boxShadow: "0 8px 24px rgba(15,23,42,0.04)",
};

const sectionTitleStyle: React.CSSProperties = {
  margin: "0 0 14px",
};

const gridStyle: React.CSSProperties = {
  display: "grid",
  gridTemplateColumns: "repeat(auto-fit, minmax(240px, 1fr))",
  gap: "12px",
};

const fieldWrapStyle: React.CSSProperties = {
  marginBottom: "12px",
};

const labelStyle: React.CSSProperties = {
  display: "block",
  fontWeight: 800,
  marginBottom: "6px",
};

const readOnlyValueStyle: React.CSSProperties = {
  border: "1px solid #d1d5db",
  borderRadius: "8px",
  background: "#f9fafb",
  padding: "10px",
  color: "#374151",
};

const textareaStyle: React.CSSProperties = {
  width: "100%",
  maxWidth: "900px",
  padding: "10px",
  border: "1px solid #cbd5e1",
  borderRadius: "8px",
  marginBottom: "14px",
};

const inputStyle: React.CSSProperties = {
  width: "100%",
  maxWidth: "520px",
  padding: "10px",
  border: "1px solid #cbd5e1",
  borderRadius: "8px",
  marginBottom: "12px",
};

const signatureHelpStyle: React.CSSProperties = {
  maxWidth: "900px",
  border: "1px solid #bfdbfe",
  background: "#eff6ff",
  color: "#1e3a8a",
  borderRadius: "8px",
  padding: "10px",
  marginBottom: "14px",
  fontSize: "14px",
};

const completeButtonStyle: React.CSSProperties = {
  background: "#2563eb",
  color: "#ffffff",
  border: "none",
  borderRadius: "9px",
  padding: "11px 16px",
  fontWeight: 900,
};

const completedPanelStyle: React.CSSProperties = {
  border: "1px solid #86efac",
  background: "#f0fdf4",
  color: "#166534",
  borderRadius: "10px",
  padding: "14px",
};

const errorPanelStyle: React.CSSProperties = {
  border: "1px solid #fca5a5",
  background: "#fef2f2",
  color: "#991b1b",
  borderRadius: "10px",
  padding: "14px",
  marginBottom: "16px",
};

function formatIsoDate(value: any) { if (!value) return "N/A"; const date=new Date(value); if (Number.isNaN(date.getTime())) return String(value); const day=String(date.getDate()).padStart(2,"0"); const month=date.toLocaleString("en-US",{month:"short"}); return `${day}-${month}-${date.getFullYear()}`; }
function formatIsoDateTime(value: any) { if (!value) return "N/A"; const date=new Date(value); if (Number.isNaN(date.getTime())) return String(value); return `${formatIsoDate(value)} ${date.toLocaleTimeString("en-US",{hour:"2-digit",minute:"2-digit"})}`; }
const attachmentDraftStyle: React.CSSProperties = { display:"flex", justifyContent:"space-between", gap:"10px", alignItems:"center", border:"1px solid #e2e8f0", borderRadius:"8px", padding:"8px 10px", background:"#f8fafc" };
