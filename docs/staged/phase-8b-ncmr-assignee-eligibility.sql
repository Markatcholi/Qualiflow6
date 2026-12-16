-- Staged only. Install before integrating assignment guards.
-- Private helper: never expose arbitrary employee permission lookups to clients.
create or replace function public.qualisphere_ncmr_assignee_eligible(
 p_tenant_id uuid, p_email text, p_permission text
) returns boolean
language sql stable security definer set search_path to ''
as $$
 with candidate as (
  select t.id,t.is_internal,lower(trim(u.email)) email
  from public.tenants t
  join public.tenant_memberships m on m.tenant_id=t.id and m.membership_status='active'
  join auth.users u on lower(trim(u.email))=lower(trim(m.user_email))
  where t.id=p_tenant_id and t.status='active'
    and lower(trim(u.email))=lower(trim(p_email))
    and (t.is_internal or public.qualisphere_tenant_module_enabled(t.id,'ncmr'))
    and (not t.is_internal or exists (
      select 1 from public.user_roles r where lower(trim(r.user_email))=lower(trim(u.email))
        and r.account_status='active'))
 ), permissions as (
  select p.permission_code from candidate c
  join public.user_security_roles a on lower(trim(a.user_email))=c.email
  join public.security_roles r on r.code=a.role_code and r.is_active and r.is_assignable
  join public.internal_role_functional_permissions p on p.role_code=r.code
  where c.is_internal
  union
  select p.permission_code from candidate c
  join public.tenant_user_role_assignments a on a.tenant_id=c.id and a.is_active
    and lower(trim(a.user_email))=c.email
  join public.customer_roles r on r.id=a.role_id and r.tenant_id=c.id and r.is_active
  join public.customer_role_permissions p on p.role_id=r.id and p.tenant_id=c.id
  where not c.is_internal
 )
 select exists(select 1 from permissions p join public.functional_permissions f on f.code=p.permission_code
 where f.module_code='ncmr' and p.permission_code=p_permission);
$$;
revoke all on function public.qualisphere_ncmr_assignee_eligible(uuid,text,text) from public,anon,authenticated;
-- Call only inside authorized assignment RPCs or guards after parent tenant validation.
-- Owner: ncmr.own; investigation collaboration: ncmr.task.technical.
-- MRB: ncmr.mrb.approve plus existing approval gates.
-- Rework: classification must reflect actual task purpose, not task type alone.
-- Owner direct execution remains governed by assigned ownership, not delegated-task eligibility.
