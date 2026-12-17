"use client";

import Link from "next/link";
import { useEffect, useState } from "react";
import { useParams } from "next/navigation";
import { supabase } from "../../../../../lib/supabaseClient";

const evidenceBucket = "receiving-inspection-evidence";
const evidenceKinds = ["receipt", "inspection"] as const;
type EvidenceKind = typeof evidenceKinds[number];
type EvidenceFile = { name: string; kind: EvidenceKind };

export default function SupplierReceivingInspectionDetailPage() {
  const params = useParams<{ id: string; inspectionId: string }>();
  const supplierId = params.id;
  const inspectionId = params.inspectionId;

  const [permissions, setPermissions] = useState({ create: false, inspect: false });
  const [evidence, setEvidence] = useState<EvidenceFile[]>([]);
  const [evidenceError, setEvidenceError] = useState("");
  const [uploading, setUploading] = useState(false);
  const [supplier, setSupplier] = useState<any>(null);
  const [inspection, setInspection] = useState<any>(null);
  const [loading, setLoading] = useState(true);

  const [partRevision, setPartRevision] = useState("");
  const [partDescription, setPartDescription] = useState("");
  const [receivingInspectionProcedure, setReceivingInspectionProcedure] = useState("");
  const [receivingInspectionProcedureRevision, setReceivingInspectionProcedureRevision] = useState("");

  const [inspectionDate, setInspectionDate] = useState("");
  const [quantityInspected, setQuantityInspected] = useState("");
  const [quantityAccepted, setQuantityAccepted] = useState("");
  const [quantityRejected, setQuantityRejected] = useState("");
  const [inspectionResult, setInspectionResult] = useState("pending");
  const [defectCategory, setDefectCategory] = useState("");
  const [defectDescription, setDefectDescription] = useState("");
  const [coaVerified, setCoaVerified] = useState(false);
  const [documentsVerified, setDocumentsVerified] = useState(false);
  const [inspector, setInspector] = useState("");
  const [automaticNcmrRequired, setAutomaticNcmrRequired] = useState(false);
  const [notes, setNotes] = useState("");

  const isSubmitted = inspection?.approval_status === "pending_approval";
  const isLocked =
    inspection?.is_locked === true || inspection?.approval_status === "approved";
  const isReadOnly = !permissions.inspect || isLocked || isSubmitted;

  const loadEvidence = async (tenantId: string) => {
    const files = await Promise.all(evidenceKinds.map(async kind => {
      const { data, error } = await supabase.storage.from(evidenceBucket)
        .list(`${tenantId}/${inspectionId}/${kind}`);
      if (error) throw error;
      return (data || []).map(file => ({ name: file.name, kind }));
    }));
    setEvidence(files.flat());
  };

  const uploadEvidence = async (kind: EvidenceKind, file: File) => {
    setUploading(true);
    setEvidenceError("");
    try {
      if (!file.size || file.size > 25 * 1024 * 1024) throw new Error("Choose a file between 1 byte and 25 MB.");
      const name = `${crypto.randomUUID()}_${file.name.replace(/[^a-zA-Z0-9._-]/g, "_")}`;
      const path = `${inspection.tenant_id}/${inspectionId}/${kind}/${name}`;
      const { error } = await supabase.storage.from(evidenceBucket).upload(path, file);
      if (error) throw error;
      await loadEvidence(inspection.tenant_id);
    } catch (error) {
      setEvidenceError(error instanceof Error ? error.message : "Unable to upload or reload the attachment.");
    } finally {
      setUploading(false);
    }
  };

  const openEvidence = async ({ name, kind }: EvidenceFile) => {
    const { data, error } = await supabase.storage.from(evidenceBucket)
      .createSignedUrl(`${inspection.tenant_id}/${inspectionId}/${kind}/${name}`, 300, {
        download: name.slice(name.indexOf("_") + 1),
      });
    if (error) return setEvidenceError(error.message);
    window.location.assign(data.signedUrl);
  };

  const fetchData = async () => {
    setLoading(true);

    const supplierRes = await supabase
      .from("suppliers")
      .select("*")
      .eq("id", supplierId)
      .maybeSingle();

    if (!supplierRes.error) setSupplier(supplierRes.data || null);

    const inspectionRes = await supabase
      .from("receiving_inspections")
      .select("*")
      .eq("id", inspectionId)
      .eq("supplier_id", supplierId)
      .maybeSingle();

    if (inspectionRes.error) {
      alert(inspectionRes.error.message);
      setLoading(false);
      return;
    }

    const data = inspectionRes.data;

    setInspection(data);
    const { data: access } = await supabase.rpc("qualisphere_receiving_inspection_permissions");
    setPermissions({ create: access?.create === true, inspect: access?.inspect === true });
    setEvidence([]);
    setEvidenceError("");
    if (data?.tenant_id) {
      await loadEvidence(data.tenant_id).catch(() => setEvidenceError("Unable to load inspection attachments."));
    }
    setPartRevision(data?.part_revision || "");
    setPartDescription(data?.part_description || "");
    setReceivingInspectionProcedure(data?.receiving_inspection_procedure || "");
    setReceivingInspectionProcedureRevision(
      data?.receiving_inspection_procedure_revision || ""
    );

    setInspectionDate(data?.inspection_date || "");
    setQuantityInspected(
      data?.quantity_inspected !== null && data?.quantity_inspected !== undefined
        ? String(data.quantity_inspected)
        : ""
    );
    setQuantityAccepted(
      data?.quantity_accepted !== null && data?.quantity_accepted !== undefined
        ? String(data.quantity_accepted)
        : ""
    );
    setQuantityRejected(
      data?.quantity_rejected !== null && data?.quantity_rejected !== undefined
        ? String(data.quantity_rejected)
        : ""
    );
    setInspectionResult(data?.inspection_result || "pending");
    setDefectCategory(data?.defect_category || "");
    setDefectDescription(data?.defect_description || "");
    setCoaVerified(data?.coa_verified || false);
    setDocumentsVerified(data?.documents_verified || false);
    setInspector(data?.inspector || "");
    setAutomaticNcmrRequired(data?.automatic_ncmr_required || false);
    setNotes(data?.notes || "");
    setLoading(false);
  };

  useEffect(() => {
    if (inspectionId) fetchData();
  }, [inspectionId]);

  const addAuditLog = async (action: string, details: string) => {
    const { data: userData } = await supabase.auth.getUser();
    const userEmail = userData?.user?.email || "unknown";

    await supabase.rpc("qualisphere_add_audit_log", {
      p_entity_type: "receiving_inspection",
      p_entity_id: inspectionId,
      p_action: action,
      p_details: details,
    });
  };

  const validateBeforeSave = () => {
    if (isReadOnly) {
      alert(
        isSubmitted
          ? "This inspection has been submitted for approval and cannot be edited."
          : "This inspection is approved/locked and cannot be edited."
      );
      return false;
    }

    if (inspectionResult === "rejected" && Number(quantityRejected || 0) <= 0) {
      alert("Rejected inspections require a rejected quantity greater than zero.");
      return false;
    }

    if (inspectionResult === "rejected" && !defectCategory.trim()) {
      alert("Rejected inspections require a defect category.");
      return false;
    }

    return true;
  };

  const saveInspection = async () => {
    if (!validateBeforeSave()) return;

    const rejectedQty =
      inspectionResult === "accepted" ? 0 : quantityRejected ? Number(quantityRejected) : null;

    const ncmrRequired =
      inspectionResult === "rejected" ||
      Number(rejectedQty || 0) > 0 ||
      automaticNcmrRequired;

    const { error } = await supabase
      .from("receiving_inspections")
      .update({
        part_revision: partRevision || null,
        part_description: partDescription || null,
        receiving_inspection_procedure: receivingInspectionProcedure || null,
        receiving_inspection_procedure_revision:
          receivingInspectionProcedureRevision || null,
        inspection_date: inspectionDate || null,
        quantity_inspected: quantityInspected ? Number(quantityInspected) : null,
        quantity_accepted: quantityAccepted ? Number(quantityAccepted) : null,
        quantity_rejected: rejectedQty,
        inspection_result: inspectionResult,
        defect_category: defectCategory || null,
        defect_description: defectDescription || null,
        coa_verified: coaVerified,
        documents_verified: documentsVerified,
        inspector: inspector || null,
        automatic_ncmr_required: ncmrRequired,
        notes: notes || null,
      })
      .eq("id", inspectionId);

    if (error) return alert(error.message);

    await addAuditLog("receiving_inspection_saved", "Receiving inspection saved.");

    alert("Receiving inspection saved.");
    fetchData();
  };

  const completeInspection = async () => {
    if (!permissions.inspect || uploading) return;
    if (isLocked) {
      alert("This inspection is already approved/locked.");
      return;
    }
    if (inspectionResult === "pending") {
      alert("Complete the inspection result before completing the inspection.");
      return;
    }
    if (!inspectionDate || !quantityInspected || !inspector.trim()) {
      alert("Inspection Date, Quantity Inspected, and Inspector are required before completion.");
      return;
    }
    if (inspectionResult === "rejected" && Number(quantityRejected || 0) <= 0) {
      alert("Rejected inspections require a rejected quantity greater than zero.");
      return;
    }
    if (inspectionResult === "rejected" && !defectCategory.trim()) {
      alert("Rejected inspections require a defect category.");
      return;
    }

    const signatureMeaning = "I completed or reviewed the receiving inspection, verified its disposition and approve this record as complete.";
    if (!window.confirm(`${signatureMeaning} This will lock the inspection.`)) return;

    const { error: saveError } = await supabase
      .from("receiving_inspections")
      .update({
        ...(!isSubmitted && {
        part_revision: partRevision || null,
        part_description: partDescription || null,
        receiving_inspection_procedure: receivingInspectionProcedure || null,
        receiving_inspection_procedure_revision: receivingInspectionProcedureRevision || null,
        inspection_date: inspectionDate,
        quantity_inspected: Number(quantityInspected),
        quantity_accepted: quantityAccepted ? Number(quantityAccepted) : null,
        quantity_rejected: inspectionResult === "accepted" ? 0 : quantityRejected ? Number(quantityRejected) : null,
        inspection_result: inspectionResult,
        defect_category: defectCategory || null,
        defect_description: defectDescription || null,
        coa_verified: coaVerified,
        documents_verified: documentsVerified,
        inspector: inspector.trim(),
        automatic_ncmr_required:
          inspectionResult === "rejected" ||
          Number(quantityRejected || 0) > 0 ||
          automaticNcmrRequired,
        notes: notes || null,
        }),
        approval_status: "approved",
        is_locked: true,
        approval_signature_meaning: signatureMeaning,
      })
      .eq("id", inspectionId);

    if (saveError) return alert(saveError.message);

    await addAuditLog(
      "receiving_inspection_approved_locked",
      "Receiving inspection completed, approved and locked."
    );

    alert("Receiving inspection approved and locked.");
    fetchData();
  };

  const createNcmrFromInspection = async () => {
    if (!permissions.inspect || !inspection?.id || !inspection?.tenant_id) return;
    if (isLocked) {
      alert("This inspection is approved/locked and cannot be changed.");
      return;
    }

    if (inspection?.linked_ncmr_id) {
      alert("This inspection already has a linked NCMR.");
      return;
    }

    if (
      inspectionResult !== "rejected" &&
      Number(quantityRejected || 0) <= 0 &&
      !automaticNcmrRequired
    ) {
      alert(
        "NCMR creation is recommended only for rejected or nonconforming inspection outcomes."
      );
      return;
    }

    const { data: userData } = await supabase.auth.getUser();
    const userEmail = userData?.user?.email || "unknown";

    const { data: ncmrData, error: ncmrError } = await supabase
      .from("ncmrs")
      .insert({
        title: `Receiving inspection failure - ${
          inspection?.part_number || "Part"
        } Rev ${partRevision || "N/A"} / Lot ${inspection?.lot_number || "Lot"}`,
        issue_description:
          defectDescription ||
          notes ||
          `Receiving inspection nonconformance. Part Revision: ${
            partRevision || "N/A"
          }. Part Description: ${partDescription || "N/A"}. Procedure: ${
            receivingInspectionProcedure || "N/A"
          } ${receivingInspectionProcedureRevision || ""}.`,
        source_of_detection: "Supplier / Receiving Inspection",
        linked_receiving_inspection_id: inspection.id,
        tenant_id: inspection.tenant_id,
        department: "Receiving Inspection",
        date_detected: inspectionDate || new Date().toISOString().slice(0, 10),
        supplier_id: supplierId,
        supplier_name: supplier?.supplier_name || null,
        supplier_lot: inspection?.lot_number || null,
        defect_category: defectCategory || null,
        status: "open",
        review_status: "draft",
        owner: userEmail,
      })
      .select()
      .single();

    if (ncmrError) return alert(ncmrError.message);

    await supabase.from("ncmr_affected_items").insert({
      ncmr_id: ncmrData.id,
      product_part_number: inspection?.part_number || null,
      lot_number: inspection?.lot_number || null,
      workorder_number: inspection?.work_order || null,
      quantity_affected: quantityRejected
        ? Number(quantityRejected)
        : Number(inspection?.quantity_received || quantityInspected || 0),
      quarantined_quantity: quantityRejected ? Number(quantityRejected) : null,
    });

    const { error: updateError } = await supabase
      .from("receiving_inspections")
      .update({
        automatic_ncmr_required: true,
        linked_ncmr_id: ncmrData.id,
        ncmr_created: true,
      })
      .eq("id", inspectionId);

    if (updateError) return alert(updateError.message);

    await addAuditLog(
      "ncmr_created_from_receiving_inspection",
      `NCMR created from receiving inspection: ${ncmrData.id}`
    );

    alert("NCMR created and linked to receiving inspection.");
    fetchData();
  };

  const printAuditRecord = () => {
    const html = `
      <!DOCTYPE html>
      <html>
        <head>
          <title>Receiving Inspection Audit Record</title>
          <style>
            body { font-family: Arial, sans-serif; margin: 32px; color: #111827; }
            .header { border-bottom: 3px solid #111827; padding-bottom: 16px; margin-bottom: 24px; }
            .eyebrow { font-size: 12px; letter-spacing: 0.08em; color: #6b7280; font-weight: 700; }
            h1 { margin: 6px 0 0; font-size: 28px; }
            h2 { font-size: 18px; border-bottom: 1px solid #d1d5db; padding-bottom: 6px; margin-top: 24px; }
            .grid { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 12px; }
            .field { border: 1px solid #d1d5db; border-radius: 8px; padding: 10px; min-height: 48px; }
            .label { font-size: 11px; color: #6b7280; font-weight: 700; text-transform: uppercase; margin-bottom: 4px; }
            .value { font-size: 14px; white-space: pre-wrap; word-break: break-word; }
            .full { grid-column: 1 / -1; }
            .approval { border: 2px solid #111827; border-radius: 10px; padding: 14px; margin-top: 12px; }
            .footer { margin-top: 34px; border-top: 1px solid #d1d5db; padding-top: 10px; color: #6b7280; font-size: 11px; }
            @media print { body { margin: 24px; } }
          </style>
        </head>
        <body>
          <div class="header">
            <div class="eyebrow">QUALISPHERE CONTROLLED QUALITY RECORD</div>
            <h1>Receiving Inspection Audit Record</h1>
            <div>Generated: ${escapeHtml(new Date().toLocaleString())}</div>
          </div>

          <h2>Quantity Overview</h2>
          <div class="grid">
            ${printField("Received", inspection?.quantity_received)}
            ${printField("Inspected", quantityInspected)}
            ${printField("Accepted", quantityAccepted)}
            ${printField("Rejected", quantityRejected)}
          </div>
          <h2>Material &amp; Receipt Information</h2>
          <div class="grid">
            ${printField("Supplier", supplier?.supplier_name)}
            ${printField("Supplier Number", supplier?.supplier_number)}
            ${printField("Supplier Risk", displayStatus(supplier?.supplier_risk_level))}
            ${printField("Part Number", inspection?.part_number)}
            ${printField("Part Revision", partRevision)}
            ${printField("Part Description", partDescription, TruePlaceholder)}
            ${printField("Lot Number", inspection?.lot_number)}
            ${printField("Work Order", inspection?.work_order)}
            ${printField("Receipt Date", displayDate(inspection?.receipt_date))}
            ${printField("Created By", inspection?.created_by)}
            ${printField("Created At", displayDate(inspection?.created_at, true))}
            ${printField("Receiving Inspection Procedure", receivingInspectionProcedure)}
            ${printField("Procedure Revision", receivingInspectionProcedureRevision)}
          </div>

          <h2>Inspection Results</h2>
          <div class="grid">
            ${printField("Inspection Date", displayDate(inspectionDate))}
            ${printField("Inspection Result", inspectionResult)}
            ${printField("Defect Category", defectCategory)}
            ${printField("Defect Description", defectDescription, TruePlaceholder)}
            ${printField("COA Verified", coaVerified ? "Yes" : "No")}
            ${printField("Documents Verified", documentsVerified ? "Yes" : "No")}
            ${printField("Inspected By", inspector)}
            ${printField("Inspection Recorded By (last update)", inspection?.inspection_recorded_by || "Not recorded")}
            ${printField("Inspection Recorded At (last update)", displayDate(inspection?.inspection_recorded_at, true) || "Not recorded")}
            ${printField("NCMR Required", automaticNcmrRequired ? "Yes" : "No")}
            ${printField("Notes", notes, TruePlaceholder)}
          </div>

          <h2>Nonconformance &amp; Disposition</h2>
          <div class="grid">
            ${printField("Linked NCMR", inspection?.linked_ncmr_id ? "Yes" : "No")}
            ${printField("Linked NCMR ID", inspection?.linked_ncmr_id)}
          </div>

          <h2>Supporting Documentation</h2>
          <div class="grid">
            ${evidenceKinds.map(kind => printField(kind === "receipt" ? "Receiving documents" : "Completed QA inspection record", evidenceError ? "Attachment list may be incomplete: " + evidenceError : evidence.filter(file => file.kind === kind).map(file => file.name.slice(file.name.indexOf("_") + 1)).join("\n") || "No files attached.", true)).join("")}
          </div>
          <h2>Approval / Lock Evidence</h2>
          <div class="approval">
            <div class="grid">
              ${printField("Approval Status", inspection?.approval_status || "draft")}
              ${printField("Record Locked", inspection?.is_locked ? "Yes" : "No")}
              ${printField("Approved By", inspection?.approved_by)}
              ${printField("Approved At", displayDate(inspection?.approved_at, true))}
              ${printField("Locked By", inspection?.locked_by)}
              ${printField("Locked At", displayDate(inspection?.locked_at, true))}
              ${printField("Signature Meaning", inspection?.approval_signature_meaning, TruePlaceholder)}
              ${printField("Approval Notes", inspection?.approval_notes, TruePlaceholder)}
            </div>
          </div>

          <div class="footer">
            Confidential quality system record. Printed for audit review and controlled record evidence.
          </div>

          <script>window.onload = function(){ window.print(); };</script>
        </body>
      </html>
    `;

    const printWindow = window.open("", "_blank", "width=1000,height=800");

    if (!printWindow) {
      alert("Unable to open print window. Please allow pop-ups and try again.");
      return;
    }

    printWindow.document.open();
    printWindow.document.write(html);
    printWindow.document.close();
  };

  if (loading) {
    return (
      <main style={{ padding: "24px", fontFamily: "Arial" }}>
        Loading inspection...
      </main>
    );
  }

  if (!inspection) {
    return (
      <main style={{ padding: "24px", fontFamily: "Arial" }}>
        Inspection not found.
      </main>
    );
  }

  return (
    <main
      style={{
        padding: "24px",
        fontFamily: "Arial, sans-serif",
        background: "#f8fafc",
        minHeight: "100vh",
      }}
    >
      <div style={headerStyle}>
        <div>
          <div style={eyebrowStyle}>CONTROLLED RECEIVING INSPECTION RECORD</div>
          <h1 style={{ margin: "6px 0" }}>
            {inspection.part_number || "Part"} Rev {partRevision || "N/A"} / Lot{" "}
            {inspection.lot_number || "Lot"}
          </h1>
          <p style={{ color: "#4b5563", margin: 0 }}>
            Material traceability, procedural traceability, inspection result,
            linked quality records, and approval evidence.
          </p>
        </div>

        <div style={{ display: "flex", gap: "10px", flexWrap: "wrap" }}>
          <Link href={`/suppliers/${supplierId}/receiving-inspections`}>
            Back to Receiving Inspections
          </Link>
          <Link href="/supplier-quality/receiving-inspections">
            Global Register
          </Link>
          <button type="button" onClick={printAuditRecord} style={secondaryButtonStyle}>
            Print Audit Record
          </button>
        </div>
      </div>

      {isSubmitted && !isLocked ? (
        <div style={submittedBannerStyle}>
          ⏳ This receiving inspection has been submitted for approval. Editing is disabled while approval is pending.
        </div>
      ) : null}

      {isLocked ? (
        <div style={lockedBannerStyle}>
          🔒 {inspection.approval_status === "approved" ? "Approved and locked" : "Record locked"}. Editing is disabled.
        </div>
      ) : null}

      {isLocked ? <>
        <section style={sectionStyle}>
          <h2 style={{ marginTop: 0 }}>Quantity Overview</h2>
          <div style={gridStyle}>
            <Field label="Received" value={inspection.quantity_received} />
            <Field label="Inspected" value={inspection.quantity_inspected} />
            <Field label="Accepted" value={inspection.quantity_accepted} />
            <Field label="Rejected" value={inspection.quantity_rejected} />
          </div>
        </section>
        <section style={sectionStyle}>
          <h2 style={{ marginTop: 0 }}>Material &amp; Receipt Information</h2>
          <div style={gridStyle}>
            <Field label="Supplier" value={supplier?.supplier_name} />
            <Field label="Supplier Number" value={supplier?.supplier_number} />
            <Field label="Supplier Risk" value={displayStatus(supplier?.supplier_risk_level)} />
            <Field label="Part Number" value={inspection.part_number} />
            <Field label="Part Revision" value={inspection.part_revision} />
            <Field label="Part Description" value={inspection.part_description} />
            <Field label="Lot Number" value={inspection.lot_number} />
            <Field label="Work Order" value={inspection.work_order} />
            <Field label="Receipt Date" value={displayDate(inspection.receipt_date)} />
            <Field label="Created By" value={inspection.created_by} />
            <Field label="Created At" value={displayDate(inspection.created_at, true)} />
          </div>
        </section>
        <section style={sectionStyle}>
          <h2 style={{ marginTop: 0 }}>Inspection Results</h2>
          <div style={gridStyle}>
            <Field label="Inspection Date" value={displayDate(inspection.inspection_date)} />
            <Field label="Inspected By" value={inspection.inspector} />
            <Field label="Inspection Recorded By (last update)" value={inspection.inspection_recorded_by || "Not recorded"} />
            <Field label="Inspection Recorded At (last update)" value={displayDate(inspection.inspection_recorded_at, true) || "Not recorded"} />
            <Field label="Inspection Result" value={displayStatus(inspection.inspection_result)} />
            <Field label="Receiving Inspection Procedure" value={inspection.receiving_inspection_procedure} />
            <Field label="Procedure Revision" value={inspection.receiving_inspection_procedure_revision} />
            <Field label="COA Verified" value={inspection.coa_verified ? "Yes" : "No"} />
            <Field label="Documents Verified" value={inspection.documents_verified ? "Yes" : "No"} />
            <Field label="Defect Category" value={inspection.defect_category} />
            <Field label="Defect Description" value={inspection.defect_description} />
            <Field label="Notes" value={inspection.notes} />
          </div>
        </section>
      </> : <>
      <section style={sectionStyle}>
        <h2 style={{ marginTop: 0 }}>Receipt Summary</h2>

        <div style={gridStyle}>
          <Field label="Supplier" value={supplier?.supplier_name} />
          <Field label="Supplier Risk" value={supplier?.supplier_risk_level} />
          <Field label="Part Number" value={inspection.part_number} />
          <Field label="Part Revision" value={partRevision} />
          <Field label="Part Description" value={partDescription} />
          <Field label="Lot Number" value={inspection.lot_number} />
          <Field label="Work Order" value={inspection.work_order} />
          <Field label="Receipt Date" value={displayDate(inspection.receipt_date)} />
          <Field label="Created By" value={inspection.created_by} />
          <Field label="Created At" value={displayDate(inspection.created_at, true)} />
          <Field label="Quantity Received" value={inspection.quantity_received} />
          <Field
            label="Receiving Inspection Procedure"
            value={receivingInspectionProcedure}
          />
          <Field
            label="Procedure Revision"
            value={receivingInspectionProcedureRevision}
          />
        </div>
      </section>

      <section style={sectionStyle}>
        <h2 style={{ marginTop: 0 }}>Traceability Updates</h2>

        <div style={formGridStyle}>
        <FieldInput label="Part Revision">
          <input
            value={partRevision}
            onChange={(e) => setPartRevision(e.target.value)}
            style={inputStyle}
            disabled={isReadOnly}
          />
        </FieldInput>

        <FieldInput label="Part Description">
          <textarea
            value={partDescription}
            onChange={(e) => setPartDescription(e.target.value)}
            rows={3}
            style={textareaStyle}
            disabled={isReadOnly}
          />
        </FieldInput>

        <FieldInput label="Receiving Inspection Procedure">
          <input
            value={receivingInspectionProcedure}
            onChange={(e) => setReceivingInspectionProcedure(e.target.value)}
            placeholder="Example: SOP-QA-014 Receiving Inspection"
            style={inputStyle}
            disabled={isReadOnly}
          />
        </FieldInput>

        <FieldInput label="Procedure Revision">
          <input
            value={receivingInspectionProcedureRevision}
            onChange={(e) => setReceivingInspectionProcedureRevision(e.target.value)}
            placeholder="Example: Rev 07"
            style={inputStyle}
            disabled={isReadOnly}
          />
        </FieldInput>
        </div>
      </section>

      <section style={sectionStyle}>
        <h2 style={{ marginTop: 0 }}>Inspection Results</h2>

        <div style={gridStyle}>
          <Field label="Inspection Recorded By (last update)" value={inspection.inspection_recorded_by || "Not recorded"} />
          <Field label="Inspection Recorded At (last update)" value={displayDate(inspection.inspection_recorded_at, true) || "Not recorded"} />
        </div>
        <p style={{color:"#4b5563"}}>Recording identity is captured automatically when inspection data changes.</p>
        <div style={formGridStyle}>
        <FieldInput label="Inspection Date">
          <input
            type="date"
            value={inspectionDate}
            onChange={(e) => setInspectionDate(e.target.value)}
            style={inputStyle}
            disabled={isReadOnly}
          />
        </FieldInput>

        <FieldInput label="Quantity Inspected">
          <input
            type="number"
            value={quantityInspected}
            onChange={(e) => setQuantityInspected(e.target.value)}
            style={inputStyle}
            disabled={isReadOnly}
          />
        </FieldInput>

        <FieldInput label="Quantity Accepted">
          <input
            type="number"
            value={quantityAccepted}
            onChange={(e) => setQuantityAccepted(e.target.value)}
            style={inputStyle}
            disabled={isReadOnly}
          />
        </FieldInput>

        <FieldInput label="Quantity Rejected">
          <input
            type="number"
            value={quantityRejected}
            onChange={(e) => setQuantityRejected(e.target.value)}
            style={inputStyle}
            disabled={isReadOnly}
          />
        </FieldInput>

        <FieldInput label="Inspection Result">
          <select
            value={inspectionResult}
            onChange={(e) => setInspectionResult(e.target.value)}
            style={inputStyle}
            disabled={isReadOnly}
          >
            <option value="pending">Pending</option>
            <option value="accepted">Accepted</option>
            <option value="conditional">Conditional</option>
            <option value="rejected">Rejected</option>
          </select>
        </FieldInput>

        <FieldInput label="Defect Category">
          <input
            value={defectCategory}
            onChange={(e) => setDefectCategory(e.target.value)}
            style={inputStyle}
            disabled={isReadOnly}
          />
        </FieldInput>

        <FieldInput label="Defect Description">
          <textarea
            value={defectDescription}
            onChange={(e) => setDefectDescription(e.target.value)}
            rows={4}
            style={textareaStyle}
            disabled={isReadOnly}
          />
        </FieldInput>

        </div>
        <div style={{display:"flex", flexWrap:"wrap", gap:"16px", marginBottom:"16px"}}>
        <label>
          <input
            type="checkbox"
            checked={coaVerified}
            onChange={(e) => setCoaVerified(e.target.checked)}
            disabled={isReadOnly}
          />{" "}
          COA Verified
        </label>

        <label>
          <input
            type="checkbox"
            checked={documentsVerified}
            onChange={(e) => setDocumentsVerified(e.target.checked)}
            disabled={isReadOnly}
          />{" "}
          Documents Verified
        </label>
        <br />

        <label>
          <input
            type="checkbox"
            checked={automaticNcmrRequired}
            onChange={(e) => setAutomaticNcmrRequired(e.target.checked)}
            disabled={isReadOnly}
          />{" "}
          NCMR Required
        </label>

        </div>
        <div style={formGridStyle}>
        <FieldInput label="Inspected By">
          <input
            value={inspector}
            onChange={(e) => setInspector(e.target.value)}
            style={inputStyle}
            disabled={isReadOnly}
          />
        </FieldInput>

        <FieldInput label="Notes">
          <textarea
            value={notes}
            onChange={(e) => setNotes(e.target.value)}
            rows={4}
            style={textareaStyle}
            disabled={isReadOnly}
          />
        </FieldInput>
        </div>

      </section>

      </>}
      <section style={sectionStyle}>
        <h2 style={{ marginTop: 0 }}>Nonconformance &amp; Disposition</h2>
        <div style={gridStyle}>
          <Field label="Inspection Result" value={displayStatus(isLocked ? inspection.inspection_result : inspectionResult)} />
          <Field label="NCMR Required" value={(isLocked ? inspection.automatic_ncmr_required : automaticNcmrRequired) ? "Yes" : "No"} />
          <Field label="Linked NCMR" value={inspection.linked_ncmr_id ? "Yes" : "No"} />
        </div>
        {inspection.linked_ncmr_id && <p><Link href={`/ncmrs/${inspection.linked_ncmr_id}`}>Open Linked NCMR</Link></p>}
      </section>
      <section style={sectionStyle}>
        <h2 style={{ marginTop: 0 }}>Supporting Documentation</h2>
        {evidenceKinds.map(kind => {
          const title = kind === "receipt" ? "Receiving documents" : "Completed QA inspection record";
          const canUpload = !isLocked && !isSubmitted && (kind === "receipt" ? permissions.create : permissions.inspect);
          const files = evidence.filter(file => file.kind === kind);
          return (
            <div key={kind}>
              <h3>{title}</h3>
              {files.length ? <ul>{files.map(file => (
                <li key={file.name}>
                  <button type="button" style={attachmentButtonStyle} onClick={() => void openEvidence(file)}>
                    {file.name.slice(file.name.indexOf("_") + 1)}
                  </button>
                </li>
              ))}</ul> : <p>No files attached.</p>}
              {canUpload && <label>
                Attach {title.toLowerCase()} (optional){" "}
                <input type="file" disabled={uploading} onChange={event => {
                  const file = event.currentTarget.files?.[0];
                  event.currentTarget.value = "";
                  if (file) void uploadEvidence(kind, file);
                }} />
              </label>}
            </div>
          );
        })}
        {uploading && <p role="status">Uploading attachment…</p>}
        {evidenceError && <p role="alert">{evidenceError}</p>}
      </section>

      {!isLocked && <section style={sectionStyle}>
        <div style={{ display: "flex", gap: "8px", flexWrap: "wrap" }}>
          {permissions.inspect && <>
          <button onClick={saveInspection} disabled={isReadOnly} style={buttonDisabledStyle(isReadOnly)}>
            Save Inspection
          </button>

          <button
            type="button"
            onClick={completeInspection}
            disabled={isLocked || uploading}
            style={buttonDisabledStyle(isLocked || uploading)}
          >
            Complete and Approve
          </button>

          <button
            onClick={createNcmrFromInspection}
            disabled={isReadOnly || Boolean(inspection.linked_ncmr_id)}
            style={buttonDisabledStyle(isReadOnly || Boolean(inspection.linked_ncmr_id))}
          >
            Create NCMR from Inspection
          </button>

          </>}

          <button type="button" onClick={printAuditRecord} style={secondaryButtonStyle}>
            Print Audit Record
          </button>
        </div>
      </section>}

      <section style={sectionStyle}>
        <h2 style={{ marginTop: 0 }}>Approval / Electronic Signature</h2>

        <div style={gridStyle}>
          <Field label="Approval Status" value={displayStatus(inspection.approval_status || "pending_approval")} />
          <Field label="Record Locked" value={inspection.is_locked ? "Yes" : "No"} />
          <Field label="Approved By" value={inspection.approved_by} />
          <Field label="Approved At" value={displayDate(inspection.approved_at, true)} />
          <Field label="Locked By" value={inspection.locked_by} />
          <Field label="Locked At" value={displayDate(inspection.locked_at, true)} />
          <Field label="Signature Meaning" value={inspection.approval_signature_meaning} />
          <Field label="Approval Notes" value={inspection.approval_notes} />
        </div>
      </section>
    </main>
  );
}

