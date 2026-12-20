"use client";

import { useEffect, useMemo, useState } from "react";
import { supabase } from "../../../lib/supabaseClient";
import { permissionEditorModule, visibleRolePermissions } from "../../../lib/permissionEditorScope";

import QmsRoleAssignments, { coordinatorRoles } from "../../../components/QmsRoleAssignments";
import EmployeeProfileForm from "../../../components/EmployeeProfileForm";
import UserExcelImport from "../../../components/UserExcelImport";

type CustomerUser = {
  full_name?: string | null;
  manager_email?: string | null;
  id: string;
  tenant_id: string;
  user_email: string;
  job_title: string | null;
  department: string | null;
  account_status: string;
};

type CustomerRole = {
  id: string;
  tenant_id: string;
  role_name: string;
  category: string;
  description: string | null;
  is_active: boolean;
};

type CustomerRoleAssignment = {
  id: string;
  tenant_id: string;
  user_email: string;
  role_id: string;
  is_active: boolean;
  customer_roles?: CustomerRole | CustomerRole[] | null;
};

type CompanyAccess = { user_email: string; membership_role: string; membership_status: string };

type Props = {
  tenantId: string;
  administratorEmail: string;
};

export default function CompanyUserAdministration({ tenantId, administratorEmail }: Props) {
  const [companyAccess,setCompanyAccess] = useState<CompanyAccess[]>([]);
  const [administratorCandidate,setAdministratorCandidate] = useState("");
  const [savingAuthority,setSavingAuthority] = useState(false);
  const [managers,setManagers] = useState<{email:string;name?:string|null}[]>([]);
  const [users, setUsers] = useState<CustomerUser[]>([]);
  const [roles, setRoles] = useState<CustomerRole[]>([]);
  const [assignments, setAssignments] = useState<CustomerRoleAssignment[]>([]);
  const [message, setMessage] = useState("");

  const [newUserFullName, setNewUserFullName] = useState("");
  const [newUserManagerEmail, setNewUserManagerEmail] = useState("");
  const [newUserEmail, setNewUserEmail] = useState("");
  const [newUserJobTitle, setNewUserJobTitle] = useState("");
  const [newUserDepartment, setNewUserDepartment] = useState("");
  const [newUserStatus, setNewUserStatus] = useState("active");
  const [permissions, setPermissions] = useState<{code:string;label:string;module_code:string}[]>([]);
  const [editingRoleId, setEditingRoleId] = useState("");
  const [editingPermissions, setEditingPermissions] = useState<string[]>([]);
  const [showAllPermissionModules, setShowAllPermissionModules] = useState(false);
  const editingRoleModule = permissionEditorModule(roles.find(role => role.id === editingRoleId)?.category || "");
  const visibleEditingPermissions = visibleRolePermissions(permissions, editingRoleModule, editingPermissions, showAllPermissionModules);
  const [selectedPermissions, setSelectedPermissions] = useState<string[]>([]);
  const [permissionReady,setPermissionReady]=useState(false);
  const [newRoleCategory,setNewRoleCategory]=useState("General");
  const [employeeSearch,setEmployeeSearch]=useState("");
  const [employeeDepartment,setEmployeeDepartment]=useState("");
  const [employeeStatus,setEmployeeStatus]=useState("");
  const [employeePage,setEmployeePage]=useState(0);
  const [newRoleName, setNewRoleName] = useState("");
  const [newRoleDescription, setNewRoleDescription] = useState("");
  const [sendingInvitation, setSendingInvitation] = useState("");
  const [invitationResults, setInvitationResults] = useState<Record<string,string>>({});
  const [savingUser, setSavingUser] = useState(false);
  const [savingRole, setSavingRole] = useState(false);

  const actionButtonStyle: React.CSSProperties = { padding: "6px 10px", minHeight: 34, whiteSpace: "nowrap", cursor: "pointer" };
  const inputStyle: React.CSSProperties = { padding: 8, marginRight: 8, marginBottom: 8 };
  const selectStyle: React.CSSProperties = { padding: 8, marginRight: 8, marginBottom: 8, minWidth: 190 };

  const load = async () => {
    const [usersRes, rolesRes, assignmentsRes, employeesRes, membersRes] = await Promise.all([
      supabase.from("tenant_user_profiles").select("*").eq("tenant_id", tenantId).order("user_email"),
      supabase.from("customer_roles").select("id,tenant_id,role_name,description,is_active,category").eq("tenant_id", tenantId).order("role_name"),
      supabase
        .from("tenant_user_role_assignments")
        .select("id,tenant_id,user_email,role_id,is_active,customer_roles(id,tenant_id,role_name,description,is_active,category)")
        .eq("tenant_id", tenantId)
        .eq("is_active", true)
        .order("user_email"),
      supabase.from("employee_profiles").select("user_email,full_name,manager_email").eq("tenant_id",tenantId),
      supabase.from("tenant_memberships").select("user_email,membership_role,membership_status").eq("tenant_id",tenantId).eq("membership_status","active"),
    ]);

    const firstError = [usersRes, rolesRes, assignmentsRes, employeesRes, membersRes].find((response) => response.error)?.error;
    if (firstError) {
      setMessage(firstError.message);
      return;
    }

    const profiles = new Map((employeesRes.data || []).map(p=>[p.user_email.toLowerCase(),p]));
    setUsers(((usersRes.data as CustomerUser[]) || []).map(u=>({...u,...profiles.get(u.user_email.toLowerCase())})));
    setCompanyAccess((membersRes.data as CompanyAccess[]) || []);
    setManagers((membersRes.data || []).map(m=>({email:m.user_email,name:profiles.get(m.user_email.toLowerCase())?.full_name})));
    setRoles((rolesRes.data as CustomerRole[]) || []);
    setAssignments((assignmentsRes.data as CustomerRoleAssignment[]) || []);
  };

  useEffect(() => {
    if (tenantId) {
      load();
      setPermissionReady(false);
      setEditingRoleId("");
      setSelectedPermissions([]);
      setPermissions([]);
      let cancelled=false;
      void Promise.all([supabase.from("functional_permissions").select("code,label,module_code"),supabase.from("tenant_module_access").select("module_code").eq("tenant_id",tenantId).eq("is_enabled",true)]).then(([catalog,modules])=>{
        if(cancelled)return;
        if(catalog.error || modules.error){setMessage(catalog.error?.message || modules.error?.message || "Unable to load permissions");return;}
        setPermissions((catalog.data || []).filter(p=>(modules.data || []).some(m=>m.module_code===p.module_code)));
        setPermissionReady(true);
      });
      return ()=>{cancelled=true;};
    }
  }, [tenantId]);

  const assignmentsByUser = useMemo(() => {
    const result = new Map<string, CustomerRoleAssignment[]>();
    for (const assignment of assignments) {
      const key = String(assignment.user_email || "").trim().toLowerCase();
      result.set(key, [...(result.get(key) || []), assignment]);
    }
    return result;
  }, [assignments]);

  const roleNameForAssignment = (assignment: CustomerRoleAssignment) => {
    const joinedRole = Array.isArray(assignment.customer_roles)
      ? assignment.customer_roles[0]
      : assignment.customer_roles;
    return joinedRole?.role_name || roles.find((role) => role.id === assignment.role_id)?.role_name || "Role";
  };

  const saveUser = async () => {
    const normalizedEmail = newUserEmail.trim().toLowerCase();
    if (!normalizedEmail || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(normalizedEmail)) {
      setMessage("Enter a valid user email address.");
      return;
    }

    setSavingUser(true);
    const { error } = await supabase.rpc("qualisphere_save_company_employee", {
      p_full_name: newUserFullName.trim() || null,
      p_manager_email: newUserManagerEmail.trim().toLowerCase() || null,
      p_tenant_id: tenantId,
      p_user_email: normalizedEmail,
      p_job_title: newUserJobTitle.trim() || null,
      p_department: newUserDepartment.trim() || null,
      p_account_status: newUserStatus,
    });
    setSavingUser(false);

    if (error) {
      setMessage(error.message);
      return;
    }

    setNewUserFullName("");
    setNewUserManagerEmail("");
    setNewUserEmail("");
    setNewUserJobTitle("");
    setNewUserDepartment("");
    setNewUserStatus("active");
    setMessage(
      newUserStatus === "active"
        ? "Company user profile and Company Account access updated successfully."
        : "Company user profile updated and Company Account access deactivated."
    );
    await load();
  };

  const changeCompanyAdministrator = async (email: string, isAdministrator: boolean) => {
    if (!email) return;
    if (!isAdministrator && !window.confirm(`Remove Company Administrator authority from ${email}? Their employee profile and QMS roles will remain.`)) return;
    setSavingAuthority(true);
    setMessage("");
    try {
      const {error} = await supabase.rpc("qualisphere_set_company_administrator", {
        p_tenant_id:tenantId,p_user_email:email,p_is_administrator:isAdministrator
      });
      if (error) throw error;
      if (!isAdministrator && email.toLowerCase() === administratorEmail.toLowerCase()) {
        window.location.href="/workspace";
        return;
      }
      setAdministratorCandidate("");
      setMessage(isAdministrator ? `${email} now has Company Administrator authority. Refresh their workspace to show the administration links.` : `${email} no longer has Company Administrator authority.`);
      await load();
    } catch (error) { setMessage(error instanceof Error ? error.message : (error as {message?:string})?.message || "Unable to change company administration."); }
    finally { setSavingAuthority(false); }
  };

  const sendInvitation = async (user: CustomerUser) => {
    setSendingInvitation(user.user_email);
    setMessage("");
    try {
      const {data,error} = await supabase.auth.getSession();
      if (error || !data.session?.access_token) throw new Error("Your session has expired. Please sign in again.");
      const response = await fetch("/api/company-administration/invite-employee", {
        method:"POST", headers:{"Content-Type":"application/json",Authorization:`Bearer ${data.session.access_token}`},
        body:JSON.stringify({tenantId,email:user.user_email})
      });
      const result = await response.json();
      if (!response.ok) throw new Error(result.error || "Unable to send employee invitation.");
      setMessage(result.message);
      setInvitationResults(previous=>({...previous,[user.user_email]:result.mode === "resent" ? "Account setup email resent" : "Invitation email sent"}));
    } catch (error) {
      setMessage(error instanceof Error ? error.message : "Unable to send employee invitation.");
    } finally { setSendingInvitation(""); }
  };

  const saveRole = async () => {
    if(!permissionReady || savingRole)return;
    const roleName = newRoleName.trim();
    if (!roleName) {
      setMessage("Role name is required.");
      return;
    }

    setSavingRole(true);
    const { error } = await supabase.rpc("qualisphere_create_customer_functional_role", {
      p_tenant_id: tenantId,
      p_name: roleName,
      p_description: newRoleDescription.trim() || null,
      p_permissions: selectedPermissions,
      p_category: newRoleCategory.trim() || "General",
    });
    setSavingRole(false);

    if (error) {
      setMessage(error.message);
      return;
    }

    setSelectedPermissions([]);
    setNewRoleName("");
    setNewRoleCategory("General");
    setNewRoleDescription("");
    setMessage("Company access role added successfully.");
    await load();
  };

  const editPermissions = async (role: CustomerRole) => {
    if(!permissionReady || savingRole)return;
    setSavingRole(true);
    setEditingRoleId("");
    setShowAllPermissionModules(false);
    const {data,error}=await supabase.from("customer_role_permissions").select("permission_code").eq("tenant_id",tenantId).eq("role_id",role.id);
    setSavingRole(false);
    if(error){setMessage(error.message);return;}
    setEditingPermissions((data||[]).map(p=>p.permission_code).filter(code=>permissions.some(p=>p.code===code)));
    setEditingRoleId(role.id);
  };
  const savePermissions = async () => {
    if(!permissionReady || !editingRoleId || savingRole)return;
    setSavingRole(true);
    const {error}=await supabase.rpc("qualisphere_edit_customer_functional_permissions",{p_tenant_id:tenantId,p_role_id:editingRoleId,p_permissions:editingPermissions});
    setSavingRole(false);
    if(error){setMessage(error.message);return;}
    setEditingRoleId("");setMessage("Role permissions updated.");await load();
  };
  const toggleRole = async (role: CustomerRole) => {
    const { error } = await supabase
      .from("customer_roles")
      .update({ is_active: !role.is_active })
      .eq("id", role.id)
      .eq("tenant_id", tenantId);

    if (error) {
      setMessage(error.message);
      return;
    }
    await load();
  };

  const assignRole = async (email: string, roleId: string) => {
    const { error } = await supabase.from("tenant_user_role_assignments").upsert(
      { tenant_id: tenantId, user_email: email, role_id: roleId, is_active: true,
        assigned_by: administratorEmail, assigned_at: new Date().toISOString() },
      { onConflict: "tenant_id,user_email,role_id" }
    );
    if (error) throw error;
    await load();
  };

  const removeAssignment = async (assignmentId: string) => {
    const { error } = await supabase
      .from("tenant_user_role_assignments")
      .delete()
      .eq("id", assignmentId)
      .eq("tenant_id", tenantId);

    if (error) {
      setMessage(error.message);
      return;
    }

    setMessage("Module access role removed successfully.");
    await load();
  };

  const filteredEmployees=users.filter(u=>(!employeeDepartment || u.department===employeeDepartment)&&(!employeeStatus || u.account_status===employeeStatus)&&[u.full_name,u.user_email,u.job_title,u.department,u.manager_email,...(assignmentsByUser.get(u.user_email.toLowerCase())||[]).map(roleNameForAssignment)].join(" ").toLowerCase().includes(employeeSearch.trim().toLowerCase()));
  useEffect(()=>{setEmployeePage(p=>Math.min(p,Math.max(0,Math.ceil(filteredEmployees.length/25)-1)));},[filteredEmployees.length]);
  return (
    <section id="user-administration" style={{ border: "1px solid #ccc", padding: 16, marginBottom: 20, borderRadius: 8 }}>
      <h2>User Administration</h2>
      <p style={{ color: "#4b5563" }}>
        Maintain users for this Company Account and assign customer-controlled QualiSphere access roles. Save an active employee, then send their invitation below. Saving a profile does not send email. Users and assignments from other Company Accounts are never displayed here.
      </p>

      {message ? (
        <div style={{ padding: 10, background: "#f8fafc", border: "1px solid #cbd5e1", borderRadius: 8, marginBottom: 14 }}>
          {message}
        </div>
      ) : null}


      <section style={{padding:16,border:"1px solid #cbd5e1",borderRadius:8,marginBottom:20}}>
        <h3 style={{marginTop:0}}>Company Administrators</h3>
        <p>Company Administrators manage this company's settings, employees, access and invitations. Assigning a QMS role named Administrator does not grant this authority.</p>
        <ul>{companyAccess.filter(m=>m.membership_role==="company_admin").map(m=><li key={m.user_email} style={{marginBottom:8}}>
          <strong>{m.user_email}</strong>{" "}
          <button type="button" disabled={savingAuthority} onClick={()=>void changeCompanyAdministrator(m.user_email,false)}>Remove Administrator Authority</button>
        </li>)}</ul>
        <label>Employee to appoint{" "}<select aria-label="Employee to appoint as Company Administrator" value={administratorCandidate} onChange={e=>setAdministratorCandidate(e.target.value)} style={selectStyle}>
          <option value="">Select active employee</option>
          {companyAccess.filter(m=>m.membership_role!=="company_admin" && users.some(u=>u.user_email.toLowerCase()===m.user_email.toLowerCase()&&u.account_status==="active")).map(m=><option key={m.user_email} value={m.user_email}>{m.user_email}</option>)}
        </select></label>
        <button type="button" disabled={savingAuthority||!administratorCandidate} onClick={()=>void changeCompanyAdministrator(administratorCandidate,true)}>{savingAuthority?"Saving...":"Appoint Company Administrator"}</button>
        <p style={{fontSize:13,color:"#4b5563"}}>To transfer responsibility, appoint the new administrator first, verify their access, then remove your own administrator authority. Removing the last active administrator here is blocked.</p>
      </section>

      <QmsRoleAssignments key={tenantId} tenantId={tenantId}
        otherRoles={roles.filter(role => role.is_active && !coordinatorRoles.some(coordinator =>
          coordinator.title.slice(0, -1).toLowerCase() === role.role_name.trim().toLowerCase()))
          .map(role => ({ value: role.id, label: role.role_name }))}
        otherEmployees={users.filter(user => user.account_status === "active").map(user => user.user_email)}
        assignOtherRole={assignRole} onModuleAssignmentChanged={load} />

      <UserExcelImport customerAccount tenantId={tenantId} onImported={load} />
      <EmployeeProfileForm
        value={{fullName:newUserFullName,email:newUserEmail,jobTitle:newUserJobTitle,department:newUserDepartment,managerEmail:newUserManagerEmail,status:newUserStatus}}
        onChange={v=>{setNewUserFullName(v.fullName);setNewUserEmail(v.email);setNewUserJobTitle(v.jobTitle);setNewUserDepartment(v.department);setNewUserManagerEmail(v.managerEmail);setNewUserStatus(v.status);}}
        onSave={()=>void saveUser()} saving={savingUser} managers={managers}
      />

      <details style={{ marginTop: 18, padding: 14, border: "1px solid #e5e7eb", borderRadius: 8, background: "#fafafa" }}>
        <summary style={{ cursor: "pointer", fontWeight: 700 }}>Manage Module Access Roles</summary>
        <p style={{ color: "#4b5563" }}>
          QualiSphere provides generic starter roles. Your company may add roles or deactivate starter roles without changing another Company Account.
        </p>
        <input value={newRoleName} onChange={(e) => setNewRoleName(e.target.value)} placeholder="Role name" style={inputStyle} />
        <input value={newRoleCategory} onChange={e=>setNewRoleCategory(e.target.value)} placeholder="Module / category" style={inputStyle}/>
        <input value={newRoleDescription} onChange={(e) => setNewRoleDescription(e.target.value)} placeholder="Description (optional)" style={{ ...inputStyle, minWidth: 320 }} />
        <fieldset style={{marginBottom:12}}><legend>Functional permissions</legend>
                          {Array.from(new Set(permissions.map(p => p.module_code))).sort().map(moduleCode => (
                            <details key={moduleCode} open style={{border:"1px solid #e5e7eb",borderRadius:6,padding:8,marginBottom:8}}>
                              <summary style={{cursor:"pointer",fontWeight:600,marginBottom:8}}>{moduleCode === "suppliers" ? "Receiving Inspection" : moduleCode === "ncmr" ? "NCMR" : moduleCode === "controlled_documents" ? "Controlled Documents" : moduleCode.replace(/_/g," ")}</summary>
                              {permissions.filter(p => p.module_code === moduleCode).map(p=><label key={p.code} style={{display:"block",marginBottom:6}}><input type="checkbox" checked={selectedPermissions.includes(p.code)} onChange={e=>setSelectedPermissions(old=>e.target.checked?[...old,p.code]:old.filter(code=>code!==p.code))} /> {p.label}</label>)}
                            </details>
                          ))}
          {!permissions.length && <p>No functional permissions available for enabled modules.</p>}
        </fieldset>
        <button onClick={saveRole} disabled={savingRole || !permissionReady}>{savingRole ? "Adding..." : "Add Module Access Role"}</button>
        <div style={{display:"grid",gap:8,marginTop:14}}>
          {Array.from(new Set(roles.map(r=>r.category || "General"))).sort().map(category=><details key={category} style={{border:"1px solid #d1d5db",borderRadius:8,padding:10,background:"white"}}>
            <summary style={{cursor:"pointer",fontWeight:600}}>{category} ({roles.filter(r=>(r.category || "General")===category).length})</summary>
            {roles.filter(r=>(r.category || "General")===category).map(role=><div key={role.id} style={{marginTop:8,padding:10,border:"1px solid #e5e7eb",borderRadius:6,background:role.is_active?"white":"#f3f4f6"}}>
              <div style={{display:"flex",justifyContent:"space-between",flexWrap:"wrap",gap:8}}><div><strong>{role.role_name}</strong>{role.description && <div style={{color:"#6b7280"}}>{role.description}</div>}</div><div><button disabled={savingRole || !permissionReady || !permissions.length} onClick={()=>void editPermissions(role)}>Edit permissions</button>{" "}<button disabled={savingRole} onClick={()=>void toggleRole(role)}>{role.is_active?"Deactivate":"Activate"}</button></div></div>
              {editingRoleId===role.id && <fieldset style={{marginTop:12,padding:12,borderRadius:6}}><legend>Functional permissions</legend>
                {Array.from(new Set(visibleEditingPermissions.map(p => p.module_code))).sort().map(moduleCode => (
                  <details key={moduleCode} open style={{border:"1px solid #e5e7eb",borderRadius:6,padding:8,marginBottom:8}}>
                    <summary style={{cursor:"pointer",fontWeight:600,marginBottom:8}}>{moduleCode === "suppliers" ? "Receiving Inspection" : moduleCode === "ncmr" ? "NCMR" : moduleCode === "controlled_documents" ? "Controlled Documents" : moduleCode.replace(/_/g," ")}</summary>
                    {visibleEditingPermissions.filter(p => p.module_code === moduleCode).map(p=><label key={p.code} style={{display:"block",marginBottom:8}}><input type="checkbox" disabled={savingRole} checked={editingPermissions.includes(p.code)} onChange={e=>setEditingPermissions(old=>e.target.checked?[...old,p.code]:old.filter(code=>code!==p.code))}/> {p.label}</label>)}
                  </details>
                ))}
                {!visibleEditingPermissions.length && <p>No functional permissions available for this role’s module.</p>}
                {editingRoleModule && permissions.some(p => p.module_code !== editingRoleModule) && <p><button type="button" disabled={savingRole} onClick={()=>setShowAllPermissionModules(value=>!value)}>{showAllPermissionModules ? "Show role module only" : "Show all enabled modules"}</button></p>}
                <button disabled={savingRole} onClick={()=>void savePermissions()}>Save permissions</button>{" "}<button disabled={savingRole} onClick={()=>setEditingRoleId("")}>Cancel</button>
              </fieldset>}
            </div>)}
          </details>)}
        </div>
      </details>

      <div style={{display:"flex",flexWrap:"wrap",gap:8,marginTop:20}}>
        <input aria-label="Search employees" placeholder="Search name, email, job title or role" value={employeeSearch} onChange={e=>{setEmployeeSearch(e.target.value);setEmployeePage(0);}} style={inputStyle}/>
        <select aria-label="Filter department" value={employeeDepartment} onChange={e=>{setEmployeeDepartment(e.target.value);setEmployeePage(0);}} style={selectStyle}><option value="">All departments</option>{Array.from(new Set(users.map(u=>u.department||"").filter(Boolean))).sort().map(d=><option key={d}>{d}</option>)}</select>
        <select aria-label="Filter status" value={employeeStatus} onChange={e=>{setEmployeeStatus(e.target.value);setEmployeePage(0);}} style={selectStyle}><option value="">All statuses</option><option value="active">Active</option><option value="inactive">Inactive</option></select>
      </div>
      <div style={{ overflowX: "auto", marginTop: 20 }}>
        <table style={{ width: "100%", borderCollapse: "collapse" }}>
          <thead>
            <tr>
              <th style={{ textAlign: "left", padding: 10, borderBottom: "1px solid #d1d5db" }}>Employee</th>
              <th style={{ textAlign: "left", padding: 10, borderBottom: "1px solid #d1d5db" }}>Department</th>
              <th style={{ textAlign: "left", padding: 10, borderBottom: "1px solid #d1d5db" }}>Manager</th>
              <th style={{ textAlign: "left", padding: 10, borderBottom: "1px solid #d1d5db" }}>Status</th>
              <th style={{ textAlign: "left", padding: 10, borderBottom: "1px solid #d1d5db" }}>Company Authority / Module Access</th>
              <th style={{ textAlign: "left", padding: 10, borderBottom: "1px solid #d1d5db" }}>Action</th>
            </tr>
          </thead>
          <tbody>
            {filteredEmployees.length===0 && <tr><td colSpan={6}>No matching employees.</td></tr>}
            {filteredEmployees.slice(employeePage*25,(employeePage+1)*25).map((user) => {
              const userAssignments = assignmentsByUser.get(user.user_email.toLowerCase()) || [];
              return (
                <tr key={user.id}>
                  <td style={{ padding: 10, borderBottom: "1px solid #e5e7eb" }}><strong>{user.full_name || "Not specified"}</strong><div style={{fontSize:13,color:"#4b5563"}}>{user.user_email}</div><div style={{fontSize:13,color:"#4b5563"}}>{user.job_title || "Not specified"}</div></td>
                  <td style={{ padding: 10, borderBottom: "1px solid #e5e7eb" }}>{user.department || "Not specified"}</td>
                  <td style={{ padding: 10, borderBottom: "1px solid #e5e7eb" }}>{user.manager_email ? <span title={user.manager_email}>{managers.find(m=>m.email.toLowerCase()===user.manager_email?.toLowerCase())?.name || user.manager_email}</span> : "Not assigned"}</td>
                  <td style={{ padding: 10, borderBottom: "1px solid #e5e7eb" }}>{user.account_status === "active" ? "Active" : "Inactive"}</td>
                  <td style={{ padding: 10, borderBottom: "1px solid #e5e7eb" }}>
                    <div style={{fontWeight:700,marginBottom:6}}>{companyAccess.some(m=>m.user_email.toLowerCase()===user.user_email.toLowerCase()&&m.membership_role==="company_admin") ? "Company Administrator" : "Company Member"}</div>
                    {userAssignments.length === 0 ? (
                      <span style={{ color: "#6b7280" }}>No module access assigned</span>
                    ) : (
                      <details><summary style={{cursor:"pointer"}}>{userAssignments.length} assigned roles</summary><div style={{ display: "flex", flexWrap: "wrap", gap: 8,marginTop:8 }}>
                        {userAssignments.map((assignment) => (
                          <span key={assignment.id} style={{ display: "inline-flex", alignItems: "center", gap: 6, background: "#ede9fe", color: "#5b21b6", padding: "6px 8px", borderRadius: 999, fontWeight: 700 }}>
                            {roleNameForAssignment(assignment)}
                            <button disabled={coordinatorRoles.some(role => role.title.slice(0, -1).toLowerCase() === roleNameForAssignment(assignment).trim().toLowerCase())} onClick={() => removeAssignment(assignment.id)} style={{ border: "none", background: "transparent", cursor: "pointer", fontWeight: 900 }} title="Remove role">×</button>
                          </span>
                        ))}
                      </div></details>
                    )}
                  </td>
                  <td style={{ padding: 10, borderBottom: "1px solid #e5e7eb" }}>
                    <details><summary style={{cursor:"pointer"}}>Actions</summary><div style={{display:"grid",gap:6,marginTop:6}}> 
                    <button type="button" style={actionButtonStyle} onClick={() => {
                      setNewUserFullName(user.full_name || "");
                      setNewUserManagerEmail(user.manager_email || "");
                      setNewUserEmail(user.user_email);
                      setNewUserJobTitle(user.job_title || "");
                      setNewUserDepartment(user.department || "");
                      setNewUserStatus(user.account_status || "active");
                      document.getElementById("user-administration")?.scrollIntoView({ behavior: "smooth" });
                    }}>Edit</button>
                    {user.account_status === "active" && <button type="button" style={actionButtonStyle} disabled={!!sendingInvitation} onClick={()=>void sendInvitation(user)}>
                      {sendingInvitation===user.user_email ? "Sending..." : "Send / Resend Invitation"}
                    </button>}
                    </div></details>
                    {invitationResults[user.user_email] && <div role="status" style={{fontSize:12,marginTop:6}}>{invitationResults[user.user_email]}</div>}
                  </td>
                </tr>
              );
            })}
          </tbody>
        </table>
        <div style={{display:"flex",gap:12,alignItems:"center",marginTop:12}}><span>{filteredEmployees.length} matching employees · Page {employeePage+1} of {Math.max(1,Math.ceil(filteredEmployees.length/25))}</span><button disabled={employeePage===0} onClick={()=>setEmployeePage(p=>p-1)}>Previous</button><button disabled={(employeePage+1)*25>=filteredEmployees.length} onClick={()=>setEmployeePage(p=>p+1)}>Next</button></div>
      </div>
    </section>
  );
}