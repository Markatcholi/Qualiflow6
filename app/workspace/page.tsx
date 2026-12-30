"use client";

import { useEffect, useMemo, useState } from "react";
import { companyAuthorityLabel } from "../../lib/companyAuthority";
import { supabase } from "../../lib/supabaseClient";
import { fetchDocumentAccess, documentPermission } from "../../lib/documentAccess";
import { deniedAuditAccess, fetchAuditAccess, hasAuditPermission, filterAuditWorkspaceTasks, auditWorkspaceOwnedAllowed } from "../../lib/auditAccess";
import { deniedEquipmentAccess, fetchEquipmentAccess, hasEquipmentPermission } from "../../lib/equipmentAccess";
import { fetchScarAccess } from "../../lib/scarAccess";
import { deniedScarWorkspace, legacyScarWorkspace, normalizeScarWorkspace, legacyScarTaskAllowed, type ScarWorkspaceState } from "../../lib/scarWorkspace";

type ModuleGroupKey = "myWork" | "quality" | "analytics" | "administration";
type WorkspaceFilter =
  | "all"
  | "tasks"
  | "approvals"
  | "owned"
  | "overdue"
  | "today"
  | "week";

type WorkspaceItemType =
  | "assigned_task"
  | "owned_capa"
  | "owned_ncmr"
  | "owned_change_control"
  | "owned_scar"
  | "owned_document"
  | "owned_complaint"
  | "owned_audit"
  | "owned_oos_oot"
  | "document_review"
  | "training_assignment";

type ModuleItem = {
  label: string;
  href: string;
  module: string;
};

const CLOSED_STATUSES = new Set([
  "closed",
  "cancelled",
  "canceled",
  "completed",
  "obsolete",
  "superseded",
]);

const QUALITY_MODULES: ModuleItem[] = [
  { label: "CAPA", href: "/capa", module: "capa" },
  { label: "NCMR", href: "/ncmrs", module: "ncmr" },
  { label: "Change Control", href: "/change-control", module: "change_control" },
  { label: "Controlled Documents", href: "/documents", module: "controlled_documents" },
  { label: "Training", href: "/training", module: "training" },
  { label: "SCAR", href: "/supplier-quality/scars", module: "scar" },
  { label: "Complaints", href: "/complaints", module: "complaints" },
  { label: "Audit Management", href: "/audits", module: "audit_management" },
  { label: "OOS / OOT", href: "/oos-oot", module: "oos_oot" },
  { label: "Suppliers", href: "/suppliers", module: "suppliers" },
  { label: "Equipment", href: "/equipment", module: "equipment" },
];

const ANALYTICS_MODULES: ModuleItem[] = [
  { label: "Executive Dashboard", href: "/dashboard", module: "executive_dashboard" },
  { label: "Management Review", href: "/management-review", module: "management_review" },
  { label: "KPI Reports", href: "/kpi-reports", module: "kpi_reports" },
  { label: "Audit Trail", href: "/audit", module: "audit_trail" },
];