function displayStatus(value: unknown) {
  return typeof value === "string" ? value.replace(/_/g, " ").replace(/^./, c => c.toUpperCase()) : value;
}

function displayDate(value: unknown, timestamp = false) {
  if (typeof value !== "string" || !value) return value;
  const date = new Date(timestamp ? value : value + "T00:00:00Z");
  if (Number.isNaN(date.getTime())) return value;
  return new Intl.DateTimeFormat("en-GB", { day: "2-digit", month: "short", year: "numeric", timeZone: "UTC", ...(timestamp ? { hour: "2-digit", minute: "2-digit", second: "2-digit", timeZoneName: "short" } : {}) }).format(date);
}

const attachmentButtonStyle: React.CSSProperties = {
  background: "transparent", border: 0, padding: "6px 0", color: "#075985",
  textDecoration: "underline", cursor: "pointer", textAlign: "left", overflowWrap: "anywhere", maxWidth: "100%"
};

function Field({ label, value }: { label: string; value: any }) {
  return (
    <div style={fieldCardStyle}>
      <div style={fieldLabelStyle}>{label}</div>
      <div style={fieldValueStyle}>{value === null || value === undefined || value === "" ? "N/A" : value}</div>
    </div>
  );
}

function FieldInput({
  label,
  children,
}: {
  label: string;
  children: React.ReactNode;
}) {
  return (
    <div style={{ marginBottom: "14px" }}>
      <label style={{ fontWeight: 700 }}>{label}</label>
      <br />
      {children}
    </div>
  );
}

function printField(label: string, value: any, full = false) {
  return `
    <div class="field ${full ? "full" : ""}">
      <div class="label">${escapeHtml(label)}</div>
      <div class="value">${escapeHtml(value ?? "N/A")}</div>
    </div>
  `;
}

const TruePlaceholder = true;

function escapeHtml(value: any) {
  return String(value ?? "N/A")
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&#039;");
}

const buttonDisabledStyle = (disabled: boolean): React.CSSProperties => ({
  opacity: disabled ? 0.55 : 1,
  cursor: disabled ? "not-allowed" : "pointer",
});

const headerStyle: React.CSSProperties = {
  display: "flex",
  justifyContent: "space-between",
  gap: "16px",
  alignItems: "flex-start",
  flexWrap: "wrap",
  marginBottom: "20px",
};

const eyebrowStyle: React.CSSProperties = {
  fontSize: "12px",
  letterSpacing: "0.08em",
  color: "#6b7280",
  fontWeight: 800,
};

const submittedBannerStyle: React.CSSProperties = {
  padding: "14px",
  background: "#fffbeb",
  border: "1px solid #f59e0b",
  borderRadius: "12px",
  marginBottom: "20px",
  color: "#92400e",
  fontWeight: 800,
};

const lockedBannerStyle: React.CSSProperties = {
  padding: "14px",
  background: "#f3f4f6",
  border: "1px solid #9ca3af",
  borderRadius: "12px",
  marginBottom: "20px",
  color: "#374151",
  fontWeight: 800,
};

