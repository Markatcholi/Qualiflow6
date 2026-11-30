"use client";

import ModuleCoordinatorAssignment from "../../components/ModuleCoordinatorAssignment";
import { useEffect, useMemo, useState } from "react";
import { useParams } from "next/navigation";
import { supabase } from "../../../lib/supabaseClient";
import { createESignature } from "../../../lib/eSignatureEngine";

type ChangeControl = {
  id: string;
  tenant_id?: string | null;
  change_number: string | null;
  change_title: string;
  change_description: string;
  change_justification: string;
  change_type: string | null;
  change_category: string | null;
  priority: string | null;
  status: string | null;
  owner_email: string | null;
  risk_level: string | null;
  change_origin?: string | null;
  originating_record_number?: string | null;
  verification_summary?: string | null;
  verified_by?: string | null;
  verified_at?: string | null;
  closure_approved_by?: string | null;
  closure_approved_at?: string | null;
  closure_approval_comments?: string | null;
  closure_decision?: string | null;
  closure_decision_reason?: string | null;
  cancelled_at?: string | null;
  cancelled_by?: string | null;
  impact_assessment?: string | null;
  product_impact?: boolean | null;
  document_impact?: boolean | null;
  process_impact?: boolean | null;
  equipment_impact?: boolean | null;
  supplier_impact?: boolean | null;
  software_impact?: boolean | null;
  regulatory_impact?: boolean | null;
  validation_impact?: boolean | null;
  training_impact?: boolean | null;
  product_impact_summary?: string | null;
  document_impact_summary?: string | null;
  process_impact_summary?: string | null;
  equipment_impact_summary?: string | null;
  supplier_impact_summary?: string | null;
  software_impact_summary?: string | null;
  regulatory_impact_summary?: string | null;
  validation_impact_summary?: string | null;
  training_impact_summary?: string | null;
  risk_review_summary?: string | null;
  risk_acceptability?: string | null;
  residual_risk?: string | null;
  implementation_plan?: string | null;
  implementation_owner_email?: string | null;
  target_implementation_date?: string | null;
  verification_plan?: string | null;
  effectiveness_required?: boolean | null;
  effectiveness_plan?: string | null;
  approved_at?: string | null;
  approved_by?: string | null;
  closed_at?: string | null;
  closed_by?: string | null;
  created_at: string | null;
};

type ApprovalMatrixTemplate = {
  id: string;
  template_name: string;
  module_name: string;
  active: boolean | null;
};

type ChangeReviewer = {
  id: string;
  change_control_id: string;
  reviewer_type: string;
  reviewer_role: string | null;
  reviewer_email: string | null;
  required_reviewer: boolean | null;
  sequence_order: number | null;
  review_status: string | null;
  review_comments: string | null;
  reviewed_at: string | null;
  reviewed_by: string | null;
};

const CHANGE_TYPES = [
  "ECO",
  "Process",
  "Document",
  "Supplier",
  "Software",
  "Equipment",
  "Material",
  "Other",
];
const CATEGORIES = [
  "Design",
  "Manufacturing",
  "Quality System",
  "Supplier",
  "Regulatory",
  "Validation",
  "Document",
  "Other",
];
const PRIORITIES = ["Low", "Medium", "High", "Critical"];
const RISKS = ["Low", "Medium", "High", "Critical"];
const REVIEWER_TYPES = ["formal_review", "approver"];
const CHANGE_ORIGINS = [
  "N/A",
  "NCMR",
  "CAPA",
  "SCAR",
  "Supplier Change Notification",
  "Audit Finding",
  "Equipment Change",
  "Validation Activity",
  "Customer Complaint",
  "Management Review",
  "Regulatory Requirement",
  "Continuous Improvement",
  "Other",
];
const CLOSURE_DECISIONS = ["Accepted", "Rejected", "Cancelled"];
const PRODUCT_DISPOSITIONS = [
  "No Product Impact",
  "Use As Is",
  "Rework",
  "Scrap",
  "Quarantine",
  "Return to Supplier",
  "Field Action / Customer Notification",
  "Other",
];