export default function HomePage() {
  const [email, setEmail] = useState("");
  const [role, setRole] = useState("QMS User");
  const [companyName, setCompanyName] = useState("");
  const [activeTenantId, setActiveTenantId] = useState("");
  const [auditAccess,setAuditAccess]=useState(deniedAuditAccess);
  const [scarWorkspace,setScarWorkspace]=useState<ScarWorkspaceState>(deniedScarWorkspace);
  const [isInternalTenant, setIsInternalTenant] = useState(false);
  const [isCompanyAdministrator, setIsCompanyAdministrator] = useState(false);
  const [isQmsAdministrator, setIsQmsAdministrator] = useState(false);
  const [enabledModules, setEnabledModules] = useState<Set<string>>(new Set());
  const [workItems, setWorkItems] = useState<any[]>([]);
  const [loading, setLoading] = useState(true);
  const [refreshing, setRefreshing] = useState(false);
  const [availableUsers, setAvailableUsers] = useState<string[]>([]);
  const [reassignTask, setReassignTask] = useState<any>(null);
  const [reassignEmail, setReassignEmail] = useState("");
  const [reassigning, setReassigning] = useState(false);
  const [activeFilter, setActiveFilter] = useState<WorkspaceFilter>("all");
  const [searchText, setSearchText] = useState("");
  const [notificationCount, setNotificationCount] = useState(0);
  const [lastUpdatedAt, setLastUpdatedAt] = useState<string | null>(null);
  const [openGroups, setOpenGroups] = useState<Record<ModuleGroupKey, boolean>>({
    myWork: true,
    quality: true,
    analytics: true,
    administration: true,
  });

  const normalizedRole = normalizeRole(role);
  const legacyInternalAdmin = [
    "admin",
    "administrator",
    "coordinator",
    "approver",
    "vp quality",
    "quality manager",
  ].includes(normalizedRole);

  const qualityModules = useMemo(
    () => QUALITY_MODULES.filter((item) => (isInternalTenant || moduleIsEnabled(item.module, enabledModules)) && (item.module!=="audit_management" || hasAuditPermission(auditAccess,"audit.view")) && (item.module!=="scar" || !scarWorkspace.enforced || scarWorkspace.canView)),
    [enabledModules, isInternalTenant, auditAccess, scarWorkspace]
  );

  const analyticsModules = useMemo(
    () => ANALYTICS_MODULES.filter((item) => isInternalTenant || moduleIsEnabled(item.module, enabledModules)),
    [enabledModules, isInternalTenant]
  );

  const fetchHomeData = async (showFullLoader = true) => {
    if (showFullLoader) setLoading(true);
    else setRefreshing(true);

    try {
      const { data: userData } = await supabase.auth.getUser();
      const userEmail = String(userData?.user?.email || "").trim().toLowerCase();
      setEmail(userEmail);

      if (!userEmail) {
        setWorkItems([]);
        return;
      }

      const activeMembership = await resolveActiveTenantMembership(userEmail);
      if (!activeMembership) {
        setWorkItems([]);
        setRole("QMS User");
        return;
      }

      const tenant = Array.isArray(activeMembership.tenants)
        ? activeMembership.tenants[0]
        : activeMembership.tenants;
      const tenantId = String(activeMembership.tenant_id || "");
      const tenantName = String(tenant?.company_name || "");
      const internalTenant = tenant?.is_internal === true;

      setActiveTenantId(tenantId);
      setCompanyName(tenantName);
      setIsInternalTenant(internalTenant);

      window.localStorage.setItem("qualisphere_active_tenant_id", tenantId);
      window.localStorage.setItem("qualisphere_active_tenant_name", tenantName);
      window.localStorage.setItem("qualisphere_active_tenant_slug", tenant?.slug || "");
      window.localStorage.removeItem("qualisphere_active_tenant_role");

      const [
        companyAdminResponse,
        qmsAdminResponse,
        roleAssignmentResponse,
        moduleResponse,
        taskResponse,
        usersResponse,
        notificationResponse,
        legacyRoleResponse,
      ] = await Promise.all([
        supabase.rpc("qualisphere_is_company_admin", { p_tenant_id: tenantId }),
        supabase.rpc("qualisphere_has_qms_authority", { p_tenant_id: tenantId, p_role_code: "qms_administrator" }),
        supabase
          .from("tenant_user_role_assignments")
          .select("role_id,customer_roles(role_name,is_active)")
          .eq("tenant_id", tenantId)
          .ilike("user_email", userEmail)
          .eq("is_active", true),
        supabase
          .from("tenant_module_access")
          .select("module_code,is_enabled")
          .eq("tenant_id", tenantId),
        supabase
          .from("approval_tasks")
          .select("*")
          .eq("assigned_to_email", userEmail)
          .eq("status", "pending")
          .order("created_at", { ascending: true }),
        supabase
          .from("tenant_memberships")
          .select("user_email")
          .eq("tenant_id", tenantId)
          .eq("membership_status", "active")
          .order("user_email", { ascending: true }),
        supabase
          .from("notifications")
          .select("id", { count: "exact", head: true })
          .eq("user_email", userEmail)
          .eq("read_status", false),
        supabase
          .from("user_roles")
          .select("role")
          .eq("user_email", userEmail)
          .maybeSingle(),
      ]);

      const companyAdminAuthority = companyAdminResponse.data === true;
      setIsCompanyAdministrator(companyAdminAuthority);
      setIsQmsAdministrator(qmsAdminResponse.data === true);

      const roleNames = (roleAssignmentResponse.data || [])
        .map((assignment: any) => {
          const roleRow = Array.isArray(assignment.customer_roles)
            ? assignment.customer_roles[0]
            : assignment.customer_roles;
          return roleRow?.is_active === false ? "" : String(roleRow?.role_name || "").trim();
        })
        .filter(Boolean);

      if (!internalTenant) {
        setRole(companyAuthorityLabel(companyAdminAuthority, roleNames));
      } else if (roleNames.length > 0) {
        setRole(roleNames.join(", "));
      } else if (internalTenant && legacyRoleResponse.data?.role) {
        setRole(legacyRoleResponse.data.role);
      } else {
        setRole(companyAdminAuthority ? "Company Administrator" : "QMS User");
      }

      const entitlementSet = new Set(
        (moduleResponse.data || [])
          .filter((module: any) => module.is_enabled)
          .map((module: any) => normalizeModuleCode(module.module_code))
      );
      setEnabledModules(entitlementSet);

      if (taskResponse.error) {
        throw new Error(taskResponse.error.message);
      }

      // The CAPA role RPC returns capability-derived codes when enforcement is active.
      const { data: capaRoleRows, error: capaRoleError } = await supabase.rpc("qualisphere_current_capa_role_codes");
      const capaRoleCodes = new Set((capaRoleRows || []).map((row: any) => String(row.role_code || "")));
      const capaPermissionActive = capaRoleCodes.has("capa_permission_enforced");
      const capaTaskAllowed = (task: any) => String(task.entity_type || "").toLowerCase() !== "capa" ||
        (!capaRoleError && (!capaPermissionActive || capaRoleCodes.has(task.task_type === "capa_implementation_task" ? "capa_task_owner" : "approver")));
      const documentAccess=await fetchDocumentAccess(tenantId);
      const dciTaskPermission:Record<string,string>={collaboration_task:"document.collaborate",collaboration_resolution:"document.own",dci_owner_finalization:"document.own",dci_formal_approval:"document.approve",dci_administrative_review:"document.coordinate",dci_post_approval_coordination:"document.coordinate",dci_post_approval_action:"document.task.complete"};
      const dciTaskAllowed=(task:any)=>!["document_change_initiation","document","controlled_document","controlled_documents"].includes(String(task.entity_type||"").toLowerCase())||!documentAccess.enforced||documentPermission(documentAccess,task.task_type==="document_post_approval"?"document.task.complete":dciTaskPermission[task.task_type]||"document.view");
      const currentAuditAccess=await fetchAuditAccess(tenantId).catch(()=>deniedAuditAccess);
      setAuditAccess(currentAuditAccess);
      let currentScarWorkspace=deniedScarWorkspace;
      // Fallback to the Phase 1 access gate during staged deployment. If the
      // tenant is active but the Phase 6 RPC is unavailable, fail closed for SCAR only.
      try {
        const projection=await supabase.rpc("qualisphere_scar_workspace",{p_tenant_id:tenantId});
        if(projection.error){
          const access=await fetchScarAccess(tenantId);
          if(!access.enforced)currentScarWorkspace=legacyScarWorkspace;
          else console.warn("SCAR workspace projection unavailable; SCAR tasks hidden pending refresh.");
        } else currentScarWorkspace=normalizeScarWorkspace(projection.data);
      }catch{console.warn("SCAR workspace authorization unavailable.");}
      setScarWorkspace(currentScarWorkspace);
      let rawAssignedTasks = await filterAuditWorkspaceTasks(tenantId,currentAuditAccess,(taskResponse.data || []).filter(capaTaskAllowed).filter(dciTaskAllowed).filter((item:any)=>legacyScarTaskAllowed(currentScarWorkspace,item)),userEmail);
      const equipmentAccess = await fetchEquipmentAccess(tenantId).catch(() => deniedEquipmentAccess);
      if (equipmentAccess.enforced) {
        const equipmentIds = rawAssignedTasks.filter((task:any) => String(task.entity_type || "").toLowerCase() === "equipment").map((task:any) => task.entity_id).filter(Boolean);
        const visibleEquipment = equipmentIds.length && hasEquipmentPermission(equipmentAccess, "equipment.approve")
          ? await supabase.from("equipment").select("id").eq("tenant_id", tenantId).in("id", equipmentIds)
          : { data: [] };
        const visibleIds = new Set((visibleEquipment.data || []).map((row:any) => row.id));
        rawAssignedTasks = rawAssignedTasks.filter((task:any) => String(task.entity_type || "").toLowerCase() !== "equipment" || visibleIds.has(task.entity_id));
      }
      const internalCoordinatorRole = internalTenant ? await supabase.from("user_security_roles").select("role_code").ilike("user_email",userEmail).eq("role_code","document_control_coordinator").limit(1) : null;
      const explicitDocumentCoordination = await supabase.rpc("qualisphere_can_coordinate_module", {
        p_tenant_id: tenantId, p_module_code: "controlled_documents",
      });
      if(documentAccess.enforced?documentPermission(documentAccess,"document.coordinate"):(explicitDocumentCoordination.data === true || roleNames.some((name:string)=>name.trim().toLowerCase()==="document control coordinator") || Boolean(internalTenant && !internalCoordinatorRole?.error && internalCoordinatorRole?.data?.length))){
        const shared=await supabase.from("approval_tasks").select("*").in("task_type",["dci_administrative_review","dci_post_approval_coordination"]).eq("required_function","Document Control Coordinator").is("assigned_to_email",null).eq("status","pending").order("created_at",{ascending:true});
        if(!shared.error&&shared.data?.length){
          const ids=shared.data.map((x:any)=>x.entity_id).filter(Boolean);
          const tenantDcis=ids.length?await supabase.from("document_change_initiations").select("id").eq("tenant_id",tenantId).in("id",ids):{data:[]};
          const allowed=new Set((tenantDcis.data||[]).map((x:any)=>x.id));
          rawAssignedTasks=[...rawAssignedTasks,...shared.data.filter((x:any)=>allowed.has(x.entity_id))];
        }
      }
      const dciTaskIds = rawAssignedTasks
        .filter((task: any) => String(task.entity_type || "").trim().toLowerCase() === "document_change_initiation")
        .map((task: any) => task.entity_id)
        .filter(Boolean);
      const dciNumberMap: Record<string, string> = {};
      if (dciTaskIds.length > 0) {
        const { data: dciRows } = await supabase
          .from("document_change_initiations")
          .select("id,dci_number")
          .in("id", dciTaskIds);
        (dciRows || []).forEach((row: any) => {
          dciNumberMap[String(row.id)] = String(row.dci_number || "");
        });
      }

      const assignedTaskItems = rawAssignedTasks
        .map((task: any) => ({
          ...task,
          workspace_item_type: "assigned_task" as WorkspaceItemType,
          equipment_permission_enforced:equipmentAccess.enforced && String(task.entity_type || "").toLowerCase() === "equipment",
          document_permission_enforced:documentAccess.enforced&&["document_change_initiation","document","controlled_document","controlled_documents"].includes(String(task.entity_type||"").toLowerCase()),
          dci_number:
            String(task.entity_type || "").trim().toLowerCase() === "document_change_initiation"
              ? dciNumberMap[String(task.entity_id)] || ""
              : undefined,
        }))
        .filter((task: any) => internalTenant || workItemModuleEnabled(task, entitlementSet));

      const [ownedRecordItems, documentReviewItems, trainingItems, equipmentTasks] = await Promise.all([
        fetchOwnedRecordItems(userEmail),
        fetchDocumentReviewItems(userEmail),
        fetchTrainingItems(userEmail),
        internalTenant || moduleIsEnabled("equipment", entitlementSet)
          ? supabase.from("equipment_execution_tasks")
              .select("id,equipment_id,activity_type,due_date,record_number,assigned_to_email,status")
              .eq("tenant_id", tenantId).eq("status", "pending")
          : { data: [], error: null },
      ]);
      const entitlementFilteredOwnedItems = ownedRecordItems.filter(
        (item: any) => (internalTenant || workItemModuleEnabled(item, entitlementSet)) &&
          legacyScarTaskAllowed(currentScarWorkspace,item,true) &&
          (item.workspace_item_type !== "owned_capa" || (!capaRoleError && (!capaPermissionActive || capaRoleCodes.has("capa_owner")))) &&
          (item.workspace_item_type !== "owned_audit" || auditWorkspaceOwnedAllowed(currentAuditAccess,item,tenantId,userEmail))
      );
      const entitlementFilteredDocumentReviewItems = documentReviewItems.filter(
        (item: any) => (internalTenant || workItemModuleEnabled(item, entitlementSet)) && (!documentAccess.enforced||documentPermission(documentAccess,item.reviewer_type==="collaboration"?"document.collaborate":"document.approve"))
      );

      if (equipmentTasks.error) console.warn("Unable to load Equipment execution tasks", equipmentTasks.error.message);
      const equipmentTaskItems = (equipmentTasks.data || []).map(task => ({
        ...task,
        entity_type: "equipment",
        entity_id: task.equipment_id,
        task_type: "equipment_execution",
        workspace_item_type: "assigned_task" as WorkspaceItemType,
        task_title: task.activity_type === "calibration" ? "Complete Calibration" : "Complete Preventive Maintenance",
      }));

      setWorkItems(
        [
          ...assignedTaskItems,
          ...equipmentTaskItems,
          ...currentScarWorkspace.tasks.map(task=>({...task,workspace_item_type:"assigned_task" as WorkspaceItemType})),
          ...entitlementFilteredOwnedItems,
          ...entitlementFilteredDocumentReviewItems,
          ...trainingItems.filter((item: any) => internalTenant || workItemModuleEnabled(item, entitlementSet)),
        ].sort(compareWorkspaceItems)
      );

      setAvailableUsers(
        (usersResponse.data || [])
          .map((user: any) => String(user.user_email || "").trim().toLowerCase())
          .filter(Boolean)
      );

      setNotificationCount(notificationResponse.count || 0);
      setLastUpdatedAt(new Date().toISOString());
    } catch (error: any) {
      alert(error?.message || "Unable to load My Workspace.");
    } finally {
      setLoading(false);
      setRefreshing(false);
    }
  };

  useEffect(() => {
    fetchHomeData(true);

    const refreshOnFocus = () => fetchHomeData(false);
    window.addEventListener("focus", refreshOnFocus);

    const intervalId = window.setInterval(() => {
      fetchHomeData(false);
    }, 60000);

    const channel = supabase
      .channel("qualisphere-workspace-refresh")
      .on(
        "postgres_changes",
        { event: "*", schema: "public", table: "approval_tasks" },
        () => fetchHomeData(false)
      )
      .on(
        "postgres_changes",
        { event: "*", schema: "public", table: "notifications" },
        () => fetchHomeData(false)
      )
      .subscribe();

    return () => {
      window.removeEventListener("focus", refreshOnFocus);
      window.clearInterval(intervalId);
      supabase.removeChannel(channel);
    };
  }, []);

  const filteredWorkItems = useMemo(() => {
    const normalizedSearch = searchText.trim().toLowerCase();

    return workItems
      .filter((item) => matchesWorkspaceFilter(item, activeFilter))
      .filter((item) => {
        if (!normalizedSearch) return true;

        const searchableText = [
          getRecordDisplay(item),
          getTaskName(item),
          getModuleLabel(item),
          item.assigned_to_email,
          item.owner_email,
          item.owner,
          item.product_part_number,
          item.part_number,
          item.lot_number,
          item.document_number,
          item.title,
          item.description,
          item.status,
        ]
          .filter(Boolean)
          .join(" ")
          .toLowerCase();

        return searchableText.includes(normalizedSearch);
      })
      .sort(compareWorkspaceItems);
  }, [workItems, activeFilter, searchText]);

  const workspaceCounts = useMemo(
    () => ({
      all: workItems.length,
      tasks: workItems.filter((item) => item.workspace_item_type === "assigned_task" || item.workspace_item_type === "document_review" || item.workspace_item_type === "training_assignment").length,
      approvals: workItems.filter(isApprovalTask).length,
      owned: workItems.filter((item) => item.workspace_item_type !== "assigned_task" && item.workspace_item_type !== "document_review" && item.workspace_item_type !== "training_assignment").length,
      overdue: workItems.filter((item) => getDueStatus(item).category === "overdue").length,
      today: workItems.filter((item) => getDueStatus(item).category === "today").length,
      week: workItems.filter((item) =>
        ["today", "soon"].includes(getDueStatus(item).category)
      ).length,
    }),
    [workItems]
  );

  const toggleGroup = (group: ModuleGroupKey) => {
    setOpenGroups((current) => ({
      ...current,
      [group]: !current[group],
    }));
  };

  const claimDciTask = async (task: any) => {
    const { error } = await supabase.rpc(task.task_type === "dci_post_approval_coordination" ? "qualisphere_claim_dci_post_approval" : "qualisphere_claim_dci_administrative_review", { p_task_id: task.id });
    if (error) {
      alert(error.message);
    } else {
      await fetchHomeData(false);
    }
  };

  const openReassignDialog = (task: any) => {
    setReassignTask(task);
    setReassignEmail("");
  };

  const closeReassignDialog = () => {
    if (reassigning) return;
    setReassignTask(null);
    setReassignEmail("");
  };

  const completeReassignment = async () => {
    if (!reassignTask?.id) return;

    const newAssignee = String(reassignEmail || "").trim().toLowerCase();

    if (!newAssignee) {
      alert("New assignee email is required.");
      return;
    }

    setReassigning(true);

    try {
      if (reassignTask.workspace_item_type === "owned_capa") {
        const currentOwner = String(
          reassignTask.owner_email || reassignTask.owner || email
        )
          .trim()
          .toLowerCase();

        if (newAssignee === currentOwner) {
          alert("The new owner must be different from the current owner.");
          return;
        }

        const { error } = await supabase
          .from("capas")
          .update({ owner_email: newAssignee, owner: newAssignee })
          .eq("id", reassignTask.id);

        if (error) throw new Error(error.message);

        await Promise.all([
          supabase.rpc("qualisphere_add_audit_log", {
            p_entity_type: "capa",
            p_entity_id: reassignTask.id,
            p_action: "workflow_owner_reassigned",
            p_details: `CAPA ownership reassigned from ${currentOwner} to ${newAssignee}.`,
          }),
          createWorkspaceNotification(
            newAssignee,
            "CAPA ownership assigned",
            `You are now the owner of ${getRecordDisplay(reassignTask)}.`,
            "capa",
            reassignTask.id
          ),
        ]);

        alert("CAPA ownership reassigned.");
        closeReassignDialog();
        await fetchHomeData(false);
        return;
      }

      const currentAssignee = String(reassignTask.assigned_to_email || "")
        .trim()
        .toLowerCase();

      if (newAssignee === currentAssignee) {
        alert("The new assignee must be different from the current assignee.");
        return;
      }

      const { data: updatedRows, error } = await supabase
        .from("approval_tasks")
        .update({
          assigned_to_email: newAssignee,
          reassigned_from_email: currentAssignee,
          reassigned_by_email: email,
          reassigned_at: new Date().toISOString(),
        })
        .eq("id", reassignTask.id)
        .eq("assigned_to_email", email.toLowerCase())
        .select("id");

      if (error) throw new Error(error.message);
      if (!updatedRows || updatedRows.length === 0) {
        throw new Error(
          "The task was not reassigned. It may have already been completed or reassigned by another user."
        );
      }

      await Promise.all([
        supabase.rpc("qualisphere_add_audit_log", {
          p_entity_type: reassignTask.entity_type,
          p_entity_id: reassignTask.entity_id,
          p_action: "task_reassigned",
          p_details: `Task reassigned from ${currentAssignee} to ${newAssignee}.`,
        }),
        createWorkspaceNotification(
          newAssignee,
          "Task assigned",
          `${getTaskName(reassignTask)} for ${getRecordDisplay(reassignTask)} was reassigned to you.`,
          reassignTask.entity_type,
          reassignTask.entity_id
        ),
      ]);

      alert("Task reassigned.");
      closeReassignDialog();
      await fetchHomeData(false);
    } catch (error: any) {
      alert(error?.message || "Unable to reassign this work item.");
    } finally {
      setReassigning(false);
    }
  };

  if (loading) {
    return <main style={pageStyle}>Loading QualiSphere home...</main>;
  }

  if (!email) {
    return (
      <main style={publicPageStyle}>
        <section style={publicCardStyle}>
          <div style={eyebrowStyle}>ENTERPRISE QUALITY MANAGEMENT SYSTEM</div>
          <h1 style={publicTitleStyle}>QualiSphere</h1>
          <p style={publicSubtitleStyle}>
            Connected quality workflows, configurable governance, audit-ready records,
            and management-review visibility for regulated industries.
          </p>
          <div style={publicActionRowStyle}>
            <a href="/login" style={loginButtonStyle}>Login</a>
          </div>
        </section>
      </main>
    );
  }

  return (
    <main style={pageStyle}>
      <header style={homeHeaderStyle}>
        <div>
          <div style={eyebrowStyle}>QUALISPHERE HOME</div>
          <h1 style={{ margin: "4px 0" }}>My Workspace</h1>
          <p style={companyContextStyle}>
            <strong>Company Account:</strong> {companyName || "Not resolved"}
          </p>
          <p style={{ margin: "4px 0 0", color: "#475569" }}>
            Logged in as <strong>{email}</strong> ({role || "QMS User"})
          </p>
          <p style={lastUpdatedStyle}>
            {lastUpdatedAt ? `Last updated ${formatDateTime(lastUpdatedAt)}` : ""}
          </p>
        </div>

        <div style={headerActionRowStyle}>
          {isCompanyAdministrator ? (
            <a href="/company-administration" style={companyAdminButtonStyle}>
              Company Administration
            </a>
          ) : null}
          {(isQmsAdministrator || (isInternalTenant && isCompanyAdministrator)) ? (
            <a href={isInternalTenant ? "/admin/master-data" : "/company-administration/master-data"} style={companyAdminButtonStyle}>
              Admin Master Data
            </a>
          ) : null}
          <a href="/notifications" style={notificationButtonStyle}>
            Notifications
            {notificationCount > 0 ? (
              <span style={notificationBadgeStyle}>{notificationCount}</span>
            ) : null}
          </a>
          <button
            type="button"
            onClick={() => fetchHomeData(false)}
            disabled={refreshing}
            style={refreshButtonStyle}
          >
            {refreshing ? "Refreshing..." : "Refresh"}
          </button>
        </div>
      </header>

      <section style={workspaceGridStyle}>
        <section style={rightPanelStyle}>
          <div style={rightPanelHeaderStyle}>
            <div>
              <h2 style={panelTitleStyle}>My Work Queue</h2>
              <p style={panelSubtitleStyle}>
                Assigned tasks and active quality records that currently require your action.
              </p>
            </div>
            <span style={taskCountStyle}>{filteredWorkItems.length}</span>
          </div>

          <div style={filterToolbarStyle}>
            <div style={filterButtonWrapStyle}>
              <WorkspaceFilterButton label="All" count={workspaceCounts.all} active={activeFilter === "all"} onClick={() => setActiveFilter("all")} />
              <WorkspaceFilterButton label="My Tasks" count={workspaceCounts.tasks} active={activeFilter === "tasks"} onClick={() => setActiveFilter("tasks")} />
              <WorkspaceFilterButton label="Approvals" count={workspaceCounts.approvals} active={activeFilter === "approvals"} onClick={() => setActiveFilter("approvals")} />
              <WorkspaceFilterButton label="Owned Records" count={workspaceCounts.owned} active={activeFilter === "owned"} onClick={() => setActiveFilter("owned")} />
              <WorkspaceFilterButton label="Overdue" count={workspaceCounts.overdue} active={activeFilter === "overdue"} onClick={() => setActiveFilter("overdue")} />
              <WorkspaceFilterButton label="Due Today" count={workspaceCounts.today} active={activeFilter === "today"} onClick={() => setActiveFilter("today")} />
              <WorkspaceFilterButton label="Due This Week" count={workspaceCounts.week} active={activeFilter === "week"} onClick={() => setActiveFilter("week")} />
            </div>

            <input
              value={searchText}
              onChange={(event) => setSearchText(event.target.value)}
              placeholder="Search record, task, part, lot, owner..."
              style={searchInputStyle}
            />
          </div>

          {filteredWorkItems.length === 0 ? (
            <div style={emptyTaskStyle}>
              {workItems.length === 0
                ? "No pending work assigned to you."
                : "No work items match the current filter or search."}
            </div>
          ) : (
            <div style={tableWrapStyle}>
              <table style={taskTableStyle}>
                <thead>
                  <tr>
                    <th style={tableHeaderStyle}>Module</th>
                    <th style={tableHeaderStyle}>Record</th>
                    <th style={tableHeaderStyle}>Task</th>
                    <th style={tableHeaderStyle}>Priority</th>
                    <th style={tableHeaderStyle}>Age</th>
                    <th style={tableHeaderStyle}>Due Date</th>
                    <th style={tableHeaderStyle}>SLA Status</th>
                    <th style={tableHeaderStyle}>Action</th>
                  </tr>
                </thead>
                <tbody>
                  {filteredWorkItems.map((task) => {
                    const dueStatus = getDueStatus(task);
                    const priority = getPriority(task);
                    const taskUrl = getTaskUrl(task);

                    return (
                      <tr key={`${task.workspace_item_type}-${task.id}`}>
                        <td style={tableCellStyle}>
                          <span style={modulePillStyle}>
                            {getModuleIcon(task)} {getModuleLabel(task)}
                          </span>
                        </td>
                        <td style={tableCellStyle}>
                          <strong>{getRecordDisplay(task)}</strong>
                        </td>
                        <td style={tableCellStyle}>{getTaskName(task)}</td>
                        <td style={tableCellStyle}>
                          <span style={{ ...priorityBadgeStyle, ...priority.style }}>
                            {priority.icon} {priority.label}
                          </span>
                        </td>
                        <td style={tableCellStyle}>{getAgeLabel(task)}</td>
                        <td style={tableCellStyle}>{formatDueDate(getDueDateValue(task))}</td>
                        <td style={tableCellStyle}>
                          <span style={{
                            ...statusBadgeStyle,
                            background: dueStatus.background,
                            borderColor: dueStatus.border,
                            color: dueStatus.text,
                          }}>
                            {dueStatus.icon} {dueStatus.label}
                          </span>
                        </td>
                        <td style={tableCellStyle}>
                          <div style={actionButtonGroupStyle}>
                            {["dci_administrative_review","dci_post_approval_coordination"].includes(task.task_type) && !task.assigned_to_email ? (
                              <button type="button" onClick={() => claimDciTask(task)} style={tableReassignButtonStyle}>Claim Task</button>
                            ) : (
                              <a href={taskUrl} style={tableOpenLinkStyle}>Open</a>
                            )}
                            {canReassignItem(task) ? (
                              <button
                                type="button"
                                onClick={() => openReassignDialog(task)}
                                style={tableReassignButtonStyle}
                              >
                                Reassign
                              </button>
                            ) : null}
                          </div>
                        </td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>
          )}
        </section>
      </section>

      {reassignTask ? (
        <div style={modalOverlayStyle}>
          <section style={modalCardStyle}>
            <h2 style={{ marginTop: 0 }}>Reassign {getRecordDisplay(reassignTask)}</h2>

            <div style={modalFieldStyle}>
              <label style={modalLabelStyle}>
                {reassignTask.workspace_item_type === "owned_capa"
                  ? "Current Owner"
                  : "Current Assignee"}
              </label>
              <div style={readOnlyValueStyle}>
                {reassignTask.workspace_item_type === "owned_capa"
                  ? reassignTask.owner_email || reassignTask.owner || "N/A"
                  : reassignTask.assigned_to_email || "N/A"}
              </div>
            </div>

            <div style={modalFieldStyle}>
              <label style={modalLabelStyle}>New Assignee</label>
              <select
                value={reassignEmail}
                onChange={(event) => setReassignEmail(event.target.value)}
                style={modalInputStyle}
              >
                <option value="">Select user</option>
                {availableUsers
                  .filter((user) =>
                    user !==
                    String(
                      reassignTask.workspace_item_type === "owned_capa"
                        ? reassignTask.owner_email || reassignTask.owner || ""
                        : reassignTask.assigned_to_email || ""
                    ).toLowerCase()
                  )
                  .map((user) => (
                    <option key={user} value={user}>{user}</option>
                  ))}
              </select>
            </div>

            <div style={modalActionsStyle}>
              <button type="button" onClick={closeReassignDialog} disabled={reassigning} style={modalSecondaryButtonStyle}>Cancel</button>
              <button type="button" onClick={completeReassignment} disabled={reassigning} style={modalPrimaryButtonStyle}>
                {reassigning ? "Reassigning..." : "Reassign"}
              </button>
            </div>
          </section>
        </div>
      ) : null}
    </main>
  );
}

async function resolveActiveTenantMembership(userEmail: string) {
  const activeTenantId = window.localStorage.getItem("qualisphere_active_tenant_id") || "";

  let query = supabase
    .from("tenant_memberships")
    .select("tenant_id,membership_status,user_email,tenants(company_name,slug,status,is_internal)")
    .eq("membership_status", "active")
    .ilike("user_email", userEmail);

  if (activeTenantId) {
    query = query.eq("tenant_id", activeTenantId);
  }

  const { data, error } = await query;

  if (error) {
    console.warn("Unable to resolve active tenant membership:", error.message);
    return null;
  }

  const activeMemberships = (data || []).filter((membership: any) => {
    const tenant = Array.isArray(membership.tenants)
      ? membership.tenants[0]
      : membership.tenants;
    return tenant?.status === "active";
  });

  if (activeTenantId) {
    return activeMemberships[0] || null;
  }

  return activeMemberships.length === 1 ? activeMemberships[0] : null;
}

async function fetchOwnedRecordItems(userEmail: string) {
  const configurations: Array<{
    table: string;
    workspaceItemType: WorkspaceItemType;
    entityType: string;
  }> = [
    { table: "capas", workspaceItemType: "owned_capa", entityType: "capa" },
    { table: "ncmrs", workspaceItemType: "owned_ncmr", entityType: "ncmr" },
    { table: "change_controls", workspaceItemType: "owned_change_control", entityType: "change_control" },
    { table: "scars", workspaceItemType: "owned_scar", entityType: "scar" },
    { table: "controlled_documents", workspaceItemType: "owned_document", entityType: "document" },
    { table: "complaints", workspaceItemType: "owned_complaint", entityType: "complaint" },
    { table: "audits", workspaceItemType: "owned_audit", entityType: "audit" },
    { table: "oos_oot_investigations", workspaceItemType: "owned_oos_oot", entityType: "oos_oot" },
  ];

  const results = await Promise.all(
    configurations.map(async (configuration) => {
      const { data, error } = await supabase
        .from(configuration.table)
        .select("*")
        .limit(500);

      if (error) {
        console.warn(`Workspace skipped ${configuration.table}:`, error.message);
        return [];
      }

      return (data || [])
        .filter((record: any) => isRecordOwnedByUser(record, userEmail))
        .filter((record: any) =>
          requiresUserAction(record, configuration.workspaceItemType)
        )
        .map((record: any) => ({
          ...record,
          entity_type: configuration.entityType,
          workspace_item_type: configuration.workspaceItemType,
        }));
    })
  );

  return results.flat();
}

async function fetchDocumentReviewItems(userEmail: string) {
  const { data, error } = await supabase
    .from("document_assigned_reviewers")
    .select("id,document_id,reviewer_type,reviewer_email,decision,review_status,assigned_at,controlled_documents(id,document_number,revision,title,status)")
    .ilike("reviewer_email", userEmail)
    .eq("review_status", "pending")
    .order("assigned_at", { ascending: true });

  if (error) {
    console.warn("Workspace skipped document review assignments:", error.message);
    return [];
  }

  return (data || [])
    .filter((review: any) => String(review.decision || "pending").trim().toLowerCase() === "pending")
    .map((review: any) => {
      const document = Array.isArray(review.controlled_documents)
        ? review.controlled_documents[0]
        : review.controlled_documents;
      return {
        ...review,
        entity_type: "document_review",
        entity_id: review.document_id,
        document_number: document?.document_number || null,
        revision: document?.revision || null,
        title: document?.title || null,
        status: review.review_status || "pending",
        created_at: review.assigned_at,
        workspace_item_type: "document_review" as WorkspaceItemType,
      };
    });
}

async function fetchTrainingItems(userEmail: string) {
  const { data, error } = await supabase
    .from("training_assignments")
    .select("*, controlled_documents(document_number, revision, title)")
    .ilike("assigned_to_email", userEmail)
    .order("created_at", { ascending: true });

  if (error) {
    console.warn("Workspace skipped training assignments:", error.message);
    return [];
  }

  const terminal = new Set(["completed", "effectiveness_complete", "waived", "cancelled", "canceled", "withdrawn"]);

  return (data || [])
    .filter((assignment: any) => !terminal.has(String(assignment.status || "").trim().toLowerCase()))
    .map((assignment: any) => {
      const document = Array.isArray(assignment.controlled_documents)
        ? assignment.controlled_documents[0]
        : assignment.controlled_documents;
      return {
        ...assignment,
        entity_type: "training",
        entity_id: assignment.id,
        document_number: document?.document_number || null,
        revision: document?.revision || null,
        title: assignment.training_title || document?.title || "Training Assignment",
        workspace_item_type: "training_assignment" as WorkspaceItemType,
      };
    });
}

async function createWorkspaceNotification(
  recipientEmail: string,
  title: string,
  message: string,
  relatedModule: string,
  relatedRecordId: string
) {
  const { error } = await supabase.from("notifications").insert({
    user_email: recipientEmail,
    notification_type: "assignment",
    title,
    message,
    related_module: relatedModule,
    related_record_id: relatedRecordId,
    read_status: false,
  });

  if (error) {
    console.warn("Unable to create in-app notification:", error.message);
  }
}

function ModuleGroup({
  title,
  isOpen,
  onToggle,
  items,
  canManageDocuments = false,
  role = "",
}: {
  title: string;
  isOpen: boolean;
  onToggle: () => void;
  items: Array<{ label: string; href: string }>;
  canManageDocuments?: boolean;
  role?: string;
}) {
  return (
    <div style={moduleGroupStyle}>
      <button type="button" onClick={onToggle} style={moduleHeaderButtonStyle}>
        <span>{isOpen ? "▼" : "▶"} {title}</span>
      </button>

      {isOpen ? (
        <ul style={moduleListStyle}>
          {items.map((item) => item.label === "Controlled Documents" ? (
            <li key={item.href} style={moduleListItemStyle}>
              <details>
                <summary style={{cursor:"pointer",fontWeight:700}}>Controlled Documents</summary>
                <ul style={{paddingLeft:18,margin:"8px 0",lineHeight:1.9}}>
                  <li><a href="/documents/search" style={moduleLinkStyle}>Search Documents</a></li>
                  <li><a href="/documents" style={moduleLinkStyle}>Document Repository</a></li>
                  <li><a href="/documents/changes" style={moduleLinkStyle}>Search DCI</a></li>
                  <li><a href="/documents/changes?intent=new" style={moduleLinkStyle}>Initiate DCI</a></li>
                  {canManageDocuments || /vp quality|vice president.*quality/i.test(role) ? <li><a href="/documents/dashboard" style={moduleLinkStyle}>Controlled Documents Dashboard</a></li> : null}
                </ul>
              </details>
            </li>
          ) : item.label === "Training" ? (
            <li key={item.href} style={moduleListItemStyle}>
              <details>
                <summary style={{ cursor: "pointer", fontWeight: 700 }}>Training</summary>
                <ul style={{ paddingLeft: 18, margin: "8px 0", lineHeight: 1.9 }}>
                  <li><a href="/training?section=overview" style={moduleLinkStyle}>Training Overview</a></li>
                  <li><a href="/training?section=assignments" style={moduleLinkStyle}>Training Assignments</a></li>
                  <li><a href="/training/certifications" style={moduleLinkStyle}>Certification Register</a></li>
                  <li><a href="/training?section=administration" style={moduleLinkStyle}>Training Administration</a></li>
                  <li><a href="/training?section=employees" style={moduleLinkStyle}>Employee Profiles</a></li>
                  <li><a href="/training/compliance" style={moduleLinkStyle}>Compliance Report</a></li>
                  <li><a href="/training/dashboard" style={moduleLinkStyle}>Training Intelligence Dashboard</a></li>
                  <li><a href="/training?section=history" style={moduleLinkStyle}>Signature History</a></li>
                </ul>
              </details>
            </li>
          ) : (
            <li key={item.href} style={moduleListItemStyle}>
              <a href={item.href} style={moduleLinkStyle}>{item.label}</a>
            </li>
          ))}
        </ul>
      ) : null}
    </div>
  );
}

function WorkspaceFilterButton({
  label,
  count,
  active,
  onClick,
}: {
  label: string;
  count: number;
  active: boolean;
  onClick: () => void;
}) {
  return (
    <button
      type="button"
      onClick={onClick}
      style={{
        ...filterButtonStyle,
        ...(active ? activeFilterButtonStyle : {}),
      }}
    >
      {label} <span style={filterCountStyle}>{count}</span>
    </button>
  );
}

function normalizeModuleCode(value: string) {
  return String(value || "")
    .trim()
    .toLowerCase()
    .replace(/[\s/-]+/g, "_")
    .replace(/_+/g, "_");
}

function moduleIsEnabled(requiredModule: string, enabledModules: Set<string>) {
  const required = normalizeModuleCode(requiredModule);
  const aliases: Record<string, string[]> = {
    capa: ["capa"],
    ncmr: ["ncmr", "ncmrs"],
    change_control: ["change_control", "change"],
    controlled_documents: ["controlled_documents", "document_control", "documents"],
    training: ["training", "training_management"],
    scar: ["scar", "scars", "supplier_quality"],
    complaints: ["complaints", "complaint"],
    audit_management: ["audit_management", "audits", "audit"],
    oos_oot: ["oos_oot", "oos", "oot"],
    suppliers: ["suppliers", "supplier_management"],
    equipment: ["equipment", "equipment_management"],
    executive_dashboard: ["executive_dashboard", "dashboard", "analytics"],
    management_review: ["management_review", "management_reviews", "analytics"],
    kpi_reports: ["kpi_reports", "kpi", "analytics"],
    audit_trail: ["audit_trail", "audit_log", "analytics"],
  };
  return (aliases[required] || [required]).some((alias) => enabledModules.has(alias));
}

function workItemModuleEnabled(item: any, enabledModules: Set<string>) {
  const type = String(item.entity_type || item.workspace_item_type || "")
    .trim()
    .toLowerCase();
  if (type.includes("ncmr")) return moduleIsEnabled("ncmr", enabledModules);
  if (type.includes("capa")) return moduleIsEnabled("capa", enabledModules);
  if (type.includes("change")) return moduleIsEnabled("change_control", enabledModules);
  if (type.includes("scar")) return moduleIsEnabled("scar", enabledModules);
  if (type.includes("document")) return moduleIsEnabled("controlled_documents", enabledModules);
  if (type.includes("training")) return moduleIsEnabled("training", enabledModules);
  if (type.includes("complaint")) return moduleIsEnabled("complaints", enabledModules);
  if (type.includes("audit")) return moduleIsEnabled("audit_management", enabledModules) || moduleIsEnabled("audit_trail", enabledModules);
  if (type.includes("management_review")) return moduleIsEnabled("management_review", enabledModules);
  if (type.includes("oos") || type.includes("oot")) return moduleIsEnabled("oos_oot", enabledModules);
  return true;
}

function isRecordOwnedByUser(record: any, userEmail: string) {
  const ownerCandidates = [
    record.owner_email,
    record.owner,
    record.change_owner_email,
    record.change_owner,
    record.document_owner_email,
    record.document_owner,
    record.assigned_to_email,
    record.assigned_owner_email,
    record.initiated_by,
    record.detected_by,
  ]
    .map((value) => String(value || "").trim().toLowerCase())
    .filter(Boolean);

  return ownerCandidates.includes(userEmail.toLowerCase());
}

function normalizeWorkflowStatus(record: any) {
  return String(
    record.status ||
      record.workflow_status ||
      record.review_status ||
      record.document_status ||
      ""
  )
    .trim()
    .toLowerCase()
    .replace(/[\s-]+/g, "_");
}

function requiresUserAction(record: any, itemType: WorkspaceItemType) {
  const status = normalizeWorkflowStatus(record);

  if (itemType === "owned_capa") {
    return shouldShowOwnedCapaWork(record);
  }

  if (itemType === "owned_document") {
    const hasReleaseEvidence = Boolean(
      record.released_at ||
        record.release_date ||
        record.effective_at ||
        record.effective_date ||
        record.released_by ||
        record.is_released === true
    );

    if (hasReleaseEvidence) {
      return false;
    }
  }

  const terminalByModule: Partial<Record<WorkspaceItemType, Set<string>>> = {
    owned_ncmr: new Set(["closed", "cancelled", "canceled", "completed", "obsolete"]),
    owned_change_control: new Set(["closed", "cancelled", "canceled", "completed", "implemented", "obsolete"]),
    owned_scar: new Set(["closed", "cancelled", "canceled", "completed", "obsolete"]),
    owned_document: new Set(["release", "released", "effective", "approved", "superseded", "obsolete", "archived", "cancelled", "canceled", "closed", "completed"]),
    owned_complaint: new Set(["closed", "cancelled", "canceled", "completed", "obsolete"]),
    owned_audit: new Set(["closed", "cancelled", "canceled", "completed", "finalized", "obsolete"]),
    owned_oos_oot: new Set(["closed", "cancelled", "canceled", "completed", "finalized", "obsolete"]),
  };

  const terminalStatuses = terminalByModule[itemType] || CLOSED_STATUSES;
  return !terminalStatuses.has(status);
}

function canReassignItem(item: any) {
  if(item.scar_portal_task===true)return false;
  const documentReassignable = ["dci_formal_approval","dci_administrative_review","dci_post_approval_coordination","dci_post_approval_action","document_post_approval"].includes(item.task_type) && String(item.status||"").toLowerCase()==="pending" && Boolean(item.assigned_to_email);
  return (!item.equipment_permission_enforced || item.task_type !== "equipment_record_release") && (!item.document_permission_enforced || documentReassignable) && item.task_type !== "equipment_execution" && (item.workspace_item_type === "assigned_task" || item.workspace_item_type === "owned_capa");
}

function matchesWorkspaceFilter(item: any, filter: WorkspaceFilter) {
  const dueStatus = getDueStatus(item);
  if (filter === "tasks") return item.workspace_item_type === "assigned_task" || item.workspace_item_type === "document_review" || item.workspace_item_type === "training_assignment";
  if (filter === "approvals") return isApprovalTask(item);
  if (filter === "owned") return item.workspace_item_type !== "assigned_task" && item.workspace_item_type !== "document_review" && item.workspace_item_type !== "training_assignment";
  if (filter === "overdue") return dueStatus.category === "overdue";
  if (filter === "today") return dueStatus.category === "today";
  if (filter === "week") return ["today", "soon"].includes(dueStatus.category);
  return true;
}

function isApprovalTask(task: any) {
  if (task.workspace_item_type !== "assigned_task") return false;
  if (isCapaApprovalTask(task) || isNcmrMrbApprovalTask(task)) return true;
  return String(task.task_type || "").trim().toLowerCase().includes("approval");
}

function compareWorkspaceItems(a: any, b: any) {
  const priorityDifference = getSortScore(a) - getSortScore(b);
  if (priorityDifference !== 0) return priorityDifference;
  const dueA = getDueDateValue(a);
  const dueB = getDueDateValue(b);
  if (dueA && dueB) return String(dueA).localeCompare(String(dueB));
  if (dueA) return -1;
  if (dueB) return 1;
  return String(a.created_at || "").localeCompare(String(b.created_at || ""));
}

function getSortScore(item: any) {
  const due = getDueStatus(item);
  const priority = getPriority(item).rank;
  const dueRank: Record<string, number> = { overdue: 0, today: 10, soon: 20, future: 30, none: 40 };
  return (dueRank[due.category] ?? 40) + priority;
}

function getTaskUrl(task: any) {
  if (task.workspace_item_type === "owned_capa") return `/capa/${task.id}`;
  if (task.workspace_item_type === "owned_ncmr") return `/ncmrs/${task.id}`;
  if (task.workspace_item_type === "owned_change_control") return `/change-control/${task.id}`;
  if (task.workspace_item_type === "owned_scar") return `/supplier-quality/scars/${task.id}`;
  if (task.workspace_item_type === "owned_document") return `/documents/${task.id}`;
  if (task.workspace_item_type === "owned_complaint") return `/complaints/${task.id}`;
  if (task.workspace_item_type === "owned_audit") return `/audits/${task.id}`;
  if (task.workspace_item_type === "owned_oos_oot") return `/oos-oot/${task.id}`;
  if (task.workspace_item_type === "document_review") return `/documents/${task.document_id}`;
  if (task.workspace_item_type === "training_assignment") return `/training/${task.id}`;
  if (String(task.entity_type || "").trim().toLowerCase() === "document_change_initiation" && String(task.task_type || "").trim().toLowerCase() === "dci_post_approval_action") return `/documents/changes/${task.entity_id}/post-approval`;
  if (String(task.entity_type || "").trim().toLowerCase() === "document_change_initiation" && String(task.task_type || "").trim().toLowerCase() === "dci_post_approval_coordination") return `/documents/changes/${task.entity_id}/post-approval`;
  if (String(task.entity_type || "").trim().toLowerCase() === "document_change_initiation" && String(task.task_type || "").trim().toLowerCase() === "dci_administrative_review") return `/documents/changes/${task.entity_id}/administrative-review`;
  if (String(task.entity_type || "").trim().toLowerCase() === "document_change_initiation" && String(task.task_type || "").trim().toLowerCase() === "dci_owner_finalization") return `/documents/changes/${task.entity_id}`;
  if (String(task.entity_type || "").trim().toLowerCase() === "document_change_initiation" && String(task.task_type || "").trim().toLowerCase() === "dci_formal_approval") return `/documents/changes/${task.entity_id}/formal-approval?taskId=${task.id}`;
    if (isCollaborationTask(task)) return getCollaborationTaskUrl(task);
  if (isCapaApprovalTask(task)) {
    const gate = getCapaGateFromTask(task);
    return `/capa/${task.entity_id}/approval-review?gate=${gate}&taskId=${task.id}`;
  }
  if (isNcmrMrbApprovalTask(task)) return `/ncmrs/${task.entity_id}/approval-review?taskId=${task.id}`;
  if (isNcmrImplementationTask(task)) return `/ncmrs/${task.entity_id}/implementation?taskId=${task.id}`;
  if (isNcmrReworkTask(task)) return `/ncmrs/${task.entity_id}/rework?taskId=${task.id}`;
  if (String(task.entity_type || "").trim().toLowerCase() === "audit_finding" && ["audit_finding_response","audit_finding_verification"].includes(String(task.task_type || "").trim().toLowerCase())) {
    const parentAuditId = String(task.parent_audit_id || "").trim();
    if (parentAuditId) return `/audits/${parentAuditId}/findings/${task.entity_id}/task?taskId=${task.id}`;
  }
  if (task.entity_type === "ncmr") return `/ncmrs/${task.entity_id}`;
  // Implementation owners execute their assigned task, not edit the parent CAPA.
  if (task.entity_type === "capa" && task.task_type === "capa_implementation_task") return `/capa/${task.entity_id}?implementationTaskId=${encodeURIComponent(task.id)}`;
  if (task.entity_type === "capa") return `/capa/${task.entity_id}`;
  if (task.entity_type === "change_control") return `/change-control/${task.entity_id}`;
  if (task.entity_type === "document" && String(task.task_type || "").trim().toLowerCase() === "document_post_approval") return `/documents/${task.entity_id}/implementation?taskId=${task.id}`;
  if (task.entity_type === "document") return `/documents/${task.entity_id}`;
  if (task.entity_type === "scar") return `/supplier-quality/scars/${task.entity_id}`;
  if (task.entity_type === "complaint") return `/complaints/${task.entity_id}`;
  if (task.entity_type === "audit") return `/audits/${task.entity_id}`;
  if (task.entity_type === "training") return `/training`;
  if (task.entity_type === "management_review") return `/management-review/${task.entity_id}/approval-review?taskId=${task.id}`;
  if (task.entity_type === "equipment" && task.task_type === "equipment_execution") {
    const activity = task.activity_type === "calibration" ? "calibration" : "maintenance";
    return `/equipment/${task.entity_id}?execution=${activity}#${activity}`;
  }
  if (task.entity_type === "equipment") return `/equipment/${task.entity_id}`;
  return "/";
}

function isCollaborationTask(task: any) {
  const taskType = String(task.task_type || "").trim().toLowerCase();
  return task.workspace_item_type === "assigned_task" && (taskType === "collaboration_task" || taskType === "collaboration_resolution");
}

function getCollaborationTaskUrl(task: any) {
  const entityId = String(task.entity_id || "").trim();
  const entityType = String(task.entity_type || "").trim().toLowerCase().replace(/[\s-]+/g, "_");
  if (!entityId) return "/";
  if (entityType === "ncmr") return `/ncmrs/${entityId}/collaboration`;
  if (entityType === "capa") return `/capa/${entityId}/collaboration`;
  if (entityType === "change_control") return `/change-control/${entityId}/collaboration`;
  if (entityType === "document_change_initiation") return `/documents/changes/${entityId}/collaboration`;
  if (entityType === "document" || entityType === "controlled_document") return `/documents/${entityId}/collaboration`;
  if (entityType === "scar") return `/supplier-quality/scars/${entityId}/collaboration`;
  if (entityType === "complaint") return `/complaints/${entityId}/collaboration`;
  if (entityType === "audit") return `/audits/${entityId}/collaboration`;
  if (entityType === "oos_oot" || entityType === "oos" || entityType === "oot") return `/oos-oot/${entityId}/collaboration`;
  return "/";
}

function getRecordDisplay(task: any) {
  const directRecord = task.equipment_number || task.capa_number || task.ncmr_number || task.dci_number || task.change_number || task.change_control_number || task.scar_number || task.document_number || task.complaint_number || task.audit_number || task.investigation_number || task.review_number || task.record_number || task.entity_number;
  if (directRecord) {
    if ((task.workspace_item_type === "document_review" || task.workspace_item_type === "training_assignment") && task.revision) {
      return `${directRecord} Rev ${task.revision}`;
    }
    return directRecord;
  }
  const title = String(task.task_title || task.title || "");
  const recordMatch = title.match(/\b(EQ[-\s]?\d+|CAPA[-\s]?\d+|NCMR[-\s]?\d+|DCI[-\s]?\d+|CC[-\s]?\d+|SCAR[-\s]?\d+|AUD[-\s]?\d+|DOC[-\s]?\d+|CMP[-\s]?\d+|MR[-\s]?\d+(?:[-\s]?\d+)?|EF[-\s]?\d+)\b/i);
  if (recordMatch?.[1]) return recordMatch[1].toUpperCase();

  // SCAR currently has no populated scar_number. Show its meaningful title in
  // Workspace instead of exposing the database UUID used for routing.
  const entityType = String(task.entity_type || task.workspace_item_type || "").trim().toLowerCase();
  if (entityType.includes("scar") && title.trim()) return title.trim();

  return task.entity_id || task.id || "Record";
}

function getTaskName(task: any) {
  if (task.workspace_item_type === "training_assignment") return "Complete Training";
  if (task.workspace_item_type === "document_review") {
    return String(task.reviewer_type || "").trim().toLowerCase() === "formal_review"
      ? "Formal Review"
      : "Collaboration Review";
  }
  if (task.workspace_item_type === "owned_capa") return getOwnedCapaWorkLabel(task);
  if (task.workspace_item_type !== "assigned_task") return getGenericOwnedWorkLabel(task);
  if (isCapaApprovalTask(task)) return getCapaApprovalLabel(task);
  if (isNcmrMrbApprovalTask(task)) return "MRB Approval";
  if (isNcmrImplementationTask(task)) return String(task.task_type || "").toLowerCase() === "corrective_action_task" ? "Corrective Action Implementation" : "Correction Implementation";
  if (isNcmrReworkTask(task)) return "Rework Implementation";
  if (task.task_title) return cleanTaskTitle(task.task_title);
  return formatTaskType(task.task_type);
}

function getGenericOwnedWorkLabel(record: any) {
  const module = getModuleLabel(record);
  const status = normalizeWorkflowStatus(record);
  const labelsByModule: Record<string, Record<string, string>> = {
    NCMR: { draft: "Complete Initiation", open: "Continue NCMR", initiated: "Complete Containment", containment: "Complete Containment", risk_assessment: "Complete Risk Assessment", investigation: "Complete Investigation / Root Cause", mrb: "Prepare MRB Review", pending_mrb_approval: "Awaiting MRB Approval", implementation: "Complete Disposition Implementation", verification: "Complete Verification", closure: "Complete Closure" },
    Change: { draft: "Complete Change Request", open: "Continue Change Control", impact_assessment: "Complete Impact Assessment", pending_approval: "Awaiting Approval", implementation: "Complete Implementation", verification: "Complete Verification", closure: "Complete Closure" },
    SCAR: { draft: "Complete SCAR Initiation", open: "Continue SCAR", supplier_response: "Review Supplier Response", corrective_action: "Review Corrective Action", effectiveness: "Complete Effectiveness Verification", closure: "Complete Closure" },
    Document: { draft: "Complete Draft", collaboration: "Continue Collaboration", formal_review: "Prepare Formal Review", pending_review: "Awaiting Formal Review", rejected: "Revise Document", pending_release: "Complete Release" },
    Complaint: { draft: "Complete Complaint Intake", open: "Continue Complaint", evaluation: "Complete Evaluation", investigation: "Complete Investigation", reportability: "Complete Reportability Assessment", closure: "Complete Closure" },
    Audit: { draft: "Complete Audit Plan", planned: "Prepare Audit", scheduled: "Prepare Audit", in_progress: "Continue Audit Execution", findings: "Complete Findings", corrective_action: "Track Corrective Actions", closure: "Complete Audit Closure" },
    "OOS/OOT": { draft: "Complete Investigation", open: "Continue Investigation", initiated: "Continue Investigation", investigation: "Continue Investigation", verification: "Complete Verification", closure: "Complete Closure" },
  };
  const mappedLabel = labelsByModule[module]?.[status];
  if (mappedLabel) return mappedLabel;
  const formattedStatus = formatTaskType(status || "active");
  return formattedStatus === "Active" ? `Continue ${module} Record` : `Continue ${module} — ${formattedStatus}`;
}

function cleanTaskTitle(value: any) {
  return String(value || "Task").replace(/\s+for\s+(CAPA[-\s]?\d+|NCMR[-\s]?\d+|CC[-\s]?\d+|SCAR[-\s]?\d+|AUD[-\s]?\d+|DOC[-\s]?\d+)\b/gi, "").trim();
}

function getCapaApprovalLabel(task: any) {
  const gate = getCapaGateFromTask(task);
  if (gate === "initiation") return "Initiation Approval";
  if (gate === "investigation") return "Investigation Approval";
  if (gate === "action_plan") return "Action Plan Approval";
  if (gate === "implementation") return "Implementation Approval";
  if (gate === "effectiveness_plan") return "Effectiveness Plan Approval";
  if (gate === "closure") return "Closure Approval";
  return "CAPA Approval";
}

function isCapaApprovalTask(task: any) {
  return task.entity_type === "capa" && ["capa_initiation_approval", "capa_investigation_approval", "capa_action_plan_approval", "capa_implementation_approval", "capa_effectiveness_plan_approval", "capa_closure_approval"].includes(task.task_type);
}

function isNcmrMrbApprovalTask(task: any) {
  return task.workspace_item_type === "assigned_task" && String(task.entity_type || "").trim().toLowerCase() === "ncmr" && ["mrb_approval", "ncmr_mrb_approval", "ncmr_mrb_review"].includes(String(task.task_type || "").trim().toLowerCase());
}

function isNcmrImplementationTask(task: any) {
  return task.workspace_item_type === "assigned_task" && String(task.entity_type || "").trim().toLowerCase() === "ncmr" && ["correction_task", "corrective_action_task"].includes(String(task.task_type || "").trim().toLowerCase());
}

function isNcmrReworkTask(task: any) {
  return task.workspace_item_type === "assigned_task" && String(task.entity_type || "").trim().toLowerCase() === "ncmr" && String(task.task_type || "").trim().toLowerCase() === "rework_task";
}

function getCapaGateFromTask(task: any) {
  const taskType = String(task.task_type || "");
  if (taskType === "capa_initiation_approval") return "initiation";
  if (taskType === "capa_investigation_approval") return "investigation";
  if (taskType === "capa_action_plan_approval") return "action_plan";
  if (taskType === "capa_implementation_approval") return "implementation";
  if (taskType === "capa_effectiveness_plan_approval") return "effectiveness_plan";
  if (taskType === "capa_closure_approval") return "closure";
  return "initiation";
}

function shouldShowOwnedCapaWork(capa: any) {
  const status = String(capa.status || "").toLowerCase();
  if (status === "closed" || status === "cancelled") return false;
  const approvalPending = status.includes("pending") && status.includes("approval");
  const pendingGateApproved =
    (status.includes("initiation") && capa.initiation_approval_status === "approved") ||
    (status.includes("investigation") && capa.investigation_approval_status === "approved") ||
    (status.includes("action_plan") && capa.action_plan_approval_status === "approved") ||
    (status.includes("effectiveness_plan") && capa.effectiveness_plan_approval_status === "approved") ||
    (status.includes("closure") && capa.closure_approval_status === "approved");
  if (approvalPending && !pendingGateApproved) return false;
  return true;
}

function getOwnedCapaWorkLabel(capa: any) {
  if (!capa.initiation_approval_status || capa.initiation_approval_status === "not_submitted") return "Complete Initiation";
  if (capa.initiation_approval_status === "rejected") return "Revise Initiation";
  if (capa.initiation_approval_status === "approved" && !capa.investigation_approval_status) return "Complete Evaluation / Investigation";
  if (capa.investigation_approval_status === "rejected") return "Revise Investigation";
  if (capa.investigation_approval_status === "approved" && !capa.action_plan_approval_status) return "Complete Action Plan Proposal";
  if (capa.action_plan_approval_status === "rejected") return "Revise Action Plan";
  if (capa.action_plan_approval_status === "approved" && !capa.implemented_by) {
    const status = String(capa.status || "").toLowerCase();
    if (status === "implementation") return "Complete Implementation";
    return "Continue CAPA";
  }
  if (capa.implemented_by && capa.effectiveness_plan_approval_status !== "approved") return "Complete / Submit Effectiveness Plan";
  if (capa.implemented_by && capa.effectiveness_plan_approval_status === "approved" && !capa.effectiveness_verified_by && !capa.effectiveness_rating) return "Complete Effectiveness Verification";
  if (capa.effectiveness_rating && !capa.closure_approval_status) return "Submit Closure";
  if (capa.closure_approval_status === "rejected") return "Revise Closure";
  return "Continue CAPA";
}

function getModuleLabel(task: any) {
  const type = String(task.entity_type || task.workspace_item_type || "").toLowerCase();
  if (type.includes("ncmr")) return "NCMR";
  if (type.includes("capa")) return "CAPA";
  if (type.includes("document_change_initiation")) return "Document Change";
  if (type.includes("change")) return "Change";
  if (type.includes("scar")) return "SCAR";
  if (type.includes("document")) return "Document";
  if (type.includes("training")) return "Training";
  if (type.includes("complaint")) return "Complaint";
  if (type.includes("audit")) return "Audit";
  if (type.includes("oos") || type.includes("oot")) return "OOS/OOT";
  if (type.includes("management_review")) return "Management Review";
  if (type.includes("equipment")) return "Equipment";
  return "Quality";
}

function getModuleIcon(task: any) {
  const label = getModuleLabel(task);
  if (label === "NCMR") return "⚠️";
  if (label === "CAPA") return "🛠️";
  if (label === "Document Change") return "🔄";
  if (label === "Change") return "🔄";
  if (label === "SCAR") return "🏭";
  if (label === "Document") return "📄";
  if (label === "Training") return "🎓";
  if (label === "Complaint") return "📣";
  if (label === "Audit") return "🔎";
  if (label === "OOS/OOT") return "🧪";
  if (label === "Management Review") return "📊";
  if (label === "Equipment") return "⚙️";
  return "📌";
}

function getPriority(task: any) {
  const rawPriority = String(task.priority || task.task_priority || "").toLowerCase();
  const severity = String(task.severity || task.risk_level || "").toLowerCase();
  const dueStatus = getDueStatus(task);
  let label = "Medium";
  let icon = "🟡";
  let rank = 2;
  let style: React.CSSProperties = { background: "#fffbeb", borderColor: "#fde68a", color: "#92400e" };
  if (rawPriority.includes("critical") || severity.includes("critical")) {
    label = "Critical"; icon = "🔴"; rank = 0; style = { background: "#fef2f2", borderColor: "#fecaca", color: "#991b1b" };
  } else if (rawPriority.includes("high") || severity.includes("major") || dueStatus.category === "overdue") {
    label = "High"; icon = "🟠"; rank = 1; style = { background: "#fff7ed", borderColor: "#fed7aa", color: "#9a3412" };
  } else if (rawPriority.includes("low") || severity.includes("minor")) {
    label = "Low"; icon = "🟢"; rank = 3; style = { background: "#f0fdf4", borderColor: "#bbf7d0", color: "#166534" };
  }
  return { label, icon, rank, style };
}

function getDueDateValue(task: any) {
  return task.due_date || task.action_due_date || task.effectiveness_due_date || task.response_due_date || task.target_completion_date || task.required_completion_date || null;
}

function getDueStatus(task: any) {
  const dueDateValue = getDueDateValue(task);
  if (!dueDateValue) return { category: "none", label: "No due date", icon: "⚪", background: "#f8fafc", border: "#cbd5e1", text: "#475569" };
  const today = new Date();
  const dueDate = new Date(`${String(dueDateValue).slice(0, 10)}T23:59:59`);
  today.setHours(0, 0, 0, 0);
  const daysRemaining = Math.ceil((dueDate.getTime() - today.getTime()) / 86400000);
  if (daysRemaining < 0) return { category: "overdue", label: `${Math.abs(daysRemaining)} day${Math.abs(daysRemaining) === 1 ? "" : "s"} overdue`, icon: "🔴", background: "#fef2f2", border: "#fecaca", text: "#991b1b" };
  if (daysRemaining === 0) return { category: "today", label: "Due today", icon: "🟡", background: "#fffbeb", border: "#fde68a", text: "#92400e" };
  if (daysRemaining <= 7) return { category: "soon", label: `Due in ${daysRemaining} day${daysRemaining === 1 ? "" : "s"}`, icon: "🟡", background: "#fffbeb", border: "#fde68a", text: "#92400e" };
  return { category: "future", label: `Due in ${daysRemaining} days`, icon: "🟢", background: "#f0fdf4", border: "#bbf7d0", text: "#166534" };
}

function getAgeLabel(task: any) {
  const createdAt = task.created_at || task.initiated_at || task.opened_at;
  if (!createdAt) return "N/A";
  const createdDate = new Date(createdAt);
  const today = new Date();
  createdDate.setHours(0, 0, 0, 0);
  today.setHours(0, 0, 0, 0);
  const ageDays = Math.max(0, Math.floor((today.getTime() - createdDate.getTime()) / 86400000));
  return `${ageDays} day${ageDays === 1 ? "" : "s"}`;
}

function normalizeRole(value: any) {
  return String(value || "").trim().toLowerCase().replace(/[_-]+/g, " ").replace(/\s+/g, " ");
}

function formatTaskType(value: any) {
  return String(value || "task").replaceAll("_", " ").replace(/\b\w/g, (char) => char.toUpperCase());
}

function formatDueDate(value: any) {
  if (!value) return "N/A";
  return String(value).slice(0, 10);
}

function formatDateTime(value: any) {
  if (!value) return "";
  return new Date(value).toLocaleString();
}

const pageStyle: React.CSSProperties = { minHeight: "100vh", padding: "24px", fontFamily: "Arial, sans-serif", background: "#f8fafc", color: "#0f172a" };
const publicPageStyle: React.CSSProperties = { minHeight: "100vh", display: "flex", alignItems: "center", justifyContent: "center", padding: "24px", fontFamily: "Arial, sans-serif", background: "linear-gradient(135deg, #f8fafc 0%, #eef2ff 50%, #f8fafc 100%)" };
const publicCardStyle: React.CSSProperties = { maxWidth: "780px", background: "rgba(255,255,255,0.86)", border: "1px solid #dbeafe", borderRadius: "28px", padding: "44px", textAlign: "center", boxShadow: "0 24px 70px rgba(15, 23, 42, 0.12)" };
const publicTitleStyle: React.CSSProperties = { fontSize: "64px", lineHeight: 1, margin: "12px 0", letterSpacing: "-0.05em" };
const publicSubtitleStyle: React.CSSProperties = { color: "#334155", fontSize: "21px", lineHeight: "32px" };
const publicActionRowStyle: React.CSSProperties = { display: "flex", justifyContent: "center", gap: "12px", flexWrap: "wrap", marginTop: "18px" };
const loginButtonStyle: React.CSSProperties = { display: "inline-block", background: "#111827", color: "white", padding: "12px 24px", borderRadius: "999px", textDecoration: "none", fontWeight: 900 };
const homeHeaderStyle: React.CSSProperties = { display: "flex", justifyContent: "space-between", alignItems: "center", gap: "16px", flexWrap: "wrap", marginBottom: "22px" };
const headerActionRowStyle: React.CSSProperties = { display: "flex", gap: "10px", flexWrap: "wrap", alignItems: "center" };
const eyebrowStyle: React.CSSProperties = { color: "#2563eb", fontSize: "12px", fontWeight: 900, letterSpacing: "0.14em" };
const companyContextStyle: React.CSSProperties = { margin: "6px 0 0", color: "#1e3a8a", fontSize: "14px" };
const lastUpdatedStyle: React.CSSProperties = { margin: "6px 0 0", color: "#94a3b8", fontSize: "12px" };
const notificationButtonStyle: React.CSSProperties = { position: "relative", display: "inline-flex", alignItems: "center", gap: "8px", background: "#ffffff", color: "#1e3a8a", border: "1px solid #bfdbfe", borderRadius: "10px", padding: "10px 14px", textDecoration: "none", fontWeight: 900 };
const companyAdminButtonStyle: React.CSSProperties = { display: "inline-flex", alignItems: "center", background: "#eff6ff", color: "#1d4ed8", border: "1px solid #93c5fd", borderRadius: "10px", padding: "10px 14px", textDecoration: "none", fontWeight: 900 };
const notificationBadgeStyle: React.CSSProperties = { minWidth: "22px", height: "22px", borderRadius: "999px", display: "inline-flex", alignItems: "center", justifyContent: "center", background: "#dc2626", color: "#ffffff", fontSize: "12px", padding: "0 5px" };
const refreshButtonStyle: React.CSSProperties = { background: "#2563eb", color: "white", border: "none", borderRadius: "10px", padding: "10px 14px", fontWeight: 900, cursor: "pointer" };
const workspaceGridStyle: React.CSSProperties = { display: "grid", gridTemplateColumns: "minmax(0, 1fr)", gap: "22px", alignItems: "start" };
const leftPanelStyle: React.CSSProperties = { background: "white", border: "1px solid #d1d5db", borderRadius: "18px", padding: "18px", boxShadow: "0 10px 28px rgba(15,23,42,0.06)" };
const rightPanelStyle: React.CSSProperties = { minWidth: 0, background: "white", border: "1px solid #d1d5db", borderRadius: "18px", padding: "18px", boxShadow: "0 10px 28px rgba(15,23,42,0.06)" };
const rightPanelHeaderStyle: React.CSSProperties = { display: "flex", justifyContent: "space-between", gap: "14px", alignItems: "center", marginBottom: "12px" };
const panelTitleStyle: React.CSSProperties = { margin: "0 0 8px 0" };
const panelSubtitleStyle: React.CSSProperties = { margin: 0, color: "#64748b", fontSize: "14px" };
const subscriptionNoteStyle: React.CSSProperties = { margin: "0 0 10px", color: "#64748b", fontSize: "12px", lineHeight: 1.4 };
const emptyModuleStyle: React.CSSProperties = { marginTop: 14, border: "1px dashed #cbd5e1", borderRadius: 10, padding: 12, color: "#64748b", fontSize: 13 };
const taskCountStyle: React.CSSProperties = { background: "#2563eb", color: "white", borderRadius: "999px", minWidth: "34px", height: "34px", display: "inline-flex", alignItems: "center", justifyContent: "center", fontWeight: 900 };
const moduleGroupStyle: React.CSSProperties = { borderTop: "1px solid #e5e7eb", paddingTop: "12px", marginTop: "12px" };
const moduleHeaderButtonStyle: React.CSSProperties = { width: "100%", background: "transparent", border: "none", padding: 0, textAlign: "left", fontSize: "16px", fontWeight: 900, cursor: "pointer", color: "#111827" };
const moduleListStyle: React.CSSProperties = { margin: "10px 0 0 22px", padding: 0, display: "grid", gap: "8px" };
const moduleListItemStyle: React.CSSProperties = { paddingLeft: "4px" };
const moduleLinkStyle: React.CSSProperties = { color: "#1f2937", textDecoration: "none", fontWeight: 700 };
const filterToolbarStyle: React.CSSProperties = { display: "flex", justifyContent: "space-between", gap: "12px", flexWrap: "wrap", marginBottom: "14px" };
const filterButtonWrapStyle: React.CSSProperties = { display: "flex", gap: "8px", flexWrap: "wrap" };
const filterButtonStyle: React.CSSProperties = { border: "1px solid #cbd5e1", background: "#ffffff", color: "#334155", borderRadius: "999px", padding: "7px 11px", fontWeight: 800, cursor: "pointer" };
const activeFilterButtonStyle: React.CSSProperties = { background: "#eff6ff", color: "#1d4ed8", borderColor: "#93c5fd" };
const filterCountStyle: React.CSSProperties = { marginLeft: "4px", fontSize: "12px", opacity: 0.8 };
const searchInputStyle: React.CSSProperties = { flex: "1 1 280px", maxWidth: "420px", border: "1px solid #cbd5e1", borderRadius: "10px", padding: "9px 11px" };
const emptyTaskStyle: React.CSSProperties = { border: "1px dashed #cbd5e1", borderRadius: "12px", padding: "18px", color: "#64748b" };
const tableWrapStyle: React.CSSProperties = { overflowX: "auto", border: "1px solid #e5e7eb", borderRadius: "14px" };
const taskTableStyle: React.CSSProperties = { width: "100%", borderCollapse: "collapse", background: "#ffffff", fontSize: "14px", minWidth: "1120px" };
const tableHeaderStyle: React.CSSProperties = { textAlign: "left", padding: "10px 12px", borderBottom: "1px solid #d1d5db", background: "#f8fafc", fontWeight: 900, color: "#111827", whiteSpace: "nowrap" };
const tableCellStyle: React.CSSProperties = { padding: "10px 12px", borderBottom: "1px solid #e5e7eb", verticalAlign: "middle" };
const modulePillStyle: React.CSSProperties = { display: "inline-flex", alignItems: "center", gap: "5px", background: "#f8fafc", border: "1px solid #e2e8f0", borderRadius: "999px", padding: "5px 8px", fontWeight: 800, whiteSpace: "nowrap" };
const priorityBadgeStyle: React.CSSProperties = { display: "inline-flex", alignItems: "center", border: "1px solid", borderRadius: "999px", padding: "5px 9px", fontWeight: 900, whiteSpace: "nowrap" };
const statusBadgeStyle: React.CSSProperties = { display: "inline-flex", alignItems: "center", border: "1px solid", borderRadius: "999px", padding: "5px 9px", fontWeight: 900, whiteSpace: "nowrap" };
const tableOpenLinkStyle: React.CSSProperties = { display: "inline-block", background: "#2563eb", color: "#ffffff", borderRadius: "8px", padding: "6px 10px", textDecoration: "none", fontWeight: 900 };
const actionButtonGroupStyle: React.CSSProperties = { display: "flex", gap: "8px", alignItems: "center", flexWrap: "wrap" };
const tableReassignButtonStyle: React.CSSProperties = { background: "#ffffff", color: "#1d4ed8", border: "1px solid #bfdbfe", borderRadius: "8px", padding: "6px 10px", fontWeight: 900, cursor: "pointer" };
const modalOverlayStyle: React.CSSProperties = { position: "fixed", inset: 0, background: "rgba(15, 23, 42, 0.35)", display: "flex", alignItems: "center", justifyContent: "center", padding: "24px", zIndex: 50 };
const modalCardStyle: React.CSSProperties = { width: "100%", maxWidth: "520px", background: "#ffffff", borderRadius: "18px", border: "1px solid #d1d5db", padding: "22px", boxShadow: "0 24px 80px rgba(15, 23, 42, 0.25)" };
const modalFieldStyle: React.CSSProperties = { marginBottom: "14px" };
const modalLabelStyle: React.CSSProperties = { display: "block", fontWeight: 900, marginBottom: "6px" };
const readOnlyValueStyle: React.CSSProperties = { border: "1px solid #e5e7eb", background: "#f8fafc", borderRadius: "10px", padding: "10px", fontWeight: 800 };
const modalInputStyle: React.CSSProperties = { width: "100%", border: "1px solid #cbd5e1", borderRadius: "10px", padding: "10px", boxSizing: "border-box" };
const modalActionsStyle: React.CSSProperties = { display: "flex", justifyContent: "flex-end", gap: "10px", marginTop: "16px" };
const modalSecondaryButtonStyle: React.CSSProperties = { border: "1px solid #d1d5db", background: "#ffffff", borderRadius: "10px", padding: "9px 14px", fontWeight: 900, cursor: "pointer" };
const modalPrimaryButtonStyle: React.CSSProperties = { border: "none", background: "#2563eb", color: "#ffffff", borderRadius: "10px", padding: "9px 14px", fontWeight: 900, cursor: "pointer" };
