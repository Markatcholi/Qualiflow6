"use client";

import Link from "next/link";
import { useEffect, useMemo, useState } from "react";
import type { CSSProperties, ReactNode } from "react";
import { useParams } from "next/navigation";
import { supabase } from "../../../lib/supabaseClient";
import {
  createNotification,
  createRoleNotifications,
  normalizeEmail,
} from "../../../lib/notifications";

type WorkflowStage = {
  key: string;
  label: string;
  completed: boolean;
  locked?: boolean;
  status?: string;
};

type CapaTask = {
  id: string;
  capa_id: string;
  task_type: string | null;
  task_title: string | null;
  task_description: string | null;
  owner: string | null;
  owner_email: string | null;
  due_date: string | null;
  status: string | null;
  completion_evidence: string | null;
  completed_by: string | null;
  completed_at: string | null;
  signature_meaning: string | null;
  sequence_order: number | null;
  created_at: string | null;
  created_by: string | null;
};

type ApprovalGateKey =
  | "initiation"
  | "investigation"
  | "action_plan"
  | "implementation"
  | "effectiveness_plan"
  | "closure";

type CapaGateApprover = {
  id: string;
  capa_id: string;
  approval_gate: ApprovalGateKey | string;
  approver_email: string;
  approver_function: string | null;
  approver_job_title: string | null;
  approver_due_date: string | null;
  approver_role: string | null;
  approval_order: number | null;
  is_required: boolean | null;
  approval_status: string | null;
  source_template_id: string | null;
  created_at: string | null;
};

type EvidenceAttachment = {
  name: string;
  path: string;
  url: string;
  uploaded_at: string;
  uploaded_by: string;
};

type TaskEvidenceFile = { name: string; path: string; uploaded_at?: string; uploaded_by?: string };
type CapaTaskReview = { assignment_id: string; decision: "accepted" | "rejected"; review_comment: string; reviewed_by: string; reviewed_at: string };
type CapaApprovalTask = {
  id: string;
  capa_task_id: string | null;
  completion_comment?: string | null;
  task_attachments?: TaskEvidenceFile[] | null;
  entity_type: string | null;
  entity_id: string | null;
  task_type: string | null;
  required_function: string | null;
  assigned_to_email: string | null;
  assigned_by_email: string | null;
  status: string | null;
  required: boolean | null;
  comments: string | null;
  signed_by: string | null;
  signed_at: string | null;
  approver_comment: string | null;
  created_at: string | null;
};

type CapaAuditEntry = {
  id: string;
  action: string | null;
  details: string | null;
  user_email: string | null;
  created_at: string | null;
};

