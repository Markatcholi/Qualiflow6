"use client";

import QmsRoleAssignments, { coordinatorRoles } from "../../../components/QmsRoleAssignments";
import MasterDataSection from "../../../components/MasterDataSection";
import Link from "next/link";
import { useEffect, useState } from "react";
import { supabase } from "../../../lib/supabaseClient";
import { permissionEditorModule, visibleRolePermissions } from "../../../lib/permissionEditorScope";
import TrainingConfigurationManager from "../../../components/TrainingConfigurationManager";
import TrainingMatrixMasterData from "../../../components/TrainingMatrixMasterData";
import EmployeeProfileForm from "../../../components/EmployeeProfileForm";
import UserExcelImport from "../../../components/UserExcelImport";
import DocumentImpactAreaConfigurationManager from "../../../components/DocumentImpactAreaConfigurationManager";

type SimpleItem = {
  id: string;
  code: string;
  label: string;
};

type ProductPartItem = {
  id: string;
  code: string;
  label: string;
  part_description: string | null;
  is_active: boolean | null;
};

type DefectSubcategoryItem = {
  id: string;
  category_code: string;
  code: string;
  label: string;
};

type RoomItem = {
  id: string;
  code: string;
  label: string;
  room_type: string | null;
  is_active: boolean | null;
};

type EquipmentItem = {
  id: string;
  equipment_id: string;
  equipment_name: string;
  equipment_type: string | null;
  room_code: string | null;
  is_active: boolean | null;
};

type TestMethodItem = {
  id: string;
  code: string;
  label: string;
  investigation_source: string | null;
  default_unit: string | null;
  is_active: boolean | null;
};

type SecurityRoleDefinition = {
  code: string;
  label: string;
  category: string;
  description: string | null;
  is_assignable: boolean | null;
};

type UserRoleAssignment = {
  id: string;
  user_email: string;
  role_code: string;
  assigned_by: string | null;
  assigned_at: string | null;
};

type UserDirectoryItem = {
  user_email: string;
  primary_role: string;
  job_title: string;
  department: string;
  account_status: string;
  full_name: string;
  manager_email: string;
};

type OosLimitItem = {
  id: string;
  investigation_source: string;
  test_method_code: string;
  room_code: string | null;
  equipment_id: string | null;
  alert_limit: string | null;
  action_limit: string | null;
  specification_limit: string | null;
  unit_of_measure: string | null;
  is_active: boolean | null;
};

