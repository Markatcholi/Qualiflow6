"use client";

import React, { useEffect, useMemo, useState } from "react";
import { supabase } from "../../lib/supabaseClient";
import { fetchDocumentAccess, documentPermission, type DocumentAccess } from "../../lib/documentAccess";
import { isOverdue } from "../../lib/documentWorkflowEngine";
import {
  buildControlledDocumentStoragePath,
  createControlledDocumentSignedUrl,
  resolveControlledDocumentFileUrl,
} from "../../lib/controlledDocumentStorage";
import { repositoryGroup, repositoryFile, missingRepositoryFileLabel, repositoryMasterFile, canReviseRepositoryDocument } from "../../lib/documentRepository";

type ControlledDocument = {
  id: string;
  document_number: string;
  title: string;
  document_type: string | null;
  revision: string;
  status: string;
  department: string | null;
  process_area: string | null;
  file_name: string | null;
  file_path: string | null;
  file_url: string | null;
  release_pdf_file_name?: string | null;
  release_pdf_file_path?: string | null;
  release_pdf_file_url?: string | null;
  controlled_copy_file_name?: string | null;
  controlled_copy_file_path?: string | null;
  controlled_copy_file_url?: string | null;
  change_summary: string | null;
  change_rationale?: string | null;
  owner_email: string | null;
  approver_email: string | null;
  effective_date: string | null;
  read_ack_required: boolean | null;
  training_required: boolean | null;
  created_at: string | null;
  created_by: string | null;
};

type AssignedReviewer = {
  id: string;
  document_id: string;
  reviewer_type: string;
  reviewer_email: string;
  reviewer_role: string | null;
  required_reviewer: boolean | null;
  review_sequence: number | null;
  review_status: string | null;
  due_date?: string | null;
  sla_days?: number | null;
};

type QuickFilter =
  | "all"
  | "my_documents"
  | "awaiting_my_review"
  | "in_workflow"
  | "released"
  | "historical"
  | "rejected"
  | "my_rejected_documents";

type SortOption =
  | "newest"
  | "document_number"
  | "title"
  | "status"
  | "effective_date";

const DOCUMENT_TYPES = [
  "SOP",
  "Work Instruction",
  "Form",
  "Policy",
  "Specification",
  "Protocol",
  "Report",
  "Template",
  "Other",
];

