-- SUPERSEDED: do not execute. See supabase/migrations/20261217025328_ncmr_initiation_internal_pilot.sql for the deployed Internal-only guard and Receiving Inspection compatibility.
-- Staged for review; not automatically deployed.
begin;
-- Staged NCMR permission resolver. Not an active migration.
-- Resolves only the authenticated actor; no role-label authorization.
-- Activate alongside enforcement and reconciled existing assignments.
create or replace function public.qualisphere_ncmr_permissions(p_tenant_id uuid)
returns text[]
language sql stable security definer set search_path to ''
as $$
with actor as (
 select t.id,t.is_internal,lower(trim(u.email)) as email
 from public.tenants t
 join auth.users u on u.id=auth.uid()
 join public.tenant_memberships m on m.tenant_id=t.id
   and lower(trim(m.user_email))=lower(trim(u.email))
 where t.id=p_tenant_id and t.status='active'
   and m.membership_status='active'
   and lower(trim(u.email))=lower(trim(auth.jwt()->>'email'))
   and (t.is_internal or public.qualisphere_tenant_module_enabled(t.id,'ncmr'))
   and (not t.is_internal or exists (
     select 1 from public.user_roles r where lower(trim(r.user_email))=lower(trim(u.email))
       and r.account_status='active'))
), permissions as (
 select p.permission_code from actor a
 join public.user_security_roles s on lower(trim(s.user_email))=a.email
 join public.security_roles r on r.code=s.role_code and r.is_active and r.is_assignable
 join public.internal_role_functional_permissions p on p.role_code=r.code
 where a.is_internal
 union
 select p.permission_code from actor a
 join public.tenant_user_role_assignments s on s.tenant_id=a.id and s.is_active
   and lower(trim(s.user_email))=a.email
 join public.customer_roles r on r.id=s.role_id and r.tenant_id=a.id and r.is_active
 join public.customer_role_permissions p on p.role_id=r.id and p.tenant_id=a.id
 where not a.is_internal
)
select coalesce(array_agg(distinct p.permission_code order by p.permission_code),array[]::text[])
from permissions p join public.functional_permissions f on f.code=p.permission_code
where f.module_code='ncmr';
$$;
revoke all on function public.qualisphere_ncmr_permissions(uuid) from public,anon;
grant execute on function public.qualisphere_ncmr_permissions(uuid) to authenticated;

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

-- Initiation-only guard; existing records and reassignment remain unchanged.
create or replace function public.qualisphere_guard_ncmr_initiation()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
 if auth.uid() is null then raise exception 'Authenticated initiator required'; end if;
 if not ('ncmr.create'=any(public.qualisphere_ncmr_permissions(new.tenant_id))) then
   raise exception 'NCMR initiation permission is required';
 end if;
 if not public.qualisphere_ncmr_assignee_eligible(new.tenant_id,new.owner,'ncmr.own') then
   raise exception 'NCMR Owner must be an active employee with NCMR ownership permission in this company';
 end if;
 return new;
end;
$$;
revoke all on function public.qualisphere_guard_ncmr_initiation() from public,anon,authenticated;
-- Activate only after reviewing receiving-linked insert paths and assigning
-- the two functional permissions to existing authorized personnel.
create trigger trg_01_ncmr_initiation_permission before insert on public.ncmrs
for each row execute function public.qualisphere_guard_ncmr_initiation();

commit;
