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
   and public.qualisphere_tenant_module_enabled(t.id,'ncmr')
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

-- Private assignee resolver for the pilot.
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
    and public.qualisphere_tenant_module_enabled(t.id,'ncmr')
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

-- Internal-only pilot. Existing customer paths and existing records remain unchanged.
create or replace function public.qualisphere_guard_ncmr_initiation()
returns trigger language plpgsql security definer set search_path to '' as $$
declare
 v_inspection_id uuid;
 v_actor_email text := lower(trim(coalesce(auth.jwt()->>'email','')));
begin
 if not exists (select 1 from public.tenants t where t.id=new.tenant_id and t.is_internal) then
   return new;
 end if;
 if auth.uid() is null then raise exception 'Authenticated initiator required'; end if;

 -- Preserve the established Receiving Inspection authorization and self-owner path.
 -- A text source label is not sufficient: verify the actual open inspection and
 -- supplier, same tenant, existing inspection permission, and authenticated owner.
 if new.linked_receiving_inspection_id is not null then
   if new.source_of_detection is distinct from 'Supplier / Receiving Inspection'
      or lower(trim(coalesce(new.owner,''))) <> v_actor_email
      or public.qualisphere_resolve_supplier_quality_tenant() is distinct from new.tenant_id
      or coalesce((public.qualisphere_receiving_inspection_permissions()->>'inspect')::boolean,false) is not true then
     raise exception 'Receiving Inspection permission or ownership validation failed';
   end if;
   select ri.id into v_inspection_id from public.receiving_inspections ri
   where ri.id=new.linked_receiving_inspection_id and ri.tenant_id=new.tenant_id
     and ri.supplier_id=new.supplier_id and not coalesce(ri.is_locked,false)
     and coalesce(ri.approval_status,'') not in ('approved','pending_approval')
     and ri.linked_ncmr_id is null
   for update;
   if v_inspection_id is null or exists (
     select 1 from public.ncmrs n where n.linked_receiving_inspection_id=v_inspection_id
       and n.tenant_id=new.tenant_id
   ) then
     raise exception 'An eligible unlinked Receiving Inspection is required';
   end if;
   return new;
 end if;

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

create trigger trg_01_ncmr_initiation_permission before insert on public.ncmrs
for each row execute function public.qualisphere_guard_ncmr_initiation();
