-- Training functional permission foundation. No enforcement is enabled in this stage.
-- Personal completion and manager visibility remain based on assignment and reporting relationship.
insert into public.functional_permissions(code,module_code,label) values
 ('training.view','training','View company training records'),
 ('training.assign','training','Create and assign training'),
 ('training.record','training','Record or waive training and manage certification evidence'),
 ('training.configure','training','Manage training configuration and matrix')
on conflict(code) do nothing;

insert into public.security_roles(code,label,category,description,is_assignable,is_active,is_system_role,permission_key)
values ('training_viewer','Training Viewer','Training','Read-only access to company training records.',true,true,true,'training_viewer')
on conflict(code) do nothing;

-- Preserve established training and document-control coordinator capabilities as presets.
-- Keep the legacy training administrator mapping until final compatibility review.
insert into public.starter_role_functional_permissions(role_code,permission_code)
select r.code,f.code from public.security_roles r cross join public.functional_permissions f
where f.module_code='training' and (
 r.code in ('training_coordinator','training_administrator','document_control_coordinator')
 or (r.code='training_viewer' and f.code='training.view'))
on conflict(role_code,permission_code) do nothing;

insert into public.internal_role_functional_permissions(role_code,permission_code)
select role_code,permission_code from public.starter_role_functional_permissions
where permission_code in ('training.view','training.assign','training.record','training.configure')
on conflict(role_code,permission_code) do nothing;

-- Provision the new viewer preset for existing customer companies, without assigning it.
insert into public.customer_roles(tenant_id,role_name,description,is_active,category)
select t.id,s.label,s.description,true,s.category from public.tenants t
cross join public.security_roles s where not t.is_internal and s.code='training_viewer'
on conflict(tenant_id,role_name) do nothing;

-- Add only new training permissions to previously provisioned matching presets.
-- No existing permissions, definitions or employee assignments are deleted or changed.
insert into public.customer_role_permissions(tenant_id,role_id,permission_code)
select r.tenant_id,r.id,p.permission_code from public.customer_roles r
join public.tenants t on t.id=r.tenant_id and not t.is_internal
join public.security_roles s on s.label=r.role_name and s.category=r.category
join public.starter_role_functional_permissions p on p.role_code=s.code
where p.permission_code in ('training.view','training.assign','training.record','training.configure')
and r.is_active and s.is_active
on conflict(role_id,permission_code) do nothing;

create table if not exists public.training_permission_activation (
 tenant_id uuid primary key references public.tenants(id) on delete cascade,
 activated_at timestamptz not null default now()
);
alter table public.training_permission_activation enable row level security;
revoke all on public.training_permission_activation from public,anon,authenticated;

create or replace function public.qualisphere_training_enforcement_enabled(p_tenant_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$ select exists(select 1 from public.training_permission_activation where tenant_id=p_tenant_id) $$;

create or replace function public.qualisphere_training_permissions(p_tenant_id uuid)
returns text[] language sql stable security definer set search_path=''
as $$
with actor as (
 select t.id,t.is_internal,lower(trim(u.email)) as email
 from public.tenants t
 join auth.users u on u.id=auth.uid()
 join public.tenant_memberships m on m.tenant_id=t.id and lower(trim(m.user_email))=lower(trim(u.email))
 where t.id=p_tenant_id and t.status='active' and m.membership_status='active'
 and lower(trim(u.email))=lower(trim(auth.jwt()->>'email'))
 and (public.qualisphere_tenant_module_enabled(t.id,'training') or public.qualisphere_tenant_module_enabled(t.id,'training_management'))
 and (t.is_internal or not exists(select 1 from public.tenant_user_profiles p where p.tenant_id=t.id and lower(trim(p.user_email))=lower(trim(u.email)) and p.account_status is distinct from 'active'))
 and (not t.is_internal or exists(select 1 from public.user_roles r where lower(trim(r.user_email))=lower(trim(u.email)) and r.account_status='active'))
), permissions as (
 select p.permission_code from actor a
 join public.user_security_roles s on lower(trim(s.user_email))=a.email
 join public.security_roles r on r.code=s.role_code and r.is_active and r.is_assignable
 join public.internal_role_functional_permissions p on p.role_code=r.code where a.is_internal
 union
 select p.permission_code from actor a
 join public.tenant_user_role_assignments s on s.tenant_id=a.id and s.is_active and lower(trim(s.user_email))=a.email
 join public.customer_roles r on r.id=s.role_id and r.tenant_id=a.id and r.is_active
 join public.customer_role_permissions p on p.role_id=r.id and p.tenant_id=a.id where not a.is_internal
)
select coalesce(array_agg(distinct p.permission_code order by p.permission_code),array[]::text[])
from permissions p join public.functional_permissions f on f.code=p.permission_code where f.module_code='training'
$$;

create or replace function public.qualisphere_training_access(p_tenant_id uuid default null)
returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare v_tenant uuid:=coalesce(p_tenant_id,public.qualisphere_resolve_training_tenant());
begin
 if auth.uid() is null or v_tenant is null or not public.qualisphere_is_active_tenant_member(v_tenant)
 or not (public.qualisphere_tenant_module_enabled(v_tenant,'training') or public.qualisphere_tenant_module_enabled(v_tenant,'training_management')) then
 return jsonb_build_object('enforced',true,'permissions',array[]::text[]);
 end if;
 return jsonb_build_object('enforced',public.qualisphere_training_enforcement_enabled(v_tenant),'permissions',public.qualisphere_training_permissions(v_tenant));
end $$;
revoke all on function public.qualisphere_training_access(uuid) from public,anon;
grant execute on function public.qualisphere_training_access(uuid) to authenticated;
revoke all on function public.qualisphere_training_enforcement_enabled(uuid) from public,anon,authenticated;
revoke all on function public.qualisphere_training_permissions(uuid) from public,anon,authenticated;
-- Existing starter role cloning automatically includes the new presets for future companies.
-- Activation is intentionally deferred to the final implementation stage.