export default function MasterDataPage() {
  const [employeeSearch,setEmployeeSearch]=useState("");
  const [employeeDepartment,setEmployeeDepartment]=useState("");
  const [employeeStatus,setEmployeeStatus]=useState("");
  const [employeePage,setEmployeePage]=useState(0);
  const [loading, setLoading] = useState(true);
  const [userEmail, setUserEmail] = useState("");
  const [userRole, setUserRole] = useState("");
  const [tenantId, setTenantId] = useState("");
  const [tenantError, setTenantError] = useState("");
  const [isCompanyAdministrator, setIsCompanyAdministrator] = useState(false);
  const [isQmsAdministrator, setIsQmsAdministrator] = useState(false);
  const [companyMembers, setCompanyMembers] = useState<{user_email:string;membership_role:string;membership_status:string}[]>([]);
  const [administratorCandidate, setAdministratorCandidate] = useState("");
  const [administrationMessage, setAdministrationMessage] = useState("");
  const [savingAuthority, setSavingAuthority] = useState(false);
  const [sendingInvitation, setSendingInvitation] = useState("");
  const [securityRoles, setSecurityRoles] = useState<SecurityRoleDefinition[]>([]);
  const [userDirectory, setUserDirectory] = useState<UserDirectoryItem[]>([]);
  const [userRoleAssignments, setUserRoleAssignments] = useState<UserRoleAssignment[]>([]);
  const [newUserEmail, setNewUserEmail] = useState("");
  const [newUserFullName, setNewUserFullName] = useState("");
  const [newUserManagerEmail, setNewUserManagerEmail] = useState("");
  const [newUserJobTitle, setNewUserJobTitle] = useState("");
  const [newUserDepartment, setNewUserDepartment] = useState("");
  const [newUserStatus, setNewUserStatus] = useState("active");
  const [functionalCatalog,setFunctionalCatalog]=useState<{code:string;label:string;module_code:string}[]>([]);
  const [editingFunctionalRole,setEditingFunctionalRole]=useState("");
  const [internalPermissions,setInternalPermissions]=useState<string[]>([]);
  const [newAccessRoleLabel, setNewAccessRoleLabel] = useState("");
  const [newAccessRoleCategory, setNewAccessRoleCategory] = useState("General");
  const [newAccessRoleDescription, setNewAccessRoleDescription] = useState("");
  const [savingAccessRole, setSavingAccessRole] = useState(false);

  const [partNumbers, setPartNumbers] = useState<ProductPartItem[]>([]);
  const [dispositions, setDispositions] = useState<SimpleItem[]>([]);
  const [detectionSources, setDetectionSources] = useState<SimpleItem[]>([]);
  const [departments, setDepartments] = useState<SimpleItem[]>([]);
  const [materialStatuses, setMaterialStatuses] = useState<SimpleItem[]>([]);
  const [defectCategories, setDefectCategories] = useState<SimpleItem[]>([]);
  const [defectSubcategories, setDefectSubcategories] = useState<DefectSubcategoryItem[]>([]);

  const [rooms, setRooms] = useState<RoomItem[]>([]);
  const [equipment, setEquipment] = useState<EquipmentItem[]>([]);
  const [testMethods, setTestMethods] = useState<TestMethodItem[]>([]);
  const [oosLimits, setOosLimits] = useState<OosLimitItem[]>([]);

  const [newPartCode, setNewPartCode] = useState("");
  const [newPartDescription, setNewPartDescription] = useState("");
  const [newPartIsActive, setNewPartIsActive] = useState(true);

  const [newDispositionCode, setNewDispositionCode] = useState("");
  const [newDispositionLabel, setNewDispositionLabel] = useState("");

  const [newDetectionCode, setNewDetectionCode] = useState("");
  const [newDetectionLabel, setNewDetectionLabel] = useState("");

  const [newDepartmentCode, setNewDepartmentCode] = useState("");
  const [newDepartmentLabel, setNewDepartmentLabel] = useState("");

  const [newMaterialCode, setNewMaterialCode] = useState("");
  const [newMaterialLabel, setNewMaterialLabel] = useState("");

  const [newDefectCategoryCode, setNewDefectCategoryCode] = useState("");
  const [newDefectCategoryLabel, setNewDefectCategoryLabel] = useState("");

  const [newDefectSubcategoryCategoryCode, setNewDefectSubcategoryCategoryCode] = useState("");
  const [newDefectSubcategoryCode, setNewDefectSubcategoryCode] = useState("");
  const [newDefectSubcategoryLabel, setNewDefectSubcategoryLabel] = useState("");

  const [newRoomCode, setNewRoomCode] = useState("");
  const [newRoomLabel, setNewRoomLabel] = useState("");
  const [newRoomType, setNewRoomType] = useState("");

  const [newEquipmentId, setNewEquipmentId] = useState("");
  const [newEquipmentName, setNewEquipmentName] = useState("");
  const [newEquipmentType, setNewEquipmentType] = useState("");
  const [newEquipmentRoomCode, setNewEquipmentRoomCode] = useState("");

  const [newMethodCode, setNewMethodCode] = useState("");
  const [newMethodLabel, setNewMethodLabel] = useState("");
  const [newMethodSource, setNewMethodSource] = useState("Product Bioburden");
  const [newMethodUnit, setNewMethodUnit] = useState("");

  const [newLimitSource, setNewLimitSource] = useState("Product Bioburden");
  const [newLimitMethodCode, setNewLimitMethodCode] = useState("");
  const [newLimitRoomCode, setNewLimitRoomCode] = useState("");
  const [newLimitEquipmentId, setNewLimitEquipmentId] = useState("");
  const [newAlertLimit, setNewAlertLimit] = useState("");
  const [newActionLimit, setNewActionLimit] = useState("");
  const [newSpecificationLimit, setNewSpecificationLimit] = useState("");
  const [newLimitUnit, setNewLimitUnit] = useState("");

  const investigationSources = [
    "Product Bioburden",
    "Cleanroom Routine Monitoring",
    "Room Temperature",
    "Room Humidity",
    "Differential Pressure",
    "pH Testing",
    "Equipment Calibration",
    "Other",
  ];

  const fetchUserRole = async () => {
    const { data: userData, error: userError } = await supabase.auth.getUser();

    if (userError) {
      alert(userError.message);
      setLoading(false);
      return;
    }

    const email = userData?.user?.email || "";
    setUserEmail(email);

    if (!email) {
      setUserRole("");
      setLoading(false);
      return;
    }

    const { data, error } = await supabase
      .from("user_roles")
      .select("role")
      .eq("user_email", email)
      .maybeSingle();

    if (error) {
      alert(error.message);
      setLoading(false);
      return;
    }

    setUserRole(data?.role || "");

    // Local selection is a hint only; validate it against authenticated memberships.
    const selectedTenantId = window.localStorage.getItem("qualisphere_active_tenant_id") || "";
    const { data: memberships, error: membershipError } = await supabase
      .from("tenant_memberships")
      .select("tenant_id,tenants!inner(status,is_internal)")
      .ilike("user_email", email)
      .eq("membership_status", "active")
      .eq("tenants.status", "active");
    const matches = (memberships || []).filter(m => !selectedTenantId || m.tenant_id === selectedTenantId);
    if (membershipError || matches.length !== 1) {
      setTenantError(membershipError?.message || "Select an active Company Account from My Workspace before editing Master Data.");
      setLoading(false);
      return;
    }
    const company = Array.isArray(matches[0].tenants) ? matches[0].tenants[0] : matches[0].tenants;
    if (company?.is_internal !== true) {
      window.location.replace("/company-administration/master-data");
      return;
    }
    const { data: companyAdmin, error: adminError } = await supabase.rpc("qualisphere_is_company_admin", { p_tenant_id: matches[0].tenant_id });
    if (adminError) { setTenantError(adminError.message); setLoading(false); return; }
    const { data: qmsAdmin } = await supabase.rpc("qualisphere_has_qms_authority", {
      p_tenant_id: matches[0].tenant_id, p_role_code: "qms_administrator",
    });
    setIsCompanyAdministrator(companyAdmin === true);
    setIsQmsAdministrator(qmsAdmin === true);
    setTenantId(matches[0].tenant_id);
    setLoading(false);
  };

  const fetchUserAdministration = async () => {
    const [roleDefinitionsRes, usersRes, assignmentsRes, profilesRes, membersRes] = await Promise.all([
      supabase
        .from("security_roles")
        .select("code,label,category,description,is_assignable")
        .order("category")
        .order("label"),
      supabase
        .from("user_roles")
        .select("user_email,role,job_title,department,account_status")
        .order("user_email"),
      supabase
        .from("user_security_roles")
        .select("id,user_email,role_code,assigned_by,assigned_at")
        .order("user_email")
        .order("role_code"),
      tenantId ? supabase.from("employee_profiles").select("user_email,full_name,manager_email,department").eq("tenant_id", tenantId) : Promise.resolve({ data: [], error: null }),
      tenantId ? supabase.from("tenant_memberships").select("user_email,membership_role,membership_status").eq("tenant_id", tenantId).in("membership_status", ["active", "invited", "inactive"]) : Promise.resolve({ data: [], error: null }),
    ]);

    if (roleDefinitionsRes.error) {
      console.warn("Unable to load security role definitions:", roleDefinitionsRes.error.message);
    } else {
      setSecurityRoles((roleDefinitionsRes.data as SecurityRoleDefinition[]) || []);
    }

    if (profilesRes.error) console.warn("Unable to load employee profiles:", profilesRes.error.message);
    if (membersRes.error) console.warn("Unable to load tenant members:", membersRes.error.message);
    const { data: tenantProfiles, error: tenantProfilesError } = tenantId
      ? await supabase.from("tenant_user_profiles").select("user_email,job_title,department,account_status").eq("tenant_id", tenantId)
      : { data: [], error: null };
    if (tenantProfilesError) console.warn("Unable to load tenant user profiles:", tenantProfilesError.message);
    const tenantProfileByEmail = new Map(((tenantProfiles || []) as {user_email:string;job_title:string|null;department:string|null;account_status:string|null}[]).map(p => [p.user_email.trim().toLowerCase(), p]));
    const memberEmails = new Set(((membersRes.data || []) as {user_email:string}[]).map(m => m.user_email.trim().toLowerCase()));
    setCompanyMembers(membersRes.data || []);
    const profileByEmail = new Map(((profilesRes.data || []) as {user_email:string;full_name:string|null;manager_email:string|null;department:string|null}[]).map(p => [p.user_email.toLowerCase(),p]));
    if (usersRes.error) {
      console.warn("Unable to load user directory:", usersRes.error.message);
    } else {
      const directoryByEmail = new Map<string, UserDirectoryItem>();
      for (const item of usersRes.data || []) {
        const email = String(item.user_email || "").trim().toLowerCase();
        if (!memberEmails.has(email)) continue;
        directoryByEmail.set(email, {
          user_email: email,
          primary_role: String(item.role || "user"),
          job_title: String(tenantProfileByEmail.get(email)?.job_title || item.job_title || ""),
          department: String(tenantProfileByEmail.get(email)?.department || item.department || profileByEmail.get(email)?.department || ""),
          account_status: String(tenantProfileByEmail.get(email)?.account_status || item.account_status || "active"),
          full_name: profileByEmail.get(email)?.full_name || "",
          manager_email: profileByEmail.get(email)?.manager_email || "",
        });
      }
      // Excel imports create tenant-scoped employee profiles before a legacy user_roles row exists.
      // Include those invited, inactive employees for role assignment without activating them.
      for (const [email, profile] of profileByEmail) {
        if (!memberEmails.has(email) || directoryByEmail.has(email)) continue;
        directoryByEmail.set(email, {
          user_email: email,
          primary_role: "user",
          job_title: tenantProfileByEmail.get(email)?.job_title || "",
          department: tenantProfileByEmail.get(email)?.department || profile.department || "",
          account_status: tenantProfileByEmail.get(email)?.account_status || "inactive",
          full_name: profile.full_name || "",
          manager_email: profile.manager_email || "",
        });
      }
      setUserDirectory([...directoryByEmail.values()].sort((a, b) => a.user_email.localeCompare(b.user_email)));
    }

    if (assignmentsRes.error) {
      console.warn("Unable to load role assignments:", assignmentsRes.error.message);
    } else {
      setUserRoleAssignments((assignmentsRes.data as UserRoleAssignment[]) || []);
    }
  };

  const changeCompanyAdministrator = async (email: string, appoint: boolean) => {
    if (!isCompanyAdministrator || !email || savingAuthority) return;
    if (!appoint && !window.confirm(`Remove Company Administrator authority from ${email}? QMS roles and platform authority remain unchanged.`)) return;
    setSavingAuthority(true);
    setAdministrationMessage("");
    try {
      const {error} = await supabase.rpc("qualisphere_set_company_administrator", {p_tenant_id:tenantId,p_user_email:email,p_is_administrator:appoint});
      if (error) throw error;
      if (!appoint && email.toLowerCase() === userEmail.toLowerCase()) { window.location.href="/workspace"; return; }
      setAdministratorCandidate("");
      setAdministrationMessage(appoint ? "Company Administrator appointed." : "Company Administrator authority removed.");
      await fetchUserAdministration();
    } catch (error) { setAdministrationMessage((error as {message?:string})?.message || "Unable to change company authority."); }
    finally { setSavingAuthority(false); }
  };

  const sendInvitation = async (email: string) => {
    if (!isCompanyAdministrator || sendingInvitation) return;
    setSendingInvitation(email);
    setAdministrationMessage("");
    try {
      const {data,error} = await supabase.auth.getSession();
      if (error || !data.session?.access_token) throw new Error("Your session has expired. Please sign in again.");
      const response = await fetch("/api/company-administration/invite-employee", {
        method:"POST",headers:{"Content-Type":"application/json",Authorization:`Bearer ${data.session.access_token}`},
        body:JSON.stringify({tenantId,email})
      });
      const result = await response.json();
      if (!response.ok) throw new Error(result.error || "Unable to send invitation.");
      setAdministrationMessage(result.message);
    } catch (error) { setAdministrationMessage((error as {message?:string})?.message || "Unable to send invitation."); }
    finally { setSendingInvitation(""); }
  };

  const fetchAll = async () => {
    if (!tenantId) return;
    const [
      partRes,
      dispositionRes,
      detectionRes,
      departmentRes,
      materialRes,
      defectCategoryRes,
      defectSubcategoryRes,
      roomRes,
      equipmentRes,
      methodRes,
      limitRes,
    ] = await Promise.all([
      supabase.from("md_product_part_numbers").select("*").eq("tenant_id", tenantId).order("label"),
      supabase.from("md_dispositions").select("*").eq("tenant_id", tenantId).order("label"),
      supabase.from("md_detection_sources").select("*").eq("tenant_id", tenantId).order("label"),
      supabase.from("md_departments").select("*").eq("tenant_id", tenantId).order("label"),
      supabase.from("md_material_statuses").select("*").eq("tenant_id", tenantId).order("label"),
      supabase.from("md_defect_categories").select("*").eq("tenant_id", tenantId).order("label"),
      supabase.from("md_defect_subcategories").select("*").eq("tenant_id", tenantId).order("label"),
      supabase.from("md_rooms").select("*").eq("tenant_id", tenantId).order("label"),
      supabase.from("md_equipment").select("*").eq("tenant_id", tenantId).order("equipment_name"),
      supabase.from("md_test_methods").select("*").eq("tenant_id", tenantId).order("label"),
      supabase.from("md_oos_limits").select("*").eq("tenant_id", tenantId).order("investigation_source"),
    ]);

    if (partRes.error) return alert(partRes.error.message);
    if (dispositionRes.error) return alert(dispositionRes.error.message);
    if (detectionRes.error) return alert(detectionRes.error.message);
    if (departmentRes.error) return alert(departmentRes.error.message);
    if (materialRes.error) return alert(materialRes.error.message);
    if (defectCategoryRes.error) return alert(defectCategoryRes.error.message);
    if (defectSubcategoryRes.error) return alert(defectSubcategoryRes.error.message);
    if (roomRes.error) return alert(roomRes.error.message);
    if (equipmentRes.error) return alert(equipmentRes.error.message);
    if (methodRes.error) return alert(methodRes.error.message);
    if (limitRes.error) return alert(limitRes.error.message);

    setPartNumbers((partRes.data as ProductPartItem[]) || []);
    setDispositions((dispositionRes.data as SimpleItem[]) || []);
    setDetectionSources((detectionRes.data as SimpleItem[]) || []);
    setDepartments((departmentRes.data as SimpleItem[]) || []);
    setMaterialStatuses((materialRes.data as SimpleItem[]) || []);
    setDefectCategories((defectCategoryRes.data as SimpleItem[]) || []);
    setDefectSubcategories((defectSubcategoryRes.data as DefectSubcategoryItem[]) || []);
    setRooms((roomRes.data as RoomItem[]) || []);
    setEquipment((equipmentRes.data as EquipmentItem[]) || []);
    setTestMethods((methodRes.data as TestMethodItem[]) || []);
    setOosLimits((limitRes.data as OosLimitItem[]) || []);
  };

  useEffect(() => {
    fetchUserRole();
  }, []);

  useEffect(() => {
    if (tenantId) {
      fetchUserAdministration();
      fetchAll();
    }
  }, [tenantId]);

  const insertProductPart = async () => {
    if (!tenantId) return;
    const partNumber = newPartCode.trim();
    const partDescription = newPartDescription.trim();

    if (!partNumber || !partDescription) {
      alert("Part Number and Part Description are required.");
      return;
    }

    const { error } = await supabase.from("md_product_part_numbers").insert({
      tenant_id: tenantId,
      code: partNumber,
      label: partNumber,
      part_description: partDescription,
      is_active: newPartIsActive,
    });

    if (error) {
      alert(error.message);
      return;
    }

    setNewPartCode("");
    setNewPartDescription("");
    setNewPartIsActive(true);
    fetchAll();
  };

  const updateProductPart = async (item: ProductPartItem) => {
    if (!tenantId) return;
    const partNumber = String(item.code || "").trim();
    const partDescription = String(item.part_description || "").trim();

    if (!partNumber || !partDescription) {
      alert("Part Number and Part Description are required.");
      return;
    }

    const { error } = await supabase
      .from("md_product_part_numbers")
      .update({
        code: partNumber,
        label: partNumber,
        part_description: partDescription,
        is_active: item.is_active !== false,
      })
      .eq("id", item.id).eq("tenant_id", tenantId);

    if (error) {
      alert(error.message);
      return;
    }

    fetchAll();
  };

  const insertSimple = async (table: string, code: string, label: string, reset: () => void) => {
    if (!tenantId) return;
    if (!code || !label) {
      alert("Code and label are required.");
      return;
    }

    const { error } = await supabase.from(table).insert({ tenant_id: tenantId, code, label });

    if (error) {
      alert(error.message);
      return;
    }

    reset();
    fetchAll();
  };

  const deleteSimple = async (table: string, id: string) => {
    if (!tenantId) return;
    const { error } = await supabase.from(table).delete().eq("id", id).eq("tenant_id", tenantId);

    if (error) {
      alert(error.message);
      return;
    }

    fetchAll();
  };

  const insertDefectSubcategory = async () => {
    if (!tenantId) return;
    if (!newDefectSubcategoryCategoryCode || !newDefectSubcategoryCode || !newDefectSubcategoryLabel) {
      alert("Category, code, and label are required.");
      return;
    }

    const { error } = await supabase.from("md_defect_subcategories").insert({
      tenant_id: tenantId,
      category_code: newDefectSubcategoryCategoryCode,
      code: newDefectSubcategoryCode,
      label: newDefectSubcategoryLabel,
    });

    if (error) {
      alert(error.message);
      return;
    }

    setNewDefectSubcategoryCategoryCode("");
    setNewDefectSubcategoryCode("");
    setNewDefectSubcategoryLabel("");
    fetchAll();
  };

  const deleteDefectSubcategory = async (id: string) => {
    if (!tenantId) return;
    const { error } = await supabase.from("md_defect_subcategories").delete().eq("id", id).eq("tenant_id", tenantId);

    if (error) {
      alert(error.message);
      return;
    }

    fetchAll();
  };

  const insertRoom = async () => {
    if (!tenantId) return;
    if (!newRoomCode || !newRoomLabel) {
      alert("Room code and label are required.");
      return;
    }

    const { error } = await supabase.from("md_rooms").insert({
      tenant_id: tenantId,
      code: newRoomCode,
      label: newRoomLabel,
      room_type: newRoomType || null,
      is_active: true,
    });

    if (error) {
      alert(error.message);
      return;
    }

    setNewRoomCode("");
    setNewRoomLabel("");
    setNewRoomType("");
    fetchAll();
  };

  const deleteRoom = async (id: string) => {
    if (!tenantId) return;
    const { error } = await supabase.from("md_rooms").delete().eq("id", id).eq("tenant_id", tenantId);

    if (error) {
      alert(error.message);
      return;
    }

    fetchAll();
  };

  const insertEquipment = async () => {
    if (!tenantId) return;
    if (!newEquipmentId || !newEquipmentName) {
      alert("Equipment ID and equipment name are required.");
      return;
    }

    const { error } = await supabase.from("md_equipment").insert({
      tenant_id: tenantId,
      equipment_id: newEquipmentId,
      equipment_name: newEquipmentName,
      equipment_type: newEquipmentType || null,
      room_code: newEquipmentRoomCode || null,
      is_active: true,
    });

    if (error) {
      alert(error.message);
      return;
    }

    setNewEquipmentId("");
    setNewEquipmentName("");
    setNewEquipmentType("");
    setNewEquipmentRoomCode("");
    fetchAll();
  };

  const deleteEquipment = async (id: string) => {
    if (!tenantId) return;
    const { error } = await supabase.from("md_equipment").delete().eq("id", id).eq("tenant_id", tenantId);

    if (error) {
      alert(error.message);
      return;
    }

    fetchAll();
  };

  const insertTestMethod = async () => {
    if (!tenantId) return;
    if (!newMethodCode || !newMethodLabel) {
      alert("Method code and label are required.");
      return;
    }

    const { error } = await supabase.from("md_test_methods").insert({
      tenant_id: tenantId,
      code: newMethodCode,
      label: newMethodLabel,
      investigation_source: newMethodSource || null,
      default_unit: newMethodUnit || null,
      is_active: true,
    });

    if (error) {
      alert(error.message);
      return;
    }

    setNewMethodCode("");
    setNewMethodLabel("");
    setNewMethodSource("Product Bioburden");
    setNewMethodUnit("");
    fetchAll();
  };

  const deleteTestMethod = async (id: string) => {
    if (!tenantId) return;
    const { error } = await supabase.from("md_test_methods").delete().eq("id", id).eq("tenant_id", tenantId);

    if (error) {
      alert(error.message);
      return;
    }

    fetchAll();
  };

  const insertOosLimit = async () => {
    if (!tenantId) return;
    if (!newLimitSource || !newLimitMethodCode) {
      alert("Investigation source and test method are required.");
      return;
    }

    if (!newAlertLimit && !newActionLimit && !newSpecificationLimit) {
      alert("At least one limit is required: alert, action, or specification.");
      return;
    }

    const selectedMethod = testMethods.find((m) => m.code === newLimitMethodCode);

    const { error } = await supabase.from("md_oos_limits").insert({
      tenant_id: tenantId,
      investigation_source: newLimitSource,
      test_method_code: newLimitMethodCode,
      room_code: newLimitRoomCode || null,
      equipment_id: newLimitEquipmentId || null,
      alert_limit: newAlertLimit || null,
      action_limit: newActionLimit || null,
      specification_limit: newSpecificationLimit || null,
      unit_of_measure: newLimitUnit || selectedMethod?.default_unit || null,
      is_active: true,
    });

    if (error) {
      alert(error.message);
      return;
    }

    setNewLimitSource("Product Bioburden");
    setNewLimitMethodCode("");
    setNewLimitRoomCode("");
    setNewLimitEquipmentId("");
    setNewAlertLimit("");
    setNewActionLimit("");
    setNewSpecificationLimit("");
    setNewLimitUnit("");
    fetchAll();
  };

  const deleteOosLimit = async (id: string) => {
    if (!tenantId) return;
    const { error } = await supabase.from("md_oos_limits").delete().eq("id", id).eq("tenant_id", tenantId);

    if (error) {
      alert(error.message);
      return;
    }

    fetchAll();
  };

  const isRoleAdministrator =
    userRole === "vp_quality" ||
    userRole === "admin" ||
    userRole === "administrator";

  const addUserToDirectory = async () => {
    if (!isRoleAdministrator || !isCompanyAdministrator) {
      alert("Active Internal Company Administrator access is required.");
      return;
    }
    const email = newUserEmail.trim().toLowerCase();
    if (!email || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
      alert("Enter a valid user email address.");
      return;
    }
    if (!tenantId) {
      alert("Select a tenant before saving an employee.");
      return;
    }

    const { error } = await supabase.rpc("qualisphere_save_internal_employee", {
      p_tenant_id: tenantId,
      p_user_email: email,
      p_full_name: newUserFullName,
      p_job_title: newUserJobTitle,
      p_department: newUserDepartment,
      p_manager_email: newUserManagerEmail,
      p_account_status: newUserStatus,
    });
    if (error) {
      alert(error.message);
      return;
    }

    setNewUserEmail("");
    setNewUserFullName("");
    setNewUserManagerEmail("");
    setNewUserJobTitle("");
    setNewUserDepartment("");
    setNewUserStatus("active");
    await fetchUserAdministration();
  };

  const updateUserProfile = async (
    email: string,
    changes: { job_title?: string | null; department?: string | null; account_status?: string }
  ) => {
    if (!isRoleAdministrator) {
      alert("Only an Administrator or VP Quality may update user profiles.");
      return;
    }

    const { error } = await supabase
      .from("user_roles")
      .update(changes)
      .eq("user_email", email);

    if (error) {
      alert(error.message);
      return;
    }

    await fetchUserAdministration();
  };

  const assignSecurityRole = async (email: string, roleCode: string) => {
    if (!isRoleAdministrator) throw new Error("Administrator access is required.");
    const { error } = await supabase.from("user_security_roles").upsert(
      { user_email: email, role_code: roleCode, assigned_by: userEmail, assigned_at: new Date().toISOString() },
      { onConflict: "user_email,role_code" }
    );
    if (error) throw error;
    await fetchUserAdministration();
  };

  const toRoleCode = (value: string) =>
    value
      .trim()
      .toLowerCase()
      .replace(/[^a-z0-9]+/g, "_")
      .replace(/^_+|_+$/g, "");

  const addModuleAccessRole = async () => {
    if (!isRoleAdministrator) {
      alert("Only an Administrator or VP Quality may add module access roles.");
      return;
    }

    const label = newAccessRoleLabel.trim();
    const category = newAccessRoleCategory.trim() || "General";
    const code = toRoleCode(label);

    if (!label || !code) {
      alert("Module access role name is required.");
      return;
    }

    if (securityRoles.some((role) => role.code === code)) {
      alert("A module access role with this name already exists.");
      return;
    }

    setSavingAccessRole(true);
    const { error } = await supabase.rpc("qualisphere_manage_internal_access_role", {
      p_tenant_id: tenantId,
      p_code: code,
      p_label: label,
      p_category: category,
      p_description: newAccessRoleDescription.trim() || null,
      p_assignable: true,
    });
    setSavingAccessRole(false);

    if (error) {
      alert(error.message);
      return;
    }

    setNewAccessRoleLabel("");
    setNewAccessRoleCategory("General");
    setNewAccessRoleDescription("");
    await fetchUserAdministration();
  };

  const openFunctionalEditor = async (code:string) => {
    if (!isRoleAdministrator || savingAccessRole) return;
    setSavingAccessRole(true);
    setEditingFunctionalRole("");
    const [catalog,result]=await Promise.all([
      supabase.from("functional_permissions").select("code,label,module_code").order("code"),
      supabase.rpc("qualisphere_internal_permission_editor",{p_tenant_id:tenantId,p_role_code:code})
    ]);
    setSavingAccessRole(false);
    if(catalog.error || result.error){alert(catalog.error?.message || result.error?.message);return;}
    setFunctionalCatalog(catalog.data||[]);
    setInternalPermissions(result.data||[]);
    setEditingFunctionalRole(code);
  };
  const saveFunctionalEditor = async () => {
    if (!isRoleAdministrator || !editingFunctionalRole || savingAccessRole) return;
    setSavingAccessRole(true);
    const {error}=await supabase.rpc("qualisphere_internal_permission_editor",{p_tenant_id:tenantId,p_role_code:editingFunctionalRole,p_permissions:internalPermissions});
    setSavingAccessRole(false);
    if(error){alert(error.message);return;}
    setEditingFunctionalRole("");
    await fetchUserAdministration();
  };
  const toggleModuleAccessRole = async (role: SecurityRoleDefinition) => {
    if (!isRoleAdministrator) return;
    const { error } = await supabase.rpc("qualisphere_manage_internal_access_role", {
      p_tenant_id: tenantId,
      p_code: role.code,
      p_assignable: role.is_assignable === false,
    });
    if (error) return alert(error.message);
    await fetchUserAdministration();
  };

  const removeSecurityRole = async (assignmentId: string) => {
    if (!isRoleAdministrator) {
      alert("Only an Administrator or VP Quality may remove security roles.");
      return;
    }

    const confirmed = window.confirm("Remove this security role assignment?");
    if (!confirmed) return;

    const { error } = await supabase
      .from("user_security_roles")
      .delete()
      .eq("id", assignmentId);

    if (error) {
      alert(error.message);
      return;
    }

    await fetchUserAdministration();
  };

  const assignmentsForUser = (email: string) =>
    userRoleAssignments.filter(
      (assignment) => assignment.user_email.toLowerCase() === email.toLowerCase()
    );

  const roleLabel = (roleCode: string) =>
    securityRoles.find((role) => role.code === roleCode)?.label || roleCode;

  const editingRole = securityRoles.find(role => role.code === editingFunctionalRole);
  const visibleFunctionalCatalog = visibleRolePermissions(functionalCatalog, editingRole ? permissionEditorModule(editingRole.category || "", editingRole.code) : null, internalPermissions);
  const filteredEmployees = userDirectory.filter(u => (!employeeDepartment || u.department === employeeDepartment) && (!employeeStatus || u.account_status === employeeStatus) && [u.full_name,u.user_email,u.job_title,u.department,u.manager_email,...assignmentsForUser(u.user_email).map(a => roleLabel(a.role_code))].join(" ").toLowerCase().includes(employeeSearch.trim().toLowerCase()));
  useEffect(() => {setEmployeePage(p => Math.min(p, Math.max(0, Math.ceil(filteredEmployees.length / 25) - 1)));}, [filteredEmployees.length]);

  const inputStyle: React.CSSProperties = {
    padding: "8px",
    marginRight: "8px",
    marginBottom: "8px",
  };

  const selectStyle: React.CSSProperties = {
    padding: "8px",
    marginRight: "8px",
    marginBottom: "8px",
    minWidth: "180px",
  };

  if (loading) {
    return <main style={{ padding: "20px", fontFamily: "Arial, sans-serif" }}>Loading...</main>;
  }

  if (tenantError || !tenantId) {
    return <main style={{ padding: "20px", fontFamily: "Arial, sans-serif" }}>
      <h1>Select Company Account</h1>
      <p>{tenantError || "No active Company Account is available."}</p>
      <Link href="/workspace">Back to My Workspace</Link>
    </main>;
  }

  if (
    !isCompanyAdministrator &&
    !userRole?.includes("approver") &&
    !userRole?.includes("vp_quality") &&
    userRole !== "admin" &&
    userRole !== "administrator"
  ) {
    if (isQmsAdministrator) return <main style={{ padding: 20 }}>
      <h1>Admin Master Data</h1>
      <Link href="/workspace">Back to My Workspace</Link>
      <QmsRoleAssignments key={tenantId} tenantId={tenantId} />
      <MasterDataSection title="Training Configuration"><TrainingConfigurationManager tenantId={tenantId} /></MasterDataSection>
    </main>;

    return (
      <main style={{ padding: "20px", fontFamily: "Arial, sans-serif" }}>
        <h1>Access Denied</h1>
        <p>Only authorized Quality or System Administration roles can access Admin Master Data.</p>
        <p><strong>Logged-in Email:</strong> {userEmail || "none"}</p>
        <p><strong>Your Role:</strong> {userRole || "none"}</p>
        <a href="/dashboard">Back to Dashboard</a>
      </main>
    );
  }

  return (
    <main style={{ padding: "20px", fontFamily: "Arial, sans-serif" }}>
      <h1>Admin Master Data</h1>
      <p><strong>Logged-in Email:</strong> {userEmail}</p>
      <p><strong>Your Role:</strong> {userRole}</p>

      {tenantId ? <MasterDataSection title="Training Configuration"><TrainingConfigurationManager tenantId={tenantId} /></MasterDataSection> : null}
      {tenantId ? <MasterDataSection title="Training Matrix"><TrainingMatrixMasterData tenantId={tenantId} /></MasterDataSection> : null}
      {tenantId ? <MasterDataSection title="Controlled Document Impact Assessment Areas"><DocumentImpactAreaConfigurationManager tenantId={tenantId} /></MasterDataSection> : null}

      <MasterDataSection title="Company Settings and Governance">
        <div
          style={{
            display: "grid",
            gridTemplateColumns: "repeat(auto-fit, minmax(320px, 1fr))",
            gap: "16px",
            marginTop: "20px",
            marginBottom: "24px",
          }}
        >
          <div
            style={{
              border: "1px solid #d1d5db",
              borderRadius: "12px",
              padding: "20px",
              background: "#f8fafc",
            }}
          >
            <div
              style={{
                fontSize: "12px",
                fontWeight: 800,
                color: "#6b7280",
                letterSpacing: "0.08em",
                marginBottom: "8px",
              }}
            >
              ENTERPRISE GOVERNANCE
            </div>

            <h2 style={{ marginTop: 0 }}>Company Settings</h2>

            <p style={{ color: "#4b5563" }}>
              Configure notifications, overdue governance, SLA aging,
              dashboards, and enterprise workflow defaults.
            </p>

            <Link
              href="/admin/company-settings"
              style={{
                display: "inline-block",
                marginTop: "10px",
                background: "#2563eb",
                color: "white",
                padding: "10px 14px",
                borderRadius: "8px",
                textDecoration: "none",
                fontWeight: 700,
              }}
            >
              Open Company Settings
            </Link>
          </div>

          <div
            style={{
              border: "1px solid #d1d5db",
              borderRadius: "12px",
              padding: "20px",
              background: "#f8fafc",
            }}
          >
            <div
              style={{
                fontSize: "12px",
                fontWeight: 800,
                color: "#6b7280",
                letterSpacing: "0.08em",
                marginBottom: "8px",
              }}
            >
              MODULE RELEASE GOVERNANCE
            </div>

            <h2 style={{ marginTop: 0 }}>Module Release Management</h2>

            <p style={{ color: "#4b5563" }}>
              Review controlled QualiSphere module releases, release metadata,
              open-record migration impact, and closed legacy-record populations.
              NCMR is the first module onboarded to this enterprise release framework.
            </p>

            <Link
              href="/admin/module-releases"
              style={{
                display: "inline-block",
                marginTop: "10px",
                background: "#b45309",
                color: "white",
                padding: "10px 14px",
                borderRadius: "8px",
                textDecoration: "none",
                fontWeight: 700,
              }}
            >
              Open Module Release Management
            </Link>
          </div>

          <div
            style={{
              border: "1px solid #d1d5db",
              borderRadius: "12px",
              padding: "20px",
              background: "#f8fafc",
            }}
          >
            <div
              style={{
                fontSize: "12px",
                fontWeight: 800,
                color: "#6b7280",
                letterSpacing: "0.08em",
                marginBottom: "8px",
              }}
            >
              RISK & CAPA GOVERNANCE
            </div>

            <h2 style={{ marginTop: 0 }}>NCMR Risk & CAPA Governance</h2>

            <p style={{ color: "#4b5563" }}>
              Configure the version-controlled automatic NCMR risk matrix and CAPA
              governance rules. Activated versions are immutable and future changes
              require a new controlled version.
            </p>

            <Link
              href="/admin/ncmr-risk-governance"
              style={{
                display: "inline-block",
                marginTop: "10px",
                background: "#0f766e",
                color: "white",
                padding: "10px 14px",
                borderRadius: "8px",
                textDecoration: "none",
                fontWeight: 700,
              }}
            >
              Open Risk & CAPA Governance
            </Link>
          </div>

          <div
            style={{
              border: "1px solid #d1d5db",
              borderRadius: "12px",
              padding: "20px",
              background: "#f8fafc",
            }}
          >
            <div
              style={{
                fontSize: "12px",
                fontWeight: 800,
                color: "#6b7280",
                letterSpacing: "0.08em",
                marginBottom: "8px",
              }}
            >
              ACCESS GOVERNANCE
            </div>

            <h2 style={{ marginTop: 0 }}>User Administration</h2>

            <p style={{ color: "#4b5563" }}>
              Maintain user profiles, job titles, departments, account status, and module access.
            </p>

            <a
              href="#user-administration"
              onClick={() => {
                const section = document.getElementById("user-administration");
                if (section instanceof HTMLDetailsElement) section.open = true;
              }}
              style={{
                display: "inline-block",
                marginTop: "10px",
                background: "#7c3aed",
                color: "white",
                padding: "10px 14px",
                borderRadius: "8px",
                textDecoration: "none",
                fontWeight: 700,
              }}
            >
              Open User Administration
            </a>
          </div>

          <div
            style={{
              border: "1px solid #d1d5db",
              borderRadius: "12px",
              padding: "20px",
              background: "#f8fafc",
            }}
          >
            <div
              style={{
                fontSize: "12px",
                fontWeight: 800,
                color: "#6b7280",
                letterSpacing: "0.08em",
                marginBottom: "8px",
              }}
            >
              APPROVAL GOVERNANCE
            </div>

            <h2 style={{ marginTop: 0 }}>Approval Matrix Templates</h2>

            <p style={{ color: "#4b5563" }}>
              Create and maintain reusable approval matrix templates for
              Document Control, Change Control, CAPA, Audit, and Training workflows.
            </p>

            <Link
              href="/admin/approval-matrix"
              style={{
                display: "inline-block",
                marginTop: "10px",
                background: "#111827",
                color: "white",
                padding: "10px 14px",
                borderRadius: "8px",
                textDecoration: "none",
                fontWeight: 700,
              }}
            >
              Open Approval Matrix Templates
            </Link>
          </div>
        </div>

      </MasterDataSection>

      <MasterDataSection id="user-administration" title="User Administration">
        <div style={{padding:16,border:"1px solid #d1d5db",borderRadius:8,marginBottom:16}}>
          <h3>Company Administrators</h3>
          <p>Company authority is separate from QMS module roles and platform administration. Appoint another administrator before removing your own authority.</p>
          {administrationMessage ? <p role="status">{administrationMessage}</p> : null}
          <ul>{companyMembers.filter(m=>m.membership_role==="company_admin" && m.membership_status==="active").map(m=><li key={m.user_email}>
            {m.user_email} {isCompanyAdministrator ? <button disabled={savingAuthority} onClick={()=>changeCompanyAdministrator(m.user_email,false)}>Remove Administrator Authority</button> : null}
          </li>)}</ul>
          {isCompanyAdministrator ? <>
            <select aria-label="Employee to appoint" value={administratorCandidate} onChange={e=>setAdministratorCandidate(e.target.value)}>
              <option value="">Select active employee</option>
              {userDirectory.filter(u=>u.account_status==="active" && companyMembers.some(m=>m.user_email.toLowerCase()===u.user_email.toLowerCase() && m.membership_status==="active" && m.membership_role!=="company_admin")).map(u=><option key={u.user_email} value={u.user_email}>{u.full_name || u.user_email} — {u.user_email}</option>)}
            </select>
            <button disabled={!administratorCandidate || savingAuthority} onClick={()=>changeCompanyAdministrator(administratorCandidate,true)}>Appoint Company Administrator</button>
          </> : <p>Only a Company Administrator can delegate company authority or send invitations.</p>}
        </div>
        {(isCompanyAdministrator || isQmsAdministrator || isRoleAdministrator) && <QmsRoleAssignments key={tenantId} tenantId={tenantId}
          otherRoles={isRoleAdministrator ? securityRoles.filter(role => role.is_assignable !== false &&
            !coordinatorRoles.some(coordinator => coordinator.code === role.code))
            .map(role => ({ value: role.code, label: `${role.label} — ${role.category}${role.code === "administrator" ? " (legacy)" : ""}` })) : []}
          otherEmployees={userDirectory.map(user => user.user_email)}
          assignOtherRole={assignSecurityRole} onModuleAssignmentChanged={fetchUserAdministration} />}

        <p style={{ color: "#4b5563" }}>
          Job title and department describe the person. Module Access controls what the user may do in QualiSphere. CAPA Owner, CAPA Reviewer, and Task Owner remain record-specific workflow assignments and are not granted here.
        </p>

        {!isRoleAdministrator ? (
          <p style={{ padding: "12px", background: "#fef3c7", borderRadius: "8px" }}>
            Read only. Only an Administrator or VP Quality may change user or role assignments.
          </p>
        ) : (
          <>
            <UserExcelImport tenantId={tenantId} onImported={fetchUserAdministration} />
            <EmployeeProfileForm
              value={{fullName:newUserFullName,email:newUserEmail,jobTitle:newUserJobTitle,department:newUserDepartment,managerEmail:newUserManagerEmail,status:newUserStatus}}
              onChange={v=>{setNewUserFullName(v.fullName);setNewUserEmail(v.email);setNewUserJobTitle(v.jobTitle);setNewUserDepartment(v.department);setNewUserManagerEmail(v.managerEmail);setNewUserStatus(v.status);}}
              onSave={()=>void addUserToDirectory()}
              managers={userDirectory.filter(u=>companyMembers.some(m=>m.user_email.toLowerCase()===u.user_email.toLowerCase()&&m.membership_status==="active")&&u.account_status==="active").map(u=>({email:u.user_email,name:u.full_name||u.job_title}))}
            />

            <details style={{ marginTop: "18px", padding: "14px", border: "1px solid #e5e7eb", borderRadius: "8px", background: "#fafafa" }}>
              <summary style={{ cursor: "pointer", fontWeight: 700 }}>Manage Module Access Roles</summary>
              <p style={{ color: "#4b5563" }}>
                QualiSphere provides starter roles. Add customer-specific module access roles here without changing job titles or departments.
              </p>
              <div style={{ display: "flex", flexWrap: "wrap", gap: "8px", alignItems: "center" }}>
                <input value={newAccessRoleLabel} onChange={(e) => setNewAccessRoleLabel(e.target.value)} placeholder="Role name, e.g. Equipment Approver" style={inputStyle} />
                <input value={newAccessRoleCategory} onChange={(e) => setNewAccessRoleCategory(e.target.value)} placeholder="Module / category" style={inputStyle} />
                <input value={newAccessRoleDescription} onChange={(e) => setNewAccessRoleDescription(e.target.value)} placeholder="Description (optional)" style={{ ...inputStyle, minWidth: "280px" }} />
                <button onClick={addModuleAccessRole} disabled={savingAccessRole}>
                  {savingAccessRole ? "Adding..." : "Add Module Access Role"}
                </button>
              </div>
              <div style={{ marginTop: 12, display: "grid", gap: 8 }}>
                {Array.from(new Set(securityRoles.map(role => role.category || "General"))).sort().map(category => (
                  <details key={category} style={{ border: "1px solid #d1d5db", borderRadius: 8, background: "white", padding: 10 }}>
                    <summary style={{ cursor: "pointer", fontWeight: 600 }}>{category} ({securityRoles.filter(role => (role.category || "General") === category).length})</summary>
                    {securityRoles.filter(role => (role.category || "General") === category).map(role => (
                      <div key={role.code} style={{ marginTop: 8, padding: 10, border: "1px solid #e5e7eb", borderRadius: 6, background: role.is_assignable === false ? "#f3f4f6" : "white" }}>
                        <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", flexWrap: "wrap", gap: 8 }}>
                          <strong>{role.label}</strong>
                          <div style={{ display: "flex", gap: 8, flexWrap: "wrap" }}>
                            <button disabled={savingAccessRole} onClick={() => void openFunctionalEditor(role.code)}>Edit permissions</button>
                            <button disabled={savingAccessRole} onClick={() => toggleModuleAccessRole(role)}>{role.is_assignable === false ? "Activate" : "Deactivate"}</button>
                          </div>
                        </div>
                        {editingFunctionalRole === role.code && <fieldset style={{ marginTop: 12, padding: 12, border: "1px solid #d1d5db", borderRadius: 6 }}>
                          <legend>Functional permissions</legend>
                          <p style={{ color: "#4b5563", margin: "0 0 8px" }}>Select the functions this role is authorized to perform.</p>
                          {Array.from(new Set(visibleFunctionalCatalog.map(p => p.module_code))).sort().map(moduleCode => (
                            <details key={moduleCode} open style={{border:"1px solid #e5e7eb",borderRadius:6,padding:8,marginBottom:8}}>
                              <summary style={{cursor:"pointer",fontWeight:600,marginBottom:8}}>{moduleCode === "suppliers" ? "Receiving Inspection" : moduleCode === "ncmr" ? "NCMR" : moduleCode === "controlled_documents" ? "Controlled Documents" : moduleCode.replace(/_/g," ")}</summary>
                              {visibleFunctionalCatalog.filter(p => p.module_code === moduleCode).map(p => <label key={p.code} style={{ display: "block", marginBottom: 8 }}><input type="checkbox" disabled={savingAccessRole} checked={internalPermissions.includes(p.code)} onChange={e => setInternalPermissions(old => e.target.checked ? [...old, p.code] : old.filter(code => code !== p.code))}/> {p.label}</label>)}
                            </details>
                          ))}
                          {!visibleFunctionalCatalog.length && <p>No functional permissions available for this role’s module.</p>}
                          <div style={{ display: "flex", gap: 8 }}>
                            <button disabled={savingAccessRole} onClick={() => void saveFunctionalEditor()}>Save permissions</button>
                            <button disabled={savingAccessRole} onClick={() => setEditingFunctionalRole("")}>Cancel</button>
                          </div>
                        </fieldset>}
                      </div>
                    ))}
                  </details>
                ))}
              </div>
            </details>
          </>
        )}

        <div style={{ display: "flex", flexWrap: "wrap", gap: 8, marginTop: 20 }}>
          <input aria-label="Search employees" placeholder="Search name, email, job title or role" value={employeeSearch} onChange={e => {setEmployeeSearch(e.target.value);setEmployeePage(0);}} style={inputStyle}/>
          <select aria-label="Filter department" value={employeeDepartment} onChange={e => {setEmployeeDepartment(e.target.value);setEmployeePage(0);}} style={selectStyle}><option value="">All departments</option>{Array.from(new Set(userDirectory.map(u => u.department).filter(Boolean))).sort().map(d => <option key={d} value={d}>{d}</option>)}</select>
          <select aria-label="Filter status" value={employeeStatus} onChange={e => {setEmployeeStatus(e.target.value);setEmployeePage(0);}} style={selectStyle}><option value="">All statuses</option><option value="active">Active</option><option value="inactive">Inactive</option></select>
        </div>
        <div style={{ overflowX: "auto", marginTop: "20px" }}>
          <table style={{ width: "100%", borderCollapse: "collapse" }}>
            <thead>
              <tr>
                <th style={{ textAlign: "left", padding: "10px", borderBottom: "1px solid #d1d5db" }}>Employee</th>
                <th style={{ textAlign: "left", padding: "10px", borderBottom: "1px solid #d1d5db" }}>Department</th>
                <th style={{ textAlign: "left", padding: "10px", borderBottom: "1px solid #d1d5db" }}>Manager</th>
                <th style={{ textAlign: "left", padding: "10px", borderBottom: "1px solid #d1d5db" }}>Status</th>
                <th style={{ textAlign: "left", padding: "10px", borderBottom: "1px solid #d1d5db" }}>Company Authority / Module Access</th>
                <th style={{ textAlign: "left", padding: "10px", borderBottom: "1px solid #d1d5db" }}>Action</th>
              </tr>
            </thead>
            <tbody>
              {filteredEmployees.length === 0 && <tr><td colSpan={6} style={{ padding: 12 }}>No matching employees.</td></tr>}
              {filteredEmployees.slice(employeePage * 25, (employeePage + 1) * 25).map((user) => (
                <tr key={user.user_email}>
                  <td style={{ padding: "10px", borderBottom: "1px solid #e5e7eb" }}>
                    <strong>{user.full_name || user.user_email}</strong>
                    <div style={{ color: "#4b5563", fontSize: 13 }}>{user.user_email}</div>
                    <div style={{ color: "#4b5563", fontSize: 13 }}>{user.job_title || "Not specified"}</div>
                  </td>
                  <td style={{ padding: "10px", borderBottom: "1px solid #e5e7eb" }}>
                    {user.department || "Not specified"}
                  </td>
                  <td style={{ padding: "10px", borderBottom: "1px solid #e5e7eb" }}>{user.manager_email ? <span title={user.manager_email}>{userDirectory.find(m => m.user_email.toLowerCase() === user.manager_email.toLowerCase())?.full_name || user.manager_email}</span> : "Not assigned"}</td>
                  <td style={{ padding: "10px", borderBottom: "1px solid #e5e7eb" }}>
                    {user.account_status === "active"
                      ? "Active"
                      : user.account_status === "inactive"
                        ? "Inactive"
                        : user.account_status || "Not specified"}
                  </td>
                  <td style={{ padding: "10px", borderBottom: "1px solid #e5e7eb" }}>
                    <div style={{fontWeight:700,marginBottom:6}}>{companyMembers.some(m=>m.user_email.toLowerCase()===user.user_email.toLowerCase() && m.membership_role==="company_admin" && m.membership_status==="active") ? "Company Administrator" : "Company Member"}</div>
                    {assignmentsForUser(user.user_email).length === 0 ? (
                      <span style={{ color: "#6b7280" }}>No module access assigned</span>
                    ) : (
                      <details><summary style={{ cursor: "pointer", color: "#4b5563" }}>{assignmentsForUser(user.user_email).length} assigned roles</summary><div style={{ display: "flex", flexWrap: "wrap", gap: "8px", marginTop: 8 }}>
                        {assignmentsForUser(user.user_email).map((assignment) => (
                          <span
                            key={assignment.id}
                            style={{
                              display: "inline-flex",
                              alignItems: "center",
                              gap: "6px",
                              background: "#ede9fe",
                              color: "#5b21b6",
                              padding: "6px 8px",
                              borderRadius: "999px",
                              fontWeight: 700,
                            }}
                          >
                            {roleLabel(assignment.role_code)}
                            {isRoleAdministrator ? (
                              <button
                                disabled={coordinatorRoles.some(role => role.code === assignment.role_code)}
                                onClick={() => removeSecurityRole(assignment.id)}
                                style={{ border: "none", background: "transparent", cursor: "pointer", fontWeight: 900 }}
                                title="Remove role"
                              >
                                ×
                              </button>
                            ) : null}
                          </span>
                        ))}
                      </div></details>
                    )}
                  </td>
                  <td style={{ padding: "10px", borderBottom: "1px solid #e5e7eb", whiteSpace: "nowrap" }}>
                    <details><summary style={{ cursor: "pointer" }}>Actions</summary><div style={{ display: "grid", gap: 6, marginTop: 6 }}>
                    {isRoleAdministrator ? (
                      <button
                        onClick={() => {
                          setNewUserEmail(user.user_email);
                          setNewUserFullName(user.full_name);
                          setNewUserManagerEmail(user.manager_email);
                          setNewUserJobTitle(user.job_title);
                          setNewUserDepartment(user.department);
                          setNewUserStatus(user.account_status || "active");
                          document.getElementById("user-administration")?.scrollIntoView({ behavior: "smooth" });
                        }}
                      >
                        Edit
                      </button>
                    ) : (
                      <span style={{ color: "#6b7280" }}>—</span>
                    )}
                    {isCompanyAdministrator ? <button
                      style={{marginLeft:0}}
                      disabled={Boolean(sendingInvitation) || user.account_status!=="active" || !companyMembers.some(m=>m.user_email.toLowerCase()===user.user_email.toLowerCase() && m.membership_status==="active")}
                      onClick={()=>sendInvitation(user.user_email)}>
                      {sendingInvitation===user.user_email ? "Sending…" : "Send / Resend Invitation"}
                    </button> : null}
                    </div></details>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
          <div style={{ display: "flex", alignItems: "center", gap: 12, marginTop: 12 }}>
            <span>{filteredEmployees.length} matching employees · Page {employeePage + 1} of {Math.max(1, Math.ceil(filteredEmployees.length / 25))}</span>
            <button disabled={employeePage === 0} onClick={() => setEmployeePage(p => Math.max(0, p - 1))}>Previous</button>
            <button disabled={(employeePage + 1) * 25 >= filteredEmployees.length} onClick={() => setEmployeePage(p => p + 1)}>Next</button>
          </div>
        </div>

        <div style={{ marginTop: "20px", padding: "14px", background: "#f8fafc", borderRadius: "8px" }}>
          <h3 style={{ marginTop: 0 }}>Workflow Assignments</h3>
          <p><strong>CAPA Owner:</strong> Assigned on each CAPA record and transferable through controlled ownership reassignment.</p>
          <p><strong>CAPA Reviewer:</strong> Assigned per approval gate through the CAPA approval matrix or manual approver selection.</p>
          <p><strong>Task Owner:</strong> Assigned to individual implementation tasks.</p>
        </div>
</MasterDataSection>

      <MasterDataSection title="Product Part Master">
        <p style={{ color: "#4b5563" }}>
          Maintain the controlled Part Number and Part Description used to auto-populate product information across QualiSphere workflows.
        </p>

        <div style={{ display: "flex", gap: "8px", flexWrap: "wrap", alignItems: "center" }}>
          <input
            value={newPartCode}
            onChange={(e) => setNewPartCode(e.target.value)}
            placeholder="Part Number"
            style={inputStyle}
          />
          <input
            value={newPartDescription}
            onChange={(e) => setNewPartDescription(e.target.value)}
            placeholder="Part Description"
            style={{ ...inputStyle, minWidth: "320px" }}
          />
          <select
            value={newPartIsActive ? "active" : "inactive"}
            onChange={(e) => setNewPartIsActive(e.target.value === "active")}
            style={selectStyle}
          >
            <option value="active">Active</option>
            <option value="inactive">Inactive</option>
          </select>
          <button onClick={insertProductPart}>Add Product Part</button>
        </div>

        <div style={{ overflowX: "auto", marginTop: "16px" }}>
          <table style={{ width: "100%", borderCollapse: "collapse" }}>
            <thead>
              <tr>
                <th style={{ textAlign: "left", padding: "10px", borderBottom: "1px solid #d1d5db" }}>Part Number</th>
                <th style={{ textAlign: "left", padding: "10px", borderBottom: "1px solid #d1d5db" }}>Part Description</th>
                <th style={{ textAlign: "left", padding: "10px", borderBottom: "1px solid #d1d5db" }}>Status</th>
                <th style={{ textAlign: "left", padding: "10px", borderBottom: "1px solid #d1d5db" }}>Actions</th>
              </tr>
            </thead>
            <tbody>
              {partNumbers.length === 0 ? (
                <tr>
                  <td colSpan={4} style={{ padding: "12px", color: "#6b7280" }}>
                    No product parts have been configured.
                  </td>
                </tr>
              ) : (
                partNumbers.map((item) => (
                  <tr key={item.id}>
                    <td style={{ padding: "10px", borderBottom: "1px solid #e5e7eb" }}>
                      <input
                        value={item.code || ""}
                        onChange={(e) =>
                          setPartNumbers((current) =>
                            current.map((part) =>
                              part.id === item.id
                                ? { ...part, code: e.target.value, label: e.target.value }
                                : part
                            )
                          )
                        }
                        style={{ ...inputStyle, marginBottom: 0, width: "180px" }}
                      />
                    </td>
                    <td style={{ padding: "10px", borderBottom: "1px solid #e5e7eb" }}>
                      <input
                        value={item.part_description || ""}
                        onChange={(e) =>
                          setPartNumbers((current) =>
                            current.map((part) =>
                              part.id === item.id
                                ? { ...part, part_description: e.target.value }
                                : part
                            )
                          )
                        }
                        placeholder="Part Description"
                        style={{ ...inputStyle, marginBottom: 0, minWidth: "320px", width: "90%" }}
                      />
                    </td>
                    <td style={{ padding: "10px", borderBottom: "1px solid #e5e7eb" }}>
                      <select
                        value={item.is_active === false ? "inactive" : "active"}
                        onChange={(e) =>
                          setPartNumbers((current) =>
                            current.map((part) =>
                              part.id === item.id
                                ? { ...part, is_active: e.target.value === "active" }
                                : part
                            )
                          )
                        }
                        style={{ ...selectStyle, marginBottom: 0, minWidth: "120px" }}
                      >
                        <option value="active">Active</option>
                        <option value="inactive">Inactive</option>
                      </select>
                    </td>
                    <td style={{ padding: "10px", borderBottom: "1px solid #e5e7eb", whiteSpace: "nowrap" }}>
                      <button onClick={() => updateProductPart(item)} style={{ marginRight: "8px" }}>
                        Save
                      </button>
                      <button onClick={() => deleteSimple("md_product_part_numbers", item.id)}>
                        Delete
                      </button>
                    </td>
                  </tr>
                ))
              )}
            </tbody>
          </table>
        </div>
</MasterDataSection>

      <MasterDataSection title="Dispositions">
        <input value={newDispositionCode} onChange={(e) => setNewDispositionCode(e.target.value)} placeholder="Code" style={inputStyle} />
        <input value={newDispositionLabel} onChange={(e) => setNewDispositionLabel(e.target.value)} placeholder="Label" style={inputStyle} />
        <button onClick={() => insertSimple("md_dispositions", newDispositionCode, newDispositionLabel, () => { setNewDispositionCode(""); setNewDispositionLabel(""); })}>Add</button>
        <ul>{dispositions.map((item) => <li key={item.id}>{item.code} — {item.label} <button onClick={() => deleteSimple("md_dispositions", item.id)}>Delete</button></li>)}</ul>
</MasterDataSection>

      <MasterDataSection title="Detection Sources">
        <input value={newDetectionCode} onChange={(e) => setNewDetectionCode(e.target.value)} placeholder="Code" style={inputStyle} />
        <input value={newDetectionLabel} onChange={(e) => setNewDetectionLabel(e.target.value)} placeholder="Label" style={inputStyle} />
        <button onClick={() => insertSimple("md_detection_sources", newDetectionCode, newDetectionLabel, () => { setNewDetectionCode(""); setNewDetectionLabel(""); })}>Add</button>
        <ul>{detectionSources.map((item) => <li key={item.id}>{item.code} — {item.label} <button onClick={() => deleteSimple("md_detection_sources", item.id)}>Delete</button></li>)}</ul>
</MasterDataSection>

      <MasterDataSection title="Departments">
        <input value={newDepartmentCode} onChange={(e) => setNewDepartmentCode(e.target.value)} placeholder="Code" style={inputStyle} />
        <input value={newDepartmentLabel} onChange={(e) => setNewDepartmentLabel(e.target.value)} placeholder="Label" style={inputStyle} />
        <button onClick={() => insertSimple("md_departments", newDepartmentCode, newDepartmentLabel, () => { setNewDepartmentCode(""); setNewDepartmentLabel(""); })}>Add</button>
        <ul>{departments.map((item) => <li key={item.id}>{item.code} — {item.label} <button onClick={() => deleteSimple("md_departments", item.id)}>Delete</button></li>)}</ul>
</MasterDataSection>

      <MasterDataSection title="Material Statuses">
        <input value={newMaterialCode} onChange={(e) => setNewMaterialCode(e.target.value)} placeholder="Code" style={inputStyle} />
        <input value={newMaterialLabel} onChange={(e) => setNewMaterialLabel(e.target.value)} placeholder="Label" style={inputStyle} />
        <button onClick={() => insertSimple("md_material_statuses", newMaterialCode, newMaterialLabel, () => { setNewMaterialCode(""); setNewMaterialLabel(""); })}>Add</button>
        <ul>{materialStatuses.map((item) => <li key={item.id}>{item.code} — {item.label} <button onClick={() => deleteSimple("md_material_statuses", item.id)}>Delete</button></li>)}</ul>
</MasterDataSection>

      <MasterDataSection title="Defect Categories">
        <input value={newDefectCategoryCode} onChange={(e) => setNewDefectCategoryCode(e.target.value)} placeholder="Code" style={inputStyle} />
        <input value={newDefectCategoryLabel} onChange={(e) => setNewDefectCategoryLabel(e.target.value)} placeholder="Label" style={inputStyle} />
        <button onClick={() => insertSimple("md_defect_categories", newDefectCategoryCode, newDefectCategoryLabel, () => { setNewDefectCategoryCode(""); setNewDefectCategoryLabel(""); })}>Add</button>
        <ul>{defectCategories.map((item) => <li key={item.id}>{item.code} — {item.label} <button onClick={() => deleteSimple("md_defect_categories", item.id)}>Delete</button></li>)}</ul>
</MasterDataSection>

      <MasterDataSection title="Defect Subcategories">
        <select value={newDefectSubcategoryCategoryCode} onChange={(e) => setNewDefectSubcategoryCategoryCode(e.target.value)} style={inputStyle}>
          <option value="">Select category</option>
          {defectCategories.map((item) => <option key={item.id} value={item.code}>{item.label}</option>)}
        </select>
        <input value={newDefectSubcategoryCode} onChange={(e) => setNewDefectSubcategoryCode(e.target.value)} placeholder="Code" style={inputStyle} />
        <input value={newDefectSubcategoryLabel} onChange={(e) => setNewDefectSubcategoryLabel(e.target.value)} placeholder="Label" style={inputStyle} />
        <button onClick={insertDefectSubcategory}>Add</button>
        <ul>{defectSubcategories.map((item) => <li key={item.id}>{item.category_code} — {item.code} — {item.label} <button onClick={() => deleteDefectSubcategory(item.id)}>Delete</button></li>)}</ul>
</MasterDataSection>

      <MasterDataSection title="OOS/OOT Rooms / Areas">
        <input value={newRoomCode} onChange={(e) => setNewRoomCode(e.target.value)} placeholder="Room code, e.g. CR-001" style={inputStyle} />
        <input value={newRoomLabel} onChange={(e) => setNewRoomLabel(e.target.value)} placeholder="Room label" style={inputStyle} />
        <input value={newRoomType} onChange={(e) => setNewRoomType(e.target.value)} placeholder="Room type, e.g. ISO 8" style={inputStyle} />
        <button onClick={insertRoom}>Add Room</button>
        <ul>{rooms.map((item) => <li key={item.id}>{item.code} — {item.label} — {item.room_type || "N/A"} <button onClick={() => deleteRoom(item.id)}>Delete</button></li>)}</ul>
</MasterDataSection>

      <MasterDataSection title="OOS/OOT Equipment">
        <input value={newEquipmentId} onChange={(e) => setNewEquipmentId(e.target.value)} placeholder="Equipment ID" style={inputStyle} />
        <input value={newEquipmentName} onChange={(e) => setNewEquipmentName(e.target.value)} placeholder="Equipment name" style={inputStyle} />
        <input value={newEquipmentType} onChange={(e) => setNewEquipmentType(e.target.value)} placeholder="Equipment type" style={inputStyle} />
        <select value={newEquipmentRoomCode} onChange={(e) => setNewEquipmentRoomCode(e.target.value)} style={selectStyle}>
          <option value="">Select room</option>
          {rooms.map((item) => <option key={item.id} value={item.code}>{item.code} — {item.label}</option>)}
        </select>
        <button onClick={insertEquipment}>Add Equipment</button>
        <ul>{equipment.map((item) => <li key={item.id}>{item.equipment_id} — {item.equipment_name} — {item.equipment_type || "N/A"} — Room: {item.room_code || "N/A"} <button onClick={() => deleteEquipment(item.id)}>Delete</button></li>)}</ul>
</MasterDataSection>

      <MasterDataSection title="OOS/OOT Test Methods">
        <input value={newMethodCode} onChange={(e) => setNewMethodCode(e.target.value)} placeholder="Method code" style={inputStyle} />
        <input value={newMethodLabel} onChange={(e) => setNewMethodLabel(e.target.value)} placeholder="Method label" style={inputStyle} />
        <select value={newMethodSource} onChange={(e) => setNewMethodSource(e.target.value)} style={selectStyle}>
          {investigationSources.map((source) => <option key={source} value={source}>{source}</option>)}
        </select>
        <input value={newMethodUnit} onChange={(e) => setNewMethodUnit(e.target.value)} placeholder="Default unit, e.g. CFU/device" style={inputStyle} />
        <button onClick={insertTestMethod}>Add Test Method</button>
        <ul>{testMethods.map((item) => <li key={item.id}>{item.code} — {item.label} — Source: {item.investigation_source || "N/A"} — Unit: {item.default_unit || "N/A"} <button onClick={() => deleteTestMethod(item.id)}>Delete</button></li>)}</ul>
</MasterDataSection>

      <MasterDataSection title="OOS/OOT Limits">
        <select value={newLimitSource} onChange={(e) => setNewLimitSource(e.target.value)} style={selectStyle}>
          {investigationSources.map((source) => <option key={source} value={source}>{source}</option>)}
        </select>
        <select value={newLimitMethodCode} onChange={(e) => { const methodCode = e.target.value; setNewLimitMethodCode(methodCode); const selectedMethod = testMethods.find((method) => method.code === methodCode); if (selectedMethod?.default_unit) setNewLimitUnit(selectedMethod.default_unit); }} style={selectStyle}>
          <option value="">Select method</option>
          {testMethods.map((item) => <option key={item.id} value={item.code}>{item.code} — {item.label}</option>)}
        </select>
        <select value={newLimitRoomCode} onChange={(e) => setNewLimitRoomCode(e.target.value)} style={selectStyle}>
          <option value="">Room optional</option>
          {rooms.map((item) => <option key={item.id} value={item.code}>{item.code} — {item.label}</option>)}
        </select>
        <select value={newLimitEquipmentId} onChange={(e) => setNewLimitEquipmentId(e.target.value)} style={selectStyle}>
          <option value="">Equipment optional</option>
          {equipment.map((item) => <option key={item.id} value={item.equipment_id}>{item.equipment_id} — {item.equipment_name}</option>)}
        </select>
        <input value={newAlertLimit} onChange={(e) => setNewAlertLimit(e.target.value)} placeholder="Alert limit" style={inputStyle} />
        <input value={newActionLimit} onChange={(e) => setNewActionLimit(e.target.value)} placeholder="Action limit" style={inputStyle} />
        <input value={newSpecificationLimit} onChange={(e) => setNewSpecificationLimit(e.target.value)} placeholder="Specification limit" style={inputStyle} />
        <input value={newLimitUnit} onChange={(e) => setNewLimitUnit(e.target.value)} placeholder="Unit" style={inputStyle} />
        <button onClick={insertOosLimit}>Add Limit</button>
        <ul>{oosLimits.map((item) => <li key={item.id}>{item.investigation_source} — Method: {item.test_method_code} — Room: {item.room_code || "Any"} — Equipment: {item.equipment_id || "Any"} — Alert: {item.alert_limit || "N/A"} — Action: {item.action_limit || "N/A"} — Spec: {item.specification_limit || "N/A"} — Unit: {item.unit_of_measure || "N/A"} <button onClick={() => deleteOosLimit(item.id)}>Delete</button></li>)}</ul>
</MasterDataSection>

      <div style={{ marginTop: "20px" }}>
        <a href="/dashboard">Back to Dashboard</a>
      </div>
    </main>
  );
}