export default function ChangeControlWorkflowPage() {
  const params = useParams();
  const changeId = String(params?.id || "");

  const [change, setChange] = useState<ChangeControl | null>(null);
  const [documents, setDocuments] = useState<any[]>([]);
  const [controlledDocuments, setControlledDocuments] = useState<any[]>([]);
  const [products, setProducts] = useState<any[]>([]);
  const [tasks, setTasks] = useState<any[]>([]);
  const [trainingAssignments, setTrainingAssignments] = useState<any[]>([]);
  const [templates, setTemplates] = useState<ApprovalMatrixTemplate[]>([]);
  const [reviewers, setReviewers] = useState<ChangeReviewer[]>([]);
  const [currentApprovalTask, setCurrentApprovalTask] = useState<any | null>(null);

  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [userEmail, setUserEmail] = useState("");
  const [userRole, setUserRole] = useState("");
  const [selectedTemplateId, setSelectedTemplateId] = useState("");
  const [approvalComments, setApprovalComments] = useState<
    Record<string, string>
  >({});
  const [rejectionComment, setRejectionComment] = useState("");
  const [verificationSummary, setVerificationSummary] = useState("");
  const [closureApprovalComments, setClosureApprovalComments] = useState("");
  const [closureForm, setClosureForm] = useState({
    closure_decision: "Accepted",
    closure_decision_reason: "",
  });

  const [initiationForm, setInitiationForm] = useState({
    change_title: "",
    change_description: "",
    change_justification: "",
    change_type: "ECO",
    change_category: "Process",
    priority: "Medium",
    owner_email: "",
    change_origin: "N/A",
    originating_record_number: "",
  });

  const [assessmentForm, setAssessmentForm] = useState({
    product_impact: false,
    document_impact: false,
    process_impact: false,
    equipment_impact: false,
    supplier_impact: false,
    software_impact: false,
    regulatory_impact: false,
    validation_impact: false,
    training_impact: false,
    impact_assessment: "",
    product_impact_summary: "",
    document_impact_summary: "",
    process_impact_summary: "",
    equipment_impact_summary: "",
    supplier_impact_summary: "",
    software_impact_summary: "",
    regulatory_impact_summary: "",
    validation_impact_summary: "",
    training_impact_summary: "",
  });

  const [riskForm, setRiskForm] = useState({
    risk_level: "Medium",
    risk_review_summary: "",
    risk_acceptability: "",
    residual_risk: "",
  });

  const [implementationForm, setImplementationForm] = useState({
    implementation_plan: "",
    verification_plan: "",
    effectiveness_required: false,
    effectiveness_plan: "",
  });

  const [newReviewer, setNewReviewer] = useState({
    reviewer_type: "approver",
    reviewer_role: "",
    reviewer_email: "",
    required_reviewer: true,
    sequence_order: "1",
  });

  const [newDoc, setNewDoc] = useState({
    document_number: "",
    document_title: "",
    current_revision: "",
    proposed_revision: "",
    change_description: "",
    training_required: false,
  });

  const [newProduct, setNewProduct] = useState({
    product_part_number: "",
    product_name: "",
    lot_or_serial_scope: "",
    impact_description: "",
  });

  const [newTask, setNewTask] = useState({
    task_title: "",
    task_description: "",
    owner_email: "",
    due_date: "",
  });

  const [productDispositionForms, setProductDispositionForms] = useState<
    Record<
      string,
      {
        product_disposition: string;
        product_disposition_rationale: string;
        product_disposition_owner_email: string;
        product_disposition_date: string;
      }
    >
  >({});

  const [taskCompletionForms, setTaskCompletionForms] = useState<
    Record<
      string,
      {
        completion_summary: string;
        completion_evidence: string;
      }
    >
  >({});

  const normalizeEmail = (value: string) => {
    const text = String(value || "")
      .trim()
      .toLowerCase();
    if (!text || !text.includes("@")) return "";
    return text;
  };

  const canApprove =
    userRole === "admin" ||
    userRole === "approver" ||
    userRole === "vp_quality" ||
    userRole === "quality";

  const canEditPlanning = Boolean(
    change &&
    (change.status === "draft" ||
      change.status === "rejected"),
  );

  const isChangeOwner = Boolean(
    change &&
      normalizeEmail(change.owner_email || "") === normalizeEmail(userEmail),
  );

  const canImplement = Boolean(
    change &&
      isChangeOwner &&
      (change.status === "approved" || change.status === "implementation"),
  );
  const canVerify = Boolean(
    change &&
      isChangeOwner &&
      (change.status === "implementation" || change.status === "verification"),
  );
  const canClosureApprove = Boolean(
    change && change.status === "closure_approval" && canApprove,
  );

  const fetchUser = async () => {
    const { data: userData } = await supabase.auth.getUser();
    const email = userData?.user?.email || "";
    setUserEmail(email);

    if (!email) return "";

    const { data } = await supabase
      .from("user_roles")
      .select("role")
      .eq("user_email", email)
      .maybeSingle();

    setUserRole(data?.role || "user");
    return email;
  };

  const fetchData = async () => {
    if (!changeId) return;
    setLoading(true);
    const authenticatedEmail = await fetchUser();

    const [
      changeRes,
      docRes,
      productRes,
      taskRes,
      controlledDocRes,
      trainingRes,
      templateRes,
      reviewerRes,
    ] = await Promise.all([
      supabase
        .from("change_controls")
        .select("*")
        .eq("id", changeId)
        .maybeSingle(),
      supabase
        .from("change_control_documents")
        .select("*")
        .eq("change_control_id", changeId)
        .order("created_at", { ascending: false }),
      supabase
        .from("change_control_products")
        .select("*")
        .eq("change_control_id", changeId)
        .order("created_at", { ascending: false }),
      supabase
        .from("change_control_tasks")
        .select("*")
        .eq("change_control_id", changeId)
        .order("created_at", { ascending: false }),
      supabase
        .from("controlled_documents")
        .select("*")
        .order("created_at", { ascending: false }),
      supabase
        .from("training_assignments")
        .select("*")
        .order("created_at", { ascending: false }),
      supabase
        .from("approval_matrix_templates")
        .select("id, template_name, module_name, active")
        .eq("module_name", "change_control")
        .eq("active", true)
        .order("template_name", { ascending: true }),
      supabase
        .from("change_control_reviewers")
        .select("*")
        .eq("change_control_id", changeId)
        .order("sequence_order", { ascending: true }),
    ]);

    if (changeRes.error) alert(changeRes.error.message);
    else setChange((changeRes.data as ChangeControl) || null);
    if (!docRes.error) setDocuments(docRes.data || []);
    if (!productRes.error) setProducts(productRes.data || []);
    if (!taskRes.error) setTasks(taskRes.data || []);
    if (!controlledDocRes.error)
      setControlledDocuments(controlledDocRes.data || []);
    if (!trainingRes.error) setTrainingAssignments(trainingRes.data || []);
    if (!templateRes.error) {
      const data = (templateRes.data as ApprovalMatrixTemplate[]) || [];
      setTemplates(data);
      if (!selectedTemplateId && data.length > 0)
        setSelectedTemplateId(data[0].id);
    }
    if (!reviewerRes.error)
      setReviewers((reviewerRes.data as ChangeReviewer[]) || []);

    if (authenticatedEmail) {
      const { data: approvalTask } = await supabase
        .from("approval_tasks")
        .select("id, assigned_to_email, status")
        .eq("entity_type", "change_control")
        .eq("entity_id", changeId)
        .eq("assigned_to_email", authenticatedEmail.trim().toLowerCase())
        .eq("status", "pending")
        .maybeSingle();
      setCurrentApprovalTask(approvalTask || null);
    } else {
      setCurrentApprovalTask(null);
    }

    setLoading(false);
  };

  useEffect(() => {
    fetchData();
  }, [changeId]);

  useEffect(() => {
    if (!change) return;

    setInitiationForm({
      change_title: change.change_title || "",
      change_description: change.change_description || "",
      change_justification: change.change_justification || "",
      change_type: change.change_type || "ECO",
      change_category: change.change_category || "Process",
      priority: change.priority || "Medium",
      owner_email: change.owner_email || "",
      change_origin: change.change_origin || "N/A",
      originating_record_number: change.originating_record_number || "",
    });

    setAssessmentForm({
      product_impact: Boolean(change.product_impact),
      document_impact: Boolean(change.document_impact),
      process_impact: Boolean(change.process_impact),
      equipment_impact: Boolean(change.equipment_impact),
      supplier_impact: Boolean(change.supplier_impact),
      software_impact: Boolean(change.software_impact),
      regulatory_impact: Boolean(change.regulatory_impact),
      validation_impact: Boolean(change.validation_impact),
      training_impact: Boolean(change.training_impact),
      impact_assessment: change.impact_assessment || "",
      product_impact_summary: change.product_impact_summary || "",
      document_impact_summary: change.document_impact_summary || "",
      process_impact_summary: change.process_impact_summary || "",
      equipment_impact_summary: change.equipment_impact_summary || "",
      supplier_impact_summary: change.supplier_impact_summary || "",
      software_impact_summary: change.software_impact_summary || "",
      regulatory_impact_summary: change.regulatory_impact_summary || "",
      validation_impact_summary: change.validation_impact_summary || "",
      training_impact_summary: change.training_impact_summary || "",
    });

    setRiskForm({
      risk_level: change.risk_level || "Medium",
      risk_review_summary: change.risk_review_summary || "",
      risk_acceptability: change.risk_acceptability || "",
      residual_risk: change.residual_risk || "",
    });

    setImplementationForm({
      implementation_plan: change.implementation_plan || "",
      verification_plan: change.verification_plan || "",
      effectiveness_required: Boolean(change.effectiveness_required),
      effectiveness_plan: change.effectiveness_plan || "",
    });
    setVerificationSummary(change.verification_summary || "");
    setClosureApprovalComments(change.closure_approval_comments || "");
    setClosureForm({
      closure_decision: change.closure_decision || "Accepted",
      closure_decision_reason: change.closure_decision_reason || "",
    });
  }, [change?.id]);

  const getImpactSummaryMissing = () => {
    const impactFields = [
      {
        flag: assessmentForm.product_impact,
        summary: assessmentForm.product_impact_summary,
        label: "Product",
      },
      {
        flag: assessmentForm.document_impact,
        summary: assessmentForm.document_impact_summary,
        label: "Document",
      },
      {
        flag: assessmentForm.process_impact,
        summary: assessmentForm.process_impact_summary,
        label: "Process",
      },
      {
        flag: assessmentForm.equipment_impact,
        summary: assessmentForm.equipment_impact_summary,
        label: "Equipment",
      },
      {
        flag: assessmentForm.supplier_impact,
        summary: assessmentForm.supplier_impact_summary,
        label: "Supplier",
      },
      {
        flag: assessmentForm.software_impact,
        summary: assessmentForm.software_impact_summary,
        label: "Software",
      },
      {
        flag: assessmentForm.regulatory_impact,
        summary: assessmentForm.regulatory_impact_summary,
        label: "Regulatory",
      },
      {
        flag: assessmentForm.validation_impact,
        summary: assessmentForm.validation_impact_summary,
        label: "Validation",
      },
      {
        flag: assessmentForm.training_impact,
        summary: assessmentForm.training_impact_summary,
        label: "Training",
      },
    ];

    return impactFields
      .filter((item) => item.flag && !String(item.summary || "").trim())
      .map((item) => item.label);
  };

  const getNextRevisionValue = (revision: string | null | undefined) => {
    const value = String(revision || "").trim();

    if (/^\d+$/.test(value)) {
      return String(Number(value) + 1).padStart(value.length, "0");
    }

    if (/^[A-Z]$/i.test(value)) {
      const code = value.toUpperCase().charCodeAt(0);
      if (code >= 65 && code < 90) return String.fromCharCode(code + 1);
      return `${value}-1`;
    }

    const numericSuffix = value.match(/^(.*?)(\d+)$/);
    if (numericSuffix) {
      const prefix = numericSuffix[1];
      const numberText = numericSuffix[2];
      return `${prefix}${String(Number(numberText) + 1).padStart(numberText.length, "0")}`;
    }

    return value ? `${value}-1` : "01";
  };

  const activeDocuments = documents.filter((doc) => !doc.cancelled);

  const linkedControlledDocuments = activeDocuments
    .map((doc) =>
      controlledDocuments.find((cd) => cd.id === doc.controlled_document_id),
    )
    .filter(Boolean);

  const activeTasks = tasks.filter(
    (task) => !task.cancelled && task.status !== "cancelled",
  );

  const implementationComplete =
    tasks.length === 0
      ? false
      : activeTasks.every((task) => task.status === "complete");

  const documentsReleased =
    activeDocuments.length === 0
      ? true
      : activeDocuments.every((doc) => {
          const linkedDoc = controlledDocuments.find(
            (cd) => cd.id === doc.controlled_document_id,
          );
          return Boolean(
            linkedDoc &&
            (linkedDoc.status === "release" ||
              linkedDoc.status === "superseded"),
          );
        });

  const trainingComplete =
    activeDocuments.length === 0 ||
    activeDocuments.every((doc) => {
      if (!doc.training_required) return true;
      const linkedDoc = controlledDocuments.find(
        (cd) => cd.id === doc.controlled_document_id,
      );
      if (!linkedDoc) return false;
      const docTraining = trainingAssignments.filter(
        (item) => item.document_id === linkedDoc.id,
      );
      return (
        docTraining.length > 0 &&
        docTraining.every(
          (item) =>
            item.status === "completed" ||
            item.status === "effectiveness_complete" ||
            item.status === "waived",
        )
      );
    });

  const requiredReviewersApproved = reviewers
    .filter((reviewer) => reviewer.required_reviewer)
    .every((reviewer) => reviewer.review_status === "approved");

  const hasRequiredReviewers = reviewers.some(
    (reviewer) => reviewer.required_reviewer,
  );

  const productsDispositioned =
    products.length === 0
      ? true
      : products.every(
          (product) =>
            product.product_disposition_status === "dispositioned" ||
            product.disposition_status === "dispositioned",
        );

  const closureEligible =
    implementationComplete &&
    documentsReleased &&
    trainingComplete &&
    productsDispositioned;

  const savePlanningPackage = async () => {
    if (!change) return;
    if (!canEditPlanning)
      return alert("Planning sections are locked after approval.");
    if (!initiationForm.change_title.trim())
      return alert("Change title is required.");
    if (!initiationForm.change_description.trim())
      return alert("Change description is required.");
    if (!initiationForm.change_justification.trim())
      return alert("Change justification is required.");
    if (
      initiationForm.owner_email &&
      !normalizeEmail(initiationForm.owner_email)
    )
      return alert("Owner email must be valid.");
    if (
      initiationForm.change_origin !== "N/A" &&
      !String(initiationForm.originating_record_number || "").trim()
    )
      return alert("Originating record number is required when change origin is not N/A.");
    const missingImpactSummaries = getImpactSummaryMissing();

    if (missingImpactSummaries.length > 0) {
      return alert(
        `Impact summary is required for: ${missingImpactSummaries.join(", ")}.`,
      );
    }

    if (!riskForm.risk_review_summary.trim())
      return alert("Risk review summary is required.");
    if (!riskForm.risk_acceptability.trim())
      return alert("Risk acceptability is required.");

    setBusy(true);
    const { error } = await supabase
      .from("change_controls")
      .update({
        change_title: initiationForm.change_title.trim(),
        change_description: initiationForm.change_description.trim(),
        change_justification: initiationForm.change_justification.trim(),
        change_type: initiationForm.change_type,
        change_category: initiationForm.change_category,
        priority: initiationForm.priority,
        change_origin: initiationForm.change_origin || "N/A",
        originating_record_number:
          initiationForm.change_origin === "N/A"
            ? null
            : initiationForm.originating_record_number.trim(),
        owner_email:
          normalizeEmail(initiationForm.owner_email) || userEmail || null,
        approver_email: null,
        ...assessmentForm,
        ...riskForm,
        implementation_plan: implementationForm.implementation_plan || null,
        verification_plan: implementationForm.verification_plan || null,
        effectiveness_required: implementationForm.effectiveness_required,
        effectiveness_plan: implementationForm.effectiveness_plan || null,
        updated_at: new Date().toISOString(),
      })
      .eq("id", change.id);

    if (error) alert(error.message);
    await fetchData();
    setBusy(false);
  };

  const saveImplementationPlan = async () => {
    if (!change) return;
    if (!canEditPlanning) {
      return alert(
        "Implementation planning and verification planning are locked after approval.",
      );
    }

    setBusy(true);
    const { error } = await supabase
      .from("change_controls")
      .update({
        implementation_plan: implementationForm.implementation_plan || null,
        verification_plan: implementationForm.verification_plan || null,
        effectiveness_required: implementationForm.effectiveness_required,
        effectiveness_plan: implementationForm.effectiveness_plan || null,
        updated_at: new Date().toISOString(),
      })
      .eq("id", change.id);

    if (error) alert(error.message);
    await fetchData();
    setBusy(false);
  };

  const loadApprovalTemplate = async () => {
    if (!change) return;
    if (!selectedTemplateId)
      return alert("Select an approval matrix template.");

    const { data, error } = await supabase
      .from("approval_matrix_reviewers")
      .select("*")
      .eq("template_id", selectedTemplateId)
      .eq("active", true)
      .order("sequence_order", { ascending: true });

    if (error) return alert(error.message);

    const rows = (data || []).map((reviewer: any) => ({
      change_control_id: change.id,
      reviewer_type: reviewer.reviewer_type || "approver",
      reviewer_role: reviewer.reviewer_role || null,
      reviewer_email: reviewer.reviewer_email || null,
      required_reviewer: reviewer.required_reviewer ?? true,
      sequence_order: reviewer.sequence_order || 1,
      review_status: "pending",
      assigned_by: userEmail || "unknown",
    }));

    if (rows.length === 0)
      return alert("The selected template has no active reviewer rows.");

    const insertRes = await supabase
      .from("change_control_reviewers")
      .insert(rows);
    if (insertRes.error) return alert(insertRes.error.message);

    await fetchData();
  };

  const addReviewer = async () => {
    if (!change) return;
    if (!newReviewer.reviewer_role.trim() && !newReviewer.reviewer_email.trim())
      return alert("Reviewer role or reviewer email is required.");
    const reviewerEmail = normalizeEmail(newReviewer.reviewer_email);
    if (newReviewer.reviewer_email && !reviewerEmail)
      return alert("Reviewer email must be valid.");
    const sequence = Number(newReviewer.sequence_order || 1);

    const { error } = await supabase.from("change_control_reviewers").insert({
      change_control_id: change.id,
      reviewer_type: newReviewer.reviewer_type,
      reviewer_role: newReviewer.reviewer_role || null,
      reviewer_email: reviewerEmail || null,
      required_reviewer: newReviewer.required_reviewer,
      sequence_order: sequence,
      review_status: "pending",
      assigned_by: userEmail || "unknown",
    });

    if (error) return alert(error.message);

    setNewReviewer({
      reviewer_type: "approver",
      reviewer_role: "",
      reviewer_email: "",
      required_reviewer: true,
      sequence_order: String(sequence + 1),
    });
    fetchData();
  };

  const reviewerDecision = async (
    reviewer: ChangeReviewer,
    decision: "approved" | "rejected",
  ) => {
    if (!change) return;
    const comments = approvalComments[reviewer.id] || "";
    const currentUser = normalizeEmail(userEmail);
    const assignedUser = normalizeEmail(reviewer.reviewer_email || "");

    if (!assignedUser || currentUser !== assignedUser) {
      return alert("Only the assigned reviewer can complete this review.");
    }

    if (decision === "rejected" && !comments.trim())
      return alert("Rejection comments are required.");

    setBusy(true);

    const { error } = await supabase
      .from("change_control_reviewers")
      .update({
        review_status: decision,
        review_comments: comments || null,
        reviewed_at: new Date().toISOString(),
        reviewed_by: userEmail || "unknown",
      })
      .eq("id", reviewer.id);

    if (error) {
      setBusy(false);
      return alert(error.message);
    }

    await createESignature({
      moduleName: "change_control",
      recordId: change.id,
      actionType:
        decision === "approved"
          ? "approve_change_reviewer"
          : "reject_change_reviewer",
      signedBy: userEmail || "unknown",
      signerRole: userRole || reviewer.reviewer_role || null,
      signatureMeaning:
        decision === "approved"
          ? "Approve Change Review"
          : "Reject Change Review",
      signatureReason:
        comments ||
        (decision === "approved"
          ? "Approved change control review."
          : "Rejected change control review."),
    });

    await supabase
      .from("approval_tasks")
      .update({
        status: decision,
        approver_comment: comments || null,
        signature_meaning:
          decision === "approved"
            ? "Approve Change Control review"
            : "Reject Change Control review",
        signed_by: userEmail || "unknown",
        signed_at: new Date().toISOString(),
      })
      .eq("entity_type", "change_control")
      .eq("entity_id", change.id)
      .eq("assigned_to_email", assignedUser)
      .eq("status", "pending");

    if (decision === "rejected") {
      await supabase
        .from("change_controls")
        .update({
          status: "rejected",
          approval_comments: comments || "Rejected during change review.",
          updated_at: new Date().toISOString(),
        })
        .eq("id", change.id);
    } else {
      const remainingRequired = reviewers.filter(
        (item) =>
          item.required_reviewer &&
          item.id !== reviewer.id &&
          item.review_status !== "approved",
      );

      if (remainingRequired.length === 0) {
        await supabase
          .from("change_controls")
          .update({
            status: "approved",
            approved_at: new Date().toISOString(),
            approved_by: userEmail || "unknown",
            approval_comments: "All required Change Control reviewers approved.",
            updated_at: new Date().toISOString(),
          })
          .eq("id", change.id);
      }
    }

    setApprovalComments({ ...approvalComments, [reviewer.id]: "" });
    await fetchData();
    setBusy(false);
  };

  const updateStatus = async (status: string) => {
    if (!change) return;
    const payload: any = { status, updated_at: new Date().toISOString() };

    if (status === "pending_approval") {
      if (!canEditPlanning) {
        return alert("Planning sections are locked after approval.");
      }

      if (!initiationForm.change_title.trim()) {
        return alert("Change title is required.");
      }

      if (!initiationForm.change_description.trim()) {
        return alert("Change description is required.");
      }

      if (!initiationForm.change_justification.trim()) {
        return alert("Change justification is required.");
      }

      if (
        initiationForm.owner_email &&
        !normalizeEmail(initiationForm.owner_email)
      ) {
        return alert("Owner email must be valid.");
      }

      if (
        initiationForm.change_origin !== "N/A" &&
        !String(initiationForm.originating_record_number || "").trim()
      ) {
        return alert("Originating record number is required when change origin is not N/A.");
      }

      const missingImpactSummaries = getImpactSummaryMissing();

      if (missingImpactSummaries.length > 0) {
        return alert(
          `Impact summary is required for: ${missingImpactSummaries.join(", ")}.`,
        );
      }

      if (
        !riskForm.risk_review_summary.trim() ||
        !riskForm.risk_acceptability.trim()
      ) {
        return alert(
          "Risk review summary and risk acceptability are required before submitting for approval.",
        );
      }

      if (!implementationForm.implementation_plan.trim()) {
        return alert("Implementation planning is required before submitting for approval.");
      }

      if (!implementationForm.verification_plan.trim()) {
        return alert("Verification planning is required before submitting for approval.");
      }

      if (implementationForm.effectiveness_required && !implementationForm.effectiveness_plan.trim()) {
        return alert("Effectiveness plan is required when effectiveness check is required.");
      }

      if (!hasRequiredReviewers)
        return alert(
          "Load an approval matrix or add at least one required reviewer before submitting for approval.",
        );

      payload.change_title = initiationForm.change_title.trim();
      payload.change_description = initiationForm.change_description.trim();
      payload.change_justification = initiationForm.change_justification.trim();
      payload.change_type = initiationForm.change_type;
      payload.change_category = initiationForm.change_category;
      payload.priority = initiationForm.priority;
      payload.change_origin = initiationForm.change_origin || "N/A";
      payload.originating_record_number =
        initiationForm.change_origin === "N/A"
          ? null
          : initiationForm.originating_record_number.trim();
      payload.owner_email = normalizeEmail(initiationForm.owner_email) || userEmail || null;
      payload.approver_email = null;

      Object.assign(payload, assessmentForm, riskForm);
      payload.implementation_plan = implementationForm.implementation_plan || null;
      payload.verification_plan = implementationForm.verification_plan || null;
      payload.effectiveness_required = implementationForm.effectiveness_required;
      payload.effectiveness_plan = implementationForm.effectiveness_plan || null;

      payload.submitted_at = new Date().toISOString();
      payload.submitted_by = userEmail;
    }

    if (status === "approved") {
      if (!canApprove)
        return alert("Only authorized approvers/admin/VP Quality can approve.");
      if (!requiredReviewersApproved)
        return alert(
          "All required reviewers must approve before the change can be approved.",
        );
      payload.approved_at = new Date().toISOString();
      payload.approved_by = userEmail;
      payload.approval_comments =
        "Change approved after approval matrix review.";
    }

    if (status === "implementation") {
      if (change.status !== "approved" && change.status !== "verification")
        return alert("Only approved changes or changes in verification can move to implementation.");
      payload.actual_implementation_date = new Date()
        .toISOString()
        .slice(0, 10);
    }

    if (status === "verification") {
      if (!implementationComplete)
        return alert(
          "All implementation tasks must be complete before verification.",
        );
    }

    if (status === "closure_approval") {
      if (change.status !== "verification")
        return alert("Only changes in verification can be submitted for closure approval.");
      if (!closureEligible)
        return alert(
          "Cannot submit for closure approval. Implementation tasks, linked released documents, affected product dispositions, and required training must be complete.",
        );
      if (!verificationSummary.trim())
        return alert("Verification summary is required before closure approval.");
      payload.verification_summary = verificationSummary.trim();
      payload.verified_by = userEmail || "unknown";
      payload.verified_at = new Date().toISOString();
      payload.documents_effective = documentsReleased;
      payload.training_complete = trainingComplete;
      payload.implementation_complete = implementationComplete;
      payload.closure_block_reason = null;
    }

    if (status === "closed") {
      return alert("Use the Closure Decision section to accept, reject, or cancel the change before final closure.");
    }

    const { error } = await supabase
      .from("change_controls")
      .update(payload)
      .eq("id", change.id);
    if (error) return alert(error.message);

    if (status === "pending_approval") {
      const assignedReviewers = reviewers.filter(
        (reviewer) =>
          reviewer.required_reviewer &&
          normalizeEmail(reviewer.reviewer_email || ""),
      );

      for (const reviewer of assignedReviewers) {
        const reviewerEmail = normalizeEmail(reviewer.reviewer_email || "");
        const { data: existingTask } = await supabase
          .from("approval_tasks")
          .select("id")
          .eq("entity_type", "change_control")
          .eq("entity_id", change.id)
          .eq("assigned_to_email", reviewerEmail)
          .eq("status", "pending")
          .maybeSingle();

        if (!existingTask) {
          const { error: taskError } = await supabase
            .from("approval_tasks")
            .insert({
              entity_type: "change_control",
              entity_id: change.id,
              task_type: "change_control_approval",
              required_function: reviewer.reviewer_role || "Change Control Approver",
              assigned_to_email: reviewerEmail,
              assigned_by_email: userEmail || null,
              status: "pending",
              task_title: `Change Control Approval — ${change.change_number}`,
              task_instructions:
                "Review the submitted Change Control package and approve or reject it.",
              record_number: change.change_number,
              required: true,
            });

          if (taskError) {
            alert(`Change submitted, but approval task creation failed: ${taskError.message}`);
          }
        }
      }
    }

    fetchData();
  };

  const returnToCreation = async () => {
    if (!change) return;

    const returnAllowedStatuses = [
      "pending_approval",
      "approved",
      "implementation",
      "closure_approval",
    ];

    if (!returnAllowedStatuses.includes(String(change.status || ""))) {
      return alert(
        "Only changes in pending approval, approved, implementation, or closure approval can be returned to creation.",
      );
    }

    const reason = window.prompt(
      "Enter reason for returning this change to creation / planning:",
    );

    if (!reason || !reason.trim()) {
      return alert("Return-to-creation reason is required.");
    }

    setBusy(true);

    const { error } = await supabase
      .from("change_controls")
      .update({
        status: "draft",
        approval_comments: reason.trim(),
        closure_block_reason: reason.trim(),
        approved_at: null,
        approved_by: null,
        updated_at: new Date().toISOString(),
      })
      .eq("id", change.id);

    if (error) {
      setBusy(false);
      return alert(error.message);
    }

    await supabase
      .from("change_control_reviewers")
      .update({
        review_status: "pending",
        review_comments: null,
        reviewed_at: null,
        reviewed_by: null,
      })
      .eq("change_control_id", change.id);

    await createESignature({
      moduleName: "change_control",
      recordId: change.id,
      actionType: "return_change_to_creation",
      signedBy: userEmail || "unknown",
      signerRole: userRole || null,
      signatureMeaning: "Return Change to Creation / Planning",
      signatureReason: reason.trim(),
    });

    await fetchData();
    setBusy(false);
  };

  const returnToImplementation = async () => {
    if (!change) return;
    if (change.status !== "verification" && change.status !== "closure_approval") {
      return alert("Only changes in verification or closure approval can be returned to implementation.");
    }

    const reason = window.prompt(
      "Enter reason for returning this change to implementation:",
    );

    if (!reason || !reason.trim()) {
      return alert("Return-to-implementation reason is required.");
    }

    const { error } = await supabase
      .from("change_controls")
      .update({
        status: "implementation",
        closure_block_reason: reason.trim(),
        updated_at: new Date().toISOString(),
      })
      .eq("id", change.id);

    if (error) return alert(error.message);
    fetchData();
  };


  const returnToVerification = async () => {
    if (!change) return;
    if (change.status !== "closure_approval") {
      return alert("Only changes in closure approval can be returned to verification.");
    }

    const reason = window.prompt("Enter reason for returning this change to verification:");
    if (!reason || !reason.trim()) {
      return alert("Return-to-verification reason is required.");
    }

    const { error } = await supabase
      .from("change_controls")
      .update({
        status: "verification",
        closure_approval_comments: reason.trim(),
        closure_block_reason: reason.trim(),
        updated_at: new Date().toISOString(),
      })
      .eq("id", change.id);

    if (error) return alert(error.message);

    await createESignature({
      moduleName: "change_control",
      recordId: change.id,
      actionType: "return_change_to_verification",
      signedBy: userEmail || "unknown",
      signerRole: userRole || null,
      signatureMeaning: "Return Change to Verification",
      signatureReason: reason.trim(),
    });

    fetchData();
  };

  const completeClosureDecision = async () => {
    if (!change) return;
    if (change.status !== "closure_approval") {
      return alert("Closure decision is only available during closure approval.");
    }
    if (!canApprove) {
      return alert("Only authorized approvers/admin/VP Quality can complete closure approval.");
    }

    const decision = closureForm.closure_decision || "Accepted";
    const reason = String(closureForm.closure_decision_reason || "").trim();

    if (!reason) {
      return alert("Closure decision reason / final closure rationale is required.");
    }

    if (!closureEligible) {
      return alert("Closure readiness is incomplete. Return to verification or implementation before completing closure.");
    }

    setBusy(true);

    const now = new Date().toISOString();
    const payload: any = {
      closure_decision: decision,
      closure_decision_reason: reason,
      closure_approval_comments: closureApprovalComments || reason,
      closure_approved_by: userEmail || "unknown",
      closure_approved_at: now,
      documents_effective: documentsReleased,
      training_complete: trainingComplete,
      implementation_complete: implementationComplete,
      updated_at: now,
    };

    if (decision === "Accepted") {
      payload.status = "closed";
      payload.closed_at = now;
      payload.closed_by = userEmail || "unknown";
      payload.closure_block_reason = null;
    }

    if (decision === "Rejected") {
      payload.status = "verification";
      payload.closure_block_reason = reason;
    }

    if (decision === "Cancelled") {
      payload.status = "cancelled";
      payload.cancelled_at = now;
      payload.cancelled_by = userEmail || "unknown";
      payload.closed_at = now;
      payload.closed_by = userEmail || "unknown";
      payload.closure_block_reason = reason;
    }

    const { error } = await supabase
      .from("change_controls")
      .update(payload)
      .eq("id", change.id);

    if (error) {
      setBusy(false);
      return alert(error.message);
    }

    await createESignature({
      moduleName: "change_control",
      recordId: change.id,
      actionType:
        decision === "Accepted"
          ? "accept_and_close_change"
          : decision === "Rejected"
            ? "reject_change_closure"
            : "cancel_change_closure",
      signedBy: userEmail || "unknown",
      signerRole: userRole || null,
      signatureMeaning:
        decision === "Accepted"
          ? "Accept Change Closure"
          : decision === "Rejected"
            ? "Reject Change Closure"
            : "Cancel Change",
      signatureReason: reason,
    });

    await fetchData();
    setBusy(false);
  };

  const resubmitRejectedChange = async () => {
    if (!change) return;
    if (!rejectionComment.trim()) return alert("Enter a resubmission comment.");

    await supabase
      .from("change_control_reviewers")
      .update({
        review_status: "pending",
        review_comments: null,
        reviewed_at: null,
        reviewed_by: null,
      })
      .eq("change_control_id", change.id);

    const { error } = await supabase
      .from("change_controls")
      .update({
        status: "draft",
        approval_comments: rejectionComment,
        updated_at: new Date().toISOString(),
      })
      .eq("id", change.id);

    if (error) return alert(error.message);
    setRejectionComment("");
    fetchData();
  };

  const addDocument = async () => {
    if (!change) return;
    if (!canImplement)
      return alert(
        "Affected document implementation is available after change approval.",
      );
    if (!newDoc.document_number.trim())
      return alert("Document number is required.");

    const { error } = await supabase.from("change_control_documents").insert({
      change_control_id: changeId,
      document_number: newDoc.document_number,
      document_title: newDoc.document_title,
      current_revision: newDoc.current_revision,
      proposed_revision: newDoc.proposed_revision,
      change_description: newDoc.change_description,
      training_required: newDoc.training_required,
      document_status: "planned",
    });
    if (error) return alert(error.message);
    setNewDoc({
      document_number: "",
      document_title: "",
      current_revision: "",
      proposed_revision: "",
      change_description: "",
      training_required: false,
    });
    fetchData();
  };

  const cancelPlannedDocument = async (linkedDoc: any) => {
    if (!canImplement && !canVerify) {
      return alert(
        "Planned documents can only be cancelled after change approval and before closure.",
      );
    }

    if (linkedDoc.controlled_document_id) {
      return alert(
        "A linked document workflow already exists. Do not cancel it from Change Control; manage it through Document Control.",
      );
    }

    const reason = window.prompt(
      "Enter cancellation reason for this planned document:",
    );
    if (!reason || !reason.trim()) {
      return alert("Cancellation reason is required.");
    }

    const { error } = await supabase
      .from("change_control_documents")
      .update({
        cancelled: true,
        cancelled_by: userEmail || "unknown",
        cancelled_at: new Date().toISOString(),
        cancellation_reason: reason.trim(),
        document_status: "cancelled",
      })
      .eq("id", linkedDoc.id);

    if (error) return alert(error.message);
    fetchData();
  };

  const createControlledDocumentFromChange = async (linkedDoc: any) => {
    if (!change) return;
    if (!canImplement)
      return alert(
        "Controlled document revisions can only be created after change approval.",
      );

    const documentNumber = String(linkedDoc.document_number || "").trim();
    const requestedRevision = String(linkedDoc.proposed_revision || "").trim();
    const currentRevision = String(linkedDoc.current_revision || "").trim();

    if (!documentNumber) return alert("Document number is required.");

    const matchingDocuments = controlledDocuments
      .filter(
        (doc: any) =>
          String(doc.document_number || "").trim() === documentNumber,
      )
      .sort((a: any, b: any) =>
        String(b.created_at || "").localeCompare(String(a.created_at || "")),
      );

    const releasedOrHistoricalDocuments = matchingDocuments.filter(
      (doc: any) =>
        doc.status === "release" ||
        doc.status === "effective" ||
        doc.status === "superseded",
    );

    const sourceDoc = currentRevision
      ? matchingDocuments.find(
          (doc: any) => String(doc.revision || "").trim() === currentRevision,
        ) ||
        releasedOrHistoricalDocuments[0] ||
        matchingDocuments[0] ||
        null
      : releasedOrHistoricalDocuments[0] || matchingDocuments[0] || null;

    const isExistingControlledDocument = Boolean(sourceDoc);
    const sourceRevision = String(
      sourceDoc?.revision || linkedDoc.current_revision || currentRevision || "",
    ).trim();
    const suggestedRevision = isExistingControlledDocument
      ? requestedRevision || getNextRevisionValue(sourceDoc?.revision)
      : requestedRevision || "A";

    const selectedRevision = window.prompt(
      `Confirm or edit the proposed revision for ${documentNumber}.\n\nCurrent Revision: ${sourceRevision || "N/A"}\nProposed Revision:`,
      suggestedRevision,
    );

    if (selectedRevision === null) return;

    const revisionToCreate = String(selectedRevision || "").trim();

    if (!revisionToCreate) {
      return alert(
        "Proposed revision is required before creating the controlled document revision.",
      );
    }

    if (
      sourceRevision &&
      revisionToCreate.toLowerCase() === sourceRevision.toLowerCase()
    ) {
      return alert(
        `Proposed revision ${revisionToCreate} cannot be the same as the current revision ${sourceRevision}.`,
      );
    }

    const duplicateRevision = matchingDocuments.find(
      (doc: any) =>
        String(doc.revision || "").trim().toLowerCase() ===
        revisionToCreate.toLowerCase(),
    );

    if (duplicateRevision) {
      return alert(
        `Document ${documentNumber} Rev ${revisionToCreate} already exists. Enter a different proposed revision before creating the controlled document revision.`,
      );
    }

    const masterSourceDoc =
      (sourceDoc?.file_url ? sourceDoc : null) ||
      releasedOrHistoricalDocuments.find((doc: any) => doc.file_url) ||
      matchingDocuments.find((doc: any) => doc.file_url) ||
      null;

    const insertPayload: any = {
      document_number: documentNumber,
      title: linkedDoc.document_title || sourceDoc?.title || documentNumber,
      document_type:
        sourceDoc?.document_type || masterSourceDoc?.document_type || null,
      department: sourceDoc?.department || masterSourceDoc?.department || null,
      process_area:
        sourceDoc?.process_area || masterSourceDoc?.process_area || null,
      revision: revisionToCreate,
      status: "draft",
      file_name: masterSourceDoc?.file_name || null,
      file_path: masterSourceDoc?.file_path || null,
      file_url: masterSourceDoc?.file_url || null,
      release_pdf_file_name: null,
      release_pdf_file_path: null,
      release_pdf_file_url: null,
      controlled_copy_file_name: null,
      controlled_copy_file_path: null,
      controlled_copy_file_url: null,
      controlled_copy_generated_at: null,
      controlled_copy_generated_by: null,
      originating_change_control_id: change.id,
      change_required: true,
      change_summary: linkedDoc.change_description || change.change_description,
      change_rationale: change.change_justification,
      revision_change_description:
        linkedDoc.change_description || change.change_description,
      revision_change_justification: change.change_justification,
      superseded_document_id: sourceDoc?.id || null,
      superseded_by_document_id: null,
      owner_email:
        change.owner_email ||
        sourceDoc?.owner_email ||
        masterSourceDoc?.owner_email ||
        userEmail ||
        null,
      approver_email: null,
      effective_date: null,
      approved_at: null,
      approved_by: null,
      approval_comments: null,
      submitted_for_approval_at: null,
      submitted_for_approval_by: null,
      release_comments: null,
      release_approved_by: null,
      release_approved_at: null,
      collaboration_required: sourceDoc?.collaboration_required ?? true,
      formal_review_required: sourceDoc?.formal_review_required ?? true,
      collaboration_completed: false,
      formal_review_completed: false,
      training_impact: linkedDoc.training_required
        ? "FORMAL_TRAINING"
        : "NO_TRAINING",
      training_required: linkedDoc.training_required || false,
      read_ack_required: linkedDoc.training_required || false,
      created_by: userEmail || "unknown",
    };

    const { data, error } = await supabase
      .from("controlled_documents")
      .insert(insertPayload)
      .select()
      .single();

    if (error) return alert(error.message);

    if (sourceDoc?.id) {
      await supabase
        .from("controlled_documents")
        .update({
          superseded_by_document_id: data.id,
          updated_at: new Date().toISOString(),
        })
        .eq("id", sourceDoc.id);
    }

    const linkRes = await supabase
      .from("change_control_documents")
      .update({
        controlled_document_id: data.id,
        current_revision:
          sourceDoc?.revision || linkedDoc.current_revision || null,
        proposed_revision: revisionToCreate,
        document_title:
          linkedDoc.document_title || sourceDoc?.title || documentNumber,
        document_status: "draft",
      })
      .eq("id", linkedDoc.id);

    if (linkRes.error) return alert(linkRes.error.message);

    alert(
      masterSourceDoc?.file_url
        ? `Controlled document revision ${revisionToCreate} created. The editable master/redline source was carried forward.`
        : `Controlled document revision ${revisionToCreate} created. No editable master/redline source was found to carry forward.`,
    );
    fetchData();
  };

  const addProduct = async () => {
    if (!canImplement)
      return alert("Affected products are managed after change approval.");
    if (!newProduct.product_part_number.trim())
      return alert("Product part number is required.");
    const { error } = await supabase.from("change_control_products").insert({
      change_control_id: changeId,
      ...newProduct,
      product_disposition_status: "pending_disposition",
    });
    if (error) return alert(error.message);
    setNewProduct({
      product_part_number: "",
      product_name: "",
      lot_or_serial_scope: "",
      impact_description: "",
    });
    fetchData();
  };

  const addTask = async () => {
    if (!canImplement)
      return alert("Implementation tasks are managed after change approval.");
    if (!newTask.task_title.trim()) return alert("Task title is required.");
    if (!normalizeEmail(newTask.owner_email))
      return alert("Task owner email is required.");
    const { error } = await supabase.from("change_control_tasks").insert({
      change_control_id: changeId,
      ...newTask,
      owner_email: normalizeEmail(newTask.owner_email),
      status: "open",
      created_by: userEmail || "unknown",
    });
    if (error) return alert(error.message);
    setNewTask({
      task_title: "",
      task_description: "",
      owner_email: "",
      due_date: "",
    });
    fetchData();
  };

  const saveProductDisposition = async (product: any) => {
    if (!canImplement && !canVerify) {
      return alert("Product disposition is available after change approval.");
    }

    const form = productDispositionForms[product.id] || {
      product_disposition: product.product_disposition || "",
      product_disposition_rationale:
        product.product_disposition_rationale || "",
      product_disposition_owner_email:
        product.product_disposition_owner_email || userEmail || "",
      product_disposition_date:
        product.product_disposition_date ||
        new Date().toISOString().slice(0, 10),
    };

    if (!form.product_disposition.trim()) {
      return alert("Product disposition is required.");
    }

    if (!form.product_disposition_rationale.trim()) {
      return alert("Product disposition rationale is required.");
    }

    if (
      form.product_disposition_owner_email &&
      !normalizeEmail(form.product_disposition_owner_email)
    ) {
      return alert("Disposition owner email must be valid.");
    }

    const { error } = await supabase
      .from("change_control_products")
      .update({
        product_disposition: form.product_disposition.trim(),
        product_disposition_rationale:
          form.product_disposition_rationale.trim(),
        product_disposition_owner_email:
          normalizeEmail(form.product_disposition_owner_email) ||
          userEmail ||
          null,
        product_disposition_date:
          form.product_disposition_date ||
          new Date().toISOString().slice(0, 10),
        product_disposition_status: "dispositioned",
        product_dispositioned_by: userEmail || "unknown",
        product_dispositioned_at: new Date().toISOString(),
      })
      .eq("id", product.id);

    if (error) return alert(error.message);
    fetchData();
  };

  const cancelTask = async (task: any) => {
    if (!canImplement && !canVerify) {
      return alert("Implementation tasks can only be cancelled during implementation or verification.");
    }

    if (task.status === "complete") {
      return alert("Completed tasks cannot be cancelled. Add a new corrective task if additional work is needed.");
    }

    const reason = window.prompt("Enter cancellation reason for this implementation task:");

    if (!reason || !reason.trim()) {
      return alert("Cancellation reason is required.");
    }

    const { error } = await supabase
      .from("change_control_tasks")
      .update({
        status: "cancelled",
        cancelled: true,
        cancelled_by: userEmail || "unknown",
        cancelled_at: new Date().toISOString(),
        cancellation_reason: reason.trim(),
      })
      .eq("id", task.id);

    if (error) return alert(error.message);
    fetchData();
  };

  const completeTask = async (task: any) => {
    const form = taskCompletionForms[task.id] || {
      completion_summary: task.completion_summary || "",
      completion_evidence: task.completion_evidence || "",
    };

    if (!form.completion_summary.trim()) {
      return alert(
        "Completion summary is required before completing the task.",
      );
    }

    const { error } = await supabase
      .from("change_control_tasks")
      .update({
        status: "complete",
        completion_summary: form.completion_summary.trim(),
        completion_evidence: form.completion_evidence.trim() || null,
        completed_at: new Date().toISOString(),
        completed_by: userEmail,
      })
      .eq("id", task.id);
    if (error) return alert(error.message);
    fetchData();
  };

  const impactAssessmentComplete = Boolean(
    change &&
      (change.status === "pending_approval" ||
        change.status === "approved" ||
        change.status === "implementation" ||
        change.status === "verification" ||
        change.status === "closure_approval" ||
        change.status === "closed" ||
        change.status === "cancelled")
  );

  const impactAssessmentInProgress = Boolean(
    change &&
      !impactAssessmentComplete &&
      (change.product_impact ||
        change.document_impact ||
        change.process_impact ||
        change.equipment_impact ||
        change.supplier_impact ||
        change.software_impact ||
        change.regulatory_impact ||
        change.validation_impact ||
        change.training_impact ||
        change.product_impact_summary ||
        change.document_impact_summary ||
        change.process_impact_summary ||
        change.equipment_impact_summary ||
        change.supplier_impact_summary ||
        change.software_impact_summary ||
        change.regulatory_impact_summary ||
        change.validation_impact_summary ||
        change.training_impact_summary)
  );

  const riskReviewComplete = Boolean(
    change && change.risk_review_summary && change.risk_acceptability
  );

  const implementationPlanningComplete = Boolean(
    change?.implementation_plan || implementationForm.implementation_plan
  );

  const verificationPlanningComplete = Boolean(
    change?.verification_plan || implementationForm.verification_plan
  );

  const getImplementationPlanningWorkflowStatus = () => {
    const status = change?.status || "draft";
    if (status === "cancelled") return "Cancelled";
    if (implementationPlanningComplete) return "Complete";
    if (implementationForm.implementation_plan) return "In Progress";
    return "Not Started";
  };

  const getVerificationPlanningWorkflowStatus = () => {
    const status = change?.status || "draft";
    if (status === "cancelled") return "Cancelled";
    if (verificationPlanningComplete) return "Complete";
    if (implementationForm.verification_plan) return "In Progress";
    return "Not Started";
  };

  const getApprovalWorkflowStatus = () => {
    const status = change?.status || "draft";
    if (status === "cancelled") return "Cancelled";
    if (
      status === "approved" ||
      status === "implementation" ||
      status === "verification" ||
      status === "closure_approval" ||
      status === "closed"
    ) {
      return "Complete";
    }
    if (status === "pending_approval") return "In Progress";
    if (reviewers.length > 0) return "In Progress";
    return "Not Started";
  };

  const getImplementationWorkflowStatus = () => {
    const status = change?.status || "draft";
    if (status === "cancelled") return "Cancelled";
    if (status === "closed" || status === "closure_approval" || status === "verification") {
      return "Complete";
    }
    if (status === "implementation") {
      return implementationComplete ? "Complete" : "In Progress";
    }
    return "Not Started";
  };

  const getVerificationWorkflowStatus = () => {
    const status = change?.status || "draft";
    if (status === "cancelled") return "Cancelled";
    if (status === "closed" || status === "closure_approval") return "Complete";
    if (status === "verification") return "In Progress";
    return "Not Started";
  };

  const getClosureWorkflowStatus = () => {
    const status = change?.status || "draft";
    if (status === "cancelled") return "Cancelled";
    if (status === "closed") return "Complete";
    if (status === "closure_approval") return "In Progress";
    return "Not Started";
  };

  const workflowProgressItems = [
    {
      label: "Initiation",
      status: change ? "Complete" : "Not Started",
      detail: "Change request created",
    },
    {
      label: "Impact Assessment",
      status: impactAssessmentComplete
        ? "Complete"
        : impactAssessmentInProgress
          ? "In Progress"
          : "Not Started",
      detail: impactAssessmentComplete
        ? "Impact assessment submitted"
        : impactAssessmentInProgress
          ? "Impact assessment in progress"
          : "Impact assessment not started",
    },
    {
      label: "Risk Review",
      status: riskReviewComplete
        ? "Complete"
        : change?.risk_review_summary || change?.risk_acceptability
          ? "In Progress"
          : "Not Started",
      detail: riskReviewComplete
        ? "Risk review and acceptability completed"
        : "Risk review pending",
    },
    {
      label: "Implementation Planning",
      status: getImplementationPlanningWorkflowStatus(),
      detail:
        getImplementationPlanningWorkflowStatus() === "Complete"
          ? "Implementation planning completed"
          : getImplementationPlanningWorkflowStatus() === "In Progress"
            ? "Implementation planning in progress"
            : "Implementation planning not started",
    },
    {
      label: "Verification Planning",
      status: getVerificationPlanningWorkflowStatus(),
      detail:
        getVerificationPlanningWorkflowStatus() === "Complete"
          ? "Verification planning completed"
          : getVerificationPlanningWorkflowStatus() === "In Progress"
            ? "Verification planning in progress"
            : "Verification planning not started",
    },
    {
      label: "Approval",
      status: getApprovalWorkflowStatus(),
      detail:
        getApprovalWorkflowStatus() === "Complete"
          ? "Change package approved"
          : getApprovalWorkflowStatus() === "In Progress"
            ? "Approval review in progress"
            : "Approval not started",
    },
    {
      label: "Implementation",
      status: getImplementationWorkflowStatus(),
      detail:
        getImplementationWorkflowStatus() === "Complete"
          ? "Implementation stage completed"
          : getImplementationWorkflowStatus() === "In Progress"
            ? "Implementation activities in progress"
            : "Implementation not started",
    },
    {
      label: "Verification",
      status: getVerificationWorkflowStatus(),
      detail:
        getVerificationWorkflowStatus() === "Complete"
          ? "Verification completed"
          : getVerificationWorkflowStatus() === "In Progress"
            ? "Verification review in progress"
            : "Verification not started",
    },
    {
      label: "Closure",
      status: getClosureWorkflowStatus(),
      detail:
        getClosureWorkflowStatus() === "Complete"
          ? "Change closed"
          : getClosureWorkflowStatus() === "Cancelled"
            ? "Change cancelled"
            : getClosureWorkflowStatus() === "In Progress"
              ? "Closure approval in progress"
              : "Closure not started",
    },
  ];

  if (loading) return <main style={pageStyle}>Loading Change Workflow...</main>;
  if (!change)
    return (
      <main style={pageStyle}>
        <h1>Change not found</h1>
        <a href="/change-control">Back to Change Control</a>
      </main>
    );

  return (
    <main style={pageStyle}>
      <header style={headerStyle}>
        <div>
          <div style={eyebrowStyle}>CHANGE WORKFLOW EXECUTION</div>
          <h1 style={{ margin: "6px 0" }}>
            {change.change_number || "Change"} — {change.change_title}
          </h1>
          <p style={subtleText}>{change.change_description}</p>
        </div>
        <div style={buttonRowStyle}>
          <a href="/change-control" style={secondaryLinkStyle}>
            Back to Change Control
          </a>
        </div>
      </header>

      <ModuleCoordinatorAssignment
        tenantId={change.tenant_id}
        moduleCode="change_control"
        entityType="change_control"
        recordId={change.id}
        label="Change Owner"
        assignee={change.owner_email}
        locked={["closed", "pending_approval", "closure_approval"].includes(change.status || "")}
        onRefresh={fetchData}
      />

      <section style={cardStyle}>
        <h2 style={{ marginTop: 0 }}>Change Workflow Progress</h2>
        <p style={subtleText}>Real-time completion status for the change lifecycle.</p>
        <div style={workflowProgressGridStyle}>
          {workflowProgressItems.map((item) => (
            <WorkflowProgressItem
              key={item.label}
              label={item.label}
              status={item.status}
              detail={item.detail}
            />
          ))}
        </div>
      </section>

      {change.status === "pending_approval" &&
      reviewers.some(
        (reviewer) =>
          reviewer.review_status !== "approved" &&
          reviewer.review_status !== "rejected" &&
          normalizeEmail(reviewer.reviewer_email || "") ===
            normalizeEmail(userEmail)
      ) ? null : (
        <section style={cardStyle}>
        <h2 style={{ marginTop: 0 }}>Workflow Actions</h2>
        <div style={buttonRowStyle}>
          {change.status === "draft" || change.status === "rejected" ? (
            <button
              onClick={savePlanningPackage}
              disabled={busy}
              style={primaryButtonStyle}
            >
              Save Planning Package
            </button>
          ) : null}
          {change.status === "draft" || change.status === "rejected" ? (
            <button
              onClick={() => updateStatus("pending_approval")}
              disabled={busy}
              style={primaryButtonStyle}
            >
              Submit for Approval
            </button>
          ) : null}
          {change.status === "pending_approval" ? (
            <button
              onClick={returnToCreation}
              disabled={busy}
              style={secondaryLinkStyle}
            >
              Return to Creation
            </button>
          ) : null}
          {change.status === "approved" ? (
            <button
              onClick={() => updateStatus("implementation")}
              disabled={busy}
              style={primaryButtonStyle}
            >
              Start Implementation
            </button>
          ) : null}
          {change.status === "approved" ? (
            <button
              onClick={returnToCreation}
              disabled={busy}
              style={secondaryLinkStyle}
            >
              Return to Creation
            </button>
          ) : null}
          {change.status === "implementation" ? (
            <button
              onClick={() => updateStatus("verification")}
              disabled={busy}
              style={primaryButtonStyle}
            >
              Move to Verification
            </button>
          ) : null}
          {change.status === "implementation" ? (
            <button
              onClick={returnToCreation}
              disabled={busy}
              style={secondaryLinkStyle}
            >
              Return to Creation
            </button>
          ) : null}
          {change.status === "verification" ? (
            <button
              onClick={returnToImplementation}
              disabled={busy}
              style={secondaryLinkStyle}
            >
              Return to Implementation
            </button>
          ) : null}
          {change.status === "verification" ? (
            <button
              onClick={() => updateStatus("closure_approval")}
              disabled={busy}
              style={primaryButtonStyle}
            >
              Submit for Closure Approval
            </button>
          ) : null}
          {change.status === "closure_approval" ? (
            <button
              onClick={returnToVerification}
              disabled={busy}
              style={secondaryLinkStyle}
            >
              Return to Verification
            </button>
          ) : null}
          {change.status === "closure_approval" ? (
            <button
              onClick={returnToImplementation}
              disabled={busy}
              style={secondaryLinkStyle}
            >
              Return to Implementation
            </button>
          ) : null}
          <StatusBadge status={change.status || "draft"} />
        </div>
      </section>
      )}

      <section style={cardStyle}>
        <h2 style={{ marginTop: 0 }}>1. Initiation</h2>
        {canEditPlanning ? (
          <>
            <div style={gridStyle}>
              <Field label="Change Title">
                <input
                  value={initiationForm.change_title}
                  onChange={(e) =>
                    setInitiationForm({
                      ...initiationForm,
                      change_title: e.target.value,
                    })
                  }
                  style={inputStyle}
                />
              </Field>
              <Field label="Change Type">
                <select
                  value={initiationForm.change_type}
                  onChange={(e) =>
                    setInitiationForm({
                      ...initiationForm,
                      change_type: e.target.value,
                    })
                  }
                  style={inputStyle}
                >
                  {CHANGE_TYPES.map((x) => (
                    <option key={x} value={x}>
                      {x}
                    </option>
                  ))}
                </select>
              </Field>
              <Field label="Change Category">
                <select
                  value={initiationForm.change_category}
                  onChange={(e) =>
                    setInitiationForm({
                      ...initiationForm,
                      change_category: e.target.value,
                    })
                  }
                  style={inputStyle}
                >
                  {CATEGORIES.map((x) => (
                    <option key={x} value={x}>
                      {x}
                    </option>
                  ))}
                </select>
              </Field>
              <Field label="Priority">
                <select
                  value={initiationForm.priority}
                  onChange={(e) =>
                    setInitiationForm({
                      ...initiationForm,
                      priority: e.target.value,
                    })
                  }
                  style={inputStyle}
                >
                  {PRIORITIES.map((x) => (
                    <option key={x} value={x}>
                      {x}
                    </option>
                  ))}
                </select>
              </Field>
              <Field label="Owner Email">
                <input
                  type="email"
                  value={initiationForm.owner_email}
                  onChange={(e) =>
                    setInitiationForm({
                      ...initiationForm,
                      owner_email: e.target.value,
                    })
                  }
                  style={inputStyle}
                />
              </Field>
              <Field label="Change Origin">
                <select
                  value={initiationForm.change_origin}
                  onChange={(e) =>
                    setInitiationForm({
                      ...initiationForm,
                      change_origin: e.target.value,
                      originating_record_number:
                        e.target.value === "N/A"
                          ? ""
                          : initiationForm.originating_record_number,
                    })
                  }
                  style={inputStyle}
                >
                  {CHANGE_ORIGINS.map((origin) => (
                    <option key={origin} value={origin}>
                      {origin === "N/A" ? "N/A (Not Applicable)" : origin}
                    </option>
                  ))}
                </select>
              </Field>
              {initiationForm.change_origin !== "N/A" ? (
                <Field label="Originating Record Number">
                  <input
                    value={initiationForm.originating_record_number}
                    onChange={(e) =>
                      setInitiationForm({
                        ...initiationForm,
                        originating_record_number: e.target.value,
                      })
                    }
                    placeholder="CAPA-000123, NCMR-000456, AUD-000789"
                    style={inputStyle}
                  />
                </Field>
              ) : null}
            </div>
            <Field label="Change Description">
              <textarea
                value={initiationForm.change_description}
                onChange={(e) =>
                  setInitiationForm({
                    ...initiationForm,
                    change_description: e.target.value,
                  })
                }
                rows={4}
                style={textareaStyle}
              />
            </Field>
            <Field label="Change Justification / Rationale">
              <textarea
                value={initiationForm.change_justification}
                onChange={(e) =>
                  setInitiationForm({
                    ...initiationForm,
                    change_justification: e.target.value,
                  })
                }
                rows={4}
                style={textareaStyle}
              />
            </Field>
          </>
        ) : (
          <div style={gridStyle}>
            <Detail label="Type" value={change.change_type || "N/A"} />
            <Detail label="Category" value={change.change_category || "N/A"} />
            <Detail label="Priority" value={change.priority || "N/A"} />
            <Detail label="Owner" value={change.owner_email || "N/A"} />
            <Detail label="Change Origin" value={change.change_origin || "N/A"} />
            <Detail
              label="Originating Record"
              value={
                change.change_origin && change.change_origin !== "N/A"
                  ? change.originating_record_number || "Not entered"
                  : "N/A"
              }
            />
            <Detail
              label="Description"
              value={change.change_description || "N/A"}
            />
            <Detail
              label="Justification"
              value={change.change_justification || "N/A"}
            />
          </div>
        )}
      </section>

      <section style={cardStyle}>
        <h2 style={{ marginTop: 0 }}>2. Impact Assessment</h2>
        {canEditPlanning ? (
          <>
            <div style={impactGridStyle}>
              <ImpactAssessmentEditor
                label="Product"
                checked={assessmentForm.product_impact}
                summary={assessmentForm.product_impact_summary}
                onCheckedChange={(value) =>
                  setAssessmentForm({
                    ...assessmentForm,
                    product_impact: value,
                    product_impact_summary: value
                      ? assessmentForm.product_impact_summary
                      : "",
                  })
                }
                onSummaryChange={(value) =>
                  setAssessmentForm({
                    ...assessmentForm,
                    product_impact_summary: value,
                  })
                }
              />
              <ImpactAssessmentEditor
                label="Document"
                checked={assessmentForm.document_impact}
                summary={assessmentForm.document_impact_summary}
                onCheckedChange={(value) =>
                  setAssessmentForm({
                    ...assessmentForm,
                    document_impact: value,
                    document_impact_summary: value
                      ? assessmentForm.document_impact_summary
                      : "",
                  })
                }
                onSummaryChange={(value) =>
                  setAssessmentForm({
                    ...assessmentForm,
                    document_impact_summary: value,
                  })
                }
              />
              <ImpactAssessmentEditor
                label="Process"
                checked={assessmentForm.process_impact}
                summary={assessmentForm.process_impact_summary}
                onCheckedChange={(value) =>
                  setAssessmentForm({
                    ...assessmentForm,
                    process_impact: value,
                    process_impact_summary: value
                      ? assessmentForm.process_impact_summary
                      : "",
                  })
                }
                onSummaryChange={(value) =>
                  setAssessmentForm({
                    ...assessmentForm,
                    process_impact_summary: value,
                  })
                }
              />
              <ImpactAssessmentEditor
                label="Equipment"
                checked={assessmentForm.equipment_impact}
                summary={assessmentForm.equipment_impact_summary}
                onCheckedChange={(value) =>
                  setAssessmentForm({
                    ...assessmentForm,
                    equipment_impact: value,
                    equipment_impact_summary: value
                      ? assessmentForm.equipment_impact_summary
                      : "",
                  })
                }
                onSummaryChange={(value) =>
                  setAssessmentForm({
                    ...assessmentForm,
                    equipment_impact_summary: value,
                  })
                }
              />
              <ImpactAssessmentEditor
                label="Supplier"
                checked={assessmentForm.supplier_impact}
                summary={assessmentForm.supplier_impact_summary}
                onCheckedChange={(value) =>
                  setAssessmentForm({
                    ...assessmentForm,
                    supplier_impact: value,
                    supplier_impact_summary: value
                      ? assessmentForm.supplier_impact_summary
                      : "",
                  })
                }
                onSummaryChange={(value) =>
                  setAssessmentForm({
                    ...assessmentForm,
                    supplier_impact_summary: value,
                  })
                }
              />
              <ImpactAssessmentEditor
                label="Software"
                checked={assessmentForm.software_impact}
                summary={assessmentForm.software_impact_summary}
                onCheckedChange={(value) =>
                  setAssessmentForm({
                    ...assessmentForm,
                    software_impact: value,
                    software_impact_summary: value
                      ? assessmentForm.software_impact_summary
                      : "",
                  })
                }
                onSummaryChange={(value) =>
                  setAssessmentForm({
                    ...assessmentForm,
                    software_impact_summary: value,
                  })
                }
              />
              <ImpactAssessmentEditor
                label="Regulatory"
                checked={assessmentForm.regulatory_impact}
                summary={assessmentForm.regulatory_impact_summary}
                onCheckedChange={(value) =>
                  setAssessmentForm({
                    ...assessmentForm,
                    regulatory_impact: value,
                    regulatory_impact_summary: value
                      ? assessmentForm.regulatory_impact_summary
                      : "",
                  })
                }
                onSummaryChange={(value) =>
                  setAssessmentForm({
                    ...assessmentForm,
                    regulatory_impact_summary: value,
                  })
                }
              />
              <ImpactAssessmentEditor
                label="Validation"
                checked={assessmentForm.validation_impact}
                summary={assessmentForm.validation_impact_summary}
                onCheckedChange={(value) =>
                  setAssessmentForm({
                    ...assessmentForm,
                    validation_impact: value,
                    validation_impact_summary: value
                      ? assessmentForm.validation_impact_summary
                      : "",
                  })
                }
                onSummaryChange={(value) =>
                  setAssessmentForm({
                    ...assessmentForm,
                    validation_impact_summary: value,
                  })
                }
              />
              <ImpactAssessmentEditor
                label="Training"
                checked={assessmentForm.training_impact}
                summary={assessmentForm.training_impact_summary}
                onCheckedChange={(value) =>
                  setAssessmentForm({
                    ...assessmentForm,
                    training_impact: value,
                    training_impact_summary: value
                      ? assessmentForm.training_impact_summary
                      : "",
                  })
                }
                onSummaryChange={(value) =>
                  setAssessmentForm({
                    ...assessmentForm,
                    training_impact_summary: value,
                  })
                }
              />
            </div>
          </>
        ) : (
          <>
            <div style={impactGridStyle}>
              <Impact
                label="Product"
                value={change.product_impact}
                summary={change.product_impact_summary}
              />
              <Impact
                label="Document"
                value={change.document_impact}
                summary={change.document_impact_summary}
              />
              <Impact
                label="Process"
                value={change.process_impact}
                summary={change.process_impact_summary}
              />
              <Impact
                label="Equipment"
                value={change.equipment_impact}
                summary={change.equipment_impact_summary}
              />
              <Impact
                label="Supplier"
                value={change.supplier_impact}
                summary={change.supplier_impact_summary}
              />
              <Impact
                label="Software"
                value={change.software_impact}
                summary={change.software_impact_summary}
              />
              <Impact
                label="Regulatory"
                value={change.regulatory_impact}
                summary={change.regulatory_impact_summary}
              />
              <Impact
                label="Validation"
                value={change.validation_impact}
                summary={change.validation_impact_summary}
              />
              <Impact
                label="Training"
                value={change.training_impact}
                summary={change.training_impact_summary}
              />
            </div>
          </>
        )}
      </section>

      <section style={cardStyle}>
        <h2 style={{ marginTop: 0 }}>3. Risk Review</h2>
        {canEditPlanning ? (
          <>
            <div style={gridStyle}>
              <Field label="Risk Level">
                <select
                  value={riskForm.risk_level}
                  onChange={(e) =>
                    setRiskForm({ ...riskForm, risk_level: e.target.value })
                  }
                  style={inputStyle}
                >
                  {RISKS.map((x) => (
                    <option key={x} value={x}>
                      {x}
                    </option>
                  ))}
                </select>
              </Field>
              <Field label="Risk Acceptability">
                <input
                  value={riskForm.risk_acceptability}
                  onChange={(e) =>
                    setRiskForm({
                      ...riskForm,
                      risk_acceptability: e.target.value,
                    })
                  }
                  style={inputStyle}
                />
              </Field>
              <Field label="Residual Risk">
                <input
                  value={riskForm.residual_risk}
                  onChange={(e) =>
                    setRiskForm({ ...riskForm, residual_risk: e.target.value })
                  }
                  style={inputStyle}
                />
              </Field>
            </div>
            <Field label="Risk Review Summary">
              <textarea
                value={riskForm.risk_review_summary}
                onChange={(e) =>
                  setRiskForm({
                    ...riskForm,
                    risk_review_summary: e.target.value,
                  })
                }
                rows={4}
                style={textareaStyle}
              />
            </Field>
          </>
        ) : (
          <div style={gridStyle}>
            <Detail label="Risk Level" value={change.risk_level || "N/A"} />
            <Detail
              label="Risk Acceptability"
              value={change.risk_acceptability || "N/A"}
            />
            <Detail
              label="Residual Risk"
              value={change.residual_risk || "N/A"}
            />
            <Detail
              label="Risk Review Summary"
              value={change.risk_review_summary || "N/A"}
            />
          </div>
        )}
      </section>

      <section style={cardStyle}>
        <h2 style={{ marginTop: 0 }}>4. Implementation Planning and Verification Planning</h2>
        {canEditPlanning ? (
          <>
            <Field label="Implementation Planning">
              <textarea
                value={implementationForm.implementation_plan}
                onChange={(e) =>
                  setImplementationForm({
                    ...implementationForm,
                    implementation_plan: e.target.value,
                  })
                }
                rows={4}
                style={textareaStyle}
                placeholder="Describe the implementation activities, required outputs, affected functions, and how implementation tasks will be assigned after approval."
              />
            </Field>
            <Field label="Verification Planning">
              <textarea
                value={implementationForm.verification_plan}
                onChange={(e) =>
                  setImplementationForm({
                    ...implementationForm,
                    verification_plan: e.target.value,
                  })
                }
                rows={4}
                style={textareaStyle}
                placeholder="Describe how implementation will be verified before closure approval."
              />
            </Field>
            <label>
              <input
                type="checkbox"
                checked={implementationForm.effectiveness_required}
                onChange={(e) =>
                  setImplementationForm({
                    ...implementationForm,
                    effectiveness_required: e.target.checked,
                  })
                }
              />{" "}
              Effectiveness Check Required
            </label>
            {implementationForm.effectiveness_required ? (
              <Field label="Effectiveness Plan">
                <textarea
                  value={implementationForm.effectiveness_plan}
                  onChange={(e) =>
                    setImplementationForm({
                      ...implementationForm,
                      effectiveness_plan: e.target.value,
                    })
                  }
                  rows={3}
                  style={textareaStyle}
                  placeholder="Describe the effectiveness check criteria, timing, and evidence required."
                />
              </Field>
            ) : null}
            <button
              onClick={saveImplementationPlan}
              disabled={busy}
              style={primaryButtonStyle}
            >
              Save Implementation / Verification Planning
            </button>
          </>
        ) : (
          <div style={gridStyle}>
            <Detail
              label="Implementation Planning"
              value={change.implementation_plan || "N/A"}
            />
            <Detail
              label="Verification Planning"
              value={change.verification_plan || "N/A"}
            />
            <Detail
              label="Effectiveness Required"
              value={change.effectiveness_required ? "Yes" : "No"}
            />
            <Detail
              label="Effectiveness Plan"
              value={change.effectiveness_plan || "N/A"}
            />
          </div>
        )}
      </section>

      <section style={cardStyle}>
        <h2 style={{ marginTop: 0 }}>5. Approval</h2>
        {change.status === "draft" || change.status === "rejected" ? (
          <div style={gridStyle}>
            <Field label="Approval Matrix Template">
              <select
                value={selectedTemplateId}
                onChange={(e) => setSelectedTemplateId(e.target.value)}
                style={inputStyle}
              >
                <option value="">Select template</option>
                {templates.map((template) => (
                  <option key={template.id} value={template.id}>
                    {template.template_name}
                  </option>
                ))}
              </select>
            </Field>
            <Field label="Load Template">
              <button
                onClick={loadApprovalTemplate}
                disabled={busy || !selectedTemplateId}
                style={primaryButtonStyle}
              >
                Load Template
              </button>
            </Field>
          </div>
        ) : null}

        {change.status === "pending_approval" ? (
          (() => {
            const assignedReviewer = reviewers.find(
              (reviewer) =>
                reviewer.review_status !== "approved" &&
                reviewer.review_status !== "rejected" &&
                normalizeEmail(reviewer.reviewer_email || "") ===
                  normalizeEmail(userEmail)
            );

            if (!assignedReviewer) return null;

            return (
              <div style={subCardStyle}>
                <div style={{ ...buttonRowStyle, marginBottom: 12 }}>
                  <button
                    onClick={() => reviewerDecision(assignedReviewer, "approved")}
                    style={primaryButtonStyle}
                  >
                    Approve
                  </button>
                  <button
                    onClick={() => reviewerDecision(assignedReviewer, "rejected")}
                    style={dangerButtonStyle}
                  >
                    Reject
                  </button>
                </div>
                <Field label="Rejection Comments">
                  <textarea
                    placeholder="Enter rejection comments when rejecting this change."
                    value={approvalComments[assignedReviewer.id] || ""}
                    onChange={(e) =>
                      setApprovalComments({
                        ...approvalComments,
                        [assignedReviewer.id]: e.target.value,
                      })
                    }
                    rows={4}
                    style={textareaStyle}
                  />
                </Field>
              </div>
            );
          })()
        ) : (
          <div style={subCardStyle}>
            <h3 style={{ marginTop: 0 }}>Assigned Reviewers</h3>
            {reviewers.length === 0 ? (
              <p style={subtleText}>No reviewers assigned yet.</p>
            ) : (
              <div style={{ overflowX: "auto" }}>
                <table style={tableStyle}>
                  <thead>
                    <tr>
                      <th style={thStyle}>Seq</th>
                      <th style={thStyle}>Phase</th>
                      <th style={thStyle}>Role</th>
                      <th style={thStyle}>Email</th>
                      <th style={thStyle}>Required</th>
                      <th style={thStyle}>Status</th>
                    </tr>
                  </thead>
                  <tbody>
                    {reviewers.map((reviewer) => (
                      <tr key={reviewer.id}>
                        <td style={tdStyle}>{reviewer.sequence_order || 1}</td>
                        <td style={tdStyle}>{getReviewerTypeLabel(reviewer.reviewer_type)}</td>
                        <td style={tdStyle}>{reviewer.reviewer_role || "N/A"}</td>
                        <td style={tdStyle}>{reviewer.reviewer_email || "Role-based"}</td>
                        <td style={tdStyle}>{reviewer.required_reviewer ? "Yes" : "No"}</td>
                        <td style={tdStyle}>
                          <StatusBadge status={reviewer.review_status || "pending"} />
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </div>
        )}

        {change.status === "draft" || change.status === "rejected" ? (
          <div style={subCardStyle}>
            <h3 style={{ marginTop: 0 }}>Add Reviewer</h3>
            <div style={gridStyle}>
              <Field label="Review Phase">
                <select
                  value={newReviewer.reviewer_type}
                  onChange={(e) =>
                    setNewReviewer({
                      ...newReviewer,
                      reviewer_type: e.target.value,
                    })
                  }
                  style={inputStyle}
                >
                  {REVIEWER_TYPES.map((type) => (
                    <option key={type} value={type}>
                      {getReviewerTypeLabel(type)}
                    </option>
                  ))}
                </select>
              </Field>
              <Field label="Reviewer Role">
                <input
                  value={newReviewer.reviewer_role}
                  onChange={(e) =>
                    setNewReviewer({
                      ...newReviewer,
                      reviewer_role: e.target.value,
                    })
                  }
                  style={inputStyle}
                />
              </Field>
              <Field label="Reviewer Email Optional">
                <input
                  type="email"
                  value={newReviewer.reviewer_email}
                  onChange={(e) =>
                    setNewReviewer({
                      ...newReviewer,
                      reviewer_email: e.target.value,
                    })
                  }
                  style={inputStyle}
                />
              </Field>
              <Field label="Sequence">
                <input
                  type="number"
                  min="1"
                  value={newReviewer.sequence_order}
                  onChange={(e) =>
                    setNewReviewer({
                      ...newReviewer,
                      sequence_order: e.target.value,
                    })
                  }
                  style={inputStyle}
                />
              </Field>
              <Field label="Required">
                <label>
                  <input
                    type="checkbox"
                    checked={newReviewer.required_reviewer}
                    onChange={(e) =>
                      setNewReviewer({
                        ...newReviewer,
                        required_reviewer: e.target.checked,
                      })
                    }
                  />{" "}
                  Required Reviewer
                </label>
              </Field>
            </div>
            <button
              onClick={addReviewer}
              disabled={busy}
              style={primaryButtonStyle}
            >
              Add Reviewer
            </button>
          </div>
        ) : null}

        {change.status === "rejected" ? (
          <div style={warningStyle}>
            <strong>Change Rejected / Returned</strong>
            <Field label="Resubmission Comment">
              <textarea
                value={rejectionComment}
                onChange={(e) => setRejectionComment(e.target.value)}
                rows={3}
                style={textareaStyle}
              />
            </Field>
            <button onClick={resubmitRejectedChange} style={primaryButtonStyle}>
              Return to Draft for Update
            </button>
          </div>
        ) : null}
      </section>

      {change.status === "approved" ||
      change.status === "implementation" ||
      change.status === "verification" ||
      change.status === "closure_approval" ||
      change.status === "closed" ||
      change.status === "cancelled" ? (
        <>
          <section style={cardStyle}>
            <h2 style={{ marginTop: 0 }}>Affected / New Documents</h2>
            {canImplement ? (
              <>
                <div style={gridStyle}>
                  <input
                    placeholder="Document Number"
                    value={newDoc.document_number}
                    onChange={(e) =>
                      setNewDoc({ ...newDoc, document_number: e.target.value })
                    }
                    style={inputStyle}
                  />
                  <input
                    placeholder="Document Title"
                    value={newDoc.document_title}
                    onChange={(e) =>
                      setNewDoc({ ...newDoc, document_title: e.target.value })
                    }
                    style={inputStyle}
                  />
                  <input
                    placeholder="Current Revision Optional"
                    value={newDoc.current_revision}
                    onChange={(e) =>
                      setNewDoc({ ...newDoc, current_revision: e.target.value })
                    }
                    style={inputStyle}
                  />
                  <input
                    placeholder="Proposed Revision Optional / Auto"
                    value={newDoc.proposed_revision}
                    onChange={(e) =>
                      setNewDoc({
                        ...newDoc,
                        proposed_revision: e.target.value,
                      })
                    }
                    style={inputStyle}
                  />
                </div>
                <textarea
                  placeholder="Document change description"
                  value={newDoc.change_description}
                  onChange={(e) =>
                    setNewDoc({ ...newDoc, change_description: e.target.value })
                  }
                  rows={3}
                  style={textareaStyle}
                />
                <label>
                  <input
                    type="checkbox"
                    checked={newDoc.training_required}
                    onChange={(e) =>
                      setNewDoc({
                        ...newDoc,
                        training_required: e.target.checked,
                      })
                    }
                  />{" "}
                  Training Required
                </label>
                <div style={{ marginTop: "10px" }}>
                  <button onClick={addDocument} style={primaryButtonStyle}>
                    Add Document to Change
                  </button>
                </div>
              </>
            ) : null}
            <ul>
              {documents.map((doc) => {
                const linkedDoc = controlledDocuments.find(
                  (cd) => cd.id === doc.controlled_document_id,
                );
                const isCancelled = Boolean(
                  doc.cancelled || doc.document_status === "cancelled",
                );
                return (
                  <li
                    key={doc.id}
                    style={{
                      ...listCardStyle,
                      opacity: isCancelled ? 0.75 : 1,
                    }}
                  >
                    <strong>{doc.document_number}</strong> Rev{" "}
                    {doc.current_revision || "N/A"} →{" "}
                    {doc.proposed_revision || "N/A"}
                    <div>{doc.document_title}</div>
                    <div style={smallTextStyle}>
                      Controlled Document Status:{" "}
                      {isCancelled
                        ? "Cancelled"
                        : linkedDoc?.status ||
                          doc.document_status ||
                          "Not Created"}
                    </div>
                    <div style={smallTextStyle}>
                      Training Required: {doc.training_required ? "Yes" : "No"}
                    </div>
                    {isCancelled ? (
                      <div style={warningStyle}>
                        <strong>Planned document cancelled.</strong>
                        <div>Reason: {doc.cancellation_reason || "N/A"}</div>
                        <div style={smallTextStyle}>
                          Cancelled by {doc.cancelled_by || "N/A"} on{" "}
                          {doc.cancelled_at || "N/A"}
                        </div>
                      </div>
                    ) : !doc.controlled_document_id && (canImplement || canVerify) ? (
                      <div style={buttonRowStyle}>
                        <button
                          onClick={() =>
                            createControlledDocumentFromChange(doc)
                          }
                          style={primaryButtonStyle}
                        >
                          Create Controlled Document Revision
                        </button>
                        <button
                          onClick={() => cancelPlannedDocument(doc)}
                          style={dangerButtonStyle}
                        >
                          Cancel Planned Document
                        </button>
                      </div>
                    ) : linkedDoc ? (
                      <a
                        href={`/documents/${linkedDoc.id}`}
                        style={primaryLinkStyle}
                      >
                        Open Document Workflow
                      </a>
                    ) : null}
                  </li>
                );
              })}
            </ul>
          </section>

          <section style={cardStyle}>
            <h2 style={{ marginTop: 0 }}>Affected Products</h2>
            {canImplement ? (
              <>
                <div style={gridStyle}>
                  <input
                    placeholder="Part Number"
                    value={newProduct.product_part_number}
                    onChange={(e) =>
                      setNewProduct({
                        ...newProduct,
                        product_part_number: e.target.value,
                      })
                    }
                    style={inputStyle}
                  />
                  <input
                    placeholder="Product Name"
                    value={newProduct.product_name}
                    onChange={(e) =>
                      setNewProduct({
                        ...newProduct,
                        product_name: e.target.value,
                      })
                    }
                    style={inputStyle}
                  />
                  <input
                    placeholder="Lot / Serial Scope"
                    value={newProduct.lot_or_serial_scope}
                    onChange={(e) =>
                      setNewProduct({
                        ...newProduct,
                        lot_or_serial_scope: e.target.value,
                      })
                    }
                    style={inputStyle}
                  />
                </div>
                <textarea
                  placeholder="Impact Description"
                  value={newProduct.impact_description}
                  onChange={(e) =>
                    setNewProduct({
                      ...newProduct,
                      impact_description: e.target.value,
                    })
                  }
                  rows={3}
                  style={textareaStyle}
                />
                <button onClick={addProduct} style={primaryButtonStyle}>
                  Add Product
                </button>
              </>
            ) : null}
            <ul>
              {products.map((product) => {
                const dispositionForm = productDispositionForms[product.id] || {
                  product_disposition: product.product_disposition || "",
                  product_disposition_rationale:
                    product.product_disposition_rationale || "",
                  product_disposition_owner_email:
                    product.product_disposition_owner_email || userEmail || "",
                  product_disposition_date:
                    product.product_disposition_date ||
                    new Date().toISOString().slice(0, 10),
                };
                const dispositionComplete =
                  product.product_disposition_status === "dispositioned" ||
                  product.disposition_status === "dispositioned";

                return (
                  <li key={product.id} style={listCardStyle}>
                    <strong>{product.product_part_number}</strong> —{" "}
                    {product.product_name || "N/A"}
                    <div style={smallTextStyle}>
                      Lot / Serial Scope: {product.lot_or_serial_scope || "N/A"}
                    </div>
                    <div style={smallTextStyle}>
                      Impact: {product.impact_description || "N/A"}
                    </div>
                    <div style={smallTextStyle}>
                      Disposition Status:{" "}
                      {dispositionComplete
                        ? "Dispositioned"
                        : "Pending Disposition"}
                    </div>
                    {dispositionComplete ? (
                      <div style={dispositionSummaryStyle}>
                        <strong>Disposition:</strong>{" "}
                        {product.product_disposition || "N/A"}
                        <div>
                          <strong>Rationale:</strong>{" "}
                          {product.product_disposition_rationale || "N/A"}
                        </div>
                        <div>
                          <strong>Owner:</strong>{" "}
                          {product.product_disposition_owner_email || "N/A"}
                        </div>
                        <div>
                          <strong>Date:</strong>{" "}
                          {product.product_disposition_date || "N/A"}
                        </div>
                        <div style={smallTextStyle}>
                          Dispositioned by{" "}
                          {product.product_dispositioned_by || "N/A"}
                        </div>
                      </div>
                    ) : canImplement || canVerify ? (
                      <div style={subCardStyle}>
                        <h4 style={{ marginTop: 0 }}>Product Disposition</h4>
                        <div style={gridStyle}>
                          <Field label="Disposition">
                            <select
                              value={dispositionForm.product_disposition}
                              onChange={(e) =>
                                setProductDispositionForms({
                                  ...productDispositionForms,
                                  [product.id]: {
                                    ...dispositionForm,
                                    product_disposition: e.target.value,
                                  },
                                })
                              }
                              style={inputStyle}
                            >
                              <option value="">Select disposition</option>
                              {PRODUCT_DISPOSITIONS.map((item) => (
                                <option key={item} value={item}>
                                  {item}
                                </option>
                              ))}
                            </select>
                          </Field>
                          <Field label="Disposition Owner Email">
                            <input
                              type="email"
                              value={
                                dispositionForm.product_disposition_owner_email
                              }
                              onChange={(e) =>
                                setProductDispositionForms({
                                  ...productDispositionForms,
                                  [product.id]: {
                                    ...dispositionForm,
                                    product_disposition_owner_email:
                                      e.target.value,
                                  },
                                })
                              }
                              style={inputStyle}
                            />
                          </Field>
                          <Field label="Disposition Date">
                            <input
                              type="date"
                              value={dispositionForm.product_disposition_date}
                              onChange={(e) =>
                                setProductDispositionForms({
                                  ...productDispositionForms,
                                  [product.id]: {
                                    ...dispositionForm,
                                    product_disposition_date: e.target.value,
                                  },
                                })
                              }
                              style={inputStyle}
                            />
                          </Field>
                        </div>
                        <Field label="Disposition Rationale">
                          <textarea
                            value={
                              dispositionForm.product_disposition_rationale
                            }
                            onChange={(e) =>
                              setProductDispositionForms({
                                ...productDispositionForms,
                                [product.id]: {
                                  ...dispositionForm,
                                  product_disposition_rationale: e.target.value,
                                },
                              })
                            }
                            rows={3}
                            style={textareaStyle}
                          />
                        </Field>
                        <button
                          onClick={() => saveProductDisposition(product)}
                          style={primaryButtonStyle}
                        >
                          Save Product Disposition
                        </button>
                      </div>
                    ) : null}
                  </li>
                );
              })}
            </ul>
          </section>

          <section style={cardStyle}>
            <h2 style={{ marginTop: 0 }}>Implementation Tasks</h2>
            {canImplement ? (
              <>
                <div style={gridStyle}>
                  <input
                    placeholder="Task Title"
                    value={newTask.task_title}
                    onChange={(e) =>
                      setNewTask({ ...newTask, task_title: e.target.value })
                    }
                    style={inputStyle}
                  />
                  <input
                    placeholder="Assigned To / Owner Email"
                    value={newTask.owner_email}
                    onChange={(e) =>
                      setNewTask({ ...newTask, owner_email: e.target.value })
                    }
                    style={inputStyle}
                  />
                  <input
                    type="date"
                    value={newTask.due_date}
                    onChange={(e) =>
                      setNewTask({ ...newTask, due_date: e.target.value })
                    }
                    style={inputStyle}
                  />
                </div>
                <textarea
                  placeholder="Task Description"
                  value={newTask.task_description}
                  onChange={(e) =>
                    setNewTask({ ...newTask, task_description: e.target.value })
                  }
                  rows={3}
                  style={textareaStyle}
                />
                <button onClick={addTask} style={primaryButtonStyle}>
                  Add / Assign Task
                </button>
              </>
            ) : null}
            <ul>
              {tasks.map((task) => {
                const completionForm = taskCompletionForms[task.id] || {
                  completion_summary: task.completion_summary || "",
                  completion_evidence: task.completion_evidence || "",
                };
                const taskComplete = task.status === "complete";
                const taskCancelled = Boolean(task.cancelled || task.status === "cancelled");

                return (
                  <li
                    key={task.id}
                    style={{
                      ...listCardStyle,
                      opacity: taskCancelled ? 0.75 : 1,
                    }}
                  >
                    <strong>{task.task_title}</strong> — {task.owner_email}
                    <div style={smallTextStyle}>Status: {task.status}</div>
                    <div style={smallTextStyle}>
                      Due: {task.due_date || "N/A"}
                    </div>
                    <div style={smallTextStyle}>
                      {task.task_description || "No task description provided."}
                    </div>
                    {taskCancelled ? (
                      <div style={warningStyle}>
                        <strong>Implementation task cancelled.</strong>
                        <div>Reason: {task.cancellation_reason || "N/A"}</div>
                        <div style={smallTextStyle}>
                          Cancelled by {task.cancelled_by || "N/A"} on {task.cancelled_at || "N/A"}
                        </div>
                      </div>
                    ) : taskComplete ? (
                      <div style={completionSummaryStyle}>
                        <strong>Completion Summary:</strong>{" "}
                        {task.completion_summary || "N/A"}
                        {task.completion_evidence ? (
                          <div>
                            <strong>Evidence / Reference:</strong>{" "}
                            {task.completion_evidence}
                          </div>
                        ) : null}
                        <div style={smallTextStyle}>
                          Completed by {task.completed_by || "N/A"} on{" "}
                          {task.completed_at || "N/A"}
                        </div>
                      </div>
                    ) : canImplement || canVerify ? (
                      <div style={subCardStyle}>
                        <h4 style={{ marginTop: 0 }}>
                          Complete Implementation Task
                        </h4>
                        <Field label="Completion Summary">
                          <textarea
                            value={completionForm.completion_summary}
                            onChange={(e) =>
                              setTaskCompletionForms({
                                ...taskCompletionForms,
                                [task.id]: {
                                  ...completionForm,
                                  completion_summary: e.target.value,
                                },
                              })
                            }
                            rows={3}
                            style={textareaStyle}
                            placeholder="Describe how the task was completed."
                          />
                        </Field>
                        <Field label="Evidence / Reference Optional">
                          <textarea
                            value={completionForm.completion_evidence}
                            onChange={(e) =>
                              setTaskCompletionForms({
                                ...taskCompletionForms,
                                [task.id]: {
                                  ...completionForm,
                                  completion_evidence: e.target.value,
                                },
                              })
                            }
                            rows={2}
                            style={textareaStyle}
                            placeholder="Reference validation report, training record, work order, attachment location, or other evidence."
                          />
                        </Field>
                        <div style={buttonRowStyle}>
                          <button
                            onClick={() => completeTask(task)}
                            style={primaryButtonStyle}
                          >
                            Complete Task
                          </button>
                          <button
                            onClick={() => cancelTask(task)}
                            style={dangerButtonStyle}
                          >
                            Cancel Task
                          </button>
                        </div>
                      </div>
                    ) : null}
                  </li>
                );
              })}
            </ul>
          </section>

          {change.status === "verification" ||
          change.status === "closure_approval" ||
          change.status === "closed" ||
          change.status === "cancelled" ? (
            <section style={cardStyle}>
              <h2 style={{ marginTop: 0 }}>Verification / Closure Readiness Review</h2>
              <div style={readinessGridStyle}>
                <ReadinessItem label="Implementation Tasks Complete" ready={implementationComplete} />
                <ReadinessItem label="Affected Documents Released" ready={documentsReleased} />
                <ReadinessItem label="Required Training Complete" ready={trainingComplete} />
                <ReadinessItem label="Product Dispositions Complete" ready={productsDispositioned} />
              </div>
              {change.status === "verification" ? (
                <Field label="Verification Summary">
                  <textarea
                    value={verificationSummary}
                    onChange={(e) => setVerificationSummary(e.target.value)}
                    rows={4}
                    style={textareaStyle}
                    placeholder="Summarize verification activities and confirm closure readiness evidence."
                  />
                </Field>
              ) : (
                <div style={detailTileStyle}>
                  <div style={smallTextStyle}>Verification Summary</div>
                  <strong>{change.verification_summary || "Not provided"}</strong>
                  <div style={smallTextStyle}>
                    Verified by {change.verified_by || "N/A"} on {change.verified_at || "N/A"}
                  </div>
                </div>
              )}
            </section>
          ) : null}

          {change.status === "closure_approval" ||
          change.status === "closed" ||
          change.status === "cancelled" ? (
            <section style={cardStyle}>
              <h2 style={{ marginTop: 0 }}>Closure Approval & Final Decision</h2>
              <div style={gridStyle}>
                <Detail label="Closure Readiness" value={closureEligible ? "Ready" : "Not Ready"} />
                <Detail label="Verified By" value={change.verified_by || "N/A"} />
                <Detail label="Verified At" value={change.verified_at || "N/A"} />
                <Detail label="Closure Approved By" value={change.closure_approved_by || "Pending"} />
              </div>
              {change.status === "closure_approval" ? (
                <div style={subCardStyle}>
                  <Field label="Closure Approval Comments">
                    <textarea
                      value={closureApprovalComments}
                      onChange={(e) => setClosureApprovalComments(e.target.value)}
                      rows={3}
                      style={textareaStyle}
                      placeholder="Optional closure approval comments."
                    />
                  </Field>
                  <Field label="Closure Decision">
                    <select
                      value={closureForm.closure_decision}
                      onChange={(e) =>
                        setClosureForm({
                          ...closureForm,
                          closure_decision: e.target.value,
                        })
                      }
                      style={inputStyle}
                    >
                      {CLOSURE_DECISIONS.map((decision) => (
                        <option key={decision} value={decision}>
                          {decision}
                        </option>
                      ))}
                    </select>
                  </Field>
                  <Field label="Closure Decision Reason / E-Signature Reason">
                    <textarea
                      value={closureForm.closure_decision_reason}
                      onChange={(e) =>
                        setClosureForm({
                          ...closureForm,
                          closure_decision_reason: e.target.value,
                        })
                      }
                      rows={4}
                      style={textareaStyle}
                      placeholder="Enter final closure rationale. This will be recorded with the closure e-signature."
                    />
                  </Field>
                  <button
                    onClick={completeClosureDecision}
                    disabled={busy || !canClosureApprove}
                    style={primaryButtonStyle}
                  >
                    Complete Closure Decision with E-Signature
                  </button>
                  {!canClosureApprove ? (
                    <p style={smallTextStyle}>Only an authorized approver, admin, quality role, or VP Quality can complete closure approval.</p>
                  ) : null}
                </div>
              ) : (
                <div style={detailTileStyle}>
                  <div style={smallTextStyle}>Closure Decision</div>
                  <strong>{change.closure_decision || "N/A"}</strong>
                  <div>{change.closure_decision_reason || "No closure rationale recorded."}</div>
                  <div style={smallTextStyle}>
                    Approved by {change.closure_approved_by || "N/A"} on {change.closure_approved_at || "N/A"}
                  </div>
                </div>
              )}
            </section>
          ) : null}
        </>
      ) : (
        <section style={cardStyle}>
          <h2 style={{ marginTop: 0 }}>Implementation Locked</h2>
          <p style={subtleText}>
            Affected documents, affected products, implementation tasks,
            verification, and closure are available after the change is
            approved.
          </p>
        </section>
      )}
    </main>
  );
}

function Field({
  label,
  children,
}: {
  label: string;
  children: React.ReactNode;
}) {
  return (
    <div style={{ marginBottom: "12px" }}>
      <label style={labelStyle}>{label}</label>
      <div style={{ marginTop: "5px" }}>{children}</div>
    </div>
  );
}
function Detail({ label, value }: { label: string; value: string }) {
  return (
    <div style={detailTileStyle}>
      <div style={smallTextStyle}>{label}</div>
      <strong>{value}</strong>
    </div>
  );
}
function Impact({
  label,
  value,
  summary,
}: {
  label: string;
  value: boolean | null | undefined;
  summary?: string | null;
}) {
  return (
    <div style={detailTileStyle}>
      <div style={smallTextStyle}>{label}</div>
      <strong>{value ? "Yes" : "No"}</strong>
      {value ? (
        <div style={{ marginTop: "8px", color: "#374151" }}>
          {summary || "No summary provided."}
        </div>
      ) : null}
    </div>
  );
}

function ImpactAssessmentEditor({
  label,
  checked,
  summary,
  onCheckedChange,
  onSummaryChange,
}: {
  label: string;
  checked: boolean;
  summary: string;
  onCheckedChange: (value: boolean) => void;
  onSummaryChange: (value: string) => void;
}) {
  return (
    <div style={impactEditorStyle}>
      <label style={{ fontWeight: 700 }}>{label} Impact</label>
      <div style={yesNoRowStyle}>
        <label>
          <input
            type="radio"
            checked={checked}
            onChange={() => onCheckedChange(true)}
          />{" "}
          Yes
        </label>
        <label>
          <input
            type="radio"
            checked={!checked}
            onChange={() => onCheckedChange(false)}
          />{" "}
          No
        </label>
      </div>

      {checked ? (
        <textarea
          placeholder={`${label} impact summary`}
          value={summary}
          onChange={(e) => onSummaryChange(e.target.value)}
          rows={3}
          style={textareaStyle}
        />
      ) : null}
    </div>
  );
}
function ReadinessItem({ label, ready }: { label: string; ready: boolean }) {
  return (
    <div style={{ ...readinessItemStyle, borderLeft: `6px solid ${ready ? "#15803d" : "#dc2626"}` }}>
      <strong style={{ color: ready ? "#15803d" : "#dc2626" }}>{ready ? "✓" : "!"}</strong>
      <span>{label}</span>
    </div>
  );
}


function WorkflowProgressItem({
  label,
  status,
  detail,
}: {
  label: string;
  status: string;
  detail: string;
}) {
  const config = getWorkflowProgressConfig(status);
  return (
    <div
      style={{
        ...workflowProgressItemStyle,
        borderLeft: `8px solid ${config.color}`,
      }}
    >
      <div style={{ fontSize: "24px", fontWeight: 900, color: config.color }}>
        {config.icon}
      </div>
      <div>
        <div style={{ fontWeight: 800 }}>{label}</div>
        <div style={{ color: config.color, fontWeight: 800 }}>{status}</div>
        <div style={smallTextStyle}>{detail}</div>
      </div>
    </div>
  );
}

function getWorkflowProgressConfig(status: string) {
  if (status === "Complete") return { icon: "✓", color: "#15803d" };
  if (status === "In Progress") return { icon: "⚠", color: "#d97706" };
  if (status === "Cancelled") return { icon: "⊘", color: "#991b1b" };
  if (status === "Returned" || status === "Rejected") {
    return { icon: "✖", color: "#dc2626" };
  }
  return { icon: "○", color: "#6b7280" };
}

function KpiCard({
  title,
  value,
  color,
}: {
  title: string;
  value: string;
  color: string;
}) {
  return (
    <div style={{ ...kpiCardStyle, borderLeft: `8px solid ${color}` }}>
      <div style={kpiTitleStyle}>{title}</div>
      <div style={{ fontSize: "24px", fontWeight: 800, color }}>{value}</div>
    </div>
  );
}
function getStatusLabel(status: string) {
  const labels: Record<string, string> = {
    draft: "Draft",
    pending: "Pending",
    pending_approval: "Pending Approval",
    approved: "Approved",
    implementation: "Implementation",
    verification: "Verification",
    closure_approval: "Closure Approval",
    closed: "Closed",
    cancelled: "Cancelled",
    rejected: "Rejected",
  };
  return labels[status] || status;
}
function getReviewerTypeLabel(value: string) {
  const labels: Record<string, string> = {
    formal_review: "Formal Review",
    approver: "Approval",
    collaboration: "Collaboration",
  };
  return labels[value] || value;
}
function StatusBadge({ status }: { status: string }) {
  const color =
    status === "closed"
      ? "#15803d"
      : status === "cancelled"
        ? "#991b1b"
        : status === "closure_approval"
          ? "#9333ea"
          : status === "verification"
        ? "#7c3aed"
        : status === "implementation"
          ? "#2563eb"
          : status === "approved"
            ? "#2563eb"
            : status === "pending_approval" || status === "pending"
              ? "#d97706"
              : status === "rejected"
                ? "#dc2626"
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

const readinessGridStyle: React.CSSProperties = {
  display: "grid",
  gridTemplateColumns: "repeat(auto-fit, minmax(220px, 1fr))",
  gap: "10px",
  marginTop: "14px",
};
const readinessItemStyle: React.CSSProperties = {
  display: "flex",
  gap: "10px",
  alignItems: "center",
  background: "#f9fafb",
  border: "1px solid #e5e7eb",
  borderRadius: "10px",
  padding: "10px",
};

const workflowProgressGridStyle: React.CSSProperties = {
  display: "grid",
  gridTemplateColumns: "repeat(auto-fit, minmax(220px, 1fr))",
  gap: "12px",
  marginTop: "14px",
};

const workflowProgressItemStyle: React.CSSProperties = {
  display: "flex",
  gap: "12px",
  alignItems: "flex-start",
  background: "#f9fafb",
  border: "1px solid #e5e7eb",
  borderRadius: "12px",
  padding: "14px",
};

const pageStyle: React.CSSProperties = {
  padding: "24px",
  background: "#f8fafc",
  minHeight: "100vh",
  fontFamily: "Arial, sans-serif",
};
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
const subtleText: React.CSSProperties = { color: "#6b7280" };
const cardStyle: React.CSSProperties = {
  background: "white",
  border: "1px solid #d1d5db",
  borderRadius: "16px",
  padding: "20px",
  marginBottom: "20px",
};
const subCardStyle: React.CSSProperties = {
  background: "#f9fafb",
  border: "1px solid #e5e7eb",
  borderRadius: "12px",
  padding: "14px",
  marginBottom: "14px",
};
const gridStyle: React.CSSProperties = {
  display: "grid",
  gridTemplateColumns: "repeat(auto-fit, minmax(240px, 1fr))",
  gap: "14px",
};
const checkboxGridStyle: React.CSSProperties = {
  display: "grid",
  gridTemplateColumns: "repeat(auto-fit, minmax(160px, 1fr))",
  gap: "8px",
  marginBottom: "12px",
};
const kpiGridStyle: React.CSSProperties = {
  display: "grid",
  gridTemplateColumns: "repeat(auto-fit, minmax(180px, 1fr))",
  gap: "14px",
  marginBottom: "20px",
};
const kpiCardStyle: React.CSSProperties = {
  background: "white",
  border: "1px solid #d1d5db",
  borderRadius: "14px",
  padding: "16px",
};
const kpiTitleStyle: React.CSSProperties = {
  color: "#6b7280",
  marginBottom: "8px",
};
const inputStyle: React.CSSProperties = {
  width: "100%",
  padding: "9px",
  borderRadius: "8px",
  border: "1px solid #d1d5db",
};
const textareaStyle: React.CSSProperties = {
  width: "100%",
  padding: "9px",
  borderRadius: "8px",
  border: "1px solid #d1d5db",
  marginTop: "10px",
};
const labelStyle: React.CSSProperties = { fontWeight: 700 };
const primaryButtonStyle: React.CSSProperties = {
  background: "#2563eb",
  color: "white",
  border: "none",
  padding: "10px 14px",
  borderRadius: "8px",
  fontWeight: 700,
  cursor: "pointer",
  textDecoration: "none",
  display: "inline-block",
};
const dangerButtonStyle: React.CSSProperties = {
  background: "#991b1b",
  color: "white",
  border: "none",
  padding: "10px 14px",
  borderRadius: "8px",
  fontWeight: 700,
  cursor: "pointer",
};
const primaryLinkStyle: React.CSSProperties = {
  display: "inline-block",
  background: "#2563eb",
  color: "white",
  padding: "8px 12px",
  borderRadius: "8px",
  textDecoration: "none",
  fontWeight: 700,
  marginTop: "8px",
};
const secondaryLinkStyle: React.CSSProperties = {
  display: "inline-block",
  background: "#15803d",
  color: "white",
  padding: "10px 14px",
  borderRadius: "8px",
  textDecoration: "none",
  fontWeight: 700,
};
const darkButtonStyle: React.CSSProperties = {
  background: "#111827",
  color: "white",
  padding: "10px 14px",
  borderRadius: "8px",
  textDecoration: "none",
  fontWeight: 700,
};
const buttonRowStyle: React.CSSProperties = {
  display: "flex",
  gap: "10px",
  flexWrap: "wrap",
  alignItems: "center",
};
const listCardStyle: React.CSSProperties = {
  border: "1px solid #d1d5db",
  borderRadius: "12px",
  padding: "12px",
  marginBottom: "10px",
  background: "#f9fafb",
};
const detailTileStyle: React.CSSProperties = {
  background: "#f9fafb",
  border: "1px solid #e5e7eb",
  borderRadius: "12px",
  padding: "12px",
};
const smallTextStyle: React.CSSProperties = {
  fontSize: "12px",
  color: "#6b7280",
};
const tableStyle: React.CSSProperties = {
  width: "100%",
  borderCollapse: "collapse",
};
const thStyle: React.CSSProperties = {
  textAlign: "left",
  borderBottom: "1px solid #d1d5db",
  padding: "10px",
};
const tdStyle: React.CSSProperties = {
  borderBottom: "1px solid #e5e7eb",
  padding: "10px",
  verticalAlign: "top",
};
const warningStyle: React.CSSProperties = {
  background: "#fef3c7",
  border: "1px solid #fde68a",
  borderRadius: "12px",
  padding: "12px",
  marginTop: "12px",
};
const impactGridStyle: React.CSSProperties = {
  display: "grid",
  gridTemplateColumns: "repeat(auto-fit, minmax(280px, 1fr))",
  gap: "12px",
  marginBottom: "12px",
};
const impactEditorStyle: React.CSSProperties = {
  background: "#f9fafb",
  border: "1px solid #e5e7eb",
  borderRadius: "12px",
  padding: "12px",
};
const yesNoRowStyle: React.CSSProperties = {
  display: "flex",
  gap: "16px",
  marginTop: "8px",
  marginBottom: "8px",
  alignItems: "center",
};
const dispositionSummaryStyle: React.CSSProperties = {
  background: "#ecfdf5",
  border: "1px solid #bbf7d0",
  borderRadius: "12px",
  padding: "12px",
  marginTop: "10px",
};
const completionSummaryStyle: React.CSSProperties = {
  background: "#eff6ff",
  border: "1px solid #bfdbfe",
  borderRadius: "12px",
  padding: "12px",
  marginTop: "10px",
};