export default function DocumentControlLandingPage() {
  const [documents, setDocuments] = useState<ControlledDocument[]>([]);
  const [assignedReviewers, setAssignedReviewers] = useState<AssignedReviewer[]>([]);
  const [loading, setLoading] = useState(true);
  const [userEmail, setUserEmail] = useState("");
  const [documentAccess, setDocumentAccess] = useState<DocumentAccess | null>(null);
  const canCreateDocument = documentPermission(documentAccess, "document.create") && documentPermission(documentAccess, "document.own");
  const [selectedFile, setSelectedFile] = useState<File | null>(null);
  const [uploading, setUploading] = useState(false);
  const [filterStatus, setFilterStatus] = useState("all");
  const [quickFilter, setQuickFilter] = useState<QuickFilter>("released");
  const [sortBy, setSortBy] = useState<SortOption>("document_number");
  const [search, setSearch] = useState("");
  const [showCreateForm, setShowCreateForm] = useState(false);
  const [showActions, setShowActions] = useState(false);
  const [filterType, setFilterType] = useState("");
  const [filterDepartment, setFilterDepartment] = useState("");
  const [opening, setOpening] = useState<string | null>(null);
  const [fileError, setFileError] = useState("");
  const [autoGeneratingNumber, setAutoGeneratingNumber] = useState(false);
  const [manualDocumentNumber, setManualDocumentNumber] = useState(false);

  const [newDoc, setNewDoc] = useState({
    document_number: "",
    title: "",
    document_type: "SOP",
    revision: "A",
    department: "",
    process_area: "",
    change_description: "",
    change_rationale: "",
    owner_email: "",
    effective_date: "",
  });

  const fetchUser = async () => {
    const { data: userData } = await supabase.auth.getUser();
    setUserEmail(userData?.user?.email || "");
  };

  const fetchData = async () => {
    setLoading(true);
    await fetchUser();
    setDocumentAccess(await fetchDocumentAccess());

    const [docRes, reviewerRes] = await Promise.all([
      supabase
        .from("controlled_documents")
        .select("*")
        .order("created_at", { ascending: false }),
      supabase
        .from("document_assigned_reviewers")
        .select("id, document_id, reviewer_type, reviewer_email, reviewer_role, required_reviewer, review_sequence, review_status")
        .order("due_date", { ascending: true }),
    ]);

    if (docRes.error) alert(docRes.error.message);
    else setDocuments((docRes.data as ControlledDocument[]) || []);

    if (!reviewerRes.error) setAssignedReviewers((reviewerRes.data as AssignedReviewer[]) || []);

    setLoading(false);
  };

  const generateDocumentNumber = async (
    documentType: string,
    force = false
  ) => {
    if (manualDocumentNumber && !force) return;

    setAutoGeneratingNumber(true);

    const { data, error } = await supabase.rpc("generate_document_number", {
      p_document_type: documentType,
    });

    if (error) {
      alert(error.message);
      setAutoGeneratingNumber(false);
      return;
    }

    if (data) {
      setNewDoc((prev) => ({
        ...prev,
        document_number: data,
      }));
    }

    setAutoGeneratingNumber(false);
  };

  useEffect(() => {
    const initialSearch = new URLSearchParams(window.location.search).get("search");
    if (initialSearch) {
      setSearch(initialSearch);
      setQuickFilter("all");
    }
    fetchData();
  }, []);

  useEffect(() => {
    if (showCreateForm) {
      generateDocumentNumber(newDoc.document_type);
    }
  }, [newDoc.document_type, showCreateForm]);

  const normalizeEmail = (value: string | null | undefined) => {
    const text = String(value || "").trim().toLowerCase();
    if (!text || !text.includes("@")) return "";
    return text;
  };

  const documentMap = useMemo(() => {
    const map = new Map<string, ControlledDocument>();
    documents.forEach((doc) => map.set(doc.id, doc));
    return map;
  }, [documents]);

  const myOpenReviewAssignments = useMemo(() => {
    const currentUser = normalizeEmail(userEmail);

    if (!currentUser) return [];

    return assignedReviewers.filter(
      (reviewer) =>
        normalizeEmail(reviewer.reviewer_email) === currentUser &&
        reviewer.review_status !== "approved" &&
        reviewer.review_status !== "rejected"
    );
  }, [assignedReviewers, userEmail]);

  const myReviewDocumentIds = useMemo(() => {
    return new Set(myOpenReviewAssignments.map((reviewer) => reviewer.document_id));
  }, [myOpenReviewAssignments]);

  const registerSummary = useMemo(() => ({
    total: documents.length,
    released: documents.filter(doc => repositoryGroup(doc.status) === "released").length,
    inWorkflow: documents.filter(doc => repositoryGroup(doc.status) === "in_workflow").length,
    historical: documents.filter(doc => repositoryGroup(doc.status) === "historical").length,
  }), [documents]);

  const documentReviewStats = useMemo(() => {
    const stats = new Map<
      string,
      {
        openReviews: number;
        overdueReviews: number;
        needsMyReview: boolean;
      }
    >();

    const currentUser = normalizeEmail(userEmail);

    documents.forEach((doc) => {
      stats.set(doc.id, {
        openReviews: 0,
        overdueReviews: 0,
        needsMyReview: false,
      });
    });

    assignedReviewers.forEach((reviewer) => {
      const existing =
        stats.get(reviewer.document_id) ||
        {
          openReviews: 0,
          overdueReviews: 0,
          needsMyReview: false,
        };

      const isOpen =
        reviewer.review_status !== "approved" &&
        reviewer.review_status !== "rejected";

      if (isOpen) {
        existing.openReviews += 1;

        if (isOverdue(reviewer.due_date || null)) {
          existing.overdueReviews += 1;
        }

        if (
          currentUser &&
          normalizeEmail(reviewer.reviewer_email) === currentUser
        ) {
          existing.needsMyReview = true;
        }
      }

      stats.set(reviewer.document_id, existing);
    });

    return stats;
  }, [documents, assignedReviewers, userEmail]);

  const clearFilters = () => {
    setSearch("");
    setFilterStatus("all");
    setFilterType("");
    setFilterDepartment("");
  };

  const selectView = (view: QuickFilter, jump = false) => {
    setQuickFilter(view);
    setFilterStatus("all");
    setFileError("");
    if (jump) {
      clearFilters();
      document.getElementById("document-register")?.scrollIntoView({ block: "start" });
    }
  };

  const openFile = async (doc: ControlledDocument, master = false) => {
    const target = master ? repositoryMasterFile(doc, canCreateDocument) : repositoryFile(doc);
    if (!target) return;
    setFileError("");
    const tab = window.open("about:blank", "_blank");
    if (!tab) {
      setFileError("Allow pop-ups to open the document.");
      return;
    }
    tab.opener = null;
    setOpening(`${doc.id}:${master ? "master" : "primary"}`);
    try {
      const url = await resolveControlledDocumentFileUrl(target);
      if (!url) throw new Error(master ? "Master copy unavailable." : missingRepositoryFileLabel(doc.status));
      tab.location.replace(url);
    } catch (error) {
      tab.close();
      setFileError(error instanceof Error ? error.message : "Unable to open document.");
    } finally {
      setOpening(null);
    }
  };

  const viewDocuments = useMemo(() => {
    const currentUser = normalizeEmail(userEmail);
    return documents.filter(doc => {
      const group = repositoryGroup(doc.status);
      const isMine = !!currentUser && (normalizeEmail(doc.owner_email) === currentUser || normalizeEmail(doc.created_by) === currentUser);
      switch (quickFilter) {
        case "released": return group === "released";
        case "in_workflow": return group === "in_workflow";
        case "historical": return group === "historical";
        case "my_documents": return isMine && group !== "historical";
        case "awaiting_my_review": return myReviewDocumentIds.has(doc.id) && group !== "historical";
        case "rejected": return doc.status === "rejected";
        case "my_rejected_documents": return isMine && doc.status === "rejected";
        default: return true;
      }
    });
  }, [documents, quickFilter, userEmail, myReviewDocumentIds]);

  const documentTypes = useMemo(() => Array.from(new Set(documents.map(doc => doc.document_type).filter((value): value is string => !!value))).sort(), [documents]);
  const departments = useMemo(() => Array.from(new Set(documents.map(doc => doc.department).filter((value): value is string => !!value))).sort(), [documents]);
  const statuses = useMemo(() => Array.from(new Set(viewDocuments.map(doc => doc.status))).sort(), [viewDocuments]);

  const filteredDocuments = useMemo(() => {
    const filtered = viewDocuments.filter(doc => {
      const text = [doc.document_number, doc.title, doc.document_type, doc.revision, doc.department, doc.process_area].join(" ").toLowerCase();
      return (filterStatus === "all" || doc.status === filterStatus)
        && (!filterType || doc.document_type === filterType)
        && (!filterDepartment || doc.department === filterDepartment)
        && search.trim().toLowerCase().split(/\s+/).every(term => text.includes(term));
    });

    return [...filtered].sort((a, b) => {
      if (sortBy === "document_number") {
        return String(a.document_number || "").localeCompare(
          String(b.document_number || "")
        );
      }

      if (sortBy === "title") {
        return String(a.title || "").localeCompare(String(b.title || ""));
      }

      if (sortBy === "status") {
        return String(a.status || "").localeCompare(String(b.status || ""));
      }

      if (sortBy === "effective_date") {
        return String(b.effective_date || "").localeCompare(
          String(a.effective_date || "")
        );
      }

      return String(b.created_at || "").localeCompare(String(a.created_at || ""));
    });
  }, [viewDocuments, filterStatus, filterType, filterDepartment, search, sortBy]);

  const myRejectedDocuments = useMemo(() => {
    const currentUser = normalizeEmail(userEmail);

    if (!currentUser) return [];

    return documents.filter(
      (doc) =>
        doc.status === "rejected" &&
        (
          normalizeEmail(doc.owner_email) === currentUser ||
          normalizeEmail(doc.created_by) === currentUser
        )
    );
  }, [documents, userEmail]);

  const workflowSnapshot = useMemo(() => {
    const openReviews = assignedReviewers.filter(
      (reviewer) => reviewer.review_status !== "approved" && reviewer.review_status !== "rejected"
    );

    const overdueReviews = openReviews.filter((reviewer) => isOverdue(reviewer.due_date || null));

    const reviewerCount = assignedReviewers.length;
    const workflowSla =
      reviewerCount === 0
        ? "100.0"
        : (((reviewerCount - overdueReviews.length) / reviewerCount) * 100).toFixed(1);

    return {
      documentsInCollaboration: documents.filter((doc) => doc.status === "collaboration").length,
      documentsInFormalReview: documents.filter((doc) => doc.status === "formal_review").length,
      documentsAwaitingRelease: documents.filter((doc) => doc.status === "approved").length,
      releasedDocuments: documents.filter((doc) => doc.status === "release" || doc.status === "effective").length,
      openReviews: openReviews.length,
      overdueReviews: overdueReviews.length,
      workflowSla,
      overdueQueue: overdueReviews.slice(0, 5),
    };
  }, [documents, assignedReviewers]);

  const uploadDocumentFile = async () => {
    if (!selectedFile) return { fileName: null, filePath: null, fileUrl: null };

    const filePath = await buildControlledDocumentStoragePath({
      documentNumber: newDoc.document_number,
      revision: newDoc.revision,
      area: "working",
      fileName: `${Date.now()}_${selectedFile.name}`,
    });

    const { error } = await supabase.storage
      .from("controlled-documents")
      .upload(filePath, selectedFile, { upsert: true });

    if (error) throw new Error(error.message);

    const fileUrl = await createControlledDocumentSignedUrl(filePath);

    return {
      fileName: selectedFile.name,
      filePath,
      fileUrl,
    };
  };

  const resetCreateForm = () => {
    setManualDocumentNumber(false);
    setNewDoc({
      document_number: "",
      title: "",
      document_type: "SOP",
      revision: "A",
      department: "",
      process_area: "",
      change_description: "",
      change_rationale: "",
      owner_email: "",
      effective_date: "",
    });
    setSelectedFile(null);

    if (showCreateForm) {
      generateDocumentNumber("SOP", true);
    }
  };

  const createDocument = async () => {
    if (!canCreateDocument) return alert("Document initiation and ownership permissions are required.");
    let documentNumber = newDoc.document_number.trim();

    if (!documentNumber && !manualDocumentNumber) {
      const { data, error } = await supabase.rpc("generate_document_number", {
        p_document_type: newDoc.document_type,
      });

      if (error) {
        alert(error.message);
        return;
      }

      documentNumber = String(data || "").trim();

      setNewDoc((prev) => ({
        ...prev,
        document_number: documentNumber,
      }));
    }

    if (!documentNumber || !newDoc.title.trim()) {
      alert("Document number and title are required.");
      return;
    }

    if (!newDoc.revision.trim()) {
      alert("Revision is required.");
      return;
    }

    if (newDoc.owner_email && !normalizeEmail(newDoc.owner_email)) {
      alert("Owner email must be valid.");
      return;
    }

    setUploading(true);

    try {
      const uploaded = await uploadDocumentFile();

      const { data, error } = await supabase
        .from("controlled_documents")
        .insert({
          document_number: documentNumber,
          title: newDoc.title.trim(),
          document_type: newDoc.document_type,
          revision: newDoc.revision.trim(),
          status: "draft",
          department: newDoc.department || null,
          process_area: newDoc.process_area || null,
          file_name: uploaded.fileName,
          file_path: uploaded.filePath,
          file_url: uploaded.fileUrl,
          change_summary: newDoc.change_description || null,
          change_rationale: newDoc.change_rationale || null,
          owner_email: normalizeEmail(newDoc.owner_email) || userEmail || null,
          approver_email: null,
          effective_date: newDoc.effective_date || null,
          read_ack_required: false,
          training_required: false,
          created_by: userEmail || "unknown",
        })
        .select()
        .single();

      if (error) {
        alert(error.message);
        setUploading(false);
        return;
      }

      window.location.href = `/documents/${data.id}`;
    } catch (error: any) {
      alert(error.message);
    }

    setUploading(false);
  };

  const reviseDocument = async (doc: ControlledDocument) => {
    if (!canReviseRepositoryDocument(doc.status, canCreateDocument)) return alert("Current released documents require DCI initiation and ownership permissions to revise.");
    window.location.href = `/documents/changes?source_document_id=${encodeURIComponent(doc.id)}`;
  };

  if (loading) return <main style={pageStyle}>Loading Document Control...</main>;
  if (!documentPermission(documentAccess, "document.view")) return <main style={pageStyle}>Document view permission is required.</main>;

  return (
    <main style={pageStyle}>
      <header style={headerStyle}>
        <div>
          <div style={eyebrowStyle}>DOCUMENT CONTROL</div>
          <h1 style={{ margin: "6px 0" }}>Controlled Documents</h1>
          <p style={subtleText}>
            Find current controlled documents or review documents in workflow and historical revisions.
          </p>
        </div>
      </header>

      <section style={workflowNavigationStyle}>
        <div style={snapshotHeaderStyle}>

          <div style={buttonRowStyle}>
            <a href="/dashboard/workflow" style={primaryLinkStyle}>
              Open Full Workflow Dashboard
            </a>

            <a href="/documents/changes" style={primaryLinkStyle}>
              Document Change Initiations (DCI)
            </a>

            <a href="/documents/dashboard" style={secondaryButtonStyle}>
              Document Intelligence Dashboard
            </a>
          </div>
        </div>
      </section>

      <section id="document-register" style={cardStyle}>
        <div style={sectionHeaderStyle}>
          <div>
            <h2 style={{ margin: 0 }}>Document Repository</h2>
            <p style={subtleText}>Select a document view and open its designated copy.</p>
          </div>
          {canCreateDocument && <button onClick={() => { window.location.href = "/documents/changes?intent=new"; }} style={primaryButtonStyle}>
            Create New Document
          </button>}
        </div>

        <div style={quickFilterRowStyle} aria-label="Repository views">
          {([
            ["released", `Current Released (${registerSummary.released})`],
            ["in_workflow", `In Workflow (${registerSummary.inWorkflow})`],
            ["historical", `Historical (${registerSummary.historical})`],
            ["all", `All Revisions (${registerSummary.total})`],
          ] as [QuickFilter, string][]).map(([view, label]) => (
            <button key={view} type="button" aria-pressed={quickFilter === view} onClick={() => selectView(view)} style={quickFilter === view ? activeFilterButtonStyle : filterButtonStyle}>{label}</button>
          ))}
        </div>

        <div style={quickFilterRowStyle}>
          {([
            ["my_documents", "My Documents"],
            ["awaiting_my_review", "Awaiting My Review"],
            ["rejected", "Rejected"],
            ["my_rejected_documents", "My Rejected Documents"],
          ] as [QuickFilter, string][]).map(([view, label]) => (
            <button key={view} type="button" aria-pressed={quickFilter === view} onClick={() => selectView(view)} style={quickFilter === view ? activeFilterButtonStyle : filterButtonStyle}>{label}</button>
          ))}
        </div>

        <div style={{ marginBottom: 14 }}>
          <label style={{ display: "inline-flex", gap: 8, alignItems: "center", fontWeight: 700 }}>
            <input type="checkbox" checked={showActions} onChange={e => setShowActions(e.target.checked)} />
            Show Actions
          </label>
        </div>
        {quickFilter === "released" && <p style={smallTextStyle}>Select a document number to open its controlled PDF. Check the effective date before use.</p>}
        {quickFilter === "historical" && <p style={{ color: "#991b1b", fontWeight: 600 }}>Historical revisions are not current documents for use.</p>}

        <div style={filterRowStyle}>
          <label>Search<input placeholder="Number, title, revision..." value={search} onChange={(e) => setSearch(e.target.value)} style={inputStyle} /></label>
          <label>Document Type<select value={filterType} onChange={(e) => setFilterType(e.target.value)} style={inputStyle}>
            <option value="">All types</option>
            {documentTypes.map(type => <option key={type} value={type}>{type}</option>)}
          </select></label>
          <label>Department<select value={filterDepartment} onChange={(e) => setFilterDepartment(e.target.value)} style={inputStyle}>
            <option value="">All departments</option>
            {departments.map(department => <option key={department} value={department}>{department}</option>)}
          </select></label>
          <label>Status<select value={filterStatus} onChange={(e) => setFilterStatus(e.target.value)} style={inputStyle}>
            <option value="all">All statuses</option>
            {statuses.map(status => <option key={status} value={status}>{getStatusLabel(status)}</option>)}
          </select></label>
          <label>Sort by<select value={sortBy} onChange={(e) => setSortBy(e.target.value as SortOption)} style={inputStyle}>
            <option value="document_number">Document Number</option>
            <option value="newest">Newest First</option>
            <option value="title">Title</option>
            <option value="status">Status</option>
            <option value="effective_date">Effective Date</option>
          </select></label>
        </div>

        <div style={{ ...resultSummaryStyle, display: "flex", justifyContent: "space-between", alignItems: "center", gap: 12 }}>
          <span>Showing <strong>{filteredDocuments.length}</strong> of <strong>{viewDocuments.length}</strong> revisions in this view</span>
          <button type="button" onClick={clearFilters} style={filterButtonStyle}>Clear filters</button>
        </div>
        {fileError && <p role="alert" style={{ color: "#b91c1c" }}>{fileError}</p>}

        <div style={{ overflowX: "auto" }}>
          <table style={tableStyle}>
            <thead>
              <tr>
                <th style={thStyle}>Document Number</th>
                <th style={thStyle}>Document Title</th>
                <th style={thStyle}>Revision</th>
                <th style={thStyle}>Type</th>
                <th style={thStyle}>Department</th>
                <th style={thStyle}>Status</th>
                <th style={thStyle}>Effective Date</th>
                {showActions && <th style={thStyle}>Actions</th>}
              </tr>
            </thead>
            <tbody>
              {filteredDocuments.length === 0 ? (
                <tr>
                  <td colSpan={showActions ? 8 : 7} style={tdStyle}>No documents match the current filter.</td>
                </tr>
              ) : (
                filteredDocuments.map((doc) => {
                  const target = repositoryFile(doc);
                  const master = repositoryMasterFile(doc, canCreateDocument);
                  const group = repositoryGroup(doc.status);
                  return (<tr key={doc.id}>
                    <td style={tdStyle}>
                      {group === "in_workflow" ? (
                        <a href={`/documents/${doc.id}`} style={{ ...smallLinkStyle, textDecoration: "underline" }}>{doc.document_number}</a>
                      ) : target ? (
                        <button type="button" title={target.label} aria-label={`${target.label}: ${doc.document_number} revision ${doc.revision}`} disabled={opening !== null} onClick={() => void openFile(doc)} style={{ ...smallLinkStyle, background: "transparent", border: "none", padding: 0, font: "inherit", fontWeight: 700, textDecoration: "underline", cursor: "pointer", textAlign: "left" }}>{opening === `${doc.id}:primary` ? "Opening..." : doc.document_number}</button>
                      ) : <><strong>{doc.document_number}</strong><div style={smallTextStyle}>{missingRepositoryFileLabel(doc.status)}</div></>}
                    </td>
                    <td style={tdStyle}>{doc.title}</td>
                    <td style={tdStyle}>{doc.revision}</td>
                    <td style={tdStyle}>{doc.document_type || "—"}</td>
                    <td style={tdStyle}>{doc.department || "—"}</td>
                    <td style={tdStyle}>
                      <StatusBadge status={doc.status} />
                      {group === "historical" && <div style={smallTextStyle}>Not current</div>}
                    </td>
                    <td style={tdStyle}>{formatDate(doc.effective_date)}{group === "released" && doc.effective_date && doc.effective_date.slice(0, 10) > new Date().toLocaleDateString("en-CA") && <div style={{ ...smallTextStyle, color: "#92400e" }}>Not yet effective</div>}</td>
                    {showActions && <td style={tdStyle}>
                      <div style={actionButtonGroupStyle}>
                        {target ? (
                          <button type="button" disabled={opening !== null} onClick={() => void openFile(doc)} style={group === "released" ? primaryButtonStyle : { ...smallLinkButtonStyle, border: "none", cursor: "pointer" }}>
                            {opening === `${doc.id}:primary` ? "Opening..." : target.label}
                          </button>
                        ) : <span style={disabledActionStyle}>{missingRepositoryFileLabel(doc.status)}</span>}
                        {master && <button type="button" disabled={opening !== null} onClick={() => void openFile(doc, true)} style={{ ...smallLinkButtonStyle, border: "none", cursor: "pointer" }}>{opening === `${doc.id}:master` ? "Opening..." : master.label}</button>}
                        {group !== "historical" && <a href={`/documents/${doc.id}`} style={smallLinkStyle}>{group === "released" ? "Document Record" : "Workflow"}</a>}
                        {canReviseRepositoryDocument(doc.status, canCreateDocument) && <button onClick={() => reviseDocument(doc)} style={secondaryButtonStyle}>Revise</button>}
                      </div>
                    </td>}
                  </tr>);
                })
              )}
            </tbody>
          </table>
        </div>
      </section>

      {myOpenReviewAssignments.length > 0 ? (
        <section style={cardStyle}>
          <div style={sectionHeaderStyle}>
            <div>
              <h2 style={{ margin: 0 }}>Awaiting My Review</h2>
              <p style={subtleText}>Documents assigned to you for collaboration, formal review, or approval.</p>
            </div>
            <button onClick={() => selectView("awaiting_my_review", true)} style={secondaryButtonStyle}>
              Show in Register
            </button>
          </div>

          <div style={{ overflowX: "auto" }}>
            <table style={tableStyle}>
              <thead>
                <tr>
                  <th style={thStyle}>Document</th>
                  <th style={thStyle}>Review Type</th>
                  <th style={thStyle}>Role</th>
                  <th style={thStyle}>Due Date</th>
                  <th style={thStyle}>Action</th>
                </tr>
              </thead>
              <tbody>
                {myOpenReviewAssignments.map((reviewer) => {
                  const relatedDoc = documentMap.get(reviewer.document_id);
                  return (
                    <tr key={reviewer.id}>
                      <td style={tdStyle}>
                        <strong>{relatedDoc ? relatedDoc.document_number : reviewer.document_id}</strong>
                        <div>{relatedDoc ? `Rev ${relatedDoc.revision} — ${relatedDoc.title}` : "Document details unavailable"}</div>
                      </td>
                      <td style={tdStyle}>{reviewer.reviewer_type}</td>
                      <td style={tdStyle}>{reviewer.reviewer_role || "Reviewer"}</td>
                      <td style={isOverdue(reviewer.due_date || null) ? overdueCellStyle : tdStyle}>{formatDate(reviewer.due_date)}</td>
                      <td style={tdStyle}>
                        <a href={`/documents/${reviewer.document_id}`} style={primaryLinkStyle}>Open Review</a>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        </section>
      ) : null}

      {myRejectedDocuments.length > 0 ? (
        <section style={cardStyle}>
          <div style={sectionHeaderStyle}>
            <div>
              <h2 style={{ margin: 0 }}>My Rejected Documents</h2>
              <p style={subtleText}>Documents returned to you for update and resubmission.</p>
            </div>
            <button onClick={() => selectView("my_rejected_documents", true)} style={secondaryButtonStyle}>
              Show in Register
            </button>
          </div>

          <div style={{ overflowX: "auto" }}>
            <table style={tableStyle}>
              <thead>
                <tr>
                  <th style={thStyle}>Document</th>
                  <th style={thStyle}>Owner</th>
                  <th style={thStyle}>Status</th>
                  <th style={thStyle}>Action</th>
                </tr>
              </thead>
              <tbody>
                {myRejectedDocuments.map((doc) => (
                  <tr key={doc.id}>
                    <td style={tdStyle}>
                      <strong>{doc.document_number}</strong>
                      <div>Rev {doc.revision} — {doc.title}</div>
                    </td>
                    <td style={tdStyle}>{doc.owner_email || "N/A"}</td>
                    <td style={tdStyle}><StatusBadge status={doc.status} /></td>
                    <td style={tdStyle}>
                      <a href={`/documents/${doc.id}`} style={primaryLinkStyle}>
                        Address & Resubmit
                      </a>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </section>
      ) : null}

      {canCreateDocument && <section style={cardStyle}>
        <div style={sectionHeaderStyle}>
          <div>
            <h2 style={{ margin: 0 }}>Create / Revise Document</h2>
            <p style={subtleText}>Create a new controlled document package. Existing documents can be revised from the register above.</p>
          </div>
          <button
            onClick={() => { window.location.href = "/documents/changes?intent=new"; }}
            style={showCreateForm ? secondaryButtonStyle : primaryButtonStyle}
          >
            Create New Document via DCI
          </button>
        </div>

        {showCreateForm ? (
          <>
            <div style={gridStyle}>
              <Field label="Document Type">
                <select
                  value={newDoc.document_type}
                  onChange={(e) => {
                    setManualDocumentNumber(false);
                    setNewDoc({
                      ...newDoc,
                      document_type: e.target.value,
                      document_number: "",
                    });
                  }}
                  style={inputStyle}
                >
                  {DOCUMENT_TYPES.map((type) => <option key={type} value={type}>{type}</option>)}
                </select>
              </Field>

              <Field label="Document Number">
                <div style={inlineFieldRowStyle}>
                  <input
                    value={newDoc.document_number}
                    onChange={(e) => {
                      setManualDocumentNumber(true);
                      setNewDoc({
                        ...newDoc,
                        document_number: e.target.value,
                      });
                    }}
                    placeholder="Auto-generated"
                    style={inputStyle}
                  />

                  <button
                    type="button"
                    onClick={() => {
                      setManualDocumentNumber(false);
                      generateDocumentNumber(newDoc.document_type, true);
                    }}
                    disabled={autoGeneratingNumber}
                    style={autoGeneratingNumber ? disabledButtonStyle : secondaryButtonStyle}
                  >
                    {autoGeneratingNumber ? "Generating..." : "Regenerate"}
                  </button>
                </div>

                <div style={smallTextStyle}>
                  {manualDocumentNumber
                    ? "Manual override enabled."
                    : "Auto-generated sequentially by document type."}
                </div>
              </Field>

              <Field label="Title"><input value={newDoc.title} onChange={(e) => setNewDoc({ ...newDoc, title: e.target.value })} style={inputStyle} /></Field>
              <Field label="Revision"><input value={newDoc.revision} onChange={(e) => setNewDoc({ ...newDoc, revision: e.target.value })} style={inputStyle} /></Field>
              <Field label="Department"><input value={newDoc.department} onChange={(e) => setNewDoc({ ...newDoc, department: e.target.value })} style={inputStyle} /></Field>
              <Field label="Process Area"><input value={newDoc.process_area} onChange={(e) => setNewDoc({ ...newDoc, process_area: e.target.value })} style={inputStyle} /></Field>
              <Field label="Owner Email"><input type="email" value={newDoc.owner_email} onChange={(e) => setNewDoc({ ...newDoc, owner_email: e.target.value })} style={inputStyle} /></Field>
            </div>

            <Field label="Change Description"><textarea value={newDoc.change_description} onChange={(e) => setNewDoc({ ...newDoc, change_description: e.target.value })} rows={3} style={textareaStyle} /></Field>

            <Field label="Change Rationale / Justification"><textarea value={newDoc.change_rationale} onChange={(e) => setNewDoc({ ...newDoc, change_rationale: e.target.value })} rows={3} style={textareaStyle} /></Field>

            <Field label="Document File"><input type="file" onChange={(e) => setSelectedFile(e.target.files?.[0] || null)} style={inputStyle} /></Field>

            <div style={buttonRowStyle}>
              <button onClick={createDocument} disabled={uploading} style={uploading ? disabledButtonStyle : primaryButtonStyle}>{uploading ? "Uploading..." : "Create Document"}</button>
              <button onClick={resetCreateForm} disabled={uploading} style={secondaryButtonStyle}>Reset Form</button>
            </div>
          </>
        ) : (
          <p style={subtleText}>The creation form is collapsed to keep the document register visible. Use “Create New Document” when you need to start a new controlled document.</p>
        )}
      </section>}
    </main>
  );
}

function Field({ label, children }: { label: string; children: React.ReactNode }) { return <div style={{ marginBottom: "12px" }}><label style={labelStyle}>{label}</label><div style={{ marginTop: "5px" }}>{children}</div></div>; }
function KpiCard({ title, value, color }: { title: string; value: number | string; color: string }) { return <div style={{ ...kpiCardStyle, borderLeft: `8px solid ${color}` }}><div style={kpiTitleStyle}>{title}</div><div style={{ fontSize: "30px", fontWeight: 800, color }}>{value}</div></div>; }
function SummaryPill({ label, value, color }: { label: string; value: number | string; color: string }) { return <div style={{ ...summaryPillStyle, borderColor: color }}><span style={smallTextStyle}>{label}</span><strong style={{ color }}>{value}</strong></div>; }
function getStatusLabel(status: string) {
  const labels: Record<string, string> = {
    draft: "Draft",
    collaboration: "Collaboration",
    formal_review: "Formal Review",
    approved: "Approved",
    release: "Released",
    effective: "Effective",
    withdrawn: "Withdrawn",
    rejected: "Rejected",
    obsolete: "Obsolete",
    superseded: "Superseded",
  };

  return labels[status] || status;
}

function StatusBadge({ status }: { status: string }) {
  const color =
    status === "release" || status === "effective"
      ? "#15803d"
      : status === "approved"
      ? "#2563eb"
      : status === "formal_review"
      ? "#d97706"
      : status === "collaboration"
      ? "#7c3aed"
      : status === "rejected"
      ? "#dc2626"
      : repositoryGroup(status) === "historical"
      ? "#991b1b"
      : "#6b7280";

  return (
    <span
      style={{
        background: color,
        color: "white",
        borderRadius: "999px",
        padding: "3px 8px",
        fontSize: "12px",
        fontWeight: 700,
      }}
    >
      {getStatusLabel(status)}
    </span>
  );
}
function formatDate(value: string | null | undefined) {
  if (!value) return "N/A";
  const text = String(value);
  if (/^\d{4}-\d{2}-\d{2}/.test(text)) return text.slice(0, 10);
  try {
    return new Date(value).toLocaleDateString();
  } catch {
    return value;
  }
}

const pageStyle: React.CSSProperties = { padding: "24px", background: "#f8fafc", minHeight: "100vh", fontFamily: "Arial, sans-serif" };
const headerStyle: React.CSSProperties = { display: "flex", justifyContent: "space-between", gap: "16px", alignItems: "flex-start", flexWrap: "wrap", marginBottom: "20px" };
const eyebrowStyle: React.CSSProperties = { fontSize: "12px", letterSpacing: "0.08em", color: "#6b7280", fontWeight: 800 };
const subtleText: React.CSSProperties = { color: "#6b7280" };
const cardStyle: React.CSSProperties = { background: "white", border: "1px solid #d1d5db", borderRadius: "16px", padding: "20px", marginBottom: "20px" };
const workflowSnapshotStyle: React.CSSProperties = { background: "white", border: "1px solid #d1d5db", borderRadius: "16px", padding: "20px", marginBottom: "20px" };
const workflowNavigationStyle: React.CSSProperties = workflowSnapshotStyle;
const snapshotHeaderStyle: React.CSSProperties = { display: "flex", justifyContent: "space-between", gap: "14px", alignItems: "flex-start", flexWrap: "wrap", marginBottom: "16px" };
const sectionHeaderStyle: React.CSSProperties = { display: "flex", justifyContent: "space-between", gap: "14px", alignItems: "flex-start", flexWrap: "wrap", marginBottom: "16px" };
const gridStyle: React.CSSProperties = { display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(240px, 1fr))", gap: "14px" };
const kpiGridStyle: React.CSSProperties = { display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(180px, 1fr))", gap: "14px", marginBottom: "20px" };
const kpiCardStyle: React.CSSProperties = { background: "white", border: "1px solid #d1d5db", borderRadius: "14px", padding: "16px" };
const kpiTitleStyle: React.CSSProperties = { color: "#6b7280", marginBottom: "8px" };
const labelStyle: React.CSSProperties = { fontWeight: 700 };
const inputStyle: React.CSSProperties = { boxSizing: "border-box", width: "100%", padding: "9px", borderRadius: "8px", border: "1px solid #d1d5db" };
const textareaStyle: React.CSSProperties = { width: "100%", padding: "9px", borderRadius: "8px", border: "1px solid #d1d5db", marginTop: "6px" };
const primaryButtonStyle: React.CSSProperties = { background: "#2563eb", color: "white", border: "none", padding: "10px 14px", borderRadius: "8px", fontWeight: 700, cursor: "pointer", textDecoration: "none", display: "inline-block" };
const disabledButtonStyle: React.CSSProperties = { background: "#9ca3af", color: "white", border: "none", padding: "10px 14px", borderRadius: "8px", fontWeight: 700, cursor: "not-allowed" };
const secondaryButtonStyle: React.CSSProperties = { background: "#111827", color: "white", border: "none", padding: "10px 14px", borderRadius: "8px", fontWeight: 700, cursor: "pointer", textDecoration: "none", display: "inline-block" };
const primaryLinkStyle: React.CSSProperties = { background: "#2563eb", color: "white", padding: "8px 12px", borderRadius: "8px", textDecoration: "none", fontWeight: 700, display: "inline-block" };
const smallLinkStyle: React.CSSProperties = { color: "#2563eb", fontWeight: 700, textDecoration: "none" };
const smallLinkButtonStyle: React.CSSProperties = { background: "#eef2ff", color: "#1d4ed8", padding: "8px 12px", borderRadius: "8px", textDecoration: "none", fontWeight: 700, display: "inline-block" };
const buttonRowStyle: React.CSSProperties = { display: "flex", gap: "12px", flexWrap: "wrap", alignItems: "center", marginTop: "12px" };
const quickFilterRowStyle: React.CSSProperties = { display: "flex", gap: "8px", flexWrap: "wrap", marginBottom: "14px" };
const filterButtonStyle: React.CSSProperties = { background: "#f3f4f6", color: "#111827", border: "1px solid #d1d5db", padding: "8px 10px", borderRadius: "999px", fontWeight: 700, cursor: "pointer" };
const activeFilterButtonStyle: React.CSSProperties = { ...filterButtonStyle, background: "#2563eb", color: "white", border: "1px solid #2563eb" };
const filterRowStyle: React.CSSProperties = { display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(160px, 1fr))", gap: "12px", marginBottom: "14px" };
const resultSummaryStyle: React.CSSProperties = { color: "#4b5563", fontSize: "13px", marginBottom: "12px" };
const summaryBarStyle: React.CSSProperties = { display: "flex", gap: "10px", flexWrap: "wrap", marginBottom: "14px" };
const summaryPillStyle: React.CSSProperties = { display: "flex", gap: "8px", alignItems: "center", border: "1px solid #d1d5db", borderRadius: "999px", padding: "7px 10px", background: "#f9fafb" };
const tableStyle: React.CSSProperties = { width: "100%", borderCollapse: "collapse" };
const thStyle: React.CSSProperties = { textAlign: "left", borderBottom: "1px solid #d1d5db", padding: "10px" };
const tdStyle: React.CSSProperties = { borderBottom: "1px solid #e5e7eb", padding: "10px", verticalAlign: "top" };
const overdueCellStyle: React.CSSProperties = { ...tdStyle, color: "#dc2626", fontWeight: 700 };
const miniQueueStyle: React.CSSProperties = { background: "#f9fafb", border: "1px solid #e5e7eb", borderRadius: "12px", padding: "14px", marginTop: "4px" };
const smallTextStyle: React.CSSProperties = { fontSize: "12px", color: "#6b7280" };
const myReviewBadgeStyle: React.CSSProperties = { display: "inline-block", marginTop: "6px", background: "#fef3c7", color: "#92400e", border: "1px solid #fde68a", borderRadius: "999px", padding: "3px 8px", fontSize: "12px", fontWeight: 700 };
const inlineOverdueStyle: React.CSSProperties = { color: "#dc2626", fontWeight: 700 };
const disabledActionStyle: React.CSSProperties = { background: "#f3f4f6", color: "#6b7280", padding: "8px 12px", borderRadius: "8px", fontWeight: 700, display: "inline-block" };
const actionButtonGroupStyle: React.CSSProperties = { display: "flex", gap: "8px", flexWrap: "wrap", alignItems: "center" };
const inlineFieldRowStyle: React.CSSProperties = { display: "grid", gridTemplateColumns: "1fr auto", gap: "8px", alignItems: "center" };
const historyToggleStyle: React.CSSProperties = { display: "flex", gap: "12px", alignItems: "center", flexWrap: "wrap", marginBottom: "14px", background: "#f9fafb", border: "1px solid #e5e7eb", borderRadius: "10px", padding: "10px 12px" };
