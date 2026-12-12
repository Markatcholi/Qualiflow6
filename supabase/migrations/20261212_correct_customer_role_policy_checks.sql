-- Phase 1: correct correlated tenant and employee checks without changing role semantics.
begin;
alter policy customer_role_permissions_company_admin_insert on public.customer_role_permissions
with check (public.qualisphere_is_company_admin(tenant_id) and exists (
 select 1 from public.customer_roles cr where cr.id=customer_role_permissions.role_id
 and cr.tenant_id=customer_role_permissions.tenant_id));
alter policy customer_role_permissions_company_admin_update on public.customer_role_permissions
with check (public.qualisphere_is_company_admin(tenant_id) and exists (
 select 1 from public.customer_roles cr where cr.id=customer_role_permissions.role_id
 and cr.tenant_id=customer_role_permissions.tenant_id));
alter policy tenant_user_role_assignments_company_admin_insert on public.tenant_user_role_assignments
with check (public.qualisphere_is_company_admin(tenant_id) and exists (
 select 1 from public.customer_roles cr where cr.id=tenant_user_role_assignments.role_id
 and cr.tenant_id=tenant_user_role_assignments.tenant_id and cr.is_active)
 and exists (select 1 from public.tenant_user_profiles tup
 where tup.tenant_id=tenant_user_role_assignments.tenant_id
 and lower(trim(tup.user_email))=lower(trim(tenant_user_role_assignments.user_email))
 and tup.account_status='active'));
-- Permit revocation even when the employee or role has since been deactivated.
alter policy tenant_user_role_assignments_company_admin_update on public.tenant_user_role_assignments
with check (public.qualisphere_is_company_admin(tenant_id) and exists (
 select 1 from public.customer_roles cr where cr.id=tenant_user_role_assignments.role_id
 and cr.tenant_id=tenant_user_role_assignments.tenant_id
 and (not tenant_user_role_assignments.is_active or cr.is_active))
 and exists (select 1 from public.tenant_user_profiles tup
 where tup.tenant_id=tenant_user_role_assignments.tenant_id
 and lower(trim(tup.user_email))=lower(trim(tenant_user_role_assignments.user_email))
 and (not tenant_user_role_assignments.is_active or tup.account_status='active')));
commit;