const sectionStyle: React.CSSProperties = {
  border: "1px solid #d1d5db",
  borderRadius: "14px",
  padding: "18px",
  marginBottom: "20px",
  background: "white",
};

const gridStyle: React.CSSProperties = {
  display: "grid",
  gridTemplateColumns: "repeat(auto-fit, minmax(min(100%, 210px), 1fr))",
  gap: "12px",
};

const fieldCardStyle: React.CSSProperties = {
  border: "1px solid #e5e7eb",
  borderRadius: "10px",
  padding: "12px",
  background: "#f9fafb",
};

const fieldLabelStyle: React.CSSProperties = {
  color: "#6b7280",
  fontSize: "12px",
  fontWeight: 800,
  marginBottom: "4px",
};

const fieldValueStyle: React.CSSProperties = {
  color: "#111827",
  fontSize: "14px",
  whiteSpace: "pre-wrap",
  overflowWrap: "anywhere",
};

const formGridStyle: React.CSSProperties = { display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(min(100%, 320px), 1fr))", gap: "12px" };

const inputStyle: React.CSSProperties = {
  boxSizing: "border-box",
  padding: "10px",
  width: "100%",
  
  borderRadius: "8px",
  border: "1px solid #d1d5db",
};

const textareaStyle: React.CSSProperties = {
  boxSizing: "border-box",
  padding: "10px",
  width: "100%",
  
  borderRadius: "8px",
  border: "1px solid #d1d5db",
};

const secondaryButtonStyle: React.CSSProperties = {
  padding: "8px 12px",
  borderRadius: "8px",
  border: "1px solid #374151",
  background: "#374151",
  color: "white",
  cursor: "pointer",
};
