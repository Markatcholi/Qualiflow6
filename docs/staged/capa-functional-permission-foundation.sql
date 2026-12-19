-- CAPA functional permission foundation. Apply once after the code is merged.
-- No authorization switches, RLS changes, workflow changes or task mutations in this migration.
begin;

insert into public.functional_permissions(code,module_code,label) values
 ('capa.view','capa','View CAPA records'),
 ('capa.create','capa','Initiate CAPA'),
 ('capa.own','capa','Manage assigned CAPA'),
 ('capa.coordinate','capa','Coordinate CAPA workflow'),
 ('capa.task.complete','capa','Complete assigned CAPA implementation tasks'),
 ('capa.approve','capa','Review and approve assigned CAPA')
on conflict (code) do nothing;

-- Existing workflow assignment identifiers become selectable role presets.
update public.security_roles
set category='CAPA', is_assignable=true
where code in ('capa_owner','capa_task_owner');
insert into public.security_roles(code,label,category,description,is_assignable,is_active,is_system_role)
values ('capa_initiator','CAPA Initiator','CAPA','Authorized to initiate CAPA records.',true,true,true)
on conflict (code) do nothing;

-- Retain the existing CAPA User preset as a compatibility bundle;
-- no implicit rights are assigned to CAPA Administrator or job titles.
create temporary table capa_preset_permissions(role_code text,permission_code text,primary key(role_code,permission_code)) on commit drop;
insert into capa_preset_permissions values
 ('capa_initiator','capa.view'),('capa_initiator','capa.create'),
 ('capa_owner','capa.view'),('capa_owner','capa.own'),
 ('capa_task_owner','capa.view'),('capa_task_owner','capa.task.complete'),
 ('capa_coordinator','capa.view'),('capa_coordinator','capa.coordinate'),
 ('capa_approver','capa.view'),('capa_approver','capa.approve'),
 ('capa_user','capa.view'),('capa_user','capa.create'),('capa_user','capa.own'),('capa_user','capa.task.complete');

insert into public.starter_role_functional_permissions(role_code,permission_code)
select role_code,permission_code from capa_preset_permissions
on conflict do nothing;
insert into public.internal_role_functional_permissions(role_code,permission_code)
select role_code,permission_code from capa_preset_permissions
on conflict do nothing;

-- Backfill standard presets in existing customer accounts without changing role names/status,
-- without overwriting existing grants, and without assigning roles to employees.
insert into public.customer_roles(tenant_id,role_name,description,is_active,category)
select t.id,s.label,s.description,true,'CAPA'
from public.tenants t
cross join public.security_roles s
where not t.is_internal and s.code in (select distinct role_code from capa_preset_permissions)
on conflict (tenant_id,role_name) do nothing;

insert into public.customer_role_permissions(tenant_id,role_id,permission_code)
select r.tenant_id,r.id,p.permission_code
from public.customer_roles r
join public.tenants t on t.id=r.tenant_id and not t.is_internal
join public.security_roles s on s.label=r.role_name
join capa_preset_permissions p on p.role_code=s.code
where r.category='CAPA'
and not exists (
 select 1 from public.customer_role_permissions existing
 join public.functional_permissions f on f.code=existing.permission_code
 where existing.role_id=r.id and existing.tenant_id=r.tenant_id and f.module_code='capa'
)
on conflict (role_id,permission_code) do nothing;

-- Same tenant/employee/grant resolution as the proven NCMR implementation.
-- Role labels are never used to authorize a user.
CREATE OR REPLACE FUNCTION public.qualisphere_capa_assignee_eligible(p_tenant_id uuid, p_email text, p_permission text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 with candidate as (
  select t.id,t.is_internal,lower(trim(u.email)) email
  from public.tenants t
  join public.tenant_memberships m on m.tenant_id=t.id and m.membership_status='active'
  join auth.users u on lower(trim(u.email))=lower(trim(m.user_email))
  where t.id=p_tenant_id and t.status='active'
    and lower(trim(u.email))=lower(trim(p_email))
    and public.qualisphere_tenant_module_enabled(t.id,'capa')
   and (t.is_internal or not exists(select 1 from public.tenant_user_profiles p where p.tenant_id=t.id and lower(trim(p.user_email))=lower(trim(u.email)) and p.account_status is distinct from 'active'))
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
 where f.module_code='capa' and p.permission_code=p_permission);
$function$
;

CREATE OR REPLACE FUNCTION public.qualisphere_capa_permissions(p_tenant_id uuid)
 RETURNS text[]
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
with actor as (
 select t.id,t.is_internal,lower(trim(u.email)) as email
 from public.tenants t
 join auth.users u on u.id=auth.uid()
 join public.tenant_memberships m on m.tenant_id=t.id
   and lower(trim(m.user_email))=lower(trim(u.email))
 where t.id=p_tenant_id and t.status='active'
   and m.membership_status='active'
   and lower(trim(u.email))=lower(trim(auth.jwt()->>'email'))
   and public.qualisphere_tenant_module_enabled(t.id,'capa')
   and (t.is_internal or not exists(select 1 from public.tenant_user_profiles p where p.tenant_id=t.id and lower(trim(p.user_email))=lower(trim(u.email)) and p.account_status is distinct from 'active'))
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
where f.module_code='capa';
$function$
;

-- Assignee checks are internal DB primitives. Do not expose an arbitrary email
-- permission lookup through PostgREST; later authenticated callers must be
-- tenant-scoped security-definer wrappers.
revoke all on function public.qualisphere_capa_assignee_eligible(uuid,text,text) from public, anon, authenticated;
revoke all on function public.qualisphere_capa_permissions(uuid) from public, anon;
grant execute on function public.qualisphere_capa_permissions(uuid) to authenticated;

commit;
