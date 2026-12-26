-- Equipment permission foundation only. Current Equipment workflow and authorization
-- stay unchanged until the final, separately reviewed activation.
begin;
insert into public.functional_permissions(code,module_code,label) values
 ('equipment.view','equipment','View equipment records'),
 ('equipment.create','equipment','Register equipment'),
 ('equipment.own','equipment','Manage assigned equipment'),
 ('equipment.configure','equipment','Configure equipment schedules and notifications'),
 ('equipment.calibrate','equipment','Complete assigned calibration activities'),
 ('equipment.maintain','equipment','Complete assigned preventive maintenance activities'),
 ('equipment.qualify','equipment','Complete equipment qualification'),
 ('equipment.submit','equipment','Submit equipment for release approval'),
 ('equipment.coordinate','equipment','Coordinate equipment workflow and lifecycle'),
 ('equipment.approve','equipment','Review, approve and release assigned equipment')
on conflict(code) do nothing;

insert into public.security_roles(code,label,category,description,is_assignable,is_active,is_system_role,permission_key) values
 ('equipment_viewer','Equipment Viewer','Equipment','Read equipment records and use status.',true,true,true,'equipment_viewer'),
 ('equipment_owner','Equipment Owner','Equipment','Register and manage assigned equipment, configure service schedules, complete qualification, calibration and maintenance, and submit for release.',true,true,true,'equipment_owner')
on conflict(code) do nothing;

-- Keep all existing assignments and role definitions. Equipment Coordinator gets
-- operational authority, not approval. Approval must be assigned separately.
-- The legacy Equipment User remains a view-only compatibility preset; existing
-- Equipment Administrator and owner assignments require review before activation.
create temporary table equipment_preset_permissions(role_code text,permission_code text,primary key(role_code,permission_code)) on commit drop;
insert into equipment_preset_permissions values
 ('equipment_viewer','equipment.view'),
 ('equipment_owner','equipment.view'),
 ('equipment_owner','equipment.create'),
 ('equipment_owner','equipment.own'),
 ('equipment_owner','equipment.configure'),
 ('equipment_owner','equipment.calibrate'),
 ('equipment_owner','equipment.maintain'),
 ('equipment_owner','equipment.qualify'),
 ('equipment_owner','equipment.submit'),
 ('equipment_coordinator','equipment.view'),
 ('equipment_coordinator','equipment.create'),
 ('equipment_coordinator','equipment.own'),
 ('equipment_coordinator','equipment.configure'),
 ('equipment_coordinator','equipment.calibrate'),
 ('equipment_coordinator','equipment.maintain'),
 ('equipment_coordinator','equipment.qualify'),
 ('equipment_coordinator','equipment.submit'),
 ('equipment_coordinator','equipment.coordinate'),
 ('equipment_approver','equipment.view'),
 ('equipment_approver','equipment.approve'),
 ('equipment_user','equipment.view');
insert into public.starter_role_functional_permissions(role_code,permission_code)
select role_code,permission_code from equipment_preset_permissions on conflict do nothing;
insert into public.internal_role_functional_permissions(role_code,permission_code)
select role_code,permission_code from equipment_preset_permissions on conflict do nothing;

insert into public.customer_roles(tenant_id,role_name,description,is_active,category)
select t.id,s.label,s.description,true,s.category from public.tenants t
cross join public.security_roles s
where not t.is_internal and s.code in (select distinct role_code from equipment_preset_permissions) and s.is_active
on conflict(tenant_id,role_name) do nothing;

-- Seed existing generic roles only; preserve any already-configured module grants.
insert into public.customer_role_permissions(tenant_id,role_id,permission_code)
select r.tenant_id,r.id,p.permission_code from public.customer_roles r
join public.tenants t on t.id=r.tenant_id and not t.is_internal
join public.security_roles s on s.label=r.role_name and s.category=r.category and s.is_active
join equipment_preset_permissions p on p.role_code=s.code
where r.is_active and r.category='Equipment' and not exists (
 select 1 from public.customer_role_permissions existing join public.functional_permissions f on f.code=existing.permission_code
 where existing.tenant_id=r.tenant_id and existing.role_id=r.id and f.module_code='equipment'
)
on conflict(role_id,permission_code) do nothing;

create table if not exists public.equipment_permission_activation (
 tenant_id uuid primary key references public.tenants(id) on delete cascade,
 activated_at timestamptz not null default now()
);
alter table public.equipment_permission_activation enable row level security;
revoke all on public.equipment_permission_activation from public,anon,authenticated;

create or replace function public.qualisphere_equipment_enforcement_enabled(p_tenant_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$ select exists(select 1 from public.equipment_permission_activation where tenant_id=p_tenant_id) $$;

CREATE OR REPLACE FUNCTION public.qualisphere_equipment_permissions(p_tenant_id uuid)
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
   and public.qualisphere_tenant_module_enabled(t.id,'equipment')
   and (t.is_internal or exists(select 1 from public.tenant_user_profiles p where p.tenant_id=t.id and lower(trim(p.user_email))=lower(trim(u.email)) and p.account_status='active'))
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
where f.module_code='equipment';
$function$;

CREATE OR REPLACE FUNCTION public.qualisphere_equipment_assignee_eligible(p_tenant_id uuid, p_email text, p_permission text)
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
    and public.qualisphere_tenant_module_enabled(t.id,'equipment')
   and (t.is_internal or exists(select 1 from public.tenant_user_profiles p where p.tenant_id=t.id and lower(trim(p.user_email))=lower(trim(u.email)) and p.account_status='active'))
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
 where f.module_code='equipment' and p.permission_code=p_permission)
 and exists(select 1 from permissions where permission_code='equipment.view');
$function$;

create or replace function public.qualisphere_equipment_access(p_tenant_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $$
begin
 if auth.uid() is null or p_tenant_id is null or not public.qualisphere_is_active_tenant_member(p_tenant_id)
 or not public.qualisphere_tenant_module_enabled(p_tenant_id,'equipment') then
  return jsonb_build_object('enforced',true,'permissions',array[]::text[]);
 end if;
 return jsonb_build_object('enforced',public.qualisphere_equipment_enforcement_enabled(p_tenant_id),
 'permissions',public.qualisphere_equipment_permissions(p_tenant_id));
end $$;
revoke all on function public.qualisphere_equipment_access(uuid) from public,anon;
grant execute on function public.qualisphere_equipment_access(uuid) to authenticated;
revoke all on function public.qualisphere_equipment_enforcement_enabled(uuid) from public,anon,authenticated;
revoke all on function public.qualisphere_equipment_permissions(uuid) from public,anon;
grant execute on function public.qualisphere_equipment_permissions(uuid) to authenticated;
revoke all on function public.qualisphere_equipment_assignee_eligible(uuid,text,text) from public,anon,authenticated;
-- Existing company provisioning dynamically clones these presets for new tenants.
-- No activation row is inserted and no Equipment table or workflow policy is changed.
commit;
