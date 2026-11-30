"use client";

import { useEffect, useState, type FormEvent } from "react";
import { supabase } from "../../lib/supabaseClient";

type Props = {
  tenantId: string | null | undefined;
  moduleCode: string;
  entityType: string;
  recordId: string;
  label: string;
  assignee: string | null | undefined;
  locked: boolean;
  onRefresh: () => Promise<void>;
};

export default function ModuleCoordinatorAssignment({
  tenantId, moduleCode, entityType, recordId, label, assignee, locked, onRefresh,
}: Props) {
  const [authorizedTenant, setAuthorizedTenant] = useState<string | null>(null);
  const [email, setEmail] = useState("");
  const [reason, setReason] = useState("");
  const [saving, setSaving] = useState(false);
  const [message, setMessage] = useState("");

  useEffect(() => {
    if (!tenantId) return;
    let active = true;
    void supabase.rpc("qualisphere_can_coordinate_module", {
      p_tenant_id: tenantId,
      p_module_code: moduleCode,
    }).then(({ data, error }) => {
      if (active) setAuthorizedTenant(!error && data === true ? tenantId : null);
    });
    return () => { active = false; };
  }, [tenantId, moduleCode]);

  if (!authorizedTenant || authorizedTenant !== tenantId || locked) return null;

  const assign = async (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault();
    setSaving(true);
    setMessage("");
    try {
      const { error } = await supabase.rpc("qualisphere_reassign_module_work", {
        p_entity_type: entityType,
        p_record_id: recordId,
        p_previous_assignee: assignee ?? null,
        p_assignee_email: email,
        p_reason: reason,
      });
      if (error) {
        setMessage(error.message);
        return;
      }
      setEmail("");
      setReason("");
      setMessage("Assignment saved.");
      await onRefresh();
    } catch {
      setMessage("Unable to confirm the latest assignment. Refresh the record before trying again.");
    } finally {
      setSaving(false);
    }
  };

  return (
    <details style={{ margin: "16px 0", padding: 12, border: "1px solid #cbd5e1", borderRadius: 8 }}>
      <summary>Assign {label}</summary>
      <p>Current assignment: {assignee || "Unassigned"}</p>
      <form onSubmit={assign} style={{ display: "flex", flexWrap: "wrap", alignItems: "end", gap: 12 }}>
        <label>
          Employee email<br />
          <input type="email" value={email} onChange={(event) => setEmail(event.target.value)} required disabled={saving} />
        </label>
        <label>
          Reason<br />
          <input value={reason} onChange={(event) => setReason(event.target.value)} required minLength={3} maxLength={1000} disabled={saving} />
        </label>
        <button type="submit" disabled={saving}>{saving ? "Saving…" : "Save assignment"}</button>
      </form>
      {message && <p role="status">{message}</p>}
    </details>
  );
}