export default function EnterpriseCapaWorkflowPage() {
  const params = useParams<{ id: string }>();
  const id = params.id;

  const [record, setRecord] = useState<any>(null);
  const [tasks, setTasks] = useState<CapaTask[]>([]);
  const [tasksLoaded, setTasksLoaded] = useState(false);
  const [gateApprovers, setGateApprovers] = useState<CapaGateApprover[]>([]);
  const [approvalTasks, setApprovalTasks] = useState<CapaApprovalTask[]>([]);
  const [taskReviews, setTaskReviews] = useState<CapaTaskReview[]>([]);
  const [taskEvidenceFiles, setTaskEvidenceFiles] = useState<Record<string, File[]>>({});
  const [reviewingTaskId, setReviewingTaskId] = useState("");
  const [auditHistory, setAuditHistory] = useState<CapaAuditEntry[]>([]);
  const [auditHistoryLoading, setAuditHistoryLoading] = useState(false);
  const [approvalMatrixTemplates, setApprovalMatrixTemplates] = useState<any[]>(
    [],
  );
  const [selectedApprovalMatrixByGate, setSelectedApprovalMatrixByGate] =
    useState<Record<string, string>>({});
  const [manualApproverEmailByGate, setManualApproverEmailByGate] = useState<
    Record<string, string>
  >({});
  const [manualApproverFunctionByGate, setManualApproverFunctionByGate] =
    useState<Record<string, string>>({});
  const [manualApproverJobTitleByGate, setManualApproverJobTitleByGate] =
    useState<Record<string, string>>({});
  const [manualApproverDueDateByGate, setManualApproverDueDateByGate] =
    useState<Record<string, string>>({});
  const [manualApproverRoleByGate, setManualApproverRoleByGate] = useState<
    Record<string, string>
  >({});
  const [manualApproverRequiredByGate, setManualApproverRequiredByGate] =
    useState<Record<string, boolean>>({});
  const [loadingApprovals, setLoadingApprovals] = useState(false);
  const [loading, setLoading] = useState(true);
  const [savingField, setSavingField] = useState("");

  const [userEmail, setUserEmail] = useState("");
  const [userRole, setUserRole] = useState("");
  const [userSecurityRoles, setUserSecurityRoles] = useState<string[]>([]);
  const [capaRolesLoaded, setCapaRolesLoaded] = useState(false);
  const [focusedImplementationTaskId, setFocusedImplementationTaskId] = useState("");
  const [taskContextReady, setTaskContextReady] = useState(false);
  const [taskSignatureEmails, setTaskSignatureEmails] = useState<Record<string, string>>({});
  const [completingTaskId, setCompletingTaskId] = useState("");

  const [activeSection, setActiveSection] = useState("initiation");
  const [expandedSections, setExpandedSections] = useState<string[]>([
    "initiation",
  ]);
  const [showProgressBar, setShowProgressBar] = useState(true);
  const [showIntelligenceBar, setShowIntelligenceBar] = useState(true);

  const [initiationApprovalComments, setInitiationApprovalComments] =
    useState("");
  const [investigationApprovalComments, setInvestigationApprovalComments] =
    useState("");
  const [actionPlanApprovalComments, setActionPlanApprovalComments] =
    useState("");
  const [implementationApprovalComments, setImplementationApprovalComments] =
    useState("");
  const [
    effectivenessPlanApprovalComments,
    setEffectivenessPlanApprovalComments,
  ] = useState("");
  const [closureApprovalComments, setClosureApprovalComments] = useState("");
  const [cancelReason, setCancelReason] = useState("");
  const [cancellationJustification, setCancellationJustification] =
    useState("");
  const [newOwnerEmail, setNewOwnerEmail] = useState("");
  const [ownerReassignmentReason, setOwnerReassignmentReason] = useState("");
  const [ownerSignatureEmail, setOwnerSignatureEmail] = useState("");
  const [reassigningOwner, setReassigningOwner] = useState(false);
  const [returnTargetPhase, setReturnTargetPhase] = useState("");
  const [workflowReturnReason, setWorkflowReturnReason] = useState("");
  const [workflowReturnSignatureEmail, setWorkflowReturnSignatureEmail] =
    useState("");
  const [returningWorkflow, setReturningWorkflow] = useState(false);
  const [startingImplementation, setStartingImplementation] = useState(false);

  const [newTask, setNewTask] = useState({
    task_type: "corrective_action",
    task_title: "",
    task_description: "",
    owner: "",
    due_date: "",
  });
  const [editingTaskId, setEditingTaskId] = useState<string | null>(null);
  const [editingTask, setEditingTask] = useState({
    task_type: "corrective_action",
    task_title: "",
    task_description: "",
    owner: "",
    due_date: "",
  });

  const [taskEvidence, setTaskEvidence] = useState<Record<string, string>>({});
  const [uploadingImplementationEvidence, setUploadingImplementationEvidence] = useState(false);
  const [uploadingSupportingEvidencePhase, setUploadingSupportingEvidencePhase] =
    useState<"initiation" | "root_cause" | "">("");

  const isLocked =
    record?.is_locked === true ||
    record?.status === "closed" ||
    record?.status === "cancelled";

  const currentUserEmail = String(userEmail || "")
    .trim()
    .toLowerCase();
  const recordOwnerEmail =
    String(record?.owner_email || "")
      .trim()
      .toLowerCase() ||
    (String(record?.owner || "").includes("@")
      ? String(record?.owner || "")
          .trim()
          .toLowerCase()
      : "") ||
    String(record?.created_by || "")
      .trim()
      .toLowerCase();

  const functionalCapa = userSecurityRoles.includes("capa_permission_enforced");
  const isRecordOwner =
    taskContextReady && !focusedImplementationTaskId && capaRolesLoaded && (!functionalCapa || userSecurityRoles.includes("capa_owner")) &&
    Boolean(currentUserEmail) &&
    Boolean(recordOwnerEmail) &&
    currentUserEmail === recordOwnerEmail;

  const canEditRecord = !isLocked && isRecordOwner;

  const readOnlyForNonOwner =
    Boolean(record) &&
    Boolean(currentUserEmail) &&
    Boolean(recordOwnerEmail) &&
    !isRecordOwner;

  const hasApprovedGateTask = (gateTaskType: string) =>
    approvalTasks.some(
      (task) =>
        task.task_type === gateTaskType &&
        (task.status || "").toLowerCase() === "approved",
    );

  // The CAPA record is the current workflow state of truth. Approval tasks are
  // used only as a legacy fallback when a gate status has never been populated.
  // This prevents historical approved tasks from re-locking a phase after a
  // controlled workflow return resets the current gate to not_submitted.
  const isGateCurrentlyApproved = (gateStatus: any, gateTaskType: string) => {
    const normalizedGateStatus = String(gateStatus || "")
      .trim()
      .toLowerCase();

    if (normalizedGateStatus) {
      return normalizedGateStatus === "approved";
    }

    return hasApprovedGateTask(gateTaskType);
  };

  const initiationApproved = isGateCurrentlyApproved(
    record?.initiation_approval_status,
    "capa_initiation_approval",
  );

  const investigationApproved = isGateCurrentlyApproved(
    record?.investigation_approval_status,
    "capa_investigation_approval",
  );

  const actionPlanApproved = isGateCurrentlyApproved(
    record?.action_plan_approval_status,
    "capa_action_plan_approval",
  );

  const implementationApproved = isGateCurrentlyApproved(
    record?.implementation_approval_status,
    "capa_implementation_approval",
  );

  const effectivenessPlanApproved = isGateCurrentlyApproved(
    record?.effectiveness_plan_approval_status,
    "capa_effectiveness_plan_approval",
  );

  const closureApproved = record?.closure_approval_status === "approved";

  // Approved workflow sections are immutable by default.
  // A prior section can only be changed later through a controlled workflow return.
  const initiationLocked = initiationApproved || !canEditRecord;
  const evaluationLocked =
    !initiationApproved || investigationApproved || !canEditRecord;
  const investigationLocked =
    !initiationApproved || investigationApproved || !canEditRecord;
  const actionPlanPlanningLocked =
    !investigationApproved || actionPlanApproved || !canEditRecord;
  const activeImplementationQueueTasks = approvalTasks.filter(
    (task) =>
      task.task_type === "capa_implementation_task" &&
      !["cancelled", "rejected"].includes(
        String(task.status || "").trim().toLowerCase(),
      ),
  );
  const implementationTaskExecutionStarted =
    activeImplementationQueueTasks.length > 0 ||
    tasks.some((task) =>
      ["open", "in_progress", "blocked", "pending_review", "completed"].includes(
        String(task.status || "").trim().toLowerCase(),
      ),
    );
  const normalizedRecordStatus = String(record?.status || "")
    .trim()
    .toLowerCase();
  const implementationTaskAssignmentActive =
    actionPlanApproved &&
    !record?.implemented_by &&
    (normalizedRecordStatus === "implementation_task_assignment" ||
      (normalizedRecordStatus === "implementation" &&
        !implementationTaskExecutionStarted));
  const implementationTaskAssignmentLocked =
    !implementationTaskAssignmentActive || !canEditRecord;
  const implementationLocked =
    !actionPlanApproved ||
    !implementationTaskExecutionStarted ||
    Boolean(record?.implemented_by) ||
    !canEditRecord;
  // Task execution is independent of parent CAPA ownership. It is scoped to
  // one pending central assignment, after the approved action plan is started.
  const getAssignedImplementationTask = (task: CapaTask) => {
    if (!taskContextReady || !capaRolesLoaded || !currentUserEmail || isLocked ||
        !actionPlanApproved || !implementationTaskExecutionStarted ||
        normalizedRecordStatus !== "implementation" || record?.implemented_by ||
        (functionalCapa && !userSecurityRoles.includes("capa_task_owner")) ||
        !["open", "in_progress", "blocked", "pending_review"].includes(String(task.status || "").toLowerCase()) ||
        normalizeEmail(task.owner_email || task.owner) !== currentUserEmail) return null;
    return activeImplementationQueueTasks.find((assignment) =>
      assignment.capa_task_id === task.id &&
      assignment.status === "pending" &&
      normalizeEmail(assignment.assigned_to_email) === currentUserEmail &&
      (!focusedImplementationTaskId || assignment.id === focusedImplementationTaskId)
    ) || null;
  };
  const hasEditableAssignedTask = tasks.some((task) => Boolean(getAssignedImplementationTask(task)));
  const taskReviewRequired = functionalCapa && record?.implementation_task_review_required === true;
  const getTaskSubmissions = (task: CapaTask) => approvalTasks
    .filter(a => a.task_type === "capa_implementation_task" && a.capa_task_id === task.id)
    .sort((a, b) => String(b.created_at || "").localeCompare(String(a.created_at || "")) || b.id.localeCompare(a.id));
  const getTaskReview = (assignmentId?: string) => taskReviews.find(r => r.assignment_id === assignmentId);
  const allTasksAccepted = tasks.length > 0 && tasks.every(task => {
    const latest = getTaskSubmissions(task)[0];
    return task.status === "complete" && latest && getTaskReview(latest.id)?.decision === "accepted";
  });
  const implementationVerificationRequired = taskReviewRequired && record?.implementation_verification_required === true;
  const verificationFields = [
    ["implementation_procedure_verified", "Required procedure updates completed"],
    ["implementation_training_verified", "Required training completed"],
    ["implementation_validation_verified", "Required validation completed"],
  ] as const;
  const implementationVerificationComplete = verificationFields.every(([field]) =>
    ["yes", "not_applicable"].includes(record?.[field] || ""));
  const implementationVerificationEditable = implementationVerificationRequired && canEditRecord &&
    allTasksAccepted && Boolean(record?.implemented_by) &&
    ["implementation_review", "implementation"].includes(normalizedRecordStatus) &&
    ["not_submitted", "rejected"].includes(record?.implementation_approval_status || "not_submitted") &&
    !approvalTasks.some(task => task.task_type === "capa_implementation_approval" && task.status === "pending");

  const canReviewTask = (task: CapaTask) => {
    const latest = getTaskSubmissions(task)[0];
    return Boolean(taskReviewRequired && canEditRecord && normalizedRecordStatus === "implementation" &&
      !record?.implemented_by && task.status === "complete" && latest &&
      ["approved", "complete", "completed"].includes(latest.status || "") && latest.signed_by && !getTaskReview(latest.id));
  };

  const effectivenessPlanLocked =
    !implementationApproved || effectivenessPlanApproved || !canEditRecord;
  const effectivenessVerificationLocked =
    !effectivenessPlanApproved || closureApproved || !canEditRecord;

  const normalizedUserRole = String(userRole || "")
    .trim()
    .toLowerCase();
  const normalizedSecurityRoles = userSecurityRoles.map((role) =>
    String(role || "")
      .trim()
      .toLowerCase(),
  );
  const hasSecurityRole = (...roles: string[]) =>
    roles.some(
      (role) =>
        normalizedUserRole === role || normalizedSecurityRoles.includes(role),
    );

  const canApprove = taskContextReady && !focusedImplementationTaskId && capaRolesLoaded && hasSecurityRole("approver", "vp_quality");

  const canAdministrativelyReassign = taskContextReady && !focusedImplementationTaskId && capaRolesLoaded && hasSecurityRole(
    "admin",
    "administrator",
    "coordinator",
    "capa_administrator",
    "capa_coordinator",
    "vp_quality",
  );

  const canReturnCapaWorkflow =
    taskContextReady && !focusedImplementationTaskId && capaRolesLoaded && !isLocked &&
    investigationApproved &&
    hasSecurityRole("capa_administrator", "capa_coordinator", "vp_quality");

  const canManageOwnerBeforeInitiationApproval =
    !isLocked &&
    !initiationApproved &&
    (isRecordOwner || canAdministrativelyReassign);

  const canCancelCapa =
    !isLocked && (isRecordOwner || canAdministrativelyReassign);

  const fetchUserRole = async () => {
    const { data: userData } = await supabase.auth.getUser();
    const email = userData?.user?.email || "";
    setUserEmail(email);
    setOwnerSignatureEmail(email);
    setWorkflowReturnSignatureEmail(email);

    if (!email) return;

    const { data: assignedRoles, error: roleError } = await supabase.rpc(
      "qualisphere_current_capa_role_codes",
    );

    if (roleError) {
      console.warn("Unable to load tenant-scoped CAPA roles:", roleError.message);
      setUserRole("");
      setUserSecurityRoles(["capa_permission_enforced"]);
      setCapaRolesLoaded(true);
      return;
    }

    setUserRole("");
    setUserSecurityRoles(
      (assignedRoles || []).map((item: any) => String(item.role_code || "")),
    );
    setCapaRolesLoaded(true);
  };

  const fetchRecord = async () => {
    const shouldShowLoading = !record;
    if (shouldShowLoading) {
      setLoading(true);
    }

    const { data, error } = await supabase
      .from("capas")
      .select("*")
      .eq("id", id)
      .maybeSingle();

    if (error) {
      alert(error.message);
      setLoading(false);
      return;
    }

    setRecord(data || null);
    setInitiationApprovalComments(
      data?.initiation_approval_comments ||
        data?.initiation_rejection_comments ||
        "",
    );
    setInvestigationApprovalComments(
      data?.investigation_approval_comments ||
        data?.investigation_rejection_comments ||
        "",
    );
    setActionPlanApprovalComments(
      data?.action_plan_approval_comments ||
        data?.action_plan_rejection_comments ||
        "",
    );
    setImplementationApprovalComments(
      data?.implementation_approval_comments ||
        data?.implementation_rejection_comments ||
        "",
    );
    setEffectivenessPlanApprovalComments(
      data?.effectiveness_plan_approval_comments ||
        data?.effectiveness_plan_rejection_comments ||
        "",
    );
    setClosureApprovalComments(
      data?.closure_approval_comments || data?.closure_rejection_comments || "",
    );
    setCancelReason(data?.cancel_reason || "");
    setCancellationJustification(data?.cancellation_justification || "");
    setLoading(false);
  };

  const fetchTasks = async () => {
    if (!id) return;

    const { data, error } = await supabase
      .from("capa_tasks")
      .select("*")
      .eq("capa_id", id)
      .order("sequence_order", { ascending: true })
      .order("created_at", { ascending: true });

    if (error) {
      alert(error.message);
      return;
    }

    setTasks((data as CapaTask[]) || []);
    setTasksLoaded(true);
  };



  const fetchApprovalMatrixTemplates = async () => {
    const { data, error } = await supabase
      .from("approval_matrix_templates")
      .select("*");

    if (error) {
      console.warn("Unable to load approval matrix templates:", error.message);
      setApprovalMatrixTemplates([]);
      return;
    }

    const capaTemplates = (data || []).filter((template: any) => {
      const templateModule = String(
        template?.module ||
          template?.module_name ||
          template?.template_module ||
          "",
      ).toLowerCase();
      const isActive =
        template?.is_active !== false && template?.active !== false;

      return (
        isActive &&
        (templateModule === "capa" ||
          templateModule.includes("capa") ||
          templateModule.includes("corrective") ||
          templateModule.includes("preventive"))
      );
    });

    setApprovalMatrixTemplates(
      capaTemplates.sort((a: any, b: any) =>
        String(a.template_name || a.name || "").localeCompare(
          String(b.template_name || b.name || ""),
        ),
      ),
    );
  };

  const fetchGateApprovers = async () => {
    if (!id) return;

    const { data, error } = await supabase
      .from("capa_gate_approvers")
      .select("*")
      .eq("capa_id", id)
      .order("approval_gate", { ascending: true })
      .order("approval_order", { ascending: true })
      .order("created_at", { ascending: true });

    if (error) {
      console.warn("Unable to load CAPA gate approvers:", error.message);
      setGateApprovers([]);
      return;
    }

    setGateApprovers((data as CapaGateApprover[]) || []);
  };

  const fetchApprovalTasks = async () => {
    if (!id) return;

    const { data, error } = await supabase
      .from("approval_tasks")
      .select("*")
      .eq("entity_type", "capa")
      .eq("entity_id", id)
      .order("created_at", { ascending: true });

    if (error) {
      console.warn("Unable to load CAPA approval tasks:", error.message);
      setApprovalTasks([]);
      return;
    }

    setApprovalTasks((data as CapaApprovalTask[]) || []);
    const reviewResponse = await supabase.from("capa_implementation_task_reviews").select("*").eq("capa_id", id);
    setTaskReviews(reviewResponse.error ? [] : (reviewResponse.data as CapaTaskReview[]) || []);
  };

  const fetchAuditHistory = async () => {
    if (!id) return;

    setAuditHistoryLoading(true);

    const { data, error } = await supabase
      .from("audit_logs")
      .select("id,action,details,user_email,created_at")
      .eq("entity_type", "capa")
      .eq("entity_id", id)
      .order("created_at", { ascending: false });

    if (error) {
      console.warn("Unable to load CAPA activity history:", error.message);
      setAuditHistory([]);
      setAuditHistoryLoading(false);
      return;
    }

    setAuditHistory((data as CapaAuditEntry[]) || []);
    setAuditHistoryLoading(false);
  };

  useEffect(() => {
    try {
      const savedProgress = window.localStorage.getItem(
        "capa_show_progress_bar",
      );
      const savedIntelligence = window.localStorage.getItem(
        "capa_show_intelligence_bar",
      );

      if (savedProgress !== null) {
        setShowProgressBar(savedProgress === "true");
      }

      if (savedIntelligence !== null) {
        setShowIntelligenceBar(savedIntelligence === "true");
      }
    } catch {
      // Local storage is optional. Default to showing both bars.
    }
  }, []);

  useEffect(() => {
    if (id) {
      const taskId = new URLSearchParams(window.location.search).get("implementationTaskId") || "";
      setFocusedImplementationTaskId(taskId);
      setTaskContextReady(true);
      if (taskId) {
        setActiveSection("implementation");
        setExpandedSections(["implementation"]);
      }
      fetchUserRole();
      fetchRecord();
      fetchTasks();
      fetchApprovalMatrixTemplates();
      fetchGateApprovers();
      fetchApprovalTasks();
      fetchAuditHistory();
    }
  }, [id]);

  useEffect(() => {
    const normalizePostApprovalStage = async () => {
      if (
        !canEditRecord ||
        startingImplementation ||
        !tasksLoaded ||
        !record ||
        !actionPlanApproved ||
        record?.implemented_by ||
        implementationTaskExecutionStarted ||
        String(record?.status || "").toLowerCase() !== "implementation"
      ) {
        return;
      }

      const { error } = await supabase
        .from("capas")
        .update({ status: "implementation_task_assignment" })
        .eq("id", id)
        .eq("status", "implementation");

      if (!error) {
        setRecord((prev: any) =>
          prev ? { ...prev, status: "implementation_task_assignment" } : prev,
        );
      }
    };

    normalizePostApprovalStage();
  }, [
    id,
    record?.status,
    record?.implemented_by,
    actionPlanApproved,
    tasksLoaded,
    implementationTaskExecutionStarted,
    startingImplementation,
    canEditRecord,
  ]);

  const addAuditLog = async (action: string, details: string) => {
    const { error } = await supabase.rpc("qualisphere_add_audit_log", {
      p_entity_type: "capa",
      p_entity_id: id,
      p_action: action,
      p_details: details,
    });

    if (error) {
      console.warn("CAPA audit log failed:", error.message);
      return;
    }

    await fetchAuditHistory();
  };

  const approvalGateLabels: Record<ApprovalGateKey, string> = {
    initiation: "Initiation Approval",
    investigation: "Investigation Approval",
    action_plan: "Action Plan Approval",
    implementation: "Implementation Approval",
    effectiveness_plan: "Effectiveness Plan Approval",
    closure: "Closure Approval",
  };

  const getCapaApprovalTaskType = (gate: ApprovalGateKey) =>
    `capa_${gate}_approval`;

  const approvalGateStatusFields: Record<ApprovalGateKey, any> = {
    initiation: {
      status: "initiation_approval_status",
      submittedBy: "initiation_submitted_by",
      submittedAt: "initiation_submitted_at",
      approvedBy: "initiation_approved_by",
      approvedAt: "initiation_approved_at",
      approvalComments: "initiation_approval_comments",
      rejectedBy: "initiation_rejected_by",
      rejectedAt: "initiation_rejected_at",
      rejectionComments: "initiation_rejection_comments",
      nextStatus: "evaluation",
      pendingStatus: "pending_initiation_approval",
      rejectedStatus: "initiation",
      matrixId: "initiation_approval_matrix_id",
    },
    investigation: {
      status: "investigation_approval_status",
      submittedBy: "investigation_submitted_by",
      submittedAt: "investigation_submitted_at",
      approvedBy: "investigation_approved_by",
      approvedAt: "investigation_approved_at",
      approvalComments: "investigation_approval_comments",
      rejectedBy: "investigation_rejected_by",
      rejectedAt: "investigation_rejected_at",
      rejectionComments: "investigation_rejection_comments",
      nextStatus: "action_plan",
      pendingStatus: "pending_investigation_approval",
      rejectedStatus: "investigation",
      matrixId: "investigation_approval_matrix_id",
    },
    action_plan: {
      status: "action_plan_approval_status",
      submittedBy: "action_plan_submitted_by",
      submittedAt: "action_plan_submitted_at",
      approvedBy: "action_plan_approved_by",
      approvedAt: "action_plan_approved_at",
      approvalComments: "action_plan_approval_comments",
      rejectedBy: "action_plan_rejected_by",
      rejectedAt: "action_plan_rejected_at",
      rejectionComments: "action_plan_rejection_comments",
      nextStatus: "implementation_task_assignment",
      pendingStatus: "pending_action_plan_approval",
      rejectedStatus: "action_plan",
      matrixId: "action_plan_approval_matrix_id",
    },
    implementation: {
      status: "implementation_approval_status",
      submittedBy: "implementation_submitted_by",
      submittedAt: "implementation_submitted_at",
      approvedBy: "implementation_approved_by",
      approvedAt: "implementation_approved_at",
      approvalComments: "implementation_approval_comments",
      rejectedBy: "implementation_rejected_by",
      rejectedAt: "implementation_rejected_at",
      rejectionComments: "implementation_rejection_comments",
      nextStatus: "effectiveness_plan",
      pendingStatus: "pending_implementation_approval",
      rejectedStatus: "implementation",
      matrixId: "implementation_approval_matrix_id",
    },
    effectiveness_plan: {
      status: "effectiveness_plan_approval_status",
      submittedBy: "effectiveness_plan_submitted_by",
      submittedAt: "effectiveness_plan_submitted_at",
      approvedBy: "effectiveness_plan_approved_by",
      approvedAt: "effectiveness_plan_approved_at",
      approvalComments: "effectiveness_plan_approval_comments",
      rejectedBy: "effectiveness_plan_rejected_by",
      rejectedAt: "effectiveness_plan_rejected_at",
      rejectionComments: "effectiveness_plan_rejection_comments",
      nextStatus: "effectiveness_verification",
      pendingStatus: "pending_effectiveness_plan_approval",
      rejectedStatus: "effectiveness_plan",
      matrixId: "effectiveness_plan_approval_matrix_id",
    },
    closure: {
      status: "closure_approval_status",
      submittedBy: "closure_submitted_by",
      submittedAt: "closure_submitted_at",
      approvedBy: "closure_approved_by",
      approvedAt: "closure_approved_at",
      approvalComments: "closure_approval_comments",
      rejectedBy: "closure_rejected_by",
      rejectedAt: "closure_rejected_at",
      rejectionComments: "closure_rejection_comments",
      nextStatus: "closed",
      pendingStatus: "pending_closure_approval",
      rejectedStatus: "effectiveness_review",
      matrixId: "closure_approval_matrix_id",
    },
  };

  const normalizeApproverEmail = (email: any) =>
    String(email || "")
      .trim()
      .toLowerCase();

  const isValidEmailFormat = (email: string) =>
    /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email);

  const getGateApprovers = (gate: ApprovalGateKey) =>
    gateApprovers.filter((approver) => approver.approval_gate === gate);

  const getGateApprovalTasks = (gate: ApprovalGateKey) =>
    approvalTasks.filter(
      (task) => task.task_type === getCapaApprovalTaskType(gate),
    );

  const getPendingGateApprovalTasks = (gate: ApprovalGateKey) =>
    getGateApprovalTasks(gate).filter(
      (task) => (task.status || "pending") === "pending",
    );

  const hasActiveGateApprovalTasks = (gate: ApprovalGateKey) =>
    getPendingGateApprovalTasks(gate).length > 0;

  const refreshApprovalEngine = async () => {
    await fetchGateApprovers();
    await fetchApprovalTasks();
    await fetchRecord();
  };

  const validateApproverEmails = async (emails: string[]) => {
    const normalizedEmails = Array.from(
      new Set(
        emails.map((email) => normalizeApproverEmail(email)).filter(Boolean),
      ),
    );

    if (normalizedEmails.length === 0) {
      return { valid: false, message: "At least one approver email is required." };
    }

    const invalidFormatEmails = normalizedEmails.filter(
      (email) => !isValidEmailFormat(email),
    );
    if (invalidFormatEmails.length > 0) {
      return {
        valid: false,
        message: `The following approver email(s) are not valid email addresses:\n\n${invalidFormatEmails.join("\n")}`,
      };
    }

    const { data, error } = await supabase.rpc(
      "qualisphere_capa_authorized_users",
      { p_purpose: "approver" },
    );

    if (error) {
      return {
        valid: false,
        message: `Unable to validate approver emails against this Company Account: ${error.message}`,
      };
    }

    const validSystemUsers = new Set(
      (data || []).map((item: any) => normalizeApproverEmail(item.user_email)),
    );
    const unknownUsers = normalizedEmails.filter(
      (email) => !validSystemUsers.has(email),
    );

    if (unknownUsers.length > 0) {
      return {
        valid: false,
        message: `The following approver email(s) do not have active CAPA access in this Company Account:\n\n${unknownUsers.join("\n")}\n\nAssign an appropriate CAPA/approval role in Company Administration before submitting.`,
      };
    }

    return { valid: true, message: "" };
  };

  const normalizeMatrixApproverRow = (row: any, index: number) => {
    const approverEmail =
      row?.approver_email ||
      row?.user_email ||
      row?.email ||
      row?.reviewer_email ||
      row?.assigned_to_email ||
      "";

    const approverFunction =
      row?.approver_function ||
      row?.function ||
      row?.function_name ||
      row?.required_function ||
      row?.department ||
      "";

    const approverJobTitle =
      row?.approver_job_title ||
      row?.job_title ||
      row?.title ||
      row?.approver_role ||
      row?.role ||
      row?.approval_role ||
      row?.reviewer_role ||
      "Approver";

    const approverRole =
      row?.approver_role ||
      row?.role ||
      row?.approval_role ||
      row?.reviewer_role ||
      approverJobTitle ||
      "Approver";

    const approvalOrder =
      row?.approval_order ??
      row?.display_order ??
      row?.sort_order ??
      row?.sequence ??
      row?.order_index ??
      index + 1;

    return {
      approver_email: normalizeApproverEmail(approverEmail),
      approver_function: String(approverFunction || "").trim(),
      approver_job_title: String(approverJobTitle || "Approver").trim(),
      approver_due_date: row?.approver_due_date || row?.due_date || null,
      approver_role: String(
        approverRole || approverJobTitle || "Approver",
      ).trim(),
      approval_order: Number(approvalOrder) || index + 1,
      is_required: true,
    };
  };

  const fetchApprovalMatrixRows = async (templateId: string) => {
    const candidateTables = [
      "approval_matrix_template_rows",
      "approval_matrix_reviewers",
      "approval_matrix_approvers",
      "approval_matrix_steps",
    ];

    for (const tableName of candidateTables) {
      const { data, error } = await supabase
        .from(tableName)
        .select("*")
        .eq("template_id", templateId);

      if (error) {
        console.warn(`Unable to load ${tableName}:`, error.message);
        continue;
      }

      if (data && data.length > 0) {
        return data
          .map((row: any, index: number) =>
            normalizeMatrixApproverRow(row, index),
          )
          .filter((row: any) => row.approver_email);
      }
    }

    return [];
  };

  const loadApproversFromMatrix = async (gate: ApprovalGateKey) => {
    if (hasActiveGateApprovalTasks(gate)) {
      alert(
        "Approvers cannot be changed while this approval package has active tasks.",
      );
      return;
    }

    const templateId = selectedApprovalMatrixByGate[gate];

    if (!templateId) {
      alert("Select an approval matrix first.");
      return;
    }

    const matrixRows = await fetchApprovalMatrixRows(templateId);

    if (matrixRows.length === 0) {
      alert("No approver rows were found for the selected approval matrix.");
      return;
    }

    const validation = await validateApproverEmails(
      matrixRows.map((row: any) => row.approver_email),
    );

    if (!validation.valid) {
      alert(`Approval matrix cannot be loaded.\n\n${validation.message}`);
      return;
    }

    const confirmed = window.confirm(
      "Load approvers from this approval matrix? Existing configured approvers for this gate will be replaced.",
    );

    if (!confirmed) return;

    setLoadingApprovals(true);

    await supabase
      .from("capa_gate_approvers")
      .delete()
      .eq("capa_id", id)
      .eq("approval_gate", gate);

    const rowsToInsert = matrixRows.map((row: any, index: number) => ({
      capa_id: id,
      approval_gate: gate,
      approver_email: row.approver_email,
      approver_function: row.approver_function || null,
      approver_job_title:
        row.approver_job_title || row.approver_role || "Approver",
      approver_due_date: null,
      approver_role: row.approver_role || row.approver_job_title || "Approver",
      approval_status: "configured",
      approval_order: row.approval_order || index + 1,
      is_required: true,
      source_template_id: templateId,
      signature_meaning: `${approvalGateLabels[gate]} requested from approval matrix.`,
      created_by: userEmail || "unknown",
    }));

    const { error } = await supabase
      .from("capa_gate_approvers")
      .insert(rowsToInsert);

    if (error) {
      setLoadingApprovals(false);
      alert(error.message);
      return;
    }

    const matrixField = approvalGateStatusFields[gate].matrixId;
    await supabase
      .from("capas")
      .update({ [matrixField]: templateId })
      .eq("id", id);

    await addAuditLog(
      "approval_matrix_loaded",
      `${approvalGateLabels[gate]} loaded ${rowsToInsert.length} approver(s) from approval matrix.`,
    );

    setLoadingApprovals(false);
    await refreshApprovalEngine();
  };

  const addManualApprover = async (gate: ApprovalGateKey) => {
    if (hasActiveGateApprovalTasks(gate)) {
      alert(
        "Approvers cannot be changed while this approval package has active tasks.",
      );
      return;
    }

    const approverEmail = normalizeApproverEmail(
      manualApproverEmailByGate[gate],
    );
    const approverFunction = String(
      manualApproverFunctionByGate[gate] || "",
    ).trim();
    const approverJobTitle = String(
      manualApproverJobTitleByGate[gate] || "",
    ).trim();
    const approverDueDate = String(
      manualApproverDueDateByGate[gate] || "",
    ).trim();

    if (!approverFunction) {
      alert("Function is required.");
      return;
    }

    if (!approverJobTitle) {
      alert("Job title is required.");
      return;
    }

    if (!approverEmail) {
      alert("User email is required.");
      return;
    }

    if (!approverDueDate) {
      alert("Approval due date is required.");
      return;
    }

    if (
      getGateApprovers(gate).some(
        (approver) =>
          normalizeApproverEmail(approver.approver_email) === approverEmail,
      )
    ) {
      alert("This approver is already configured for this approval gate.");
      return;
    }

    const validation = await validateApproverEmails([approverEmail]);

    if (!validation.valid) {
      alert(`Manual approver cannot be added.\n\n${validation.message}`);
      return;
    }

    const nextOrder =
      getGateApprovers(gate).length > 0
        ? Math.max(
            ...getGateApprovers(gate).map(
              (approver) => Number(approver.approval_order) || 0,
            ),
          ) + 1
        : 1;

    const { error } = await supabase.from("capa_gate_approvers").insert({
      capa_id: id,
      approval_gate: gate,
      approver_email: approverEmail,
      approver_function: approverFunction,
      approver_job_title: approverJobTitle,
      approver_due_date: approverDueDate,
      approver_role: approverJobTitle,
      approval_status: "configured",
      approval_order: nextOrder,
      is_required: true,
      signature_meaning: `Manual ${approvalGateLabels[gate]} requested.`,
      created_by: userEmail || "unknown",
    });

    if (error) {
      alert(error.message);
      return;
    }

    await addAuditLog(
      "manual_approver_added",
      `${approvalGateLabels[gate]} approver added: ${approverFunction} / ${approverJobTitle} / ${approverEmail} / due ${approverDueDate}`,
    );

    setManualApproverEmailByGate((prev) => ({ ...prev, [gate]: "" }));
    setManualApproverFunctionByGate((prev) => ({ ...prev, [gate]: "" }));
    setManualApproverJobTitleByGate((prev) => ({ ...prev, [gate]: "" }));
    setManualApproverDueDateByGate((prev) => ({ ...prev, [gate]: "" }));
    setManualApproverRoleByGate((prev) => ({ ...prev, [gate]: "" }));
    setManualApproverRequiredByGate((prev) => ({ ...prev, [gate]: true }));

    await refreshApprovalEngine();
  };

  const updateGateApproverDueDate = async (
    gate: ApprovalGateKey,
    approverId: string,
    dueDate: string,
  ) => {
    if (hasActiveGateApprovalTasks(gate)) {
      alert(
        "Due dates cannot be changed while this approval package has active tasks.",
      );
      return;
    }

    // Update locally first so the date picker responds immediately.
    setGateApprovers((prev) =>
      prev.map((approver) =>
        approver.id === approverId
          ? { ...approver, approver_due_date: dueDate || null }
          : approver,
      ),
    );

    const { error } = await supabase
      .from("capa_gate_approvers")
      .update({ approver_due_date: dueDate || null })
      .eq("id", approverId)
      .eq("capa_id", id)
      .eq("approval_gate", gate);

    if (error) {
      alert(error.message);
      await fetchGateApprovers();
      return;
    }

    await addAuditLog(
      "approver_due_date_updated",
      `${approvalGateLabels[gate]} approver due date updated to ${dueDate || "blank"}.`,
    );
  };

  const removeGateApprover = async (
    gate: ApprovalGateKey,
    approverId: string,
  ) => {
    if (hasActiveGateApprovalTasks(gate)) {
      alert(
        "Approvers cannot be changed while this approval package has active tasks.",
      );
      return;
    }

    const approverToRemove = getGateApprovers(gate).find(
      (approver) => approver.id === approverId,
    );

    const confirmed = window.confirm(
      `Remove ${approverToRemove?.approver_email || "this approver"} from the approval gate?`,
    );
    if (!confirmed) return;

    const { error } = await supabase
      .from("capa_gate_approvers")
      .delete()
      .eq("id", approverId);

    if (error) {
      alert(error.message);
      return;
    }

    const remainingApprovers = getGateApprovers(gate)
      .filter((approver) => approver.id !== approverId)
      .sort(
        (a, b) =>
          Number(a.approval_order || 0) - Number(b.approval_order || 0),
      );

    // Keep the displayed approval sequence contiguous after removal.
    if (remainingApprovers.length > 0) {
      await Promise.all(
        remainingApprovers.map((approver, index) =>
          supabase
            .from("capa_gate_approvers")
            .update({ approval_order: index + 1 })
            .eq("id", approver.id),
        ),
      );
    }

    await addAuditLog(
      "approval_gate_approver_removed",
      `${approvalGateLabels[gate]} approver removed: ${approverToRemove?.approver_email || approverId}.`,
    );

    await refreshApprovalEngine();
  };

  const submitGateForApproval = async (
    gate: ApprovalGateKey,
    comments: string,
  ) => {
    const configuredApprovers = getGateApprovers(gate);

    if (configuredApprovers.length === 0) {
      alert("Configure at least one approver before submitting for approval.");
      return false;
    }

    const approversMissingDueDates = configuredApprovers.filter(
      (approver) => !String(approver.approver_due_date || "").trim(),
    );

    if (approversMissingDueDates.length > 0) {
      alert(
        `Approval due dates are required for all approvers before submitting the approval package.\n\nMissing due date:\n${approversMissingDueDates
          .map((approver) => approver.approver_email)
          .join("\n")}`,
      );
      return false;
    }

    const validation = await validateApproverEmails(
      configuredApprovers.map((approver) => approver.approver_email),
    );

    if (!validation.valid) {
      alert(`Approval package cannot be submitted.\n\n${validation.message}`);
      return false;
    }

    const taskType = getCapaApprovalTaskType(gate);

    await supabase
      .from("approval_tasks")
      .delete()
      .eq("entity_type", "capa")
      .eq("entity_id", id)
      .eq("task_type", taskType)
      .eq("status", "pending");

    const taskRows = configuredApprovers.map((approver, index) => ({
      entity_type: "capa",
      entity_id: id,
      task_type: taskType,
      task_title: `${approver.approver_job_title || approver.approver_role || "Approver"} — ${
        record?.capa_number || "CAPA"
      } ${approvalGateLabels[gate]}`,
      required_function: `${approver.approver_function || "Function Not Specified"} - ${
        approver.approver_job_title || approver.approver_role || "Approver"
      }`,
      approver_function: approver.approver_function || null,
      approver_job_title:
        approver.approver_job_title || approver.approver_role || null,
      due_date: approver.approver_due_date || null,
      assigned_to_email: normalizeApproverEmail(approver.approver_email),
      assigned_by_email: userEmail || "unknown",
      status: "pending",
      required: true,
      comments:
        comments ||
        `Please review ${record?.capa_number || "this CAPA"} for ${approvalGateLabels[gate]}.

Review the CAPA section and approve only if it is complete, justified, and compliant with procedure requirements.

This approval becomes part of the official electronic quality record.`,
    }));

    const { data: insertedTasks, error: taskError } = await supabase
      .from("approval_tasks")
      .insert(taskRows)
      .select();

    if (taskError) {
      alert(taskError.message);
      return false;
    }

    const now = new Date().toISOString();
    const fields = approvalGateStatusFields[gate];

    const { error } = await supabase
      .from("capas")
      .update({
        [fields.status]: "pending",
        [fields.submittedBy]: userEmail || "unknown",
        [fields.submittedAt]: now,
        status: fields.pendingStatus,
      })
      .eq("id", id);

    if (error) {
      alert(error.message);
      return false;
    }

    if (insertedTasks && insertedTasks.length > 0) {
      const notifications = insertedTasks.map((task: any) => ({
        recipient_email: task.assigned_to_email,
        subject: `${approvalGateLabels[gate]} assigned: ${record?.capa_number || "CAPA"}`,
        body: `You have been assigned ${approvalGateLabels[gate]} for ${record?.capa_number || "this CAPA"}. Please open My Approval Tasks.`,
        entity_type: "capa",
        entity_id: id,
        task_id: task.id,
        status: "pending",
      }));

      await supabase.from("notification_queue").insert(notifications);
    }

    await addAuditLog(
      "approval_package_submitted",
      `${approvalGateLabels[gate]} submitted to My Approval Tasks with ${taskRows.length} approver task(s).`,
    );

    await refreshApprovalEngine();
    return true;
  };

  // CAPA approvals are completed from /my-approval-tasks.

  const approveGateAutomatically = async (
    gate: ApprovalGateKey,
    comments: string,
  ) => {
    const now = new Date().toISOString();
    const fields = approvalGateStatusFields[gate];

    const updatePayload: any = {
      [fields.status]: "approved",
      [fields.approvedBy]: userEmail || "system",
      [fields.approvedAt]: now,
      [fields.approvalComments]: comments || null,
      status: fields.nextStatus,
    };

    if (gate === "closure") {
      const signatureMeaning =
        "I approve final CAPA closure and confirm the initiation, evaluation, investigation, root cause determination, action plan approval, implementation, effectiveness plan, effectiveness verification, execution tasks, and closure review are complete.";

      updatePayload.approved_by = userEmail;
      updatePayload.approved_at = now;
      updatePayload.signed_by = userEmail;
      updatePayload.signed_at = now;
      updatePayload.signature_meaning = signatureMeaning;
      updatePayload.capa_signature_meaning = signatureMeaning;
      updatePayload.capa_closed_by = userEmail;
      updatePayload.closed_at = now;
      updatePayload.status = "closed";
      updatePayload.is_locked = true;
      updatePayload.locked_by = userEmail;
      updatePayload.locked_at = now;
    }

    const { error } = await supabase
      .from("capas")
      .update(updatePayload)
      .eq("id", id);

    if (error) {
      alert(error.message);
      return;
    }

    await addAuditLog(
      "approval_gate_auto_approved",
      `${approvalGateLabels[gate]} completed. All required approval tasks are approved.`,
    );

    await notifyCapaOwner({
      title: `${approvalGateLabels[gate]} Approved`,
      message: `${record?.capa_number || "CAPA"} ${approvalGateLabels[gate]} is approved.`,
      notificationType: `capa_${gate}_approved`,
      severity: "info",
    });

    alert(`${approvalGateLabels[gate]} approved.`);
    await refreshApprovalEngine();
  };

  const rejectGateApproval = async (
    gate: ApprovalGateKey,
    comments: string,
  ) => {
    if (!canApprove) {
      alert("Only an approver or VP Quality can reject approval packages.");
      return;
    }

    if (!comments.trim()) {
      alert("Rejection comments are required.");
      return;
    }

    const confirmed = window.confirm(
      `Reject ${approvalGateLabels[gate]} and return for revision?`,
    );
    if (!confirmed) return;

    setStartingImplementation(true);
    const now = new Date().toISOString();
    const fields = approvalGateStatusFields[gate];

    const { error } = await supabase
      .from("capas")
      .update({
        [fields.status]: "rejected",
        [fields.rejectedBy]: userEmail,
        [fields.rejectedAt]: now,
        [fields.rejectionComments]: comments,
        status: fields.rejectedStatus,
      })
      .eq("id", id);

    if (error) {
      alert(error.message);
      return;
    }

    await supabase
      .from("approval_tasks")
      .update({
        task_status: "cancelled",
        cancelled_at: now,
        comments,
      })
      .eq("capa_id", id)
      .eq("approval_gate", gate)
      .eq("task_status", "pending");

    await addAuditLog(
      "approval_gate_rejected",
      `${approvalGateLabels[gate]} rejected. Comments: ${comments}`,
    );

    await notifyCapaOwner({
      title: `${approvalGateLabels[gate]} Rejected`,
      message: `${record?.capa_number || "CAPA"} ${approvalGateLabels[gate]} was rejected. Comments: ${comments}`,
      notificationType: `capa_${gate}_rejected`,
      severity: "high",
    });

    alert(`${approvalGateLabels[gate]} rejected.`);
    await refreshApprovalEngine();
  };

  const getNormalizedRiskValue = (value: any) =>
    String(value || "")
      .trim()
      .toLowerCase();

  const calculateCapaRiskLevel = (
    severityValue: any,
    occurrenceValue: any,
    detectionValue: any,
  ) => {
    const severityScore =
      getNormalizedRiskValue(severityValue) === "critical"
        ? 4
        : getNormalizedRiskValue(severityValue) === "high"
          ? 3
          : getNormalizedRiskValue(severityValue) === "medium"
            ? 2
            : getNormalizedRiskValue(severityValue) === "low"
              ? 1
              : 0;

    const occurrenceScore =
      getNormalizedRiskValue(occurrenceValue) === "high"
        ? 3
        : getNormalizedRiskValue(occurrenceValue) === "medium"
          ? 2
          : getNormalizedRiskValue(occurrenceValue) === "low"
            ? 1
            : 0;

    const detectionScore =
      getNormalizedRiskValue(detectionValue) === "low_detection"
        ? 3
        : getNormalizedRiskValue(detectionValue) === "medium_detection"
          ? 2
          : getNormalizedRiskValue(detectionValue) === "high_detection"
            ? 1
            : 0;

    const totalScore = severityScore + occurrenceScore + detectionScore;

    if (severityScore >= 4 || totalScore >= 9) return "critical";
    if (totalScore >= 7) return "high";
    if (totalScore >= 4) return "medium";
    if (totalScore > 0) return "low";

    return "";
  };

  const getEffectiveRiskLevel = () => {
    if (record?.risk_assessment_method === "manual") {
      return record?.risk_level || "";
    }

    if (record?.risk_override_enabled && record?.risk_override_level) {
      return record.risk_override_level;
    }

    return calculateCapaRiskLevel(
      record?.severity,
      record?.occurrence_rating,
      record?.detection_rating,
    );
  };

  const notifyCapaOwner = async ({
    title,
    message,
    notificationType,
    severity = "info",
  }: {
    title: string;
    message: string;
    notificationType: string;
    severity?: "info" | "medium" | "high" | "critical";
  }) => {
    const ownerEmail =
      normalizeEmail(record?.owner_email) ||
      normalizeEmail(record?.owner) ||
      normalizeEmail(userEmail);

    await createNotification({
      userEmail: ownerEmail,
      title,
      message,
      notificationType,
      severity,
      relatedRecordId: id,
      relatedModule: "capa",
      relatedUrl: `/capa/${id}`,
      createdBy: userEmail,
    });
  };

  const notifyApprovers = async ({
    title,
    message,
    notificationType,
    severity = "medium",
  }: {
    title: string;
    message: string;
    notificationType: string;
    severity?: "info" | "medium" | "high" | "critical";
  }) => {
    if (normalizeEmail(record?.investigation_approver_email)) {
      await createNotification({
        userEmail: record.investigation_approver_email,
        assignedRole: "approver",
        title,
        message,
        notificationType,
        severity,
        relatedRecordId: id,
        relatedModule: "capa",
        relatedUrl: `/my-approval-tasks`,
        createdBy: userEmail,
      });
    }

    await createRoleNotifications({
      role: "approver",
      title,
      message,
      notificationType,
      severity,
      relatedRecordId: id,
      relatedModule: "capa",
      relatedUrl: `/capa/${id}`,
      createdBy: userEmail,
    });

    await createRoleNotifications({
      role: "vp_quality",
      title,
      message,
      notificationType,
      severity,
      relatedRecordId: id,
      relatedModule: "capa",
      relatedUrl: `/capa/${id}`,
      createdBy: userEmail,
    });
  };

  const toggleProgressBar = () => {
    setShowProgressBar((current) => {
      const next = !current;
      try {
        window.localStorage.setItem(
          "capa_show_progress_bar",
          String(next),
        );
      } catch {
        // Ignore storage failures.
      }
      return next;
    });
  };

  const toggleIntelligenceBar = () => {
    setShowIntelligenceBar((current) => {
      const next = !current;
      try {
        window.localStorage.setItem(
          "capa_show_intelligence_bar",
          String(next),
        );
      } catch {
        // Ignore storage failures.
      }
      return next;
    });
  };

  const toggleSection = (key: string) => {
    setActiveSection(key);

    setExpandedSections((prev) =>
      prev.includes(key)
        ? prev.filter((section) => section !== key)
        : [...prev, key],
    );
  };

  const expandSection = (key: string) => {
    setActiveSection(key);

    setExpandedSections((prev) => (prev.includes(key) ? prev : [...prev, key]));
  };

  const updateField = (field: string, value: any) => {
    if (!canEditRecord) {
      alert(
        "Only the CAPA owner can edit this in-process record. Approved or closed records require a controlled workflow return.",
      );
      return;
    }

    setRecord((prev: any) => ({
      ...prev,
      [field]: value,
    }));
  };

  const saveField = async (field: string, value: any) => {
    if (!canEditRecord) return;

    setSavingField(field);

    const { error } = await supabase
      .from("capas")
      .update({ [field]: value || null })
      .eq("id", id);

    setSavingField("");

    if (error) {
      alert(error.message);
      return;
    }

    await addAuditLog("field_saved", `CAPA field saved: ${field}`);

    // Refresh silently after save. Do not show the loading screen here,
    // because unmounting/remounting the page while typing causes the
    // active section to collapse and the page to jump back to Initiation.
    fetchRecord();
  };

  const saveAll = async () => {
    if (!canEditRecord) {
      alert(
        "Only the CAPA owner can edit this in-process record. Approved or closed records require a controlled workflow return.",
      );
      return;
    }

    const { error } = await supabase
      .from("capas")
      .update({
        problem_description:
          record.problem_description || record.problem_statement || null,
        problem_statement:
          record.problem_description || record.problem_statement || null,
        capa_type: record.capa_type || null,
        capa_source: record.capa_source || null,
        capa_justification: record.capa_justification || null,
        product_impact: record.product_impact || null,
        process_impact: record.process_impact || null,
        detection_source: record.detection_source || null,
        capa_classification: record.capa_classification || null,

        scope_summary: record.scope_summary || null,
        affected_product: record.affected_product || null,
        affected_lot: record.affected_lot || null,
        affected_process: record.affected_process || null,
        affected_supplier: record.affected_supplier || null,
        potential_impact: record.potential_impact || null,

        interim_controls_required: record.interim_controls_required || null,
        no_interim_controls_justification:
          record.no_interim_controls_justification || null,
        containment_action: record.containment_action || null,
        containment_owner: record.containment_owner || null,
        containment_complete: record.containment_complete || null,
        containment_residual_risk: record.containment_residual_risk || null,

        investigation_objective: record.investigation_objective || null,
        evidence_reviewed: record.evidence_reviewed || null,
        investigation_findings: record.investigation_findings || null,
        investigation_summary:
          record.investigation_findings || record.investigation_summary || null,
        investigation:
          record.investigation_findings || record.investigation_summary || null,
        investigation_conclusion: record.investigation_conclusion || null,

        root_cause_method: record.root_cause_method || null,
        root_cause: record.root_cause || null,
        contributing_factors: record.contributing_factors || null,
        root_cause_verification: record.root_cause_verification || null,
        systemic_impact: record.systemic_impact || null,

        severity: record.severity || null,
        occurrence_rating: record.occurrence_rating || null,
        detection_rating: record.detection_rating || null,
        risk_assessment_method: record.risk_assessment_method || "automatic",
        risk_level:
          record.risk_assessment_method === "manual"
            ? record.risk_level || null
            : getEffectiveRiskLevel() || null,
        risk_override_enabled: record.risk_override_enabled || false,
        risk_override_level: record.risk_override_level || null,
        risk_override_justification: record.risk_override_justification || null,
        patient_safety_impact: record.patient_safety_impact || null,
        product_quality_impact: record.product_quality_impact || null,
        regulatory_impact: record.regulatory_impact || null,
        risk_rationale: record.risk_rationale || null,
        risk_assessment:
          record.risk_rationale || record.risk_assessment || null,

        corrective_action_plan: record.corrective_action_plan || null,
        action_plan: record.corrective_action_plan || null,
        corrective_action: record.corrective_action_plan || null,
        action_owner: record.action_owner || null,
        action_due_date: record.action_due_date || null,
        required_resources: record.required_resources || null,
        required_evidence: record.required_evidence || null,
        verification_method: record.verification_method || null,
        effectiveness_success_criteria:
          record.effectiveness_success_criteria || null,
        effectiveness_data_to_collect:
          record.effectiveness_data_to_collect || null,
        effectiveness_sample_size: record.effectiveness_sample_size || null,
        verification_owner: record.verification_owner || null,
        verification_due_date: record.verification_due_date || null,
        required_objective_evidence: record.required_objective_evidence || null,

        procedure_updated: record.procedure_updated || null,
        training_required: record.training_required || null,
        validation_required: record.validation_required || null,
        implementation_details: record.implementation_details || null,
        implementation: record.implementation_details || null,
        implementation_evidence:
          record.implementation_evidence ||
          record.implementation_details ||
          null,

        monitoring_method: record.monitoring_method || null,
        monitoring_period: record.monitoring_period || null,
        effectiveness_plan:
          record.monitoring_method || record.effectiveness_plan || null,
        effectiveness_check: record.effectiveness_check || null,
        effectiveness_rating: record.effectiveness_rating || null,
        effectiveness_result: record.effectiveness_rating || null,
        recurrence_detected: record.recurrence_detected || null,
        followup_capa_required: record.followup_capa_required || null,
        effectiveness_followup_action:
          record.effectiveness_followup_action || null,
      })
      .eq("id", id);

    if (error) {
      alert(error.message);
      return;
    }

    await addAuditLog("workflow_saved", "CAPA guided workflow saved.");
    alert("CAPA workflow saved.");
    fetchRecord();
  };

  const createTask = async () => {
    if (!canEditRecord) {
      alert(
        "Only the CAPA owner can edit this in-process record. Approved or closed records require a controlled workflow return.",
      );
      return;
    }

    if (implementationTaskAssignmentLocked) {
      alert(
        "Implementation task assignment is available only after action plan approval.",
      );
      return;
    }

    if (!newTask.task_title.trim()) {
      alert("Task title is required.");
      return;
    }

    const taskOwnerEmail = normalizeEmail(newTask.owner);

    if (!taskOwnerEmail) {
      alert(
        "Task owner email is required. Notifications are sent to this email address.",
      );
      return;
    }

    const { data: capaTask, error } = await supabase
      .from("capa_tasks")
      .insert({
        capa_id: id,
        task_type: newTask.task_type,
        task_title: newTask.task_title,
        task_description: newTask.task_description || null,
        owner: taskOwnerEmail,
        owner_email: taskOwnerEmail,
        due_date: newTask.due_date || null,
        status: "assigned",
        created_by: userEmail || "unknown",
        sequence_order: tasks.length + 1,
      })
      .select()
      .single();

    if (error) {
      alert(error.message);
      return;
    }

    await addAuditLog(
      "implementation_task_assigned",
      `CAPA implementation task assigned during task assignment: ${newTask.task_title}`,
    );

    setNewTask({
      task_type: "corrective_action",
      task_title: "",
      task_description: "",
      owner: "",
      due_date: "",
    });

    fetchTasks();
    fetchApprovalTasks();
  };

  const beginEditTask = (task: CapaTask) => {
    if (implementationTaskAssignmentLocked || implementationTaskExecutionStarted) {
      alert("Implementation tasks can only be edited before Start Implementation.");
      return;
    }

    setEditingTaskId(task.id);
    setEditingTask({
      task_type: task.task_type || "corrective_action",
      task_title: task.task_title || "",
      task_description: task.task_description || "",
      owner: task.owner_email || task.owner || "",
      due_date: task.due_date || "",
    });
  };

  const cancelEditTask = () => {
    setEditingTaskId(null);
    setEditingTask({
      task_type: "corrective_action",
      task_title: "",
      task_description: "",
      owner: "",
      due_date: "",
    });
  };

  const saveEditedTask = async (task: CapaTask) => {
    if (implementationTaskAssignmentLocked || implementationTaskExecutionStarted) {
      alert("Implementation tasks can only be edited before Start Implementation.");
      return;
    }

    const taskTitle = editingTask.task_title.trim();
    const taskDescription = editingTask.task_description.trim();
    const taskOwnerEmail = normalizeEmail(editingTask.owner);
    const dueDate = editingTask.due_date.trim();

    if (!taskTitle) return alert("Task title is required.");
    if (!taskDescription) return alert("Task description is required.");
    if (!taskOwnerEmail) return alert("Task owner email is required.");
    if (!dueDate) return alert("Task due date is required.");

    const { error } = await supabase
      .from("capa_tasks")
      .update({
        task_type: editingTask.task_type,
        task_title: taskTitle,
        task_description: taskDescription,
        owner: taskOwnerEmail,
        owner_email: taskOwnerEmail,
        due_date: dueDate,
      })
      .eq("id", task.id)
      .eq("capa_id", id);

    if (error) {
      alert(error.message);
      return;
    }

    await addAuditLog(
      "implementation_task_updated_before_start",
      `Implementation task updated before Start Implementation: ${taskTitle}`,
    );

    cancelEditTask();
    await fetchTasks();
  };

  const deletePlannedTask = async (task: CapaTask) => {
    if (implementationTaskAssignmentLocked || implementationTaskExecutionStarted) {
      alert("Implementation tasks can only be deleted before Start Implementation.");
      return;
    }

    const confirmed = window.confirm(
      `Delete the planned implementation task "${task.task_title || "Implementation Task"}"?\n\nThis task has not been routed to the owner and will be permanently removed from the draft implementation plan.`,
    );
    if (!confirmed) return;

    const { error } = await supabase
      .from("capa_tasks")
      .delete()
      .eq("id", task.id)
      .eq("capa_id", id);

    if (error) {
      alert(error.message);
      return;
    }

    await addAuditLog(
      "implementation_task_deleted_before_start",
      `Planned implementation task deleted before Start Implementation: ${task.task_title || task.id}`,
    );

    if (editingTaskId === task.id) cancelEditTask();
    await fetchTasks();
  };

  const startImplementation = async () => {
    if (implementationTaskAssignmentLocked) {
      alert("Implementation can only be started from the active Implementation Task Assignment phase.");
      return;
    }

    if (tasks.length === 0) {
      alert("Add at least one implementation task before starting Implementation.");
      return;
    }

    const incompleteAssignments = tasks.filter(
      (task) =>
        !String(task.task_title || "").trim() ||
        !String(task.task_description || "").trim() ||
        !normalizeEmail(task.owner_email || task.owner) ||
        !String(task.due_date || "").trim(),
    );

    if (incompleteAssignments.length > 0) {
      alert(
        "Every implementation task must include a title, description, owner email, and due date before Implementation can begin.",
      );
      return;
    }

    const confirmed = window.confirm(
      "Start Implementation?\n\nTask assignment will become read-only and assigned task owners will be notified.",
    );
    if (!confirmed) return;

    const now = new Date().toISOString();
    const { data: existingCentralTasks } = await supabase
      .from("approval_tasks")
      .select("capa_task_id")
      .eq("entity_type", "capa")
      .eq("entity_id", id)
      .eq("task_type", "capa_implementation_task");

    const existingTaskIds = new Set(
      (existingCentralTasks || [])
        .map((item: any) => String(item.capa_task_id || ""))
        .filter(Boolean),
    );

    const tasksToActivate = tasks.filter((task) => !existingTaskIds.has(task.id));
    let insertedCentralTasks: any[] = [];

    if (tasksToActivate.length > 0) {
      const centralRows = tasksToActivate.map((task) => ({
        entity_type: "capa",
        entity_id: id,
        record_number: record?.capa_number || null,
        task_type: "capa_implementation_task",
        task_title: task.task_title,
        required_function: task.task_title,
        due_date: task.due_date,
        assigned_to_email: normalizeEmail(task.owner_email || task.owner),
        assigned_by_email: userEmail || "unknown",
        status: "pending",
        required: true,
        comments:
          task.task_description ||
          `Please complete the assigned CAPA implementation task for ${record?.capa_number || "this CAPA"}.`,
        capa_task_id: task.id,
      }));

      const { data, error } = await supabase
        .from("approval_tasks")
        .insert(centralRows)
        .select();

      if (error) {
        setStartingImplementation(false);
        alert(error.message);
        return;
      }
      insertedCentralTasks = data || [];
    }

    const { error: taskStatusError } = await supabase
      .from("capa_tasks")
      .update({ status: "open" })
      .eq("capa_id", id)
      .in("status", ["assigned", "draft"]);

    if (taskStatusError) {
      setStartingImplementation(false);
      alert(taskStatusError.message);
      return;
    }

    const { error: capaError } = await supabase
      .from("capas")
      .update({ status: "implementation" })
      .eq("id", id);

    if (capaError) {
      setStartingImplementation(false);
      alert(capaError.message);
      return;
    }

    for (const task of tasks) {
      const taskOwnerEmail = normalizeEmail(task.owner_email || task.owner);
      if (!taskOwnerEmail) continue;
      const centralTask = insertedCentralTasks.find(
        (item: any) => String(item.capa_task_id || "") === task.id,
      );

      await createNotification({
        userEmail: taskOwnerEmail,
        title: "CAPA Implementation Task Activated",
        message: `Implementation has started. Complete the assigned task: ${task.task_title || "CAPA task"}`,
        notificationType: "capa_implementation_task_activated",
        severity: "medium",
        relatedRecordId: id,
        relatedModule: "capa",
        relatedUrl: centralTask?.id
          ? `/capa/${id}?implementationTaskId=${encodeURIComponent(centralTask.id)}`
          : "/my-approval-tasks",
        createdBy: userEmail,
        deduplicationKey: `CAPA_IMPLEMENTATION_STARTED_${id}_${task.id}_${taskOwnerEmail}`,
      });

      if (centralTask?.id) {
        await supabase.from("notification_queue").insert({
          recipient_email: taskOwnerEmail,
          subject: `CAPA implementation started: ${record?.capa_number || "CAPA"}`,
          body: `Implementation has started for ${record?.capa_number || "this CAPA"}. Open your assigned implementation task from My Workspace to complete it within the CAPA.`,
          entity_type: "capa",
          entity_id: id,
          task_id: centralTask.id,
          status: "pending",
        });
      }
    }

    await addAuditLog(
      "implementation_started",
      `Implementation Task Assignment completed with ${tasks.length} assigned task(s). Implementation started on ${now}.`,
    );

    alert("Implementation started. Task assignment is now read-only and task owners were notified.");
    await Promise.all([fetchRecord(), fetchTasks(), fetchApprovalTasks()]);
    setStartingImplementation(false);
    expandSection("implementation");
  };

  const updateTaskStatus = async (task: CapaTask, status: string) => {
    if (implementationLocked) {
      alert("Task execution is available only after Implementation has started.");
      return;
    }

    if (!canEditRecord) {
      alert(
        "Only the CAPA owner can edit this in-process record. Approved or closed records require a controlled workflow return.",
      );
      return;
    }

    const { error } = await supabase
      .from("capa_tasks")
      .update({ status })
      .eq("id", task.id);

    if (error) {
      alert(error.message);
      return;
    }

    await addAuditLog(
      "task_status_changed",
      `CAPA task status changed to ${status}: ${task.task_title}`,
    );

    if (status === "blocked" || status === "pending_review") {
      await createNotification({
        userEmail:
          normalizeEmail(task.owner_email) || normalizeEmail(task.owner),
        title:
          status === "blocked"
            ? "CAPA Task Blocked"
            : "CAPA Task Pending Review",
        message: `Task "${task.task_title}" is now ${status}.`,
        notificationType:
          status === "blocked" ? "task_blocked" : "task_pending_review",
        severity: status === "blocked" ? "high" : "medium",
        relatedRecordId: id,
        relatedModule: "capa",
        relatedUrl: `/my-approval-tasks`,
        createdBy: userEmail,
      });
    }

    fetchTasks();
  };

  const completeTask = async (task: CapaTask) => {
    const assignment = getAssignedImplementationTask(task);
    if (!assignment || completingTaskId) {
      alert("Only the assigned employee with CAPA task completion permission can complete this pending implementation task.");
      return;
    }

    const evidence = (taskEvidence[task.id] || "").trim();
    if (!evidence) {
      alert("Completion evidence is required before task completion.");
      return;
    }

    if (normalizeEmail(taskSignatureEmails[task.id]) !== currentUserEmail) {
      alert("Electronic signature email must match the logged-in user.");
      return;
    }

    const signatureMeaning = "I confirm this CAPA task was completed and completion evidence was reviewed.";
    if (!window.confirm(`Electronic Signature:\n\n${signatureMeaning}`)) return;
    const files = taskReviewRequired ? taskEvidenceFiles[task.id] || [] : [];
    if (files.some(file => file.size > 25 * 1024 * 1024)) {
      alert("Each implementation attachment must be 25 MB or smaller."); return;
    }
    setCompletingTaskId(task.id);
    const attachments: TaskEvidenceFile[] = [];
    let submitted = false;
    try {
      const now = new Date().toISOString();
      for (const file of files) {
        const safeName = file.name.replace(/[^a-zA-Z0-9._-]/g, "_");
        const path = `${id}/${assignment.id}/${crypto.randomUUID()}-${safeName}`;
        const uploaded = await supabase.storage.from("capa-task-evidence").upload(path, file, { upsert: false });
        if (uploaded.error) throw uploaded.error;
        attachments.push({ name: file.name, path, uploaded_at: now, uploaded_by: currentUserEmail });
      }
      // Complete the central assignment; the existing database trigger syncs
      // the corresponding capa_tasks row. Do not edit the parent CAPA.
      const { data, error } = await supabase
        .from("approval_tasks")
        .update({
          status: "completed",
          completion_comment: evidence,
          approver_comment: evidence,
          ...(taskReviewRequired ? { task_attachments: attachments } : {}),
          signature_meaning: signatureMeaning,
          completed_by: currentUserEmail,
          completed_at: now,
          signed_by: currentUserEmail,
          signed_at: now,
        })
        .eq("id", assignment.id)
        .eq("entity_type", "capa")
        .eq("entity_id", id)
        .eq("capa_task_id", task.id)
        .eq("task_type", "capa_implementation_task")
        .eq("assigned_to_email", currentUserEmail)
        .eq("status", "pending")
        .select("id");

      if (error) { alert(error.message); return; }
      if (!data || data.length !== 1) {
        alert("The task was not completed. Its assignment or permission may have changed.");
        await Promise.all([fetchTasks(), fetchApprovalTasks()]);
        return;
      }
      submitted = true;
      if (taskReviewRequired && recordOwnerEmail) {
        try {
          await createNotification({ userEmail: recordOwnerEmail, title: "CAPA Implementation Task Ready for Review",
            message: `Task "${task.task_title}" was submitted for your acceptance.`, notificationType: "capa_implementation_task_ready_for_review",
            severity: "medium", relatedRecordId: id, relatedModule: "capa", relatedUrl: `/capa/${id}`, createdBy: currentUserEmail });
        } catch (e) { console.warn("Task submission notification failed", e); }
      }
      await addAuditLog("task_completed_signed", `CAPA task completed with electronic signature: ${task.task_title}`);
      setTaskEvidenceFiles((prev) => ({ ...prev, [task.id]: [] }));
      setTaskEvidence((prev) => ({ ...prev, [task.id]: "" }));
      setTaskSignatureEmails((prev) => ({ ...prev, [task.id]: "" }));
      await Promise.all([fetchTasks(), fetchApprovalTasks(), fetchRecord()]);
      alert(taskReviewRequired ? "Task submitted for CAPA Owner review." : "Task completed.");
    } catch (error: any) {
      alert(error?.message || "Unable to submit implementation evidence.");
    } finally {
      if (!submitted && attachments.length) await supabase.storage.from("capa-task-evidence").remove(attachments.map(file => file.path));
      setCompletingTaskId("");
    }
  };

  const reviewImplementationTask = async (task: CapaTask, decision: "accepted" | "rejected", comment: string, email: string) => {
    const assignment = getTaskSubmissions(task)[0];
    if (!assignment || !canReviewTask(task) || reviewingTaskId) return;
    if (normalizeEmail(email) !== currentUserEmail) { alert("Electronic signature email must match the logged-in user."); return; }
    if (decision === "rejected" && !comment.trim()) { alert("Rejection rationale is required."); return; }
    if (!window.confirm(decision === "accepted" ? "Electronically sign and accept this implementation task?" : "Electronically sign and return this task for correction?")) return;
    setReviewingTaskId(task.id);
    try {
      const { data, error } = await supabase.rpc("qualisphere_review_capa_implementation_task", {
        p_assignment_id: assignment.id, p_decision: decision, p_comment: comment, p_signature_email: email,
      });
      if (error) { alert(error.message); return; }
      if (decision === "rejected") {
        try {
          await createNotification({ userEmail: assignment.assigned_to_email || "", title: "CAPA Implementation Task Returned",
            message: `Task "${task.task_title}" was returned for correction: ${comment}`,
            notificationType: "capa_implementation_task_returned", severity: "high", relatedRecordId: id, relatedModule: "capa",
            relatedUrl: `/capa/${id}?implementationTaskId=${encodeURIComponent(String(data))}`, createdBy: currentUserEmail });
        } catch (e) { console.warn("Task return notification failed", e); }
      }
      await Promise.all([fetchTasks(), fetchApprovalTasks(), fetchAuditHistory(), fetchRecord()]);
      if (decision === "accepted") expandSection("implementationapproval");
      alert(decision === "accepted" ? "Task accepted." : "Task returned to its owner for correction.");
    } finally { setReviewingTaskId(""); }
  };

  const submitInitiationApproval = async () => {
    if (!canEditRecord) return;

    if (!record?.problem_description && !record?.problem_statement) {
      return alert("Problem statement is required before initiation approval.");
    }

    if (!record?.capa_justification) {
      return alert(
        "CAPA justification is required before initiation approval.",
      );
    }

    if (!record?.capa_type) {
      return alert("CAPA type is required before initiation approval.");
    }

    await saveAll();

    const submitted = await submitGateForApproval(
      "initiation",
      initiationApprovalComments,
    );
    if (submitted) {
      alert("CAPA initiation package submitted for approval.");
    }
  };

  const approveInitiation = async () => {
    await completeGateApproval("initiation", initiationApprovalComments);
  };
  const rejectInitiation = async () => {
    await rejectGateApproval("initiation", initiationApprovalComments);
  };
  const submitInvestigationApproval = async () => {
    if (!canEditRecord) return;

    if (!initiationApproved)
      return alert(
        "Initiation approval is required before investigation approval.",
      );
    if (!record?.scope_summary) return alert("Scope summary is required.");
    if (!record?.interim_controls_required)
      return alert("Interim Controls Required must be answered.");
    if (
      record?.interim_controls_required === "yes" &&
      !record?.containment_action
    ) {
      return alert(
        "Interim control description is required when interim controls are required.",
      );
    }
    if (
      record?.interim_controls_required === "no" &&
      !record?.no_interim_controls_justification
    ) {
      return alert("Rationale for no interim controls is required.");
    }
    if (!record?.investigation_findings && !record?.investigation_summary) {
      return alert("Investigation findings are required.");
    }
    if (!record?.root_cause) return alert("Root cause is required.");
    if (!record?.severity) return alert("Severity is required.");
    if (!getEffectiveRiskLevel()) return alert("Risk level is required.");
    if (!record?.risk_rationale && !record?.risk_assessment) {
      return alert("Risk rationale is required.");
    }

    await saveAll();

    const submitted = await submitGateForApproval(
      "investigation",
      investigationApprovalComments,
    );
    if (submitted) {
      alert("Investigation package submitted for approval.");
    }
  };

  const approveInvestigation = async () => {
    await completeGateApproval("investigation", investigationApprovalComments);
  };
  const rejectInvestigation = async () => {
    await rejectGateApproval("investigation", investigationApprovalComments);
  };
  const submitActionPlanApproval = async () => {
    if (!canEditRecord) return;

    if (!investigationApproved) {
      return alert(
        "Investigation approval is required before action plan approval.",
      );
    }

    if (!record?.corrective_action_plan) {
      return alert("Action plan is required.");
    }

    if (!record?.action_owner) {
      return alert("Action owner is required.");
    }

    if (!record?.action_due_date) {
      return alert("Action due date is required.");
    }

    if (!record?.verification_method) {
      return alert("Verification method is required.");
    }

    await saveAll();

    const submitted = await submitGateForApproval(
      "action_plan",
      actionPlanApprovalComments,
    );
    if (submitted) {
      alert("Action plan package submitted for approval.");
    }
  };

  const approveActionPlan = async () => {
    await completeGateApproval("action_plan", actionPlanApprovalComments);
  };
  const rejectActionPlan = async () => {
    await rejectGateApproval("action_plan", actionPlanApprovalComments);
  };

  const saveImplementationVerification = async (field: string, value: string) => {
    if (!implementationVerificationEditable || savingField) return;
    setSavingField(field);
    try {
      const { error } = await supabase.from("capas").update({ [field]: value || null }).eq("id", id);
      if (error) { alert(error.message); return; }
      setRecord((prev: any) => ({ ...prev, [field]: value || null }));
      await addAuditLog("implementation_verification_saved", `${field}: ${value || "not selected"}`);
      await fetchRecord();
    } finally {
      setSavingField("");
    }
  };

  const submitImplementationApproval = async () => {
    if (!canEditRecord) return;

    if (taskReviewRequired && !allTasksAccepted) return alert("All assigned implementation tasks must be accepted before formal Implementation Approval.");
    if (implementationVerificationRequired && (savingField || !implementationVerificationComplete)) {
      return alert("Confirm all implementation verification items as Yes or N/A before formal Implementation Approval.");
    }
    if (!record?.implemented_by) {
      return alert(
        "Implementation must be completed before it can be submitted for approval.",
      );
    }

    if (!record?.implementation_details) {
      return alert("Implementation evidence is required.");
    }

    if (tasks.length === 0 || tasks.some((task) => task.status !== "complete")) {
      return alert(
        "All assigned implementation tasks must be complete before Implementation Approval.",
      );
    }

    await saveAll();

    const submitted = await submitGateForApproval(
      "implementation",
      implementationApprovalComments,
    );

    if (submitted) {
      alert("Implementation package submitted for approval.");
    }
  };

  const approveImplementation = async () => {
    await completeGateApproval(
      "implementation",
      implementationApprovalComments,
    );
  };

  const rejectImplementation = async () => {
    await rejectGateApproval(
      "implementation",
      implementationApprovalComments,
    );
  };

  const submitEffectivenessPlanApproval = async () => {
    if (!canEditRecord) return;

    if (!implementationApproved) {
      return alert(
        "Implementation Approval is required before Effectiveness Plan approval.",
      );
    }

    if (
      !record?.verification_method &&
      !record?.monitoring_method &&
      !record?.effectiveness_plan
    ) {
      return alert("Verification method is required.");
    }

    if (!record?.effectiveness_success_criteria) {
      return alert("Success criteria are required.");
    }

    if (!record?.verification_owner) {
      return alert("Verification owner is required.");
    }

    if (!record?.verification_due_date) {
      return alert("Verification due date is required.");
    }

    await saveAll();

    const submitted = await submitGateForApproval(
      "effectiveness_plan",
      effectivenessPlanApprovalComments,
    );

    if (submitted) {
      alert("Effectiveness plan package submitted for approval.");
    }
  };

  const approveEffectivenessPlan = async () => {
    await completeGateApproval(
      "effectiveness_plan",
      effectivenessPlanApprovalComments,
    );
  };

  const rejectEffectivenessPlan = async () => {
    await rejectGateApproval(
      "effectiveness_plan",
      effectivenessPlanApprovalComments,
    );
  };

  const completeGateApproval = async (
    _gate: ApprovalGateKey,
    _comments: string,
  ) => {
    alert("CAPA approvals are completed from My Approval Tasks.");
  };

  const normalizeEvidenceAttachments = (value: any): EvidenceAttachment[] => {
    if (Array.isArray(value)) {
      return value.filter(
        (item: any) =>
          item &&
          typeof item === "object" &&
          String(item.url || "").trim(),
      );
    }

    if (typeof value === "string" && value.trim()) {
      try {
        const parsed = JSON.parse(value);
        return Array.isArray(parsed)
          ? parsed.filter(
              (item: any) =>
                item &&
                typeof item === "object" &&
                String(item.url || "").trim(),
            )
          : [];
      } catch {
        return [];
      }
    }

    return [];
  };

  const uploadSupportingEvidenceFiles = async ({
    files,
    phase,
    field,
    locked,
    auditAction,
  }: {
    files: FileList | null;
    phase: "initiation" | "root_cause";
    field: "initiation_supporting_evidence" | "root_cause_supporting_evidence";
    locked: boolean;
    auditAction: string;
  }) => {
    const selectedFiles = Array.from(files || []);
    if (selectedFiles.length === 0) return;

    if (locked) {
      alert("Supporting evidence attachments cannot be changed while this phase is locked.");
      return;
    }

    const maxFileSize = 25 * 1024 * 1024;
    const oversizedFiles = selectedFiles.filter((file) => file.size > maxFileSize);

    if (oversizedFiles.length > 0) {
      alert(
        `Each attachment must be 25 MB or smaller.\n\nToo large:\n${oversizedFiles
          .map((file) => file.name)
          .join("\n")}`,
      );
      return;
    }

    setUploadingSupportingEvidencePhase(phase);

    const uploadedPaths: string[] = [];

    try {
      const existingAttachments = normalizeEvidenceAttachments(record?.[field]);
      const newAttachments: EvidenceAttachment[] = [];

      for (const file of selectedFiles) {
        const safeName = file.name.replace(/[^a-zA-Z0-9._-]/g, "_");
        const filePath = `${id}/${phase}/${Date.now()}-${crypto.randomUUID()}-${safeName}`;

        const { error: uploadError } = await supabase.storage
          .from("capa-evidence")
          .upload(filePath, file, {
            cacheControl: "3600",
            upsert: false,
            contentType: file.type || undefined,
          });

        if (uploadError) throw uploadError;
        uploadedPaths.push(filePath);

        const { data: publicUrlData } = supabase.storage
          .from("capa-evidence")
          .getPublicUrl(filePath);

        newAttachments.push({
          name: file.name,
          path: filePath,
          url: publicUrlData.publicUrl,
          uploaded_at: new Date().toISOString(),
          uploaded_by: userEmail || "unknown",
        });
      }

      const updatedAttachments = [...existingAttachments, ...newAttachments];

      const { error: updateError } = await supabase
        .from("capas")
        .update({ [field]: updatedAttachments })
        .eq("id", id);

      if (updateError) {
        if (uploadedPaths.length > 0) {
          await supabase.storage.from("capa-evidence").remove(uploadedPaths);
        }
        throw updateError;
      }

      setRecord((prev: any) =>
        prev ? { ...prev, [field]: updatedAttachments } : prev,
      );

      await addAuditLog(
        auditAction,
        `${newAttachments.length} supporting evidence file(s) attached: ${newAttachments
          .map((attachment) => attachment.name)
          .join(", ")}`,
      );
    } catch (error: any) {
      alert(error?.message || "Unable to upload the supporting evidence attachment(s).");
    } finally {
      setUploadingSupportingEvidencePhase("");
    }
  };

  const removeSupportingEvidenceFile = async ({
    attachment,
    phase,
    field,
    locked,
    auditAction,
  }: {
    attachment: EvidenceAttachment;
    phase: "initiation" | "root_cause";
    field: "initiation_supporting_evidence" | "root_cause_supporting_evidence";
    locked: boolean;
    auditAction: string;
  }) => {
    if (locked) {
      alert("Supporting evidence attachments cannot be changed while this phase is locked.");
      return;
    }

    const confirmed = window.confirm(
      `Remove "${attachment.name}" from this CAPA phase?`,
    );
    if (!confirmed) return;

    setUploadingSupportingEvidencePhase(phase);

    try {
      const existingAttachments = normalizeEvidenceAttachments(record?.[field]);
      const updatedAttachments = existingAttachments.filter(
        (item) => item.path !== attachment.path,
      );

      const { error: updateError } = await supabase
        .from("capas")
        .update({ [field]: updatedAttachments })
        .eq("id", id);

      if (updateError) throw updateError;

      if (attachment.path) {
        const { error: storageError } = await supabase.storage
          .from("capa-evidence")
          .remove([attachment.path]);

        if (storageError) {
          console.warn(
            "The CAPA record was updated, but the storage object could not be removed:",
            storageError.message,
          );
        }
      }

      setRecord((prev: any) =>
        prev ? { ...prev, [field]: updatedAttachments } : prev,
      );

      await addAuditLog(
        auditAction,
        `Supporting evidence file removed: ${attachment.name}`,
      );
    } catch (error: any) {
      alert(error?.message || "Unable to remove the supporting evidence attachment.");
    } finally {
      setUploadingSupportingEvidencePhase("");
    }
  };

  const renderSupportingEvidenceField = ({
    label,
    phase,
    field,
    locked,
    helperText,
  }: {
    label: string;
    phase: "initiation" | "root_cause";
    field: "initiation_supporting_evidence" | "root_cause_supporting_evidence";
    locked: boolean;
    helperText: string;
  }) => {
    const attachments = normalizeEvidenceAttachments(record?.[field]);
    const uploading = uploadingSupportingEvidencePhase === phase;

    return (
      <Field label={label}>
        <input
          type="file"
          multiple
          accept=".pdf,.doc,.docx,.xls,.xlsx,.csv,.txt,.jpg,.jpeg,.png,.tif,.tiff"
          disabled={locked || uploading}
          onChange={(event) => {
            void uploadSupportingEvidenceFiles({
              files: event.target.files,
              phase,
              field,
              locked,
              auditAction: `${phase}_supporting_evidence_attached`,
            });
            event.currentTarget.value = "";
          }}
          style={inputStyle(locked || uploading)}
        />

        <div style={helperTextStyle}>
          {helperText} Multiple files are allowed. Maximum 25 MB per file.
        </div>

        {uploading ? <p style={subtleText}>Uploading attachment(s)...</p> : null}

        {attachments.length > 0 ? (
          <div style={{ display: "grid", gap: "8px", marginTop: "10px" }}>
            {attachments.map((attachment, index) => (
              <div
                key={`${attachment.path}-${index}`}
                style={{
                  display: "flex",
                  alignItems: "center",
                  justifyContent: "space-between",
                  gap: "12px",
                  flexWrap: "wrap",
                  border: "1px solid #e5e7eb",
                  borderRadius: "10px",
                  padding: "9px 11px",
                  background: "#f8fafc",
                }}
              >
                <a href={attachment.url} target="_blank" rel="noreferrer">
                  {attachment.name || `Attachment ${index + 1}`}
                </a>

                {!locked ? (
                  <button
                    type="button"
                    onClick={() =>
                      void removeSupportingEvidenceFile({
                        attachment,
                        phase,
                        field,
                        locked,
                        auditAction: `${phase}_supporting_evidence_removed`,
                      })
                    }
                    disabled={uploading}
                    style={{
                      border: "1px solid #fecaca",
                      background: "#ffffff",
                      color: "#b91c1c",
                      borderRadius: "8px",
                      padding: "5px 9px",
                      fontWeight: 800,
                      cursor: uploading ? "not-allowed" : "pointer",
                    }}
                  >
                    Remove
                  </button>
                ) : null}
              </div>
            ))}
          </div>
        ) : (
          <p style={subtleText}>No supporting evidence files attached.</p>
        )}
      </Field>
    );
  };

  const uploadImplementationEvidenceFile = async (file: File | null) => {
    if (!file) return;

    if (implementationLocked) {
      alert("Implementation evidence attachments cannot be changed while Implementation is locked.");
      return;
    }

    const maxFileSize = 25 * 1024 * 1024;
    if (file.size > maxFileSize) {
      alert("The attachment must be 25 MB or smaller.");
      return;
    }

    setUploadingImplementationEvidence(true);

    try {
      const safeName = file.name.replace(/[^a-zA-Z0-9._-]/g, "_");
      const filePath = `${id}/implementation/${Date.now()}-${crypto.randomUUID()}-${safeName}`;

      const { error: uploadError } = await supabase.storage
        .from("capa-evidence")
        .upload(filePath, file, {
          cacheControl: "3600",
          upsert: false,
          contentType: file.type || undefined,
        });

      if (uploadError) throw uploadError;

      const { data: publicUrlData } = supabase.storage
        .from("capa-evidence")
        .getPublicUrl(filePath);

      const attachmentUrl = publicUrlData.publicUrl;

      const { error: updateError } = await supabase
        .from("capas")
        .update({
          implementation_evidence_file_name: file.name,
          implementation_evidence_file_path: filePath,
          implementation_evidence_file_url: attachmentUrl,
        })
        .eq("id", id);

      if (updateError) {
        await supabase.storage.from("capa-evidence").remove([filePath]);
        throw updateError;
      }

      setRecord((prev: any) =>
        prev
          ? {
              ...prev,
              implementation_evidence_file_name: file.name,
              implementation_evidence_file_path: filePath,
              implementation_evidence_file_url: attachmentUrl,
            }
          : prev,
      );

      await addAuditLog(
        "implementation_evidence_attached",
        `Implementation evidence file attached: ${file.name}`,
      );
    } catch (error: any) {
      alert(error?.message || "Unable to upload the implementation evidence attachment.");
    } finally {
      setUploadingImplementationEvidence(false);
    }
  };

  const markImplemented = async () => {
    if (implementationLocked) {
      alert(
        record?.implemented_by
          ? "Implementation is already complete and locked."
          : "Implementation is locked until action plan approval is complete.",
      );
      return;
    }

    if (!actionPlanApproved) {
      return alert("Action plan approval is required before implementation.");
    }

    if (!record?.corrective_action_plan) {
      return alert("Action plan is required.");
    }

    if (tasks.length === 0 || tasks.some((task) => task.status !== "complete")) {
      return alert("All assigned implementation tasks must be completed before Implementation can be marked complete.");
    }

    if (taskReviewRequired && !allTasksAccepted) return alert("All implementation tasks must be accepted by the CAPA owner.");
    if (!taskReviewRequired && !record?.implementation_details) {
      return alert("Implementation evidence is required.");
    }
    const acceptedEvidence = taskReviewRequired ? tasks.map(task =>
      `${task.task_title || "Implementation Task"} — ${task.completion_evidence || ""}`
    ).join("\n\n") : "";

    await saveAll();

    const now = new Date().toISOString();

    const { error } = await supabase
      .from("capas")
      .update({
        implemented_by: userEmail || "unknown",
        implemented_at: now,
        ...(taskReviewRequired ? { implementation_details: acceptedEvidence, implementation_evidence: acceptedEvidence, implementation: acceptedEvidence } : {}),
        implementation_approval_status: "not_submitted",
        status: "implementation_review",
      })
      .eq("id", id);

    if (error) {
      alert(error.message);
      return;
    }

    await addAuditLog(
      "implementation_completed",
      "CAPA implementation completed and is ready for formal Implementation Approval.",
    );

    alert("Implementation marked complete. Configure approvers and submit the Implementation package for approval.");
    fetchRecord();
  };

  const incompleteTasks = tasks.filter((task) => task.status !== "complete");
  const overdueTasks = tasks.filter((task) => isTaskOverdue(task));
  const tasksComplete = tasks.length > 0 && incompleteTasks.length === 0;

  const submitClosureApproval = async () => {
    if (!canEditRecord) return;

    if (!investigationApproved) {
      alert("Investigation approval is required before closure.");
      return;
    }

    if (!actionPlanApproved) {
      alert("Action plan approval is required before closure.");
      return;
    }

    if (!record?.implemented_by) {
      alert("Implementation must be formally marked complete before closure.");
      return;
    }

    if (!effectivenessPlanApproved) {
      alert("Effectiveness plan approval is required before closure.");
      return;
    }

    if (!tasksComplete) {
      alert(
        "All CAPA execution tasks must be completed before closure approval.",
      );
      return;
    }

    if (!record?.effectiveness_rating) {
      return alert("Effectiveness rating is required.");
    }

    if (!record?.effectiveness_check) {
      return alert("Effectiveness results are required.");
    }

    if (
      (record.effectiveness_rating === "partially_effective" ||
        record.effectiveness_rating === "not_effective") &&
      !record.effectiveness_followup_action
    ) {
      alert(
        "Follow-up action is required for partially effective or not effective CAPAs.",
      );
      return;
    }

    await saveAll();

    const submitted = await submitGateForApproval(
      "closure",
      closureApprovalComments,
    );
    if (submitted) {
      alert("CAPA submitted for closure approval.");
    }
  };

  const approveClosure = async () => {
    if (!tasksComplete) {
      alert(
        "All CAPA execution tasks must be completed before closure approval.",
      );
      return;
    }

    await completeGateApproval("closure", closureApprovalComments);
  };
  const rejectClosure = async () => {
    await rejectGateApproval("closure", closureApprovalComments);
  };
  const reassignCapaOwnerBeforeInitiationApproval = async () => {
    if (!canManageOwnerBeforeInitiationApproval) {
      alert("You do not have permission to change the CAPA owner.");
      return;
    }

    const normalizedNewOwner = String(newOwnerEmail || "")
      .trim()
      .toLowerCase();

    if (!normalizedNewOwner) {
      alert("Select a new CAPA owner.");
      return;
    }

    if (normalizedNewOwner === recordOwnerEmail) {
      alert("The new owner must be different from the current owner.");
      return;
    }

    const { data: validOwners, error: ownerValidationError } = await supabase.rpc(
      "qualisphere_capa_authorized_users", { p_purpose: "owner" },
    );

    if (ownerValidationError) {
      alert(ownerValidationError.message);
      return;
    }

    if (!(validOwners || []).some((candidate: any) => String(candidate.user_email || "").trim().toLowerCase() === normalizedNewOwner)) {
      alert("CAPA Owner must be an active employee authorized for CAPA ownership in this Company Account.");
      setNewOwnerEmail("");
      return;
    }

    const administrativeOverride =
      !isRecordOwner && canAdministrativelyReassign;

    if (administrativeOverride) {
      if (!ownerReassignmentReason.trim()) {
        alert("Reason for administrative reassignment is required.");
        return;
      }

      if (
        String(ownerSignatureEmail || "")
          .trim()
          .toLowerCase() !== currentUserEmail
      ) {
        alert("Electronic signature email does not match the logged-in user.");
        return;
      }

      const confirmed = window.confirm(
        "Electronic Signature:\n\nI authorize this administrative CAPA ownership reassignment.",
      );

      if (!confirmed) return;
    }

    setReassigningOwner(true);

    const { error } = await supabase
      .from("capas")
      .update({
        owner: normalizedNewOwner,
        owner_email: normalizedNewOwner,
      })
      .eq("id", id);

    setReassigningOwner(false);

    if (error) {
      setNewOwnerEmail("");
      alert(error.message);
      return;
    }

    const auditDetails = administrativeOverride
      ? `CAPA ownership administratively reassigned from ${recordOwnerEmail || "unassigned"} to ${normalizedNewOwner}. Reason: ${ownerReassignmentReason.trim()}. Electronic signature verified for ${currentUserEmail}.`
      : `CAPA ownership reassigned from ${recordOwnerEmail || "unassigned"} to ${normalizedNewOwner}.`;

    await addAuditLog(
      administrativeOverride
        ? "capa_owner_administratively_reassigned"
        : "capa_owner_reassigned",
      auditDetails,
    );

    setNewOwnerEmail("");
    setOwnerReassignmentReason("");
    alert("CAPA ownership reassigned.");
    await fetchRecord();
  };

  const returnCapaToPreviousPhase = async () => {
    if (!canReturnCapaWorkflow) {
      alert(
        "Only a CAPA Coordinator, CAPA Administrator, or VP Quality may return an approved CAPA to an earlier phase.",
      );
      return;
    }

    if (!returnTargetPhase) {
      alert("Select the phase to which the CAPA should be returned.");
      return;
    }

    if (!workflowReturnReason.trim()) {
      alert("Workflow return rationale is required.");
      return;
    }

    if (
      String(workflowReturnSignatureEmail || "")
        .trim()
        .toLowerCase() !== currentUserEmail
    ) {
      alert("Electronic signature email does not match the logged-in user.");
      return;
    }

    const confirmed = window.confirm(
      "Electronic Signature:\n\nI authorize this controlled CAPA workflow return and understand that downstream approvals and pending work will be invalidated as applicable.",
    );

    if (!confirmed) return;

    const now = new Date().toISOString();
    const signatureDateDisplay = formatCapaApprovalDateTime(now);
    const workflowReturnSignatureMeaning = `I authorize this controlled CAPA workflow return and understand that downstream approvals and pending work will be invalidated as applicable. Electronically signed by ${currentUserEmail} on ${signatureDateDisplay}.`;

    const targetConfiguration: Record<string, any> = {
      initiation: {
        status: "initiation",
        initiation_approval_status: "not_submitted",
        initiation_submitted_by: null,
        initiation_submitted_at: null,
        initiation_approved_by: null,
        initiation_approved_at: null,
        initiation_approval_comments: null,
        investigation_approval_status: "not_submitted",
        action_plan_approval_status: "not_submitted",
        implementation_approval_status: "not_submitted",
        effectiveness_plan_approval_status: "not_submitted",
        closure_approval_status: "not_submitted",
        implemented_by: null,
        implemented_at: null,
      },
      evaluation: {
        status: "evaluation",
        investigation_approval_status: "not_submitted",
        investigation_submitted_by: null,
        investigation_submitted_at: null,
        investigation_approved_by: null,
        investigation_approved_at: null,
        investigation_approval_comments: null,
        action_plan_approval_status: "not_submitted",
        implementation_approval_status: "not_submitted",
        effectiveness_plan_approval_status: "not_submitted",
        closure_approval_status: "not_submitted",
        implemented_by: null,
        implemented_at: null,
      },
      investigation: {
        status: "investigation",
        investigation_approval_status: "not_submitted",
        investigation_submitted_by: null,
        investigation_submitted_at: null,
        investigation_approved_by: null,
        investigation_approved_at: null,
        investigation_approval_comments: null,
        action_plan_approval_status: "not_submitted",
        implementation_approval_status: "not_submitted",
        effectiveness_plan_approval_status: "not_submitted",
        closure_approval_status: "not_submitted",
        implemented_by: null,
        implemented_at: null,
      },
      action_plan: {
        status: "action_plan",
        action_plan_approval_status: "not_submitted",
        action_plan_submitted_by: null,
        action_plan_submitted_at: null,
        action_plan_approved_by: null,
        action_plan_approved_at: null,
        action_plan_approval_comments: null,
        implementation_approval_status: "not_submitted",
        effectiveness_plan_approval_status: "not_submitted",
        closure_approval_status: "not_submitted",
        implemented_by: null,
        implemented_at: null,
      },
      implementation_task_assignment: {
        status: "implementation_task_assignment",
        implementation_approval_status: "not_submitted",
        implementation_submitted_by: null,
        implementation_submitted_at: null,
        implementation_approved_by: null,
        implementation_approved_at: null,
        implementation_approval_comments: null,
        effectiveness_plan_approval_status: "not_submitted",
        effectiveness_plan_submitted_by: null,
        effectiveness_plan_submitted_at: null,
        effectiveness_plan_approved_by: null,
        effectiveness_plan_approved_at: null,
        effectiveness_plan_approval_comments: null,
        closure_approval_status: "not_submitted",
        implemented_by: null,
        implemented_at: null,
      },
      implementation: {
        status: "implementation",
        implementation_approval_status: "not_submitted",
        implementation_submitted_by: null,
        implementation_submitted_at: null,
        implementation_approved_by: null,
        implementation_approved_at: null,
        implementation_approval_comments: null,
        effectiveness_plan_approval_status: "not_submitted",
        effectiveness_plan_submitted_by: null,
        effectiveness_plan_submitted_at: null,
        effectiveness_plan_approved_by: null,
        effectiveness_plan_approved_at: null,
        effectiveness_plan_approval_comments: null,
        closure_approval_status: "not_submitted",
        implemented_by: null,
        implemented_at: null,
      },
      effectiveness_plan: {
        status: "effectiveness_plan",
        implementation_approval_status: "not_submitted",
        implementation_submitted_by: null,
        implementation_submitted_at: null,
        implementation_approved_by: null,
        implementation_approved_at: null,
        implementation_approval_comments: null,
        effectiveness_plan_approval_status: "not_submitted",
        effectiveness_plan_submitted_by: null,
        effectiveness_plan_submitted_at: null,
        effectiveness_plan_approved_by: null,
        effectiveness_plan_approved_at: null,
        effectiveness_plan_approval_comments: null,
        closure_approval_status: "not_submitted",
      },
      effectiveness_verification: {
        status: "effectiveness_verification",
        closure_approval_status: "not_submitted",
        closure_submitted_by: null,
        closure_submitted_at: null,
        closure_approved_by: null,
        closure_approved_at: null,
        closure_approval_comments: null,
      },
    };

    const updatePayload = targetConfiguration[returnTargetPhase];
    if (!updatePayload) {
      alert("The selected return phase is not valid.");
      return;
    }

    setReturningWorkflow(true);

    const { error: returnLogError } = await supabase
      .from("capa_workflow_returns")
      .insert({
        capa_id: id,
        capa_number: record?.capa_number || null,
        from_status: record?.status || null,
        target_phase: returnTargetPhase,
        rationale: workflowReturnReason.trim(),
        returned_by: currentUserEmail,
        returned_at: now,
        signature_meaning: workflowReturnSignatureMeaning,
      });

    if (returnLogError) {
      setReturningWorkflow(false);
      alert(returnLogError.message);
      return;
    }

    const { error: updateError } = await supabase
      .from("capas")
      .update({
        ...updatePayload,
        is_locked: false,
        locked_by: null,
        locked_at: null,
        workflow_returned_by: currentUserEmail,
        workflow_returned_at: now,
        workflow_return_target: returnTargetPhase,
        workflow_return_reason: workflowReturnReason.trim(),
      })
      .eq("id", id);

    if (updateError) {
      setReturningWorkflow(false);
      alert(updateError.message);
      return;
    }

    const phaseTaskTypes: Record<string, string[]> = {
      initiation: [
        "capa_initiation_approval",
        "capa_investigation_approval",
        "capa_action_plan_approval",
        "capa_implementation_task",
        "capa_implementation_approval",
        "capa_effectiveness_plan_approval",
        "capa_closure_approval",
      ],
      evaluation: [
        "capa_investigation_approval",
        "capa_action_plan_approval",
        "capa_implementation_task",
        "capa_implementation_approval",
        "capa_effectiveness_plan_approval",
        "capa_closure_approval",
      ],
      investigation: [
        "capa_investigation_approval",
        "capa_action_plan_approval",
        "capa_implementation_task",
        "capa_implementation_approval",
        "capa_effectiveness_plan_approval",
        "capa_closure_approval",
      ],
      action_plan: [
        "capa_action_plan_approval",
        "capa_implementation_task",
        "capa_implementation_approval",
        "capa_effectiveness_plan_approval",
        "capa_closure_approval",
      ],
      implementation_task_assignment: [
        "capa_implementation_task",
        "capa_implementation_approval",
        "capa_effectiveness_plan_approval",
        "capa_closure_approval",
      ],
      implementation: [
        "capa_implementation_task",
        "capa_implementation_approval",
        "capa_effectiveness_plan_approval",
        "capa_closure_approval",
      ],
      effectiveness_plan: [
        "capa_effectiveness_plan_approval",
        "capa_closure_approval",
      ],
      effectiveness_verification: ["capa_closure_approval"],
    };

    const taskTypesToCancel = phaseTaskTypes[returnTargetPhase] || [];
    if (taskTypesToCancel.length > 0) {
      await supabase
        .from("approval_tasks")
        .update({
          status: "cancelled",
          comments: `Cancelled by controlled workflow return to ${returnTargetPhase}. Rationale: ${workflowReturnReason.trim()}`,
        })
        .eq("entity_type", "capa")
        .eq("entity_id", id)
        .eq("status", "pending")
        .in("task_type", taskTypesToCancel);
    }

    await addAuditLog(
      "capa_workflow_returned",
      `CAPA returned from ${record?.status || "unknown"} to ${returnTargetPhase}. Rationale: ${workflowReturnReason.trim()}. Electronic signature verified for ${currentUserEmail}. Signature date: ${signatureDateDisplay} (${now}).`,
    );

    await notifyCapaOwner({
      title: "CAPA Returned for Revision",
      message: `${record?.capa_number || "CAPA"} was returned to ${returnTargetPhase.replaceAll("_", " ")} by ${currentUserEmail}. Rationale: ${workflowReturnReason.trim()}`,
      notificationType: "capa_workflow_returned",
      severity: "high",
    });

    setReturningWorkflow(false);
    setReturnTargetPhase("");
    setWorkflowReturnReason("");
    alert(
      "CAPA returned to the selected phase. Downstream pending tasks were cancelled and the CAPA owner was notified.",
    );
    await Promise.all([fetchRecord(), fetchApprovalTasks(), fetchTasks()]);
  };

  const cancelCapa = async () => {
    if (!canCancelCapa) {
      alert(
        "Only the CAPA owner, CAPA coordinator, administrator, or VP Quality can cancel this CAPA.",
      );
      return;
    }

    if (!cancelReason.trim()) return alert("Cancel reason is required.");
    if (!cancellationJustification.trim()) {
      return alert("Cancellation justification is required.");
    }

    const confirmed = window.confirm(
      "Cancel this CAPA and lock the record?\n\nCancelled CAPAs remain part of the quality record and cannot be edited after cancellation.",
    );

    if (!confirmed) return;

    const now = new Date().toISOString();

    const { error } = await supabase
      .from("capas")
      .update({
        status: "cancelled",
        cancel_reason: cancelReason,
        cancellation_justification: cancellationJustification,
        cancelled_by: userEmail,
        cancelled_at: now,
        is_locked: true,
        locked_by: userEmail,
        locked_at: now,
      })
      .eq("id", id);

    if (error) {
      alert(error.message);
      return;
    }

    await addAuditLog(
      "capa_cancelled_locked",
      `CAPA cancelled and locked. Reason: ${cancelReason}. Justification: ${cancellationJustification}`,
    );

    alert("CAPA cancelled and locked.");
    fetchRecord();
  };

  const workflowProgressIndex = useMemo(() => {
    const normalizedStatus = String(record?.status || "")
      .trim()
      .toLowerCase();

    const statusStageIndex: Record<string, number> = {
      initiation: 0,
      pending_initiation_approval: 0,
      evaluation: 1,
      investigation: 2,
      pending_investigation_approval: 3,
      action_plan: 4,
      pending_action_plan_approval: 4,
      implementation_task_assignment: 5,
      implementation: 5,
      implementation_review: 5,
      pending_implementation_approval: 5,
      effectiveness_plan: 6,
      pending_effectiveness_plan_approval: 6,
      effectiveness_verification: 7,
      pending_closure_approval: 8,
      closed: 9,
      cancelled: 9,
    };

    return statusStageIndex[normalizedStatus] ?? 0;
  }, [record?.status]);

  // The progress rail shows the nine CAPA phases only. Approval gates and
  // implementation task assignment remain inside their parent phase.
  const stages: WorkflowStage[] = useMemo(
    () => [
      {
        key: "initiation",
        label: "Initiation",
        completed: workflowProgressIndex > 0,
        locked: initiationLocked,
      },
      {
        key: "evaluation",
        label: "Evaluation",
        completed: workflowProgressIndex > 1,
        locked: evaluationLocked,
      },
      {
        key: "investigation",
        label: "Investigation",
        completed: workflowProgressIndex > 2,
        locked: investigationLocked,
      },
      {
        key: "rootcause",
        label: "Root Cause Determination",
        completed: workflowProgressIndex > 3,
        locked: investigationLocked,
      },
      {
        key: "actionplan",
        label: "Action Plan Proposal",
        completed: workflowProgressIndex > 4,
        locked: actionPlanPlanningLocked,
      },
      {
        key: "implementation",
        label: "Implementation",
        completed: workflowProgressIndex > 5,
        locked:
          !actionPlanApproved ||
          (implementationApproved && !canEditRecord),
      },
      {
        key: "effectivenessplan",
        label: "Effectiveness Plan",
        completed: workflowProgressIndex > 6,
        locked: effectivenessPlanLocked,
      },
      {
        key: "effectiveness",
        label: "Effectiveness Verification",
        completed: workflowProgressIndex > 7,
        locked: effectivenessVerificationLocked,
      },
      {
        key: "closure",
        label: "Closure",
        completed: workflowProgressIndex > 8,
        locked: closureApproved || !canEditRecord,
      },
    ],
    [
      workflowProgressIndex,
      initiationLocked,
      evaluationLocked,
      investigationLocked,
      actionPlanPlanningLocked,
      actionPlanApproved,
      implementationApproved,
      canEditRecord,
      effectivenessPlanLocked,
      effectivenessVerificationLocked,
      closureApproved,
    ],
  );

  const workflowHealth = getWorkflowHealth(record, overdueTasks.length);
  const riskColor = getRiskColor(record?.risk_level || record?.severity);

  if (loading) {
    return (
      <main style={{ padding: "24px", fontFamily: "Arial" }}>
        Loading CAPA workflow...
      </main>
    );
  }

  if (!record) {
    return (
      <main style={{ padding: "24px", fontFamily: "Arial" }}>
        CAPA not found.
      </main>
    );
  }

  return (
    <main style={pageStyle}>
      <style>{`
        @media print {
          button, .no-print {
            display: none !important;
          }
          main {
            background: white !important;
            padding: 0 !important;
          }
          section, aside {
            break-inside: avoid;
            page-break-inside: avoid;
          }
        }
      `}</style>

      <section style={headerCardStyle}>
        <div>
          <div style={eyebrowStyle}>ENTERPRISE CAPA EXECUTION WORKSPACE</div>
          <h1 style={{ margin: "6px 0" }}>
            {record.capa_number || "CAPA-PENDING"} —{" "}
            {record.title || "Untitled CAPA"}
          </h1>
          <p style={subtleText}>
            Initiation → Evaluation → Investigation → Root Cause Determination →
            Action Plan → Implementation → Effectiveness Plan →
            Effectiveness Verification → Closure. Approval gates are completed
            within their applicable CAPA phase.
          </p>
        </div>

        <div style={buttonRowStyle} className="no-print">
          <button onClick={toggleProgressBar} style={secondaryButtonStyle}>
            {showProgressBar ? "Hide Progress Bar" : "Show Progress Bar"}
          </button>
          <button onClick={toggleIntelligenceBar} style={secondaryButtonStyle}>
            {showIntelligenceBar
              ? "Hide Intelligence Bar"
              : "Show Intelligence Bar"}
          </button>
          <button onClick={() => window.print()} style={secondaryButtonStyle}>
            Print Workflow
          </button>
          <button
            onClick={saveAll}
            disabled={!canEditRecord}
            style={buttonDisabledStyle(isLocked)}
          >
            Save All
          </button>
          <Link href="/capa" style={darkButtonStyle}>
            Back
          </Link>
        </div>
      </section>

      <section
        style={{
          ...healthBannerStyle,
          borderLeft: `8px solid ${workflowHealth.color}`,
        }}
      >
        <div>
          <div style={bannerLabelStyle}>CAPA WORKFLOW HEALTH</div>
          <div
            style={{
              fontSize: "30px",
              fontWeight: 800,
              color: workflowHealth.color,
            }}
          >
            {workflowHealth.label}
          </div>
        </div>

        <div style={badgeRowStyle}>
          <Badge label={record.status || "unknown"} color="#2563eb" />
          <Badge
            label={`Risk: ${record.risk_level || "Not Rated"}`}
            color={riskColor}
          />
          <Badge
            label={`Severity: ${record.severity || "Not Rated"}`}
            color={getRiskColor(record.severity)}
          />
          <Badge
            label={`Tasks: ${tasks.length - incompleteTasks.length}/${tasks.length}`}
            color={incompleteTasks.length === 0 ? "#15803d" : "#d97706"}
          />
          <Badge
            label={`Overdue Tasks: ${overdueTasks.length}`}
            color={overdueTasks.length > 0 ? "#dc2626" : "#15803d"}
          />
          <Badge
            label={`Investigation: ${
              record.investigation_approval_status || "not_submitted"
            }`}
            color={investigationApproved ? "#15803d" : "#d97706"}
          />
          <Badge
            label={`Closure: ${record.closure_approval_status || "not_submitted"}`}
            color={closureApproved || isLocked ? "#15803d" : "#d97706"}
          />
        </div>
      </section>

      {isLocked ? (
        <section style={lockedBannerStyle}>
          🔒 CAPA RECORD LOCKED —{" "}
          {record.status === "cancelled" ? "Cancelled" : "Approved and closed"}{" "}
          quality record.
        </section>
      ) : null}

      {readOnlyForNonOwner ? (
        <section style={readOnlyBannerStyle}>
          {hasEditableAssignedTask
            ? "CAPA record is read-only. You may complete your assigned implementation task below."
            : "READ ONLY — CAPA record edits must be performed by the authorized CAPA owner or through a controlled workflow return."}
        </section>
      ) : null}

      <section style={summaryGridStyle}>
        <SummaryCard label="Owner" value={record.owner_email || record.owner} />
        <SummaryCard label="Due Date" value={record.due_date} />
        <SummaryCard label="Supplier" value={record.supplier_name} />
        <SummaryCard label="Linked NCMR" value={record.linked_ncmr_title} />
        <SummaryCard
          label="CAPA Type"
          value={record.capa_type || record.capa_classification}
        />
        <SummaryCard
          label="Effectiveness"
          value={record.effectiveness_rating}
        />
      </section>

      {canManageOwnerBeforeInitiationApproval ? (
        <section style={ownerManagementStyle} className="no-print">
          <div>
            <h3 style={{ margin: "0 0 6px 0" }}>
              {isRecordOwner
                ? "Reassign CAPA Owner"
                : "Administrative Owner Reassignment"}
            </h3>
            <p style={{ margin: 0, color: "#64748b" }}>
              Available only before Initiation Approval. Reassignment changes
              ownership only and preserves the CAPA workflow and history.
            </p>
          </div>

          <div style={ownerManagementGridStyle}>
            <Field label="New CAPA Owner">
              <input
                type="email"
                value={newOwnerEmail}
                onChange={(event) => setNewOwnerEmail(event.target.value)}
                placeholder="owner@company.com"
                style={inputStyle(false)}
              />
            </Field>

            {!isRecordOwner && canAdministrativelyReassign ? (
              <>
                <Field label="Reason for Administrative Reassignment">
                  <textarea
                    value={ownerReassignmentReason}
                    onChange={(event) =>
                      setOwnerReassignmentReason(event.target.value)
                    }
                    rows={3}
                    style={textareaStyle(false)}
                  />
                </Field>

                <Field label="Re-enter Your Email for E-Signature">
                  <input
                    value={ownerSignatureEmail}
                    onChange={(event) =>
                      setOwnerSignatureEmail(event.target.value)
                    }
                    style={inputStyle(false)}
                  />
                </Field>
              </>
            ) : null}
          </div>

          <div style={buttonRowStyle}>
            <button
              type="button"
              onClick={reassignCapaOwnerBeforeInitiationApproval}
              disabled={reassigningOwner}
              style={primaryButtonStyle}
            >
              {reassigningOwner ? "Reassigning..." : "Reassign Owner"}
            </button>
          </div>
        </section>
      ) : null}

      <div
        style={{
          ...workspaceStyle,
          gridTemplateColumns:
            showProgressBar && showIntelligenceBar
              ? "280px minmax(0, 1fr) 280px"
              : showProgressBar
                ? "280px minmax(0, 1fr)"
                : showIntelligenceBar
                  ? "minmax(0, 1fr) 280px"
                  : "minmax(0, 1fr)",
        }}
      >
        {showProgressBar ? (
        <aside style={railStyle} className="no-print">
          <h3 style={{ marginTop: 0 }}>Workflow Progress</h3>

          {stages.map((stage, index) => (
            <button
              key={stage.key}
              onClick={() => toggleSection(stage.key)}
              style={{
                ...railItemStyle,
                borderLeft: `6px solid ${
                  stage.completed
                    ? "#15803d"
                    : stage.locked
                      ? "#9ca3af"
                      : "#d97706"
                }`,
                background: activeSection === stage.key ? "#eff6ff" : "white",
              }}
            >
              <div style={{ fontWeight: 700 }}>
                {expandedSections.includes(stage.key) ? "▼" : "▶"}{" "}
                {stage.completed ? "✓" : stage.locked ? "🔒" : "•"} {index + 1}.{" "}
                {stage.label}
              </div>
              <div
                style={{
                  color: "#6b7280",
                  fontSize: "12px",
                  marginTop: "4px",
                }}
              >
                {stage.completed
                  ? "Complete"
                  : stage.locked
                    ? "Locked"
                    : stage.status || "Pending"}
              </div>
            </button>
          ))}
        </aside>
        ) : null}

        <div style={{ minWidth: 0 }}>
          <WorkflowCard
            sectionKey="initiation"
            title="1. Initiation"
            subtitle="Document the CAPA type, source, problem statement, justification, and impact before Quality approval."
            locked={initiationLocked}
            expanded={expandedSections.includes("initiation")}
            onToggle={() => toggleSection("initiation")}
          >
            <div style={formGridStyle}>
              <Field label="CAPA Type">
                <select
                  value={record.capa_type || ""}
                  onChange={(e) => {
                    updateField("capa_type", e.target.value);
                    saveField("capa_type", e.target.value);
                  }}
                  disabled={initiationLocked}
                  style={inputStyle(initiationLocked)}
                >
                  <option value="">Select</option>
                  <option value="corrective">Corrective CAPA</option>
                  <option value="preventive">Preventive CAPA</option>
                </select>
              </Field>

              <Field label="CAPA Source">
                <input
                  value={record.capa_source || record.source_type || ""}
                  onChange={(e) => updateField("capa_source", e.target.value)}
                  onBlur={(e) => saveField("capa_source", e.target.value)}
                  disabled={initiationLocked}
                  style={inputStyle(initiationLocked)}
                />
              </Field>
            </div>

            <Field label="Problem Statement">
              <textarea
                value={
                  record.problem_description || record.problem_statement || ""
                }
                onChange={(e) =>
                  updateField("problem_description", e.target.value)
                }
                onBlur={(e) => saveField("problem_description", e.target.value)}
                disabled={initiationLocked}
                rows={4}
                style={textareaStyle(initiationLocked)}
              />
            </Field>

            <Field label="Justification for CAPA">
              <textarea
                value={record.capa_justification || ""}
                onChange={(e) =>
                  updateField("capa_justification", e.target.value)
                }
                onBlur={(e) => saveField("capa_justification", e.target.value)}
                disabled={initiationLocked}
                rows={3}
                style={textareaStyle(initiationLocked)}
              />
            </Field>

            <div style={formGridStyle}>
              <Field label="Product Impact">
                <textarea
                  value={
                    record.product_impact || record.product_quality_impact || ""
                  }
                  onChange={(e) =>
                    updateField("product_impact", e.target.value)
                  }
                  onBlur={(e) => saveField("product_impact", e.target.value)}
                  disabled={initiationLocked}
                  rows={3}
                  style={textareaStyle(initiationLocked)}
                />
              </Field>

              <Field label="Process Impact">
                <textarea
                  value={record.process_impact || record.affected_process || ""}
                  onChange={(e) =>
                    updateField("process_impact", e.target.value)
                  }
                  onBlur={(e) => saveField("process_impact", e.target.value)}
                  disabled={initiationLocked}
                  rows={3}
                  style={textareaStyle(initiationLocked)}
                />
              </Field>

              <Field label="Patient Impact">
                <textarea
                  value={record.patient_safety_impact || ""}
                  onChange={(e) =>
                    updateField("patient_safety_impact", e.target.value)
                  }
                  onBlur={(e) =>
                    saveField("patient_safety_impact", e.target.value)
                  }
                  disabled={initiationLocked}
                  rows={3}
                  style={textareaStyle(initiationLocked)}
                />
              </Field>
            </div>

            {renderSupportingEvidenceField({
              label: "Initiation Supporting Evidence (Optional)",
              phase: "initiation",
              field: "initiation_supporting_evidence",
              locked: initiationLocked,
              helperText:
                "Attach source records such as an NCMR, complaint, audit finding, supplier communication, inspection report, customer correspondence, or photograph.",
            })}

            <ApprovalInlinePanel
              sectionKey="initiationapproval-inline"
              gateKey="initiation"
              title="Approvers / Submit Initiation for Approval"
              description="Quality approval confirms the CAPA is justified and may proceed to evaluation and investigation."
              status={record.initiation_approval_status || "not_submitted"}
              comments={initiationApprovalComments}
              setComments={setInitiationApprovalComments}
              submittedBy={record.initiation_submitted_by}
              submittedAt={record.initiation_submitted_at}
              approvedBy={record.initiation_approved_by}
              approvedAt={record.initiation_approved_at}
              rejectedBy={record.initiation_rejected_by}
              rejectedAt={record.initiation_rejected_at}
              disabled={!canEditRecord}
              canApprove={canApprove}
              expanded={expandedSections.includes("initiationapproval")}
              onToggle={() => toggleSection("initiationapproval")}
              approvalMatrixTemplates={approvalMatrixTemplates}
              selectedApprovalMatrixId={
                selectedApprovalMatrixByGate["initiation"] || ""
              }
              setSelectedApprovalMatrixId={(value) =>
                setSelectedApprovalMatrixByGate((prev) => ({
                  ...prev,
                  initiation: value,
                }))
              }
              manualApproverEmail={
                manualApproverEmailByGate["initiation"] || ""
              }
              setManualApproverEmail={(value) =>
                setManualApproverEmailByGate((prev) => ({
                  ...prev,
                  initiation: value,
                }))
              }
              manualApproverFunction={
                manualApproverFunctionByGate["initiation"] || ""
              }
              setManualApproverFunction={(value) =>
                setManualApproverFunctionByGate((prev) => ({
                  ...prev,
                  initiation: value,
                }))
              }
              manualApproverJobTitle={
                manualApproverJobTitleByGate["initiation"] || ""
              }
              setManualApproverJobTitle={(value) =>
                setManualApproverJobTitleByGate((prev) => ({
                  ...prev,
                  initiation: value,
                }))
              }
              manualApproverDueDate={
                manualApproverDueDateByGate["initiation"] || ""
              }
              setManualApproverDueDate={(value) =>
                setManualApproverDueDateByGate((prev) => ({
                  ...prev,
                  initiation: value,
                }))
              }
              manualApproverRole={
                manualApproverRoleByGate["initiation"] ||
                manualApproverJobTitleByGate["initiation"] ||
                ""
              }
              setManualApproverRole={(value) =>
                setManualApproverRoleByGate((prev) => ({
                  ...prev,
                  initiation: value,
                }))
              }
              manualApproverRequired={
                manualApproverRequiredByGate["initiation"] !== false
              }
              setManualApproverRequired={(value) =>
                setManualApproverRequiredByGate((prev) => ({
                  ...prev,
                  initiation: value,
                }))
              }
              configuredApprovers={getGateApprovers("initiation")}
              approvalTasks={getGateApprovalTasks("initiation")}
              loadingApprovals={loadingApprovals}
              onLoadMatrix={() => loadApproversFromMatrix("initiation")}
              onAddManualApprover={() => addManualApprover("initiation")}
              onUpdateApproverDueDate={(approverId, dueDate) =>
                updateGateApproverDueDate("initiation", approverId, dueDate)
              }
              onRemoveApprover={(approverId) =>
                removeGateApprover("initiation", approverId)
              }
              onSubmit={submitInitiationApproval}
              onApprove={approveInitiation}
              onReject={rejectInitiation}
            />
          </WorkflowCard>

          <WorkflowCard
            sectionKey="evaluation"
            title="2. Evaluation"
            subtitle="Define scope, interim controls, severity, occurrence, detection, risk assessment, impact, and rationale."
            locked={evaluationLocked}
            expanded={expandedSections.includes("evaluation")}
            onToggle={() => toggleSection("evaluation")}
          >
            {evaluationLocked && !isLocked ? (
              <p style={subtleText}>
                Initiation approval is required before Evaluation can be edited.
              </p>
            ) : null}

            <h3>Scope</h3>
            <Field label="Scope Summary">
              <textarea
                value={record.scope_summary || ""}
                onChange={(e) => updateField("scope_summary", e.target.value)}
                onBlur={(e) => saveField("scope_summary", e.target.value)}
                disabled={evaluationLocked}
                rows={3}
                style={textareaStyle(evaluationLocked)}
              />
            </Field>

            <div style={formGridStyle}>
              <Field label="Affected Product">
                <input
                  value={record.affected_product || ""}
                  onChange={(e) =>
                    updateField("affected_product", e.target.value)
                  }
                  onBlur={(e) => saveField("affected_product", e.target.value)}
                  disabled={evaluationLocked}
                  style={inputStyle(evaluationLocked)}
                />
              </Field>

              <Field label="Affected Lot">
                <input
                  value={record.affected_lot || ""}
                  onChange={(e) => updateField("affected_lot", e.target.value)}
                  onBlur={(e) => saveField("affected_lot", e.target.value)}
                  disabled={evaluationLocked}
                  style={inputStyle(evaluationLocked)}
                />
              </Field>

              <Field label="Affected Process">
                <input
                  value={record.affected_process || ""}
                  onChange={(e) =>
                    updateField("affected_process", e.target.value)
                  }
                  onBlur={(e) => saveField("affected_process", e.target.value)}
                  disabled={evaluationLocked}
                  style={inputStyle(evaluationLocked)}
                />
              </Field>

              <Field label="Affected Supplier">
                <input
                  value={record.affected_supplier || record.supplier_name || ""}
                  onChange={(e) =>
                    updateField("affected_supplier", e.target.value)
                  }
                  onBlur={(e) => saveField("affected_supplier", e.target.value)}
                  disabled={evaluationLocked}
                  style={inputStyle(evaluationLocked)}
                />
              </Field>
            </div>

            <Field label="Potential Impact">
              <textarea
                value={record.potential_impact || ""}
                onChange={(e) =>
                  updateField("potential_impact", e.target.value)
                }
                onBlur={(e) => saveField("potential_impact", e.target.value)}
                disabled={evaluationLocked}
                rows={3}
                style={textareaStyle(evaluationLocked)}
              />
            </Field>

            <h3>Interim Controls</h3>
            <div style={formGridStyle}>
              <Field label="Interim Controls Required?">
                <select
                  value={record.interim_controls_required || ""}
                  onChange={(e) => {
                    updateField("interim_controls_required", e.target.value);
                    saveField("interim_controls_required", e.target.value);
                  }}
                  disabled={evaluationLocked}
                  style={inputStyle(evaluationLocked)}
                >
                  <option value="">Select</option>
                  <option value="yes">Yes</option>
                  <option value="no">No</option>
                </select>
              </Field>

              {record.interim_controls_required === "yes" ? (
                <>
                  <Field label="Interim Control Description">
                    <textarea
                      value={record.containment_action || ""}
                      onChange={(e) =>
                        updateField("containment_action", e.target.value)
                      }
                      onBlur={(e) =>
                        saveField("containment_action", e.target.value)
                      }
                      disabled={evaluationLocked}
                      rows={4}
                      style={textareaStyle(evaluationLocked)}
                    />
                  </Field>

                  <Field label="Interim Control Owner">
                    <input
                      value={record.containment_owner || ""}
                      onChange={(e) =>
                        updateField("containment_owner", e.target.value)
                      }
                      onBlur={(e) =>
                        saveField("containment_owner", e.target.value)
                      }
                      disabled={evaluationLocked}
                      style={inputStyle(evaluationLocked)}
                    />
                  </Field>

                  <Field label="Interim Control Complete">
                    <select
                      value={record.containment_complete || ""}
                      onChange={(e) => {
                        updateField("containment_complete", e.target.value);
                        saveField("containment_complete", e.target.value);
                      }}
                      disabled={evaluationLocked}
                      style={inputStyle(evaluationLocked)}
                    >
                      <option value="">Select</option>
                      <option value="yes">Yes</option>
                      <option value="no">No</option>
                      <option value="not_required">Not Required</option>
                    </select>
                  </Field>
                </>
              ) : null}
            </div>

            {record.interim_controls_required === "no" ? (
              <Field label="Rationale for No Interim Controls">
                <textarea
                  value={record.no_interim_controls_justification || ""}
                  onChange={(e) =>
                    updateField(
                      "no_interim_controls_justification",
                      e.target.value,
                    )
                  }
                  onBlur={(e) =>
                    saveField(
                      "no_interim_controls_justification",
                      e.target.value,
                    )
                  }
                  disabled={evaluationLocked}
                  rows={3}
                  style={textareaStyle(evaluationLocked)}
                />
              </Field>
            ) : null}

            <Field label="Residual Risk After Interim Controls">
              <textarea
                value={record.containment_residual_risk || ""}
                onChange={(e) =>
                  updateField("containment_residual_risk", e.target.value)
                }
                onBlur={(e) =>
                  saveField("containment_residual_risk", e.target.value)
                }
                disabled={evaluationLocked}
                rows={3}
                style={textareaStyle(evaluationLocked)}
              />
            </Field>

            <h3>Risk Assessment</h3>
            <div style={formGridStyle}>
              <Field label="Risk Assessment Method">
                <select
                  value={record.risk_assessment_method || "automatic"}
                  onChange={(e) => {
                    updateField("risk_assessment_method", e.target.value);
                    saveField("risk_assessment_method", e.target.value);
                  }}
                  disabled={evaluationLocked}
                  style={inputStyle(evaluationLocked)}
                >
                  <option value="automatic">Automatic</option>
                  <option value="manual">Manual</option>
                </select>
              </Field>

              <Field label="Severity">
                <select
                  value={record.severity || ""}
                  onChange={(e) => {
                    updateField("severity", e.target.value);
                    saveField("severity", e.target.value);
                  }}
                  disabled={evaluationLocked}
                  style={inputStyle(evaluationLocked)}
                >
                  <option value="">Select</option>
                  <option value="low">Low</option>
                  <option value="medium">Medium</option>
                  <option value="high">High</option>
                  <option value="critical">Critical</option>
                </select>
              </Field>

              <Field label="Occurrence">
                <select
                  value={record.occurrence_rating || ""}
                  onChange={(e) => {
                    updateField("occurrence_rating", e.target.value);
                    saveField("occurrence_rating", e.target.value);
                  }}
                  disabled={evaluationLocked}
                  style={inputStyle(evaluationLocked)}
                >
                  <option value="">Select</option>
                  <option value="low">Low</option>
                  <option value="medium">Medium</option>
                  <option value="high">High</option>
                </select>
              </Field>

              <Field label="Detection">
                <select
                  value={record.detection_rating || ""}
                  onChange={(e) => {
                    updateField("detection_rating", e.target.value);
                    saveField("detection_rating", e.target.value);
                  }}
                  disabled={evaluationLocked}
                  style={inputStyle(evaluationLocked)}
                >
                  <option value="">Select</option>
                  <option value="high_detection">High Detection</option>
                  <option value="medium_detection">Medium Detection</option>
                  <option value="low_detection">Low Detection</option>
                </select>
              </Field>
            </div>

            {record.risk_assessment_method === "manual" ? (
              <Field label="Risk Level">
                <select
                  value={record.risk_level || ""}
                  onChange={(e) => {
                    updateField("risk_level", e.target.value);
                    saveField("risk_level", e.target.value);
                  }}
                  disabled={evaluationLocked}
                  style={inputStyle(evaluationLocked)}
                >
                  <option value="">Select</option>
                  <option value="low">Low</option>
                  <option value="medium">Medium</option>
                  <option value="high">High</option>
                  <option value="critical">Critical</option>
                </select>
              </Field>
            ) : (
              <div
                style={{
                  border: "1px solid #bfdbfe",
                  background: "#eff6ff",
                  padding: "12px",
                  borderRadius: "10px",
                  marginBottom: "12px",
                }}
              >
                <strong>Calculated Risk Level:</strong>{" "}
                {calculateCapaRiskLevel(
                  record.severity,
                  record.occurrence_rating,
                  record.detection_rating,
                ) || "Not Calculated"}
              </div>
            )}

            {record.risk_assessment_method !== "manual" ? (
              <div style={formGridStyle}>
                <Field label="Override Calculated Risk?">
                  <YesNoSelect
                    value={record.risk_override_enabled ? "yes" : "no"}
                    onChange={(value) => {
                      updateField("risk_override_enabled", value === "yes");
                      saveField("risk_override_enabled", value === "yes");
                    }}
                    disabled={evaluationLocked}
                  />
                </Field>

                {record.risk_override_enabled ? (
                  <>
                    <Field label="Override Risk Level">
                      <select
                        value={record.risk_override_level || ""}
                        onChange={(e) => {
                          updateField("risk_override_level", e.target.value);
                          saveField("risk_override_level", e.target.value);
                        }}
                        disabled={evaluationLocked}
                        style={inputStyle(evaluationLocked)}
                      >
                        <option value="">Select</option>
                        <option value="low">Low</option>
                        <option value="medium">Medium</option>
                        <option value="high">High</option>
                        <option value="critical">Critical</option>
                      </select>
                    </Field>

                    <Field label="Risk Override Justification">
                      <textarea
                        value={record.risk_override_justification || ""}
                        onChange={(e) =>
                          updateField(
                            "risk_override_justification",
                            e.target.value,
                          )
                        }
                        onBlur={(e) =>
                          saveField(
                            "risk_override_justification",
                            e.target.value,
                          )
                        }
                        disabled={evaluationLocked}
                        rows={3}
                        style={textareaStyle(evaluationLocked)}
                      />
                    </Field>
                  </>
                ) : null}
              </div>
            ) : null}

            <div style={formGridStyle}>
              <Field label="Patient Safety Impact">
                <textarea
                  value={record.patient_safety_impact || ""}
                  onChange={(e) =>
                    updateField("patient_safety_impact", e.target.value)
                  }
                  onBlur={(e) =>
                    saveField("patient_safety_impact", e.target.value)
                  }
                  disabled={evaluationLocked}
                  rows={3}
                  style={textareaStyle(evaluationLocked)}
                />
              </Field>

              <Field label="Product Quality Impact">
                <textarea
                  value={
                    record.product_quality_impact || record.product_impact || ""
                  }
                  onChange={(e) =>
                    updateField("product_quality_impact", e.target.value)
                  }
                  onBlur={(e) =>
                    saveField("product_quality_impact", e.target.value)
                  }
                  disabled={evaluationLocked}
                  rows={3}
                  style={textareaStyle(evaluationLocked)}
                />
              </Field>

              <Field label="Regulatory Impact">
                <textarea
                  value={record.regulatory_impact || ""}
                  onChange={(e) =>
                    updateField("regulatory_impact", e.target.value)
                  }
                  onBlur={(e) => saveField("regulatory_impact", e.target.value)}
                  disabled={evaluationLocked}
                  rows={3}
                  style={textareaStyle(evaluationLocked)}
                />
              </Field>

              <Field label="Risk Rationale">
                <textarea
                  value={record.risk_rationale || record.risk_assessment || ""}
                  onChange={(e) =>
                    updateField("risk_rationale", e.target.value)
                  }
                  onBlur={(e) => saveField("risk_rationale", e.target.value)}
                  disabled={evaluationLocked}
                  rows={3}
                  style={textareaStyle(evaluationLocked)}
                />
              </Field>
            </div>
          </WorkflowCard>

          <WorkflowCard
            sectionKey="investigation"
            title="3. Investigation"
            subtitle="Document objective, evidence reviewed, findings, and conclusion."
            expanded={expandedSections.includes("investigation")}
            onToggle={() => toggleSection("investigation")}
            locked={investigationLocked}
          >
            {investigationLocked && !isLocked ? (
              <p style={subtleText}>
                {investigationApproved
                  ? "Investigation is approved and locked. Use controlled workflow return if revision is required."
                  : "Initiation approval is required before Investigation can be edited."}
              </p>
            ) : null}
            <div style={formGridStyle}>
              <Field label="Investigation Objective">
                <textarea
                  value={record.investigation_objective || ""}
                  onChange={(e) =>
                    updateField("investigation_objective", e.target.value)
                  }
                  onBlur={(e) =>
                    saveField("investigation_objective", e.target.value)
                  }
                  disabled={investigationLocked}
                  rows={3}
                  style={textareaStyle(investigationLocked)}
                />
              </Field>

              <Field label="Evidence Reviewed">
                <textarea
                  value={record.evidence_reviewed || ""}
                  onChange={(e) =>
                    updateField("evidence_reviewed", e.target.value)
                  }
                  onBlur={(e) => saveField("evidence_reviewed", e.target.value)}
                  disabled={investigationLocked}
                  rows={3}
                  style={textareaStyle(investigationLocked)}
                />
              </Field>

              <Field label="Investigation Findings">
                <textarea
                  value={
                    record.investigation_findings ||
                    record.investigation_summary ||
                    ""
                  }
                  onChange={(e) =>
                    updateField("investigation_findings", e.target.value)
                  }
                  onBlur={(e) =>
                    saveField("investigation_findings", e.target.value)
                  }
                  disabled={investigationLocked}
                  rows={4}
                  style={textareaStyle(investigationLocked)}
                />
              </Field>

              <Field label="Investigation Conclusion">
                <textarea
                  value={record.investigation_conclusion || ""}
                  onChange={(e) =>
                    updateField("investigation_conclusion", e.target.value)
                  }
                  onBlur={(e) =>
                    saveField("investigation_conclusion", e.target.value)
                  }
                  disabled={investigationLocked}
                  rows={3}
                  style={textareaStyle(investigationLocked)}
                />
              </Field>
            </div>
          </WorkflowCard>

          <WorkflowCard
            sectionKey="rootcause"
            title="4. Root Cause Determination"
            subtitle="Document root cause analysis method, verified root cause, contributing factors, verification, and systemic impact."
            expanded={expandedSections.includes("rootcause")}
            onToggle={() => toggleSection("rootcause")}
          >
            <div style={formGridStyle}>
              <Field label="Root Cause Method">
                <select
                  value={record.root_cause_method || ""}
                  onChange={(e) => {
                    updateField("root_cause_method", e.target.value);
                    saveField("root_cause_method", e.target.value);
                  }}
                  disabled={investigationLocked}
                  style={inputStyle(investigationLocked)}
                >
                  <option value="">Select</option>
                  <option value="5_why">5 Why</option>
                  <option value="fishbone">Fishbone</option>
                  <option value="fault_tree">Fault Tree</option>
                  <option value="process_mapping">Process Mapping</option>
                  <option value="other">Other</option>
                </select>
              </Field>

              <Field label="Primary Root Cause">
                <textarea
                  value={record.root_cause || ""}
                  onChange={(e) => updateField("root_cause", e.target.value)}
                  onBlur={(e) => saveField("root_cause", e.target.value)}
                  disabled={investigationLocked}
                  rows={4}
                  style={textareaStyle(investigationLocked)}
                />
              </Field>

              <Field label="Contributing Factors">
                <textarea
                  value={record.contributing_factors || ""}
                  onChange={(e) =>
                    updateField("contributing_factors", e.target.value)
                  }
                  onBlur={(e) =>
                    saveField("contributing_factors", e.target.value)
                  }
                  disabled={investigationLocked}
                  rows={3}
                  style={textareaStyle(investigationLocked)}
                />
              </Field>

              <Field label="Root Cause Verification Evidence">
                <textarea
                  value={record.root_cause_verification || ""}
                  onChange={(e) =>
                    updateField("root_cause_verification", e.target.value)
                  }
                  onBlur={(e) =>
                    saveField("root_cause_verification", e.target.value)
                  }
                  disabled={investigationLocked}
                  rows={3}
                  style={textareaStyle(investigationLocked)}
                />
              </Field>

              <Field label="Systemic Impact">
                <textarea
                  value={record.systemic_impact || ""}
                  onChange={(e) =>
                    updateField("systemic_impact", e.target.value)
                  }
                  onBlur={(e) => saveField("systemic_impact", e.target.value)}
                  disabled={investigationLocked}
                  rows={3}
                  style={textareaStyle(investigationLocked)}
                />
              </Field>
            </div>

            {renderSupportingEvidenceField({
              label: "Root Cause Supporting Evidence (Optional)",
              phase: "root_cause",
              field: "root_cause_supporting_evidence",
              locked: investigationLocked,
              helperText:
                "Attach root cause analysis evidence such as a 5 Why worksheet, fishbone diagram, fault tree, investigation report, test result, statistical analysis, laboratory report, or supplier investigation.",
            })}

            <ApprovalInlinePanel
              sectionKey="investigationapproval-inline"
              gateKey="investigation"
              title="Approvers / Submit Investigation for Approval"
              description="Approver reviews scope, containment, investigation, root cause, risk assessment, and severity before implementation begins."
              status={record.investigation_approval_status || "not_submitted"}
              comments={investigationApprovalComments}
              setComments={setInvestigationApprovalComments}
              submittedBy={record.investigation_submitted_by}
              submittedAt={record.investigation_submitted_at}
              approvedBy={record.investigation_approved_by}
              approvedAt={record.investigation_approved_at}
              rejectedBy={record.investigation_rejected_by}
              rejectedAt={record.investigation_rejected_at}
              disabled={investigationLocked}
              canApprove={canApprove}
              expanded={expandedSections.includes("investigationapproval")}
              onToggle={() => toggleSection("investigationapproval")}
              approvalMatrixTemplates={approvalMatrixTemplates}
              selectedApprovalMatrixId={
                selectedApprovalMatrixByGate["investigation"] || ""
              }
              setSelectedApprovalMatrixId={(value) =>
                setSelectedApprovalMatrixByGate((prev) => ({
                  ...prev,
                  investigation: value,
                }))
              }
              manualApproverEmail={
                manualApproverEmailByGate["investigation"] || ""
              }
              setManualApproverEmail={(value) =>
                setManualApproverEmailByGate((prev) => ({
                  ...prev,
                  investigation: value,
                }))
              }
              manualApproverFunction={
                manualApproverFunctionByGate["investigation"] || ""
              }
              setManualApproverFunction={(value) =>
                setManualApproverFunctionByGate((prev) => ({
                  ...prev,
                  investigation: value,
                }))
              }
              manualApproverJobTitle={
                manualApproverJobTitleByGate["investigation"] || ""
              }
              setManualApproverJobTitle={(value) =>
                setManualApproverJobTitleByGate((prev) => ({
                  ...prev,
                  investigation: value,
                }))
              }
              manualApproverDueDate={
                manualApproverDueDateByGate["investigation"] || ""
              }
              setManualApproverDueDate={(value) =>
                setManualApproverDueDateByGate((prev) => ({
                  ...prev,
                  investigation: value,
                }))
              }
              manualApproverRole={
                manualApproverRoleByGate["investigation"] ||
                manualApproverJobTitleByGate["investigation"] ||
                ""
              }
              setManualApproverRole={(value) =>
                setManualApproverRoleByGate((prev) => ({
                  ...prev,
                  investigation: value,
                }))
              }
              manualApproverRequired={
                manualApproverRequiredByGate["investigation"] !== false
              }
              setManualApproverRequired={(value) =>
                setManualApproverRequiredByGate((prev) => ({
                  ...prev,
                  investigation: value,
                }))
              }
              configuredApprovers={getGateApprovers("investigation")}
              approvalTasks={getGateApprovalTasks("investigation")}
              loadingApprovals={loadingApprovals}
              onLoadMatrix={() => loadApproversFromMatrix("investigation")}
              onAddManualApprover={() => addManualApprover("investigation")}
              onUpdateApproverDueDate={(approverId, dueDate) =>
                updateGateApproverDueDate("investigation", approverId, dueDate)
              }
              onRemoveApprover={(approverId) =>
                removeGateApprover("investigation", approverId)
              }
              onSubmit={submitInvestigationApproval}
              onApprove={approveInvestigation}
              onReject={rejectInvestigation}
            />
          </WorkflowCard>

          <WorkflowCard
            sectionKey="actionplan"
            title="5. Action Plan Proposal"
            subtitle="Define the corrective or preventive action plan, owner, due date, required resources, required evidence, and effectiveness plan."
            locked={actionPlanPlanningLocked}
            expanded={expandedSections.includes("actionplan")}
            onToggle={() => toggleSection("actionplan")}
          >
            {actionPlanPlanningLocked && !isLocked ? <LockNotice /> : null}

            <div style={formGridStyle}>
              <Field
                label={
                  record.capa_type === "preventive"
                    ? "Preventive Action Plan"
                    : "Corrective Action Plan"
                }
              >
                <textarea
                  value={record.corrective_action_plan || ""}
                  onChange={(e) =>
                    updateField("corrective_action_plan", e.target.value)
                  }
                  onBlur={(e) =>
                    saveField("corrective_action_plan", e.target.value)
                  }
                  disabled={actionPlanPlanningLocked}
                  rows={4}
                  style={textareaStyle(actionPlanPlanningLocked)}
                />
              </Field>

              <Field label="Action Owner">
                <input
                  value={record.action_owner || ""}
                  onChange={(e) => updateField("action_owner", e.target.value)}
                  onBlur={(e) => saveField("action_owner", e.target.value)}
                  disabled={actionPlanPlanningLocked}
                  style={inputStyle(actionPlanPlanningLocked)}
                />
              </Field>

              <Field label="Action Due Date">
                <input
                  type="date"
                  value={record.action_due_date || ""}
                  onChange={(e) => {
                    updateField("action_due_date", e.target.value);
                    saveField("action_due_date", e.target.value);
                  }}
                  disabled={actionPlanPlanningLocked}
                  style={inputStyle(actionPlanPlanningLocked)}
                />
              </Field>

              <Field label="Verification Method">
                <textarea
                  value={record.verification_method || ""}
                  onChange={(e) =>
                    updateField("verification_method", e.target.value)
                  }
                  onBlur={(e) =>
                    saveField("verification_method", e.target.value)
                  }
                  disabled={actionPlanPlanningLocked}
                  rows={3}
                  style={textareaStyle(actionPlanPlanningLocked)}
                />
              </Field>

              <Field label="Required Resources">
                <textarea
                  value={record.required_resources || ""}
                  onChange={(e) =>
                    updateField("required_resources", e.target.value)
                  }
                  onBlur={(e) =>
                    saveField("required_resources", e.target.value)
                  }
                  disabled={actionPlanPlanningLocked}
                  rows={3}
                  style={textareaStyle(actionPlanPlanningLocked)}
                />
              </Field>

              <Field label="Required Evidence">
                <textarea
                  value={record.required_evidence || ""}
                  onChange={(e) =>
                    updateField("required_evidence", e.target.value)
                  }
                  onBlur={(e) => saveField("required_evidence", e.target.value)}
                  disabled={actionPlanPlanningLocked}
                  rows={3}
                  style={textareaStyle(actionPlanPlanningLocked)}
                />
              </Field>
            </div>

            <ApprovalInlinePanel
              sectionKey="actionplanapproval-inline"
              gateKey="action_plan"
              title="Approvers / Submit Action Plan for Approval"
              description="Approve the proposed action plan, implementation task assignments, and effectiveness plan before execution."
              status={record.action_plan_approval_status || "not_submitted"}
              comments={actionPlanApprovalComments}
              setComments={setActionPlanApprovalComments}
              submittedBy={record.action_plan_submitted_by}
              submittedAt={record.action_plan_submitted_at}
              approvedBy={record.action_plan_approved_by}
              approvedAt={record.action_plan_approved_at}
              rejectedBy={record.action_plan_rejected_by}
              rejectedAt={record.action_plan_rejected_at}
              disabled={!canEditRecord}
              canApprove={canApprove}
              expanded={expandedSections.includes("actionplanapproval")}
              onToggle={() => toggleSection("actionplanapproval")}
              approvalMatrixTemplates={approvalMatrixTemplates}
              selectedApprovalMatrixId={
                selectedApprovalMatrixByGate["action_plan"] || ""
              }
              setSelectedApprovalMatrixId={(value) =>
                setSelectedApprovalMatrixByGate((prev) => ({
                  ...prev,
                  action_plan: value,
                }))
              }
              manualApproverEmail={
                manualApproverEmailByGate["action_plan"] || ""
              }
              setManualApproverEmail={(value) =>
                setManualApproverEmailByGate((prev) => ({
                  ...prev,
                  action_plan: value,
                }))
              }
              manualApproverFunction={
                manualApproverFunctionByGate["action_plan"] || ""
              }
              setManualApproverFunction={(value) =>
                setManualApproverFunctionByGate((prev) => ({
                  ...prev,
                  action_plan: value,
                }))
              }
              manualApproverJobTitle={
                manualApproverJobTitleByGate["action_plan"] || ""
              }
              setManualApproverJobTitle={(value) =>
                setManualApproverJobTitleByGate((prev) => ({
                  ...prev,
                  action_plan: value,
                }))
              }
              manualApproverDueDate={
                manualApproverDueDateByGate["action_plan"] || ""
              }
              setManualApproverDueDate={(value) =>
                setManualApproverDueDateByGate((prev) => ({
                  ...prev,
                  action_plan: value,
                }))
              }
              manualApproverRole={
                manualApproverRoleByGate["action_plan"] ||
                manualApproverJobTitleByGate["action_plan"] ||
                ""
              }
              setManualApproverRole={(value) =>
                setManualApproverRoleByGate((prev) => ({
                  ...prev,
                  action_plan: value,
                }))
              }
              manualApproverRequired={
                manualApproverRequiredByGate["action_plan"] !== false
              }
              setManualApproverRequired={(value) =>
                setManualApproverRequiredByGate((prev) => ({
                  ...prev,
                  action_plan: value,
                }))
              }
              configuredApprovers={getGateApprovers("action_plan")}
              approvalTasks={getGateApprovalTasks("action_plan")}
              loadingApprovals={loadingApprovals}
              onLoadMatrix={() => loadApproversFromMatrix("action_plan")}
              onAddManualApprover={() => addManualApprover("action_plan")}
              onUpdateApproverDueDate={(approverId, dueDate) =>
                updateGateApproverDueDate("action_plan", approverId, dueDate)
              }
              onRemoveApprover={(approverId) =>
                removeGateApprover("action_plan", approverId)
              }
              onSubmit={submitActionPlanApproval}
              onApprove={approveActionPlan}
              onReject={rejectActionPlan}
            />
          </WorkflowCard>

          <WorkflowCard
            sectionKey="implementationtasks"
            title="Implementation Planning — Task Assignment"
            subtitle="Assign implementation tasks after the action plan has been approved."
            locked={implementationTaskAssignmentLocked}
            expanded={expandedSections.includes("implementationtasks")}
            onToggle={() => toggleSection("implementationtasks")}
          >
            {implementationTaskAssignmentLocked && !isLocked ? (
              <div style={lockedNoticeStyle}>
                {!actionPlanApproved
                  ? "Action Plan approval is required before implementation tasks can be assigned."
                  : implementationTaskExecutionStarted
                    ? "Implementation has started. Task assignment is read-only."
                    : "Implementation Task Assignment is not the active workflow phase."}
              </div>
            ) : null}

            {!implementationTaskAssignmentLocked ? (
              <>
                <div style={formGridStyle}>
                  <Field label="Task Type">
                    <select
                      value={newTask.task_type}
                      onChange={(e) =>
                        setNewTask({ ...newTask, task_type: e.target.value })
                      }
                      style={inputStyle(false)}
                    >
                      <option value="corrective_action">
                        Corrective Action
                      </option>
                      <option value="implementation">Implementation</option>
                      <option value="effectiveness">Effectiveness</option>
                      <option value="follow_up">Follow-up</option>
                    </select>
                  </Field>

                  <Field label="Task Title">
                    <input
                      value={newTask.task_title}
                      onChange={(e) =>
                        setNewTask({ ...newTask, task_title: e.target.value })
                      }
                      style={inputStyle(false)}
                    />
                  </Field>

                  <Field label="Task Owner Email">
                    <input
                      type="email"
                      value={newTask.owner}
                      onChange={(e) =>
                        setNewTask({ ...newTask, owner: e.target.value })
                      }
                      placeholder="owner@company.com"
                      style={inputStyle(false)}
                    />
                    <div style={helperTextStyle}>
                      Notifications are sent to this email address.
                    </div>
                  </Field>

                  <Field label="Due Date">
                    <input
                      type="date"
                      value={newTask.due_date}
                      onChange={(e) =>
                        setNewTask({ ...newTask, due_date: e.target.value })
                      }
                      style={inputStyle(false)}
                    />
                  </Field>
                </div>

                <Field label="Task Description">
                  <textarea
                    value={newTask.task_description}
                    onChange={(e) =>
                      setNewTask({
                        ...newTask,
                        task_description: e.target.value,
                      })
                    }
                    rows={3}
                    style={textareaStyle(false)}
                  />
                </Field>

                <button onClick={createTask} style={primaryButtonStyle}>
                  Add Task
                </button>
              </>
            ) : null}

            <div style={{ marginTop: "20px" }}>
              {tasks.length === 0 ? (
                <p style={subtleText}>
                  No CAPA execution tasks have been added.
                </p>
              ) : (
                tasks.map((task) => (
                  <TaskCard
                    key={task.id}
                    task={task}
                    locked={true}
                    routed={implementationTaskExecutionStarted}
                    evidence={taskEvidence[task.id] || ""}
                    setEvidence={(value) =>
                      setTaskEvidence((prev) => ({
                        ...prev,
                        [task.id]: value,
                      }))
                    }
                    isOverdue={isTaskOverdue(task)}
                    onStart={() => updateTaskStatus(task, "in_progress")}
                    onBlock={() => updateTaskStatus(task, "blocked")}
                    onPendingReview={() =>
                      updateTaskStatus(task, "pending_review")
                    }
                    onComplete={() => completeTask(task)}
                    canManagePlanning={
                      !implementationTaskAssignmentLocked &&
                      !implementationTaskExecutionStarted
                    }
                    editing={editingTaskId === task.id}
                    editingTask={editingTaskId === task.id ? editingTask : null}
                    setEditingTask={setEditingTask}
                    onEdit={() => beginEditTask(task)}
                    onCancelEdit={cancelEditTask}
                    onSaveEdit={() => saveEditedTask(task)}
                    onDelete={() => deletePlannedTask(task)}
                  />
                ))
              )}
            </div>

            {!implementationTaskAssignmentLocked ? (
              <div style={{ marginTop: "20px" }}>
                <button
                  onClick={startImplementation}
                  disabled={tasks.length === 0 || startingImplementation}
                  style={buttonDisabledStyle(
                    tasks.length === 0 || startingImplementation,
                  )}
                >
                  {startingImplementation
                    ? "Starting Implementation..."
                    : "Start Implementation"}
                </button>
                <div style={helperTextStyle}>
                  Requires at least one task. Every task must have a title,
                  description, owner email, and due date.
                </div>
              </div>
            ) : null}
          </WorkflowCard>

          <WorkflowCard
            sectionKey="implementation"
            title="6. Implementation"
            subtitle="Execute the approved action plan and complete assigned implementation tasks with evidence."
            locked={implementationLocked && !hasEditableAssignedTask}
            expanded={expandedSections.includes("implementation")}
            onToggle={() => toggleSection("implementation")}
          >
            {implementationLocked && !hasEditableAssignedTask && !isLocked ? (
              <p style={subtleText}>
                {record?.implemented_by
                  ? implementationVerificationEditable
                    ? "All implementation tasks are accepted. Complete verification below before submitting for formal approval."
                    : "Implementation is complete and locked. Use controlled workflow return if revision is required."
                  : String(record?.status || "").toLowerCase() === "implementation_task_assignment"
                    ? "Continue CAPA to assign implementation tasks and select Start Implementation before execution begins."
                    : "Action plan approval is required before Implementation can be edited."}
              </p>
            ) : null}

            {!implementationVerificationRequired && <div style={formGridStyle}>
              <Field label="Procedure Updated">
                <YesNoSelect
                  value={record.procedure_updated}
                  onChange={(value) => {
                    updateField("procedure_updated", value);
                    saveField("procedure_updated", value);
                  }}
                  disabled={implementationLocked}
                />
              </Field>

              <Field label="Training Required">
                <YesNoSelect
                  value={record.training_required}
                  onChange={(value) => {
                    updateField("training_required", value);
                    saveField("training_required", value);
                  }}
                  disabled={implementationLocked}
                />
              </Field>

              <Field label="Validation Required">
                <YesNoSelect
                  value={record.validation_required}
                  onChange={(value) => {
                    updateField("validation_required", value);
                    saveField("validation_required", value);
                  }}
                  disabled={implementationLocked}
                />
              </Field>
            </div>}

            <div style={{ marginTop: "20px", marginBottom: "20px" }}>
              <h3 style={{ marginBottom: "8px" }}>Implementation Task Completion</h3>
              {tasks.length === 0 ? (
                <p style={subtleText}>No implementation tasks were assigned.</p>
              ) : (
                tasks.map((task) => (
                  <TaskCard
                    key={`implementation-${task.id}`}
                    task={task}
                    locked={implementationLocked}
                    canCompleteAssignedTask={Boolean(getAssignedImplementationTask(task))}
                    reviewRequired={taskReviewRequired}
                    submissions={getTaskSubmissions(task).map(assignment => ({ assignment, review: getTaskReview(assignment.id) }))}
                    evidenceFiles={taskEvidenceFiles[task.id] || []}
                    setEvidenceFiles={files => setTaskEvidenceFiles(prev => ({ ...prev, [task.id]: files }))}
                    canReview={canReviewTask(task)}
                    reviewing={reviewingTaskId === task.id}
                    onReview={(decision, comment, email) => reviewImplementationTask(task, decision, comment, email)}
                    completionEmail={taskSignatureEmails[task.id] || ""}
                    setCompletionEmail={(value) => setTaskSignatureEmails((prev) => ({ ...prev, [task.id]: value }))}
                    completing={completingTaskId === task.id}
                    routed={implementationTaskExecutionStarted}
                    evidence={taskEvidence[task.id] || ""}
                    setEvidence={(value) =>
                      setTaskEvidence((prev) => ({ ...prev, [task.id]: value }))
                    }
                    isOverdue={isTaskOverdue(task)}
                    onStart={() => updateTaskStatus(task, "in_progress")}
                    onBlock={() => updateTaskStatus(task, "blocked")}
                    onPendingReview={() => updateTaskStatus(task, "pending_review")}
                    onComplete={() => completeTask(task)}
                  />
                ))
              )}
            </div>

            {implementationVerificationRequired && (
              <div style={{ border: "1px solid #d1d5db", borderRadius: "10px", padding: "16px", marginBottom: "16px" }}>
                <h3 style={{ marginTop: 0, marginBottom: "8px" }}>Implementation Verification</h3>
                <p style={subtleText}>CAPA Owner confirms applicable activities have been completed based on the accepted task evidence.</p>
                <div style={formGridStyle}>
                  {verificationFields.map(([field, label]) => {
                    const disabled = !implementationVerificationEditable || Boolean(savingField);
                    return (
                      <Field key={field} label={label}>
                        <select value={record[field] || ""} disabled={disabled} style={inputStyle(disabled)}
                          onChange={event => void saveImplementationVerification(field, event.target.value)}>
                          <option value="">Select</option>
                          <option value="yes">Yes</option>
                          <option value="no">No</option>
                          <option value="not_applicable">N/A</option>
                        </select>
                      </Field>
                    );
                  })}
                </div>
                {!allTasksAccepted ? <p style={helperTextStyle}>Available to the CAPA Owner after all implementation tasks are accepted.</p> :
                  !implementationVerificationComplete ? <p style={{ ...helperTextStyle, color: "#92400e" }}>All items must be Yes or N/A before formal implementation approval. No or unanswered items prevent submission.</p> :
                  <p style={{ ...helperTextStyle, color: "#15803d" }}>Implementation verification complete.</p>}
              </div>
            )}

            {!taskReviewRequired ? <>
            <Field label="Implementation Evidence">
              <textarea
                value={
                  record.implementation_details ||
                  record.implementation_evidence ||
                  ""
                }
                onChange={(e) =>
                  updateField("implementation_details", e.target.value)
                }
                onBlur={(e) =>
                  saveField("implementation_details", e.target.value)
                }
                disabled={implementationLocked}
                rows={4}
                style={textareaStyle(implementationLocked)}
              />
            </Field>

            <Field label="Implementation Evidence Attachment (Optional)">
              <input
                type="file"
                disabled={implementationLocked || uploadingImplementationEvidence}
                onChange={(event) => {
                  const file = event.target.files?.[0] || null;
                  void uploadImplementationEvidenceFile(file);
                  event.currentTarget.value = "";
                }}
                style={inputStyle(
                  implementationLocked || uploadingImplementationEvidence,
                )}
              />
              <div style={helperTextStyle}>
                Attach supporting evidence such as a validation report, revised procedure,
                training record, photograph, or other implementation record. Maximum 25 MB.
              </div>
              {uploadingImplementationEvidence ? (
                <p style={subtleText}>Uploading attachment...</p>
              ) : null}
              {record?.implementation_evidence_file_url ? (
                <p style={{ marginTop: "8px", marginBottom: 0 }}>
                  <a
                    href={record.implementation_evidence_file_url}
                    download={
                      record.implementation_evidence_file_name || undefined
                    }
                  >
                    Download{" "}
                    {record.implementation_evidence_file_name ||
                      "implementation evidence attachment"}
                  </a>
                </p>
              ) : null}
            </Field>

            </> : <p style={helperTextStyle}>All task evidence is recorded in the individual task cards. Every task must be accepted before formal implementation approval.</p>}
            {!taskReviewRequired && <button
              onClick={markImplemented}
              disabled={implementationLocked}
              style={buttonDisabledStyle(implementationLocked)}
            >
              Mark Implementation Complete
            </button>}

            {record.implemented_by ? (
              <p style={{ color: "#15803d", fontWeight: 700 }}>
                {taskReviewRequired ? "All implementation tasks accepted by" : "Implemented by"} {record.implemented_by} at{" "}
                {record.implemented_at || "N/A"}
              </p>
            ) : null}

            <ApprovalInlinePanel
              sectionKey="implementationapproval-inline"
              gateKey="implementation"
              title="Implementation Approval"
              description="Review completed implementation tasks, implementation evidence, and supporting records before the Effectiveness Plan begins."
              status={record.implementation_approval_status || "not_submitted"}
              comments={implementationApprovalComments}
              setComments={setImplementationApprovalComments}
              submittedBy={record.implementation_submitted_by}
              submittedAt={record.implementation_submitted_at}
              approvedBy={record.implementation_approved_by}
              approvedAt={record.implementation_approved_at}
              rejectedBy={record.implementation_rejected_by}
              rejectedAt={record.implementation_rejected_at}
              disabled={
                !canEditRecord ||
                !record.implemented_by ||
                (implementationVerificationRequired && (!implementationVerificationComplete || Boolean(savingField))) ||
                implementationApproved
              }
              canApprove={canApprove}
              expanded={expandedSections.includes("implementationapproval")}
              onToggle={() => toggleSection("implementationapproval")}
              approvalMatrixTemplates={approvalMatrixTemplates}
              selectedApprovalMatrixId={
                selectedApprovalMatrixByGate["implementation"] || ""
              }
              setSelectedApprovalMatrixId={(value) =>
                setSelectedApprovalMatrixByGate((prev) => ({
                  ...prev,
                  implementation: value,
                }))
              }
              manualApproverEmail={
                manualApproverEmailByGate["implementation"] || ""
              }
              setManualApproverEmail={(value) =>
                setManualApproverEmailByGate((prev) => ({
                  ...prev,
                  implementation: value,
                }))
              }
              manualApproverFunction={
                manualApproverFunctionByGate["implementation"] || ""
              }
              setManualApproverFunction={(value) =>
                setManualApproverFunctionByGate((prev) => ({
                  ...prev,
                  implementation: value,
                }))
              }
              manualApproverJobTitle={
                manualApproverJobTitleByGate["implementation"] || ""
              }
              setManualApproverJobTitle={(value) =>
                setManualApproverJobTitleByGate((prev) => ({
                  ...prev,
                  implementation: value,
                }))
              }
              manualApproverDueDate={
                manualApproverDueDateByGate["implementation"] || ""
              }
              setManualApproverDueDate={(value) =>
                setManualApproverDueDateByGate((prev) => ({
                  ...prev,
                  implementation: value,
                }))
              }
              manualApproverRole={
                manualApproverRoleByGate["implementation"] ||
                manualApproverJobTitleByGate["implementation"] ||
                ""
              }
              setManualApproverRole={(value) =>
                setManualApproverRoleByGate((prev) => ({
                  ...prev,
                  implementation: value,
                }))
              }
              manualApproverRequired={
                manualApproverRequiredByGate["implementation"] !== false
              }
              setManualApproverRequired={(value) =>
                setManualApproverRequiredByGate((prev) => ({
                  ...prev,
                  implementation: value,
                }))
              }
              configuredApprovers={getGateApprovers("implementation")}
              approvalTasks={getGateApprovalTasks("implementation")}
              loadingApprovals={loadingApprovals}
              onLoadMatrix={() => loadApproversFromMatrix("implementation")}
              onAddManualApprover={() => addManualApprover("implementation")}
              onUpdateApproverDueDate={(approverId, dueDate) =>
                updateGateApproverDueDate(
                  "implementation",
                  approverId,
                  dueDate,
                )
              }
              onRemoveApprover={(approverId) =>
                removeGateApprover("implementation", approverId)
              }
              onSubmit={submitImplementationApproval}
              onApprove={approveImplementation}
              onReject={rejectImplementation}
            />
          </WorkflowCard>

          <WorkflowCard
            sectionKey="effectivenessplan"
            title="7. Effectiveness Plan"
            subtitle="Define how CAPA success will be measured before effectiveness verification begins."
            locked={effectivenessPlanLocked}
            expanded={expandedSections.includes("effectivenessplan")}
            onToggle={() => toggleSection("effectivenessplan")}
          >
            {effectivenessPlanLocked && !isLocked ? (
              <p style={subtleText}>
                {effectivenessPlanApproved
                  ? "Effectiveness Plan is approved and locked. Use controlled workflow return if revision is required."
                  : "Implementation Approval is required before the Effectiveness Plan can be edited."}
              </p>
            ) : null}

            <div style={formGridStyle}>
              <Field label="Verification Method">
                <textarea
                  value={
                    record.verification_method ||
                    record.monitoring_method ||
                    record.effectiveness_plan ||
                    ""
                  }
                  onChange={(e) =>
                    updateField("verification_method", e.target.value)
                  }
                  onBlur={(e) =>
                    saveField("verification_method", e.target.value)
                  }
                  disabled={effectivenessPlanLocked}
                  rows={3}
                  style={textareaStyle(effectivenessPlanLocked)}
                />
              </Field>

              <Field label="Success Criteria">
                <textarea
                  value={record.effectiveness_success_criteria || ""}
                  onChange={(e) =>
                    updateField(
                      "effectiveness_success_criteria",
                      e.target.value,
                    )
                  }
                  onBlur={(e) =>
                    saveField("effectiveness_success_criteria", e.target.value)
                  }
                  disabled={effectivenessPlanLocked}
                  rows={3}
                  style={textareaStyle(effectivenessPlanLocked)}
                />
              </Field>

              <Field label="Data to Collect">
                <textarea
                  value={record.effectiveness_data_to_collect || ""}
                  onChange={(e) =>
                    updateField("effectiveness_data_to_collect", e.target.value)
                  }
                  onBlur={(e) =>
                    saveField("effectiveness_data_to_collect", e.target.value)
                  }
                  disabled={effectivenessPlanLocked}
                  rows={3}
                  style={textareaStyle(effectivenessPlanLocked)}
                />
              </Field>

              <Field label="Sample Size">
                <input
                  value={record.effectiveness_sample_size || ""}
                  onChange={(e) =>
                    updateField("effectiveness_sample_size", e.target.value)
                  }
                  onBlur={(e) =>
                    saveField("effectiveness_sample_size", e.target.value)
                  }
                  disabled={effectivenessPlanLocked}
                  style={inputStyle(effectivenessPlanLocked)}
                />
              </Field>

              <Field label="Verification Owner">
                <input
                  value={record.verification_owner || ""}
                  onChange={(e) =>
                    updateField("verification_owner", e.target.value)
                  }
                  onBlur={(e) =>
                    saveField("verification_owner", e.target.value)
                  }
                  disabled={effectivenessPlanLocked}
                  style={inputStyle(effectivenessPlanLocked)}
                />
              </Field>

              <Field label="Verification Due Date">
                <input
                  type="date"
                  value={record.verification_due_date || ""}
                  onChange={(e) => {
                    updateField("verification_due_date", e.target.value);
                    saveField("verification_due_date", e.target.value);
                  }}
                  disabled={effectivenessPlanLocked}
                  style={inputStyle(effectivenessPlanLocked)}
                />
              </Field>
            </div>

            <Field label="Required Objective Evidence">
              <textarea
                value={record.required_objective_evidence || ""}
                onChange={(e) =>
                  updateField("required_objective_evidence", e.target.value)
                }
                onBlur={(e) =>
                  saveField("required_objective_evidence", e.target.value)
                }
                disabled={effectivenessPlanLocked}
                rows={3}
                style={textareaStyle(effectivenessPlanLocked)}
              />
            </Field>

            <ApprovalInlinePanel
              sectionKey="effectivenessplanapproval-inline"
              gateKey="effectiveness_plan"
              title="Approvers / Submit Effectiveness Plan for Approval"
              description="Approve the effectiveness plan before effectiveness verification begins."
              status={
                record.effectiveness_plan_approval_status || "not_submitted"
              }
              comments={effectivenessPlanApprovalComments}
              setComments={setEffectivenessPlanApprovalComments}
              submittedBy={record.effectiveness_plan_submitted_by}
              submittedAt={record.effectiveness_plan_submitted_at}
              approvedBy={record.effectiveness_plan_approved_by}
              approvedAt={record.effectiveness_plan_approved_at}
              rejectedBy={record.effectiveness_plan_rejected_by}
              rejectedAt={record.effectiveness_plan_rejected_at}
              disabled={!canEditRecord || effectivenessPlanApproved}
              canApprove={canApprove}
              expanded={expandedSections.includes("effectivenessplanapproval")}
              onToggle={() => toggleSection("effectivenessplanapproval")}
              approvalMatrixTemplates={approvalMatrixTemplates}
              selectedApprovalMatrixId={
                selectedApprovalMatrixByGate["effectiveness_plan"] || ""
              }
              setSelectedApprovalMatrixId={(value) =>
                setSelectedApprovalMatrixByGate((prev) => ({
                  ...prev,
                  effectiveness_plan: value,
                }))
              }
              manualApproverEmail={
                manualApproverEmailByGate["effectiveness_plan"] || ""
              }
              setManualApproverEmail={(value) =>
                setManualApproverEmailByGate((prev) => ({
                  ...prev,
                  effectiveness_plan: value,
                }))
              }
              manualApproverFunction={
                manualApproverFunctionByGate["effectiveness_plan"] || ""
              }
              setManualApproverFunction={(value) =>
                setManualApproverFunctionByGate((prev) => ({
                  ...prev,
                  effectiveness_plan: value,
                }))
              }
              manualApproverJobTitle={
                manualApproverJobTitleByGate["effectiveness_plan"] || ""
              }
              setManualApproverJobTitle={(value) =>
                setManualApproverJobTitleByGate((prev) => ({
                  ...prev,
                  effectiveness_plan: value,
                }))
              }
              manualApproverDueDate={
                manualApproverDueDateByGate["effectiveness_plan"] || ""
              }
              setManualApproverDueDate={(value) =>
                setManualApproverDueDateByGate((prev) => ({
                  ...prev,
                  effectiveness_plan: value,
                }))
              }
              manualApproverRole={
                manualApproverRoleByGate["effectiveness_plan"] ||
                manualApproverJobTitleByGate["effectiveness_plan"] ||
                ""
              }
              setManualApproverRole={(value) =>
                setManualApproverRoleByGate((prev) => ({
                  ...prev,
                  effectiveness_plan: value,
                }))
              }
              manualApproverRequired={
                manualApproverRequiredByGate["effectiveness_plan"] !== false
              }
              setManualApproverRequired={(value) =>
                setManualApproverRequiredByGate((prev) => ({
                  ...prev,
                  effectiveness_plan: value,
                }))
              }
              configuredApprovers={getGateApprovers("effectiveness_plan")}
              approvalTasks={getGateApprovalTasks("effectiveness_plan")}
              loadingApprovals={loadingApprovals}
              onLoadMatrix={() => loadApproversFromMatrix("effectiveness_plan")}
              onAddManualApprover={() =>
                addManualApprover("effectiveness_plan")
              }
              onUpdateApproverDueDate={(approverId, dueDate) =>
                updateGateApproverDueDate(
                  "effectiveness_plan",
                  approverId,
                  dueDate,
                )
              }
              onRemoveApprover={(approverId) =>
                removeGateApprover("effectiveness_plan", approverId)
              }
              onSubmit={submitEffectivenessPlanApproval}
              onApprove={approveEffectivenessPlan}
              onReject={rejectEffectivenessPlan}
            />
          </WorkflowCard>

          <WorkflowCard
            sectionKey="effectiveness"
            title="8. Effectiveness Verification"
            subtitle="Execute the approved effectiveness plan and document results, recurrence, rating, evidence, and follow-up."
            locked={effectivenessVerificationLocked}
            expanded={expandedSections.includes("effectiveness")}
            onToggle={() => toggleSection("effectiveness")}
          >
            {effectivenessVerificationLocked && !isLocked ? (
              <p style={subtleText}>
                {!effectivenessPlanApproved
                  ? "Effectiveness Plan approval is required before Effectiveness Verification can be edited."
                  : "Effectiveness Verification is locked because closure has been approved or the record is read-only."}
              </p>
            ) : null}

            <div style={formGridStyle}>
              <Field label="Effectiveness Results">
                <textarea
                  value={record.effectiveness_check || ""}
                  onChange={(e) =>
                    updateField("effectiveness_check", e.target.value)
                  }
                  onBlur={(e) =>
                    saveField("effectiveness_check", e.target.value)
                  }
                  disabled={effectivenessVerificationLocked}
                  rows={4}
                  style={textareaStyle(effectivenessVerificationLocked)}
                />
              </Field>

              <Field label="Effectiveness Rating">
                <select
                  value={record.effectiveness_rating || ""}
                  onChange={(e) => {
                    updateField("effectiveness_rating", e.target.value);
                    saveField("effectiveness_rating", e.target.value);
                  }}
                  disabled={effectivenessVerificationLocked}
                  style={inputStyle(effectivenessVerificationLocked)}
                >
                  <option value="">Select</option>
                  <option value="effective">Effective</option>
                  <option value="partially_effective">
                    Partially Effective
                  </option>
                  <option value="not_effective">Not Effective</option>
                </select>
              </Field>

              <Field label="Recurrence Detected">
                <YesNoSelect
                  value={record.recurrence_detected}
                  onChange={(value) => {
                    updateField("recurrence_detected", value);
                    saveField("recurrence_detected", value);
                  }}
                  disabled={effectivenessVerificationLocked}
                />
              </Field>

              <Field label="Follow-up CAPA Required">
                <YesNoSelect
                  value={record.followup_capa_required}
                  onChange={(value) => {
                    updateField("followup_capa_required", value);
                    saveField("followup_capa_required", value);
                  }}
                  disabled={effectivenessVerificationLocked}
                />
              </Field>
            </div>

            {record.effectiveness_rating === "partially_effective" ||
            record.effectiveness_rating === "not_effective" ||
            record.followup_capa_required === "yes" ? (
              <Field label="Follow-up Action">
                <textarea
                  value={record.effectiveness_followup_action || ""}
                  onChange={(e) =>
                    updateField("effectiveness_followup_action", e.target.value)
                  }
                  onBlur={(e) =>
                    saveField("effectiveness_followup_action", e.target.value)
                  }
                  disabled={effectivenessVerificationLocked}
                  rows={3}
                  style={textareaStyle(effectivenessVerificationLocked)}
                />
              </Field>
            ) : null}

            <ApprovalInlinePanel
              sectionKey="closureapproval-inline"
              gateKey="closure"
              title="Approvers / Submit Closure for Approval"
              description="Final approval confirms implementation, task completion, effectiveness verification, and closure readiness. Approval locks the record."
              status={record.closure_approval_status || "not_submitted"}
              comments={closureApprovalComments}
              setComments={setClosureApprovalComments}
              submittedBy={record.closure_submitted_by}
              submittedAt={record.closure_submitted_at}
              approvedBy={record.closure_approved_by || record.signed_by}
              approvedAt={record.closure_approved_at || record.signed_at}
              rejectedBy={record.closure_rejected_by}
              rejectedAt={record.closure_rejected_at}
              disabled={!canEditRecord}
              canApprove={canApprove}
              expanded={expandedSections.includes("closure")}
              onToggle={() => toggleSection("closure")}
              approvalMatrixTemplates={approvalMatrixTemplates}
              selectedApprovalMatrixId={
                selectedApprovalMatrixByGate["closure"] || ""
              }
              setSelectedApprovalMatrixId={(value) =>
                setSelectedApprovalMatrixByGate((prev) => ({
                  ...prev,
                  closure: value,
                }))
              }
              manualApproverEmail={manualApproverEmailByGate["closure"] || ""}
              setManualApproverEmail={(value) =>
                setManualApproverEmailByGate((prev) => ({
                  ...prev,
                  closure: value,
                }))
              }
              manualApproverFunction={
                manualApproverFunctionByGate["closure"] || ""
              }
              setManualApproverFunction={(value) =>
                setManualApproverFunctionByGate((prev) => ({
                  ...prev,
                  closure: value,
                }))
              }
              manualApproverJobTitle={
                manualApproverJobTitleByGate["closure"] || ""
              }
              setManualApproverJobTitle={(value) =>
                setManualApproverJobTitleByGate((prev) => ({
                  ...prev,
                  closure: value,
                }))
              }
              manualApproverDueDate={
                manualApproverDueDateByGate["closure"] || ""
              }
              setManualApproverDueDate={(value) =>
                setManualApproverDueDateByGate((prev) => ({
                  ...prev,
                  closure: value,
                }))
              }
              manualApproverRole={
                manualApproverRoleByGate["closure"] ||
                manualApproverJobTitleByGate["closure"] ||
                ""
              }
              setManualApproverRole={(value) =>
                setManualApproverRoleByGate((prev) => ({
                  ...prev,
                  closure: value,
                }))
              }
              manualApproverRequired={
                manualApproverRequiredByGate["closure"] !== false
              }
              setManualApproverRequired={(value) =>
                setManualApproverRequiredByGate((prev) => ({
                  ...prev,
                  closure: value,
                }))
              }
              configuredApprovers={getGateApprovers("closure")}
              approvalTasks={getGateApprovalTasks("closure")}
              loadingApprovals={loadingApprovals}
              onLoadMatrix={() => loadApproversFromMatrix("closure")}
              onAddManualApprover={() => addManualApprover("closure")}
              onUpdateApproverDueDate={(approverId, dueDate) =>
                updateGateApproverDueDate("closure", approverId, dueDate)
              }
              onRemoveApprover={(approverId) =>
                removeGateApprover("closure", approverId)
              }
              onSubmit={submitClosureApproval}
              onApprove={approveClosure}
              onReject={rejectClosure}
            />
          </WorkflowCard>

          {canReturnCapaWorkflow ? (
            <WorkflowCard
              sectionKey="workflow-return"
              title="Controlled Workflow Return"
              subtitle="Return an approved CAPA to an earlier phase. Available only to the CAPA Coordinator, CAPA Administrator, and VP Quality after Investigation approval."
              expanded={expandedSections.includes("workflow-return")}
              onToggle={() => toggleSection("workflow-return")}
            >
              <div style={lockedNoticeStyle}>
                Approved history is preserved. The selected phase is reopened,
                applicable downstream approvals are reset, and pending
                downstream tasks are cancelled.
              </div>

              <div style={formGridStyle}>
                <Field label="Return CAPA To">
                  <select
                    value={returnTargetPhase}
                    onChange={(event) =>
                      setReturnTargetPhase(event.target.value)
                    }
                    style={inputStyle(false)}
                  >
                    <option value="">Select phase</option>
                    <option value="initiation">Initiation</option>
                    <option value="evaluation">Evaluation</option>
                    <option value="investigation">Investigation</option>
                    <option value="action_plan">Action Plan Proposal</option>
                    <option value="implementation_task_assignment">
                      Implementation Task Assignment
                    </option>
                    <option value="implementation">Implementation</option>
                    {record?.implemented_by ? (
                      <option value="effectiveness_plan">
                        Effectiveness Plan
                      </option>
                    ) : null}
                    {effectivenessPlanApproved ? (
                      <option value="effectiveness_verification">
                        Effectiveness Verification
                      </option>
                    ) : null}
                  </select>
                </Field>

                <Field label="Workflow Return Rationale">
                  <textarea
                    value={workflowReturnReason}
                    onChange={(event) =>
                      setWorkflowReturnReason(event.target.value)
                    }
                    rows={4}
                    style={textareaStyle(false)}
                    placeholder="Explain why the approved CAPA must be returned and what requires revision."
                  />
                </Field>

                <Field label="Electronic Signature Email">
                  <input
                    type="email"
                    value={workflowReturnSignatureEmail}
                    onChange={(event) =>
                      setWorkflowReturnSignatureEmail(event.target.value)
                    }
                    style={inputStyle(false)}
                  />
                  <div style={helperTextStyle}>
                    Must match the logged-in user:{" "}
                    {currentUserEmail || "unknown"}
                  </div>
                </Field>

                <Field label="Electronic Signature Date">
                  <input
                    value="Recorded automatically when Return CAPA is executed"
                    readOnly
                    style={inputStyle(true)}
                  />
                  <div style={helperTextStyle}>
                    The system records the exact date and time with the signed
                    return event.
                  </div>
                </Field>
              </div>

              <button
                onClick={returnCapaToPreviousPhase}
                disabled={returningWorkflow}
                style={buttonDisabledStyle(returningWorkflow)}
              >
                {returningWorkflow
                  ? "Returning CAPA..."
                  : "Return CAPA to Selected Phase"}
              </button>
            </WorkflowCard>
          ) : null}

          {!isLocked ? (
            <WorkflowCard
              sectionKey="cancel"
              title="Cancel CAPA"
              subtitle="Cancel only when CAPA was initiated in error, duplicated, superseded, or no longer justified. Cancellation locks the record."
              expanded={expandedSections.includes("cancel")}
              onToggle={() => toggleSection("cancel")}
            >
              <div style={formGridStyle}>
                <Field label="Cancel Reason">
                  <select
                    value={cancelReason}
                    onChange={(e) => setCancelReason(e.target.value)}
                    disabled={!canCancelCapa}
                    style={inputStyle(!canCancelCapa)}
                  >
                    <option value="">Select</option>
                    <option value="initiated_in_error">
                      Initiated in Error
                    </option>
                    <option value="duplicate">Duplicate CAPA</option>
                    <option value="merged">Merged into Another CAPA</option>
                    <option value="issue_not_confirmed">
                      Issue Not Confirmed
                    </option>
                    <option value="superseded">Superseded</option>
                  </select>
                </Field>

                <Field label="Cancellation Justification">
                  <textarea
                    value={cancellationJustification}
                    onChange={(e) =>
                      setCancellationJustification(e.target.value)
                    }
                    disabled={!canCancelCapa}
                    rows={3}
                    style={textareaStyle(!canCancelCapa)}
                  />
                </Field>
              </div>

              <button
                onClick={cancelCapa}
                disabled={!canCancelCapa}
                style={dangerButtonStyle}
              >
                Cancel and Lock CAPA
              </button>
            </WorkflowCard>
          ) : null}

          <details style={workflowCardStyle}>
            <summary style={{ cursor: "pointer", fontSize: "20px", fontWeight: 700, marginBottom: "10px" }}>Activity History ({auditHistory.length})</summary>
            <p style={{ marginTop: 0, color: "#64748b" }}>
              Read-only chronological history of governed CAPA workflow activity.
            </p>

            {auditHistoryLoading ? (
              <div style={evidenceBoxStyle}>Loading activity history...</div>
            ) : auditHistory.length === 0 ? (
              <div style={evidenceBoxStyle}>
                No CAPA activity history has been recorded yet.
              </div>
            ) : (
              <div style={{ display: "grid", gap: 10 }}>
                {auditHistory.map((entry) => (
                  <div key={entry.id} style={evidenceBoxStyle}>
                    <div
                      style={{
                        display: "flex",
                        justifyContent: "space-between",
                        gap: 16,
                        flexWrap: "wrap",
                      }}
                    >
                      <strong>
                        {String(entry.action || "CAPA activity")
                          .replace(/_/g, " ")
                          .replace(/\b\w/g, (character) =>
                            character.toUpperCase(),
                          )}
                      </strong>
                      <span style={{ color: "#64748b", fontSize: 13 }}>
                        {entry.created_at
                          ? formatCapaApprovalDateTime(entry.created_at)
                          : "Date not available"}
                      </span>
                    </div>

                    <div style={{ marginTop: 6 }}>
                      {entry.details || "No additional details recorded."}
                    </div>

                    <div
                      style={{
                        marginTop: 8,
                        color: "#64748b",
                        fontSize: 13,
                      }}
                    >
                      Performed by: {entry.user_email || "System"}
                    </div>
                  </div>
                ))}
              </div>
            )}
          </details>

          <section style={workflowCardStyle}>
            <h2 style={{ marginTop: 0 }}>
              Electronic Signature / Lock Evidence
            </h2>
            <div style={summaryGridStyle}>
              <SummaryCard label="Signed By" value={record.signed_by} />
              <SummaryCard label="Signed At" value={record.signed_at} />
              <SummaryCard label="Approved By" value={record.approved_by} />
              <SummaryCard label="Approved At" value={record.approved_at} />
              <SummaryCard label="Locked By" value={record.locked_by} />
              <SummaryCard label="Locked At" value={record.locked_at} />
            </div>

            {record.signature_meaning ? (
              <div style={evidenceBoxStyle}>
                <strong>Signature Meaning</strong>
                <p style={{ marginBottom: 0 }}>{record.signature_meaning}</p>
              </div>
            ) : null}

            {record.status === "cancelled" ? (
              <div style={evidenceBoxStyle}>
                <strong>Cancellation Evidence</strong>
                <p>
                  <strong>Reason:</strong> {record.cancel_reason || "N/A"}
                </p>
                <p>
                  <strong>Justification:</strong>{" "}
                  {record.cancellation_justification || "N/A"}
                </p>
                <p>
                  <strong>Cancelled By:</strong> {record.cancelled_by || "N/A"}
                </p>
                <p>
                  <strong>Cancelled At:</strong> {record.cancelled_at || "N/A"}
                </p>
              </div>
            ) : null}
          </section>
        </div>

        {showIntelligenceBar ? (
        <aside style={sidebarStyle} className="no-print">
          <SidebarCard title="Governance Intelligence">
            <SidebarItem
              label="Risk Level"
              value={record.risk_level || "Not Rated"}
            />
            <SidebarItem
              label="Severity"
              value={record.severity || "Not Rated"}
            />
            <SidebarItem
              label="Recurrence"
              value={record.recurrence_count || 0}
            />
            <SidebarItem
              label="Supplier Risk"
              value={record.supplier_risk || "N/A"}
            />
          </SidebarCard>

          <SidebarCard title="Execution Tasks">
            <SidebarItem label="Total Tasks" value={tasks.length} />
            <SidebarItem label="Open / Active" value={incompleteTasks.length} />
            <SidebarItem label="Overdue" value={overdueTasks.length} />
            <SidebarItem
              label="Completion"
              value={`${tasks.length - incompleteTasks.length}/${tasks.length}`}
            />
          </SidebarCard>

          <SidebarCard title="Approval Status">
            <SidebarItem
              label="Investigation"
              value={record.investigation_approval_status || "Not Submitted"}
            />
            <SidebarItem
              label="Implementation"
              value={record.implementation_approval_status || "Not Submitted"}
            />
            <SidebarItem
              label="Effectiveness Plan"
              value={
                record.effectiveness_plan_approval_status || "Not Submitted"
              }
            />
            <SidebarItem
              label="Closure"
              value={record.closure_approval_status || "Not Submitted"}
            />
            <SidebarItem label="User Role" value={userRole || "none"} />
          </SidebarCard>

          <SidebarCard title="Related Records">
            <SidebarItem
              label="Supplier"
              value={record.supplier_name || "N/A"}
            />
            <SidebarItem
              label="Linked NCMR"
              value={record.linked_ncmr_title || "N/A"}
            />
            {record.followup_capa_id ? (
              <Link href={`/capa/${record.followup_capa_id}`}>
                Open Follow-up CAPA
              </Link>
            ) : null}
          </SidebarCard>
        </aside>
        ) : null}
      </div>
    </main>
  );
}

