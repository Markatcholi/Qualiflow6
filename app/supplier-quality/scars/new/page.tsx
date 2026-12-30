"use client";

import { useEffect, useState } from "react";
import { useRouter } from "next/navigation";
import { supabase } from "../../../../lib/supabaseClient";
import { fetchScarAccess, hasScarPermission } from "../../../../lib/scarAccess";

export default function NewScarPage() {
  const router = useRouter();

  const [suppliers, setSuppliers] = useState<any[]>([]);
  const [tenantId,setTenantId]=useState("");
  const [portalEnabled,setPortalEnabled]=useState(false);
  const [allowed,setAllowed]=useState(false);
  const [accessLoading,setAccessLoading]=useState(true);
  const [busy,setBusy]=useState(false);
  const [ncmrs, setNcmrs] = useState<any[]>([]);
  const [supplierId, setSupplierId] = useState("");
  const [supplierName, setSupplierName] = useState("");
  const [linkedNcmrId, setLinkedNcmrId] = useState("");
  const [linkedNcmrNumber, setLinkedNcmrNumber] = useState("");
  const [title, setTitle] = useState("");
  const [description, setDescription] = useState("");
  const [severity, setSeverity] = useState("major");
  const [riskLevel, setRiskLevel] = useState("medium");
  const [assignedSupplierContact, setAssignedSupplierContact] = useState("");
  const [dueDate, setDueDate] = useState("");

  const fetchData = async () => {
    const company=window.localStorage.getItem("qualisphere_active_tenant_id")||"";
    try{
      if(!company)return;
      const access=await fetchScarAccess(company);
      if(access.enforced&&!hasScarPermission(access,"scar.create"))return;
      setTenantId(company);setPortalEnabled(access.enforced);setAllowed(true);
    }catch{return;}finally{setAccessLoading(false);}
    const suppliersRes = await supabase.from("suppliers").select("*").eq("tenant_id",company).order("supplier_name", { ascending: true });
    if (!suppliersRes.error) setSuppliers(suppliersRes.data || []);

    const ncmrRes = await supabase
      .from("ncmrs")
      .select("id, ncmr_number, title, supplier_id, supplier_name, severity, issue_description")
      .eq("tenant_id",company)
      .not("supplier_id", "is", null)
      .order("created_at", { ascending: false });

    if (!ncmrRes.error) setNcmrs(ncmrRes.data || []);
  };

  useEffect(() => {
    fetchData();
  }, []);

  const onSupplierChange = (selectedId: string) => {
    const supplier = suppliers.find((item) => item.id === selectedId);
    setSupplierId(selectedId);
    setSupplierName(supplier?.supplier_name || "");
    if (selectedId !== supplierId) setAssignedSupplierContact("");
  };

  const onNcmrChange = (selectedId: string) => {
    const ncmr = ncmrs.find((item) => item.id === selectedId);
    setLinkedNcmrId(selectedId);
    setLinkedNcmrNumber(ncmr?.ncmr_number || "");
    if (ncmr) {
      if ((ncmr.supplier_id || "") !== supplierId) setAssignedSupplierContact("");
      setSupplierId(ncmr.supplier_id || "");
      setSupplierName(ncmr.supplier_name || "");
      setTitle(`SCAR for ${ncmr.ncmr_number || ncmr.title}`);
      setDescription(ncmr.issue_description || ncmr.title || "");
      setSeverity(ncmr.severity || "major");
    }
  };

  const createScar = async () => {
    if(!allowed||!tenantId||busy||window.localStorage.getItem("qualisphere_active_tenant_id")!==tenantId)return;
    if (!supplierId) return alert("Supplier is required.");
    if (!title.trim()) return alert("SCAR title is required.");
    const contactEmail = assignedSupplierContact.trim().toLowerCase();
    if (contactEmail && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(contactEmail)) return alert("Enter a valid supplier contact email.");

    setBusy(true);
    const { data: userData } = await supabase.auth.getUser();
    const userEmail = userData?.user?.email;
    if(!userEmail){setBusy(false);return alert("Sign in required.");}

    const { data, error } = await supabase
      .from("scars")
      .insert({
        tenant_id:tenantId,
        supplier_id: supplierId,
        supplier_name: supplierName,
        linked_ncmr_id: linkedNcmrId || null,
        linked_ncmr_number: linkedNcmrNumber || null,
        title,
        description,
        severity,
        risk_level: riskLevel,
        issue_summary: description,
        assigned_supplier_contact: contactEmail || null,
        due_date: dueDate || null,
        response_due_date: dueDate || null,
        status: portalEnabled?"draft":"supplier_response_pending",
        initiated_by: userEmail,
        initiated_at: new Date().toISOString(),
      })
      .select()
      .single();

    if (error) {setBusy(false);return alert(error.message);}

    await supabase.rpc("qualisphere_add_audit_log", {
      p_entity_type: "scar",
      p_entity_id: data.id,
      p_action: "scar_created",
      p_details: `SCAR created for supplier ${supplierName}.`,
    });

    setBusy(false);
    alert("SCAR created.");
    router.push(`/supplier-quality/scars/${data.id}`);
  };

  if(accessLoading)return <main style={{padding:24}}>Loading SCAR permissions...</main>;
  if(!allowed)return <main style={{padding:24}}>SCAR initiation permission and active Company Account are required.</main>;
  return (
    <main style={{ padding: "24px", fontFamily: "Arial" }}>
      <h1>Create Supplier Corrective Action Request</h1>

      <section style={sectionStyle}>
        <h2>Source Linkage</h2>

        <Field label="Linked Supplier NCMR">
          <select value={linkedNcmrId} onChange={(e) => onNcmrChange(e.target.value)} style={inputStyle}>
            <option value="">Optional: select supplier-linked NCMR</option>
            {ncmrs.map((ncmr) => (
              <option key={ncmr.id} value={ncmr.id}>
                {ncmr.ncmr_number || ncmr.title} — {ncmr.supplier_name || "Supplier N/A"}
              </option>
            ))}
          </select>
        </Field>

        <Field label="Supplier">
          <select value={supplierId} onChange={(e) => onSupplierChange(e.target.value)} style={inputStyle}>
            <option value="">Select supplier</option>
            {suppliers.map((supplier) => (
              <option key={supplier.id} value={supplier.id}>
                {supplier.supplier_number ? `${supplier.supplier_number} - ` : ""}{supplier.supplier_name}
              </option>
            ))}
          </select>
        </Field>
      </section>

      <section style={sectionStyle}>
        <h2>SCAR Details</h2>
        <Field label="Title"><input value={title} onChange={(e) => setTitle(e.target.value)} style={inputStyle} /></Field>
        <Field label="Issue Summary / Description"><textarea value={description} onChange={(e) => setDescription(e.target.value)} rows={5} style={textareaStyle} /></Field>
        <Field label="Severity">
          <select value={severity} onChange={(e) => setSeverity(e.target.value)} style={inputStyle}>
            <option value="minor">Minor</option><option value="major">Major</option><option value="critical">Critical</option>
          </select>
        </Field>
        <Field label="Risk Level">
          <select value={riskLevel} onChange={(e) => setRiskLevel(e.target.value)} style={inputStyle}>
            <option value="low">Low</option><option value="medium">Medium</option><option value="high">High</option><option value="critical">Critical</option>
          </select>
        </Field>
        <Field label="Supplier Contact Email"><input type="email" autoComplete="off" value={assignedSupplierContact} onChange={(e) => setAssignedSupplierContact(e.target.value)} style={inputStyle} /></Field>
        <Field label="Response Due Date"><input type="date" value={dueDate} onChange={(e) => setDueDate(e.target.value)} style={inputStyle} /></Field>
        <button disabled={busy} onClick={createScar}>Create SCAR</button>
      </section>
    </main>
  );
}

function Field({ label, children }: { label: string; children: React.ReactNode }) {
  return <div style={{ marginBottom: "12px" }}><label>{label}</label><br />{children}</div>;
}

const sectionStyle: React.CSSProperties = { border: "1px solid #d1d5db", borderRadius: "10px", padding: "14px", marginBottom: "20px" };
const inputStyle: React.CSSProperties = { padding: "8px", width: "100%", maxWidth: "700px" };
const textareaStyle: React.CSSProperties = { padding: "8px", width: "100%", maxWidth: "800px" };