function WorkflowCard({
  sectionKey,
  title,
  subtitle,
  children,
  locked = false,
  expanded,
  onToggle,
}: {
  sectionKey: string;
  title: string;
  subtitle: string;
  children: ReactNode;
  locked?: boolean;
  expanded: boolean;
  onToggle: () => void;
}) {
  return (
    <div
      style={{
        border: "1px solid #d1d5db",
        borderRadius: "12px",
        padding: "14px",
        marginTop: "18px",
        opacity: locked ? 0.82 : 1,
        borderLeft: `8px solid ${locked ? "#9ca3af" : "#2563eb"}`,
      }}
    >
      <button
        type="button"
        onClick={onToggle}
        style={collapseHeaderButtonStyle}
        aria-expanded={expanded}
        aria-controls={sectionKey}
      >
        <div>
          <h2 style={{ margin: "0 0 4px 0" }}>
            {expanded ? "▼" : "▶"} {title}
          </h2>
          <p style={{ ...subtleText, margin: 0 }}>{subtitle}</p>
        </div>
      </button>

      {expanded ? <div id={sectionKey}>{children}</div> : null}
    </div>
  );
}

function ApprovalInlinePanel({
  sectionKey,
  gateKey,
  title,
  description,
  status,
  comments,
  setComments,
  submittedBy,
  submittedAt,
  approvedBy,
  approvedAt,
  rejectedBy,
  rejectedAt,
  disabled,
  canApprove,
  expanded,
  approvalMatrixTemplates,
  selectedApprovalMatrixId,
  setSelectedApprovalMatrixId,
  manualApproverEmail,
  setManualApproverEmail,
  manualApproverFunction,
  setManualApproverFunction,
  manualApproverJobTitle,
  setManualApproverJobTitle,
  manualApproverDueDate,
  setManualApproverDueDate,
  manualApproverRole,
  setManualApproverRole,
  manualApproverRequired,
  setManualApproverRequired,
  configuredApprovers,
  approvalTasks,
  loadingApprovals,
  onLoadMatrix,
  onAddManualApprover,
  onUpdateApproverDueDate,
  onRemoveApprover,
  onToggle,
  onSubmit,
  onApprove,
  onReject,
}: {
  sectionKey: string;
  gateKey: ApprovalGateKey;
  title: string;
  description: string;
  status: string;
  comments: string;
  setComments: (value: string) => void;
  submittedBy?: string;
  submittedAt?: string;
  approvedBy?: string;
  approvedAt?: string;
  rejectedBy?: string;
  rejectedAt?: string;
  disabled: boolean;
  canApprove: boolean;
  expanded: boolean;
  approvalMatrixTemplates: any[];
  selectedApprovalMatrixId: string;
  setSelectedApprovalMatrixId: (value: string) => void;
  manualApproverEmail: string;
  setManualApproverEmail: (value: string) => void;
  manualApproverFunction: string;
  setManualApproverFunction: (value: string) => void;
  manualApproverJobTitle: string;
  setManualApproverJobTitle: (value: string) => void;
  manualApproverDueDate: string;
  setManualApproverDueDate: (value: string) => void;
  manualApproverRole: string;
  setManualApproverRole: (value: string) => void;
  manualApproverRequired: boolean;
  setManualApproverRequired: (value: boolean) => void;
  configuredApprovers: CapaGateApprover[];
  approvalTasks: CapaApprovalTask[];
  loadingApprovals: boolean;
  onLoadMatrix: () => void;
  onAddManualApprover: () => void;
  onUpdateApproverDueDate: (approverId: string, dueDate: string) => void;
  onRemoveApprover: (approverId: string) => void;
  onToggle: () => void;
  onSubmit: () => void;
  onApprove: () => void;
  onReject: () => void;
}) {
  const isApproved = status === "approved";
  const isPending = status === "pending";

  if (isApproved || isPending) {
    const normalizedTaskByEmail = new Map(
      approvalTasks.map((task) => [
        String(task.assigned_to_email || "").trim().toLowerCase(),
        task,
      ]),
    );
    const gateName = title
      .replace("Approvers / Submit ", "")
      .replace(" for Approval", "")
      .trim();

    if (isPending) {
      return (
        <div
          id={sectionKey}
          style={{
            border: "1px solid #bfdbfe",
            borderRadius: "14px",
            background: "#eff6ff",
            padding: "20px",
            marginTop: "18px",
          }}
        >
          <h3 style={{ margin: "0 0 8px 0", color: "#1e3a8a" }}>
            {gateName} Approval Pending
          </h3>
          <p style={{ margin: "0 0 18px 0", color: "#1e3a8a" }}>
            The {gateName} package has been submitted. Required reviewers will
            complete their decisions from My Workspace.
          </p>

          <div
            style={{
              border: "1px solid #bfdbfe",
              borderRadius: "12px",
              overflow: "hidden",
              background: "#ffffff",
            }}
          >
            <div
              style={{
                padding: "12px 16px",
                background: "#dbeafe",
                color: "#1e3a8a",
                fontWeight: 800,
                fontSize: "16px",
              }}
            >
              Reviewer Approval Status
            </div>

            <div style={{ overflowX: "auto" }}>
              <table style={{ width: "100%", borderCollapse: "collapse", fontSize: "14px" }}>
                <thead>
                  <tr>
                    <th style={tableHeaderStyle}>Function</th>
                    <th style={tableHeaderStyle}>Reviewer</th>
                    <th style={tableHeaderStyle}>Status</th>
                    <th style={tableHeaderStyle}>Decision Date</th>
                  </tr>
                </thead>
                <tbody>
                  {configuredApprovers.map((approver) => {
                    const task = normalizedTaskByEmail.get(
                      String(approver.approver_email || "").trim().toLowerCase(),
                    );
                    const taskStatus = String(task?.status || "pending").toLowerCase();
                    const displayStatus =
                      taskStatus === "approved"
                        ? "Approved"
                        : taskStatus === "rejected"
                          ? "Rejected"
                          : taskStatus === "cancelled"
                            ? "Cancelled"
                            : "Pending";

                    return (
                      <tr key={approver.id}>
                        <td style={tableCellStyle}>
                          {[approver.approver_function, approver.approver_job_title || approver.approver_role]
                            .filter(Boolean)
                            .join(" - ") || "N/A"}
                        </td>
                        <td style={tableCellStyle}>{approver.approver_email}</td>
                        <td style={tableCellStyle}>
                          <strong>{displayStatus}</strong>
                        </td>
                        <td style={tableCellStyle}>
                          {task?.signed_at ? formatCapaApprovalDateTime(task.signed_at) : "—"}
                        </td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>
          </div>
        </div>
      );
    }

    return (
      <div
        id={sectionKey}
        style={{
          border: "1px solid #bfdbfe",
          borderRadius: "14px",
          background: "#eff6ff",
          padding: "20px",
          marginTop: "18px",
        }}
      >
        <h3 style={{ margin: "0 0 18px 0", color: "#1e3a8a" }}>
          {gateName} Approval Status
        </h3>

        <div
          style={{
            border: "1px solid #bfdbfe",
            borderRadius: "12px",
            overflow: "hidden",
            background: "#ffffff",
          }}
        >
          <div
            style={{
              padding: "12px 16px",
              background: "#dbeafe",
              color: "#1e3a8a",
              fontWeight: 800,
              fontSize: "16px",
            }}
          >
            Reviewer Approval Status
          </div>

          <div style={{ overflowX: "auto" }}>
            <table style={{ width: "100%", borderCollapse: "collapse", fontSize: "14px" }}>
              <thead>
                <tr>
                  <th style={tableHeaderStyle}>Function</th>
                  <th style={tableHeaderStyle}>Reviewer</th>
                  <th style={tableHeaderStyle}>Status</th>
                  <th style={tableHeaderStyle}>Decision Date</th>
                </tr>
              </thead>
              <tbody>
                {configuredApprovers.map((approver) => {
                  const task = normalizedTaskByEmail.get(
                    String(approver.approver_email || "").trim().toLowerCase(),
                  );
                  const taskStatus = String(task?.status || "approved").toLowerCase();
                  const displayStatus =
                    taskStatus === "approved"
                      ? "Approved"
                      : taskStatus === "rejected"
                        ? "Rejected"
                        : taskStatus === "cancelled"
                          ? "Cancelled"
                          : "Pending";

                  return (
                    <tr key={approver.id}>
                      <td style={tableCellStyle}>
                        {[approver.approver_function, approver.approver_job_title || approver.approver_role]
                          .filter(Boolean)
                          .join(" - ") || "N/A"}
                      </td>
                      <td style={tableCellStyle}>{approver.approver_email}</td>
                      <td style={tableCellStyle}>
                        <strong>{displayStatus}</strong>
                      </td>
                      <td style={tableCellStyle}>
                        {task?.signed_at ? formatCapaApprovalDateTime(task.signed_at) : "—"}
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        </div>
      </div>
    );
  }

  if (disabled) {
    return null;
  }

  return (
    <div
      id={sectionKey}
      style={{
        borderTop: "1px solid #e5e7eb",
        marginTop: "18px",
        paddingTop: "18px",
      }}
    >
      <h3 style={{ marginTop: 0 }}>{title}</h3>
      <p style={{ ...subtleText, marginTop: 0 }}>{description}</p>

      <div
        style={{
          border: "1px solid #d1d5db",
          borderRadius: "10px",
          padding: "12px",
          marginBottom: "12px",
          background: "#f9fafb",
        }}
      >
        <h4 style={{ marginTop: 0 }}>Approval Assignments</h4>

        <div style={formGridStyle}>
          <Field label="Approval Matrix">
            <select
              value={selectedApprovalMatrixId}
              onChange={(e) => setSelectedApprovalMatrixId(e.target.value)}
              disabled={loadingApprovals}
              style={inputStyle(loadingApprovals)}
            >
              <option value="">Select approval matrix</option>
              {approvalMatrixTemplates.map((template: any) => (
                <option key={template.id} value={template.id}>
                  {template.template_name || template.name || "Approval Matrix"}
                </option>
              ))}
            </select>
          </Field>

          <div style={{ display: "flex", alignItems: "end" }}>
            <button
              type="button"
              onClick={onLoadMatrix}
              disabled={loadingApprovals}
              style={buttonDisabledStyle(loadingApprovals)}
            >
              Load Matrix
            </button>
          </div>
        </div>

        <div style={formGridStyle}>
          <Field label="Function">
            <input
              value={manualApproverFunction}
              onChange={(e) => setManualApproverFunction(e.target.value)}
              placeholder="Quality, Operations, Regulatory Affairs"
              disabled={loadingApprovals}
              style={inputStyle(loadingApprovals)}
            />
          </Field>

          <Field label="Job Title">
            <input
              value={manualApproverJobTitle}
              onChange={(e) => {
                setManualApproverJobTitle(e.target.value);
                setManualApproverRole(e.target.value);
              }}
              placeholder="Quality Manager, Quality Engineer"
              disabled={loadingApprovals}
              style={inputStyle(loadingApprovals)}
            />
          </Field>

          <Field label="User Email">
            <input
              type="email"
              value={manualApproverEmail}
              onChange={(e) => setManualApproverEmail(e.target.value)}
              placeholder="approver@company.com"
              disabled={loadingApprovals}
              style={inputStyle(loadingApprovals)}
            />
          </Field>

          <Field label="Due Date">
            <input
              type="date"
              value={manualApproverDueDate}
              onChange={(e) => setManualApproverDueDate(e.target.value)}
              disabled={loadingApprovals}
              style={inputStyle(loadingApprovals)}
            />
          </Field>

          <div style={{ display: "flex", alignItems: "end" }}>
            <button
              type="button"
              onClick={onAddManualApprover}
              disabled={loadingApprovals}
              style={buttonDisabledStyle(loadingApprovals)}
            >
              Add Approver
            </button>
          </div>
        </div>

        {configuredApprovers.length > 0 ? (
          <table
            style={{
              width: "100%",
              borderCollapse: "collapse",
              fontSize: "13px",
            }}
          >
            <thead>
              <tr>
                <th style={tableHeaderStyle}>Order</th>
                <th style={tableHeaderStyle}>Function</th>
                <th style={tableHeaderStyle}>Job Title</th>
                <th style={tableHeaderStyle}>User</th>
                <th style={tableHeaderStyle}>Due Date</th>
                <th style={tableHeaderStyle}>Actions</th>
              </tr>
            </thead>
            <tbody>
              {configuredApprovers.map((approver) => (
                <tr key={approver.id}>
                  <td style={tableCellStyle}>
                    {approver.approval_order || "-"}
                  </td>
                  <td style={tableCellStyle}>
                    {approver.approver_function || "N/A"}
                  </td>
                  <td style={tableCellStyle}>
                    {approver.approver_job_title ||
                      approver.approver_role ||
                      "N/A"}
                  </td>
                  <td style={tableCellStyle}>{approver.approver_email}</td>
                  <td style={tableCellStyle}>
                    <input
                      type="date"
                      value={approver.approver_due_date || ""}
                      onChange={(event) =>
                        onUpdateApproverDueDate(approver.id, event.target.value)
                      }
                      aria-label={`Due date for ${approver.approver_email}`}
                      style={{ ...inputStyle(false), minWidth: "145px" }}
                    />
                  </td>
                  <td style={tableCellStyle}>
                    <button
                      type="button"
                      onClick={() => onRemoveApprover(approver.id)}
                      style={dangerButtonStyle}
                    >
                      Remove
                    </button>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        ) : (
          <p style={subtleText}>No approvers configured.</p>
        )}
      </div>

      <Field label="Submission Comments">
        <textarea
          value={comments}
          onChange={(e) => setComments(e.target.value)}
          rows={3}
          style={textareaStyle(false)}
        />
      </Field>

      <p style={{ ...subtleText, marginTop: "12px" }}>
        Adding an approver only prepares the approval package. The package is
        not routed until you click Submit for Approval.
      </p>

      <button onClick={onSubmit} style={primaryButtonStyle}>
        Submit for Approval
      </button>
    </div>
  );
}

function TaskCard({
  task,
  locked,
  routed,
  evidence,
  setEvidence,
  isOverdue,
  onStart,
  onBlock,
  onPendingReview,
  onComplete,
  canManagePlanning = false,
  canCompleteAssignedTask = false,
  reviewRequired = false,
  submissions = [],
  evidenceFiles = [],
  setEvidenceFiles,
  canReview = false,
  reviewing = false,
  onReview,
  completionEmail = "",
  setCompletionEmail,
  completing = false,
  editing = false,
  editingTask = null,
  setEditingTask,
  onEdit,
  onCancelEdit,
  onSaveEdit,
  onDelete,
}: {
  task: CapaTask;
  locked: boolean;
  routed: boolean;
  evidence: string;
  setEvidence: (value: string) => void;
  isOverdue: boolean;
  onStart: () => void;
  onBlock: () => void;
  onPendingReview: () => void;
  onComplete: () => void;
  canManagePlanning?: boolean;
  canCompleteAssignedTask?: boolean;
  reviewRequired?: boolean;
  submissions?: { assignment: CapaApprovalTask; review?: CapaTaskReview }[];
  evidenceFiles?: File[];
  setEvidenceFiles?: (files: File[]) => void;
  canReview?: boolean;
  reviewing?: boolean;
  onReview?: (decision: "accepted" | "rejected", comment: string, email: string) => void;
  completionEmail?: string;
  setCompletionEmail?: (value: string) => void;
  completing?: boolean;
  editing?: boolean;
  editingTask?: {
    task_type: string;
    task_title: string;
    task_description: string;
    owner: string;
    due_date: string;
  } | null;
  setEditingTask?: (value: {
    task_type: string;
    task_title: string;
    task_description: string;
    owner: string;
    due_date: string;
  }) => void;
  onEdit?: () => void;
  onCancelEdit?: () => void;
  onSaveEdit?: () => void;
  onDelete?: () => void;
}) {
  const complete = ["complete", "completed"].includes(String(task.status || "").toLowerCase());
  const [reviewComment, setReviewComment] = useState("");
  const [reviewEmail, setReviewEmail] = useState("");
  const currentReview = submissions[0]?.review;
  const reviewStatus = currentReview?.decision === "accepted" ? "Accepted" : complete ? "Awaiting CAPA owner review" : submissions.some(s => s.review?.decision === "rejected") ? "Returned for correction" : task.status;

  return (
    <div
      style={{
        border: "1px solid #d1d5db",
        borderLeft: `6px solid ${complete ? "#16a34a" : isOverdue ? "#dc2626" : "#d97706"}`,
        borderRadius: "12px",
        padding: "14px",
        marginBottom: "12px",
        background: "#ffffff",
      }}
    >
      {editing && editingTask && setEditingTask ? (
        <div style={{ display: "grid", gap: "12px" }}>
          <Field label="Task Type">
            <select
              value={editingTask.task_type}
              onChange={(event) =>
                setEditingTask({ ...editingTask, task_type: event.target.value })
              }
              style={inputStyle(false)}
            >
              <option value="corrective_action">Corrective Action</option>
              <option value="preventive_action">Preventive Action</option>
              <option value="correction">Correction</option>
              <option value="containment">Containment</option>
              <option value="verification">Verification</option>
              <option value="other">Other</option>
            </select>
          </Field>

          <Field label="Task Title">
            <input
              value={editingTask.task_title}
              onChange={(event) =>
                setEditingTask({ ...editingTask, task_title: event.target.value })
              }
              style={inputStyle(false)}
            />
          </Field>

          <Field label="Task Description">
            <textarea
              value={editingTask.task_description}
              onChange={(event) =>
                setEditingTask({
                  ...editingTask,
                  task_description: event.target.value,
                })
              }
              rows={3}
              style={textareaStyle(false)}
            />
          </Field>

          <div style={formGridStyle}>
            <Field label="Task Owner Email">
              <input
                type="email"
                value={editingTask.owner}
                onChange={(event) =>
                  setEditingTask({ ...editingTask, owner: event.target.value })
                }
                style={inputStyle(false)}
              />
            </Field>

            <Field label="Due Date">
              <input
                type="date"
                value={editingTask.due_date}
                onChange={(event) =>
                  setEditingTask({ ...editingTask, due_date: event.target.value })
                }
                style={inputStyle(false)}
              />
            </Field>
          </div>

          <div style={{ display: "flex", gap: "10px", flexWrap: "wrap" }}>
            <button type="button" onClick={onSaveEdit} style={primaryButtonStyle}>
              Save Task
            </button>
            <button type="button" onClick={onCancelEdit} style={secondaryButtonStyle}>
              Cancel
            </button>
          </div>
        </div>
      ) : (
        <>
          <div
            style={{
              display: "flex",
              justifyContent: "space-between",
              gap: "12px",
              alignItems: "flex-start",
            }}
          >
            <h4 style={{ margin: "0 0 6px 0" }}>
              {task.task_title || "Implementation Task"}
            </h4>

            {canManagePlanning ? (
              <div style={{ display: "flex", gap: "8px", flexWrap: "wrap" }}>
                <button type="button" onClick={onEdit} style={secondaryButtonStyle}>
                  Edit
                </button>
                <button type="button" onClick={onDelete} style={dangerButtonStyle}>
                  Delete
                </button>
              </div>
            ) : null}
          </div>

      <div style={{ color: "#6b7280", marginBottom: "8px" }}>
        {formatTaskType(task.task_type)}
      </div>

      {task.task_description ? (
        <p style={{ marginTop: 0 }}>{task.task_description}</p>
      ) : null}

      <div style={formGridStyle}>
        <SummaryCard label="Owner" value={task.owner_email || task.owner} />
        <SummaryCard label="Due Date" value={task.due_date} />
        <SummaryCard
          label="Status"
          value={reviewRequired ? reviewStatus : isOverdue && !complete ? "overdue" : task.status}
        />
        <SummaryCard label="Completed By" value={complete ? task.completed_by : null} />
      </div>

      {complete ? (
        <div style={evidenceBoxStyle}>
          <strong>Completion Signature</strong>
          <p style={{ marginBottom: 0 }}>
            {task.signature_meaning || "Task completed."}
          </p>
          <p style={{ marginBottom: 0 }}>
            Completed by {task.completed_by || "N/A"} at{" "}
            {task.completed_at ? formatCapaApprovalDateTime(task.completed_at) : "N/A"}
          </p>
          <p style={{ marginBottom: 0 }}>
            Evidence: {task.completion_evidence || "N/A"}
          </p>
        </div>
      ) : canCompleteAssignedTask ? (
        <div style={{ marginTop: "14px" }}>
          <Field label="Completion Evidence">
            <textarea value={evidence}
              onChange={(event) => setEvidence(event.target.value)}
              rows={4} disabled={completing}
              placeholder="Describe the completed implementation work and supporting evidence."
              style={textareaStyle(completing)} />
          </Field>
          {reviewRequired && <Field label="Implementation Evidence Attachments (Optional)">
            <input type="file" multiple disabled={completing} onChange={event => setEvidenceFiles?.(Array.from(event.target.files || []))} style={inputStyle(completing)} />
            <div style={helperTextStyle}>Maximum 25 MB per file. Attach evidence specific to this task.</div>
            {evidenceFiles.map((file, index) => <div key={index}>{file.name}</div>)}
          </Field>}
          <Field label="Re-enter Your Email for E-Signature">
            <input type="email" value={completionEmail}
              onChange={(event) => setCompletionEmail?.(event.target.value)}
              disabled={completing} style={inputStyle(completing)} />
          </Field>
          <button type="button" onClick={onComplete} disabled={completing}
            style={buttonDisabledStyle(completing)}>
            {completing ? "Submitting..." : reviewRequired ? "Submit Completed Task for Review" : "Complete Task"}
          </button>
        </div>
      ) : (
        <p style={{ ...subtleText, marginTop: "12px", marginBottom: 0 }}>
          {routed
            ? "Only the assigned, authorized task owner can complete this task from their CAPA work item."
            : "This task will be routed to the assignee's work queue when Start Implementation is confirmed."}
        </p>
      )}
      {reviewRequired && submissions.filter(s => ["approved","complete","completed"].includes(s.assignment.status || "")).map(({ assignment, review }) => (
        <div key={assignment.id} style={{ ...evidenceBoxStyle, marginTop: "10px" }}>
          <strong>{review ? (review.decision === "accepted" ? "Accepted" : "Rejected — returned for correction") : "Submitted for owner review"}</strong>
          <p>{assignment.completion_comment || assignment.approver_comment || "No completion comment"}</p>
          <p style={subtleText}>Signed by {assignment.signed_by} on {formatCapaApprovalDateTime(assignment.signed_at)}</p>
          {(Array.isArray(assignment.task_attachments) ? assignment.task_attachments : []).map(file => (
            <button type="button" key={file.path} style={secondaryButtonStyle} onClick={async () => {
              const result = await supabase.storage.from("capa-task-evidence").download(file.path);
              if (result.error) { alert(result.error.message); return; }
              const url = URL.createObjectURL(result.data);
              const link = document.createElement("a"); link.href = url; link.download = file.name; link.click(); setTimeout(() => URL.revokeObjectURL(url), 1000);
            }}>Download {file.name}</button>
          ))}
          {review && <p>{review.decision === "accepted" ? "Accepted" : "Rejected"} by {review.reviewed_by} on {formatCapaApprovalDateTime(review.reviewed_at)}. {review.review_comment}</p>}
        </div>
      ))}
      {canReview && <div style={{ ...evidenceBoxStyle, marginTop: "14px" }}>
        <strong>CAPA Owner Review</strong>
        <Field label="Review Comment (required to reject)">
          <textarea value={reviewComment} onChange={event => setReviewComment(event.target.value)} disabled={reviewing} rows={3} style={textareaStyle(reviewing)} />
        </Field>
        <Field label="Re-enter Your Email for E-Signature">
          <input type="email" value={reviewEmail} onChange={event => setReviewEmail(event.target.value)} disabled={reviewing} style={inputStyle(reviewing)} />
        </Field>
        <div style={{ display: "flex", gap: "8px", flexWrap: "wrap" }}>
          <button type="button" disabled={reviewing} onClick={() => onReview?.("accepted", reviewComment, reviewEmail)} style={buttonDisabledStyle(reviewing)}>Accept Task</button>
          <button type="button" disabled={reviewing} onClick={() => onReview?.("rejected", reviewComment, reviewEmail)} style={dangerButtonStyle}>Reject Task</button>
        </div>
      </div>}
        </>
      )}
    </div>
  );
}

function formatTaskType(value: any) {
  return String(value || "task")
    .replaceAll("_", " ")
    .replace(/\b\w/g, (char) => char.toUpperCase());
}

function Field({ label, children }: { label: string; children: ReactNode }) {
  return (
    <div style={{ marginBottom: "16px" }}>
      <label style={fieldLabelStyle}>{label}</label>
      <div style={{ marginTop: "6px" }}>{children}</div>
    </div>
  );
}

function formatCapaApprovalDateTime(value: any) {
  if (!value) return "N/A";
  const date = new Date(String(value));
  if (Number.isNaN(date.getTime())) return String(value);

  const months = [
    "Jan", "Feb", "Mar", "Apr", "May", "Jun",
    "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
  ];
  const datePart = `${String(date.getDate()).padStart(2, "0")}-${months[date.getMonth()]}-${date.getFullYear()}`;

  const timePart = date.toLocaleTimeString("en-US", {
    hour: "2-digit",
    minute: "2-digit",
    second: "2-digit",
    hour12: true,
  });

  return `${datePart} ${timePart}`;
}

function formatCapaDisplayDate(value: any) {
  if (!value) return "N/A";
  const raw = String(value).trim();
  const match = raw.match(/^(\\d{4})-(\\d{2})-(\\d{2})/);
  if (!match) return raw;
  const months = [
    "Jan", "Feb", "Mar", "Apr", "May", "Jun",
    "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
  ];
  const monthIndex = Number(match[2]) - 1;
  if (monthIndex < 0 || monthIndex > 11) return raw;
  return `${match[3]}-${months[monthIndex]}-${match[1]}`;
}

function SummaryCard({ label, value }: { label: string; value: any }) {
  return (
    <div style={summaryCardStyle}>
      <div style={summaryLabelStyle}>{label}</div>
      <div style={summaryValueStyle}>{value || "N/A"}</div>
    </div>
  );
}

function Badge({ label, color }: { label: string; color: string }) {
  return (
    <span
      style={{
        background: color,
        color: "white",
        padding: "5px 10px",
        borderRadius: "999px",
        fontSize: "12px",
        fontWeight: 700,
      }}
    >
      {label}
    </span>
  );
}

function YesNoSelect({
  value,
  onChange,
  disabled,
}: {
  value: string;
  onChange: (value: string) => void;
  disabled: boolean;
}) {
  return (
    <select
      value={value || ""}
      onChange={(e) => onChange(e.target.value)}
      disabled={disabled}
      style={inputStyle(disabled)}
    >
      <option value="">Select</option>
      <option value="yes">Yes</option>
      <option value="no">No</option>
      <option value="not_required">Not Required</option>
    </select>
  );
}

function LockNotice() {
  return (
    <div style={lockedNoticeStyle}>
      Investigation approval is required before this phase can be edited.
    </div>
  );
}

function SidebarCard({
  title,
  children,
}: {
  title: string;
  children: ReactNode;
}) {
  return (
    <div style={sidebarCardStyle}>
      <h3 style={{ marginTop: 0 }}>{title}</h3>
      {children}
    </div>
  );
}

function SidebarItem({ label, value }: { label: string; value: any }) {
  return (
    <div style={sidebarItemStyle}>
      <strong>{label}</strong>
      <div>{value || "N/A"}</div>
    </div>
  );
}

function isTaskOverdue(task: CapaTask) {
  if (task.status === "complete") return false;
  if (!task.due_date) return false;

  const today = new Date().toISOString().slice(0, 10);
  return task.due_date < today;
}

const tableHeaderStyle: CSSProperties = {
  textAlign: "left",
  borderBottom: "1px solid #d1d5db",
  padding: "8px",
  background: "#f3f4f6",
};

const tableCellStyle: CSSProperties = {
  borderBottom: "1px solid #e5e7eb",
  padding: "8px",
};

function getWorkflowHealth(record: any, overdueTaskCount: number) {
  if (record?.status === "closed") {
    return { label: "Closed / Locked", color: "#15803d" };
  }

  if (record?.status === "cancelled") {
    return { label: "Cancelled / Locked", color: "#6b7280" };
  }

  if (overdueTaskCount > 0) {
    return { label: "Elevated", color: "#dc2626" };
  }

  const risk = String(
    record?.risk_level || record?.severity || "",
  ).toLowerCase();

  if (risk === "critical") return { label: "Critical", color: "#991b1b" };
  if (risk === "high") return { label: "Elevated", color: "#dc2626" };

  if (record?.effectiveness_rating === "not_effective") {
    return { label: "Elevated", color: "#dc2626" };
  }

  return { label: "Controlled", color: "#15803d" };
}

function getRiskColor(value: any) {
  const normalized = String(value || "").toLowerCase();

  if (normalized === "critical") return "#991b1b";
  if (normalized === "high") return "#dc2626";
  if (normalized === "medium") return "#d97706";
  if (normalized === "low") return "#15803d";

  return "#6b7280";
}

const pageStyle: CSSProperties = {
  padding: "24px",
  background: "#f8fafc",
  minHeight: "100vh",
  fontFamily: "Arial, sans-serif",
};

const headerCardStyle: CSSProperties = {
  border: "1px solid #d1d5db",
  borderRadius: "16px",
  background: "white",
  padding: "22px",
  display: "flex",
  justifyContent: "space-between",
  alignItems: "flex-start",
  gap: "12px",
  flexWrap: "wrap",
  marginBottom: "20px",
};

const healthBannerStyle: CSSProperties = {
  border: "1px solid #d1d5db",
  borderRadius: "16px",
  background: "white",
  padding: "22px",
  display: "flex",
  justifyContent: "space-between",
  alignItems: "center",
  gap: "12px",
  flexWrap: "wrap",
  marginBottom: "20px",
};

const workspaceStyle: CSSProperties = {
  display: "grid",
  gridTemplateColumns: "260px minmax(0, 1fr) 280px",
  gap: "20px",
  alignItems: "start",
};

const railStyle: CSSProperties = {
  position: "sticky",
  top: "16px",
};

const railItemStyle: CSSProperties = {
  width: "100%",
  textAlign: "left",
  padding: "12px",
  marginBottom: "10px",
  border: "1px solid #d1d5db",
  borderRadius: "12px",
  background: "white",
  cursor: "pointer",
};

const sidebarStyle: CSSProperties = {
  position: "sticky",
  top: "16px",
};

const sidebarCardStyle: CSSProperties = {
  border: "1px solid #d1d5db",
  borderRadius: "14px",
  background: "white",
  padding: "16px",
  marginBottom: "16px",
};

const sidebarItemStyle: CSSProperties = {
  borderBottom: "1px solid #e5e7eb",
  paddingBottom: "8px",
  marginBottom: "10px",
};

const workflowCardStyle: CSSProperties = {
  border: "1px solid #d1d5db",
  borderRadius: "16px",
  background: "white",
  padding: "22px",
  marginBottom: "20px",
};

const collapseHeaderButtonStyle: CSSProperties = {
  display: "block",
  width: "100%",
  textAlign: "left",
  background: "transparent",
  border: "none",
  padding: 0,
  marginBottom: "14px",
  cursor: "pointer",
};

const summaryGridStyle: CSSProperties = {
  display: "grid",
  gridTemplateColumns: "repeat(auto-fit, minmax(180px, 1fr))",
  gap: "14px",
  marginBottom: "20px",
};

const summaryCardStyle: CSSProperties = {
  border: "1px solid #d1d5db",
  borderRadius: "12px",
  background: "#f9fafb",
  padding: "14px",
};

const summaryLabelStyle: CSSProperties = {
  fontSize: "12px",
  fontWeight: 700,
  color: "#6b7280",
  marginBottom: "6px",
};

const summaryValueStyle: CSSProperties = {
  fontWeight: 700,
  whiteSpace: "pre-wrap",
};

const formGridStyle: CSSProperties = {
  display: "grid",
  gridTemplateColumns: "repeat(auto-fit, minmax(300px, 1fr))",
  gap: "18px",
};

const textareaStyle = (locked: boolean): CSSProperties => ({
  width: "100%",
  minHeight: "105px",
  padding: "12px",
  borderRadius: "10px",
  border: "1px solid #d1d5db",
  background: locked ? "#f3f4f6" : "white",
  color: locked ? "#6b7280" : "#111827",
});

const inputStyle = (locked: boolean): CSSProperties => ({
  width: "100%",
  padding: "10px",
  borderRadius: "10px",
  border: "1px solid #d1d5db",
  background: locked ? "#f3f4f6" : "white",
  color: locked ? "#6b7280" : "#111827",
});

const fieldLabelStyle: CSSProperties = {
  fontWeight: 700,
};

const helperTextStyle: CSSProperties = {
  marginTop: "6px",
  fontSize: "12px",
  color: "#6b7280",
};

const eyebrowStyle: CSSProperties = {
  fontSize: "12px",
  letterSpacing: "0.08em",
  color: "#6b7280",
  fontWeight: 800,
};

const subtleText: CSSProperties = {
  color: "#6b7280",
};

const bannerLabelStyle: CSSProperties = {
  fontSize: "13px",
  color: "#6b7280",
  fontWeight: 700,
};

const badgeRowStyle: CSSProperties = {
  display: "flex",
  gap: "8px",
  flexWrap: "wrap",
};

const buttonRowStyle: CSSProperties = {
  display: "flex",
  gap: "10px",
  flexWrap: "wrap",
};

const primaryLinkStyle: CSSProperties = {
  display: "inline-block",
  background: "#2563eb",
  color: "white",
  padding: "8px 12px",
  borderRadius: "8px",
  textDecoration: "none",
  fontWeight: 700,
};

const primaryButtonStyle: CSSProperties = {
  background: "#2563eb",
  color: "white",
  border: "none",
  borderRadius: "8px",
  padding: "10px 14px",
  cursor: "pointer",
  fontWeight: 700,
};

const secondaryButtonStyle: CSSProperties = {
  background: "#15803d",
  color: "white",
  border: "none",
  borderRadius: "8px",
  padding: "10px 14px",
  cursor: "pointer",
  fontWeight: 700,
};

const dangerButtonStyle: CSSProperties = {
  background: "#dc2626",
  color: "white",
  border: "none",
  borderRadius: "8px",
  padding: "10px 14px",
  cursor: "pointer",
  fontWeight: 700,
};

const darkButtonStyle: CSSProperties = {
  background: "#111827",
  color: "white",
  borderRadius: "8px",
  padding: "10px 14px",
  textDecoration: "none",
  fontWeight: 700,
};

const buttonDisabledStyle = (disabled: boolean): CSSProperties => ({
  background: disabled ? "#9ca3af" : "#2563eb",
  color: "white",
  border: "none",
  borderRadius: "8px",
  padding: "10px 14px",
  cursor: disabled ? "not-allowed" : "pointer",
  fontWeight: 700,
});

const lockedBannerStyle: CSSProperties = {
  background: "#111827",
  color: "white",
  padding: "14px",
  borderRadius: "12px",
  fontWeight: 700,
  marginBottom: "20px",
};

const readOnlyBannerStyle: CSSProperties = {
  border: "1px solid #bfdbfe",
  background: "#eff6ff",
  color: "#1e3a8a",
  borderRadius: "12px",
  padding: "12px",
  marginBottom: "16px",
  fontWeight: 800,
};

const lockedNoticeStyle: CSSProperties = {
  padding: "10px",
  background: "#fefce8",
  border: "1px solid #facc15",
  borderRadius: "10px",
  marginBottom: "14px",
  color: "#92400e",
  fontWeight: 700,
};

const evidenceBoxStyle: CSSProperties = {
  marginTop: "16px",
  padding: "14px",
  background: "#f9fafb",
  borderRadius: "12px",
  border: "1px solid #d1d5db",
};

const ownerManagementStyle: CSSProperties = {
  border: "1px solid #bfdbfe",
  background: "#f8fbff",
  borderRadius: "14px",
  padding: "16px",
  marginBottom: "18px",
};

const ownerManagementGridStyle: CSSProperties = {
  display: "grid",
  gridTemplateColumns: "repeat(auto-fit, minmax(260px, 1fr))",
  gap: "12px",
  marginTop: "14px",
};
