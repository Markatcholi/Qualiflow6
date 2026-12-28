-- Audit functional permission foundation. No activation, no workflow changes.
-- Existing role assignments remain intact; legacy Audit User is retained for compatibility.
begin;
insert into public.functional_permissions(code,module_code,label) values
 ('audit.view','audit_management','View audit records'),
 ('audit.create','audit_management','Initiate audits'),
 ('audit.coordinate','audit_management','Coordinate audit workflow'),
 ('audit.own','audit_management','Manage assigned audits'),
 ('audit.respond','audit_management','Respond to assigned audit findings'),
 ('audit.verify','audit_management','Verify assigned audit findings'),
 ('audit.submit','audit_management','Submit audits for closure approval'),
 ('audit.approve','audit_management','Review and approve assigned audit closure')
on conflict(code) do nothing;

insert into public.security_roles(code,label,category,description,is_assignable,is_active,is_system_role,permission_key) values
 ('audit_lead_auditor','Lead Auditor','Audit','Plan and conduct assigned audits, record findings, verify responses and submit for closure.',true,true,true,'audit_lead_auditor'),
 ('audit_finding_owner','Finding Owner','Audit','Respond to assigned audit findings and attach supporting evidence.',true,true,true,'audit_finding_owner'),
 ('audit_viewer','Audit Viewer','Audit','Read audit records.',true,true,true,'audit_viewer')
on conflict(code) do nothing;

-- Coordinator and approval permissions are independent. Responding, verification
-- and approval continue to require record or task assignment once enforcement is enabled.
create temporary table audit_preset_permissions(role_code text,permission_code text,primary key(role_code,permission_code)) on commit drop;
insert into audit_preset_permissions values
 ('audit_coordinator','audit.view'),
 ('audit_coordinator','audit.create'),
 ('audit_coordinator','audit.coordinate'),
 ('audit_coordinator','audit.own'),
 ('audit_coordinator','audit.respond'),
 ('audit_coordinator','audit.verify'),
 ('audit_coordinator','audit.submit'),
 ('audit_lead_auditor','audit.view'),
 ('audit_lead_auditor','audit.create'),
 ('audit_lead_auditor','audit.own'),
 ('audit_lead_auditor','audit.verify'),
 ('audit_lead_auditor','audit.submit'),
 ('audit_finding_owner','audit.view'),
 ('audit_finding_owner','audit.respond'),
 ('audit_approver','audit.view'),
 ('audit_approver','audit.approve'),
 ('audit_viewer','audit.view'),
 ('audit_user','audit.view');
insert into public.starter_role_functional_permissions(role_code,permission_code)
select role_code,permission_code from audit_preset_permissions on conflict do nothing;
insert into public.internal_role_functional_permissions(role_code,permission_code)
select role_code,permission_code from audit_preset_permissions on conflict do nothing;

insert into public.customer_roles(tenant_id,role_name,description,is_active,category)
select t.id,s.label,s.description,true,s.category from public.tenants t
cross join public.security_roles s
where not t.is_internal and s.code in (select distinct role_code from audit_preset_permissions) and s.is_active
on conflict(tenant_id,role_name) do nothing;

-- Seed existing generic roles only; preserve any already-configured module grants.
insert into public.customer_role_permissions(tenant_id,role_id,permission_code)
select r.tenant_id,r.id,p.permission_code from public.customer_roles r
join public.tenants t on t.id=r.tenant_id and not t.is_internal
join public.security_roles s on s.label=r.role_name and s.category=r.category and s.is_active
join audit_preset_permissions p on p.role_code=s.code
where r.is_active and r.category='Audit' and not exists (
 select 1 from public.customer_role_permissions existing join public.functional_permissions f on f.code=existing.permission_code
 where existing.tenant_id=r.tenant_id and existing.role_id=r.id and f.module_code='audit_management'
)
on conflict(role_id,permission_code) do nothing;

create table if not exists public.audit_permission_activation (
 tenant_id uuid primary key references public.tenants(id) on delete cascade,
 activated_at timestamptz not null default now()
);
alter table public.audit_permission_activation enable row level security;
revoke all on public.audit_permission_activation from public,anon,authenticated;

create or replace function public.qualisphere_audit_enforcement_enabled(p_tenant_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$ select exists(select 1 from public.audit_permission_activation where tenant_id=p_tenant_id) $$;

CREATE OR REPLACE FUNCTION public.qualisphere_audit_permissions(p_tenant_id uuid)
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
   and public.qualisphere_tenant_module_enabled(t.id,'audit_management')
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
where f.module_code='audit_management';
$function$;

CREATE OR REPLACE FUNCTION public.qualisphere_audit_assignee_eligible(p_tenant_id uuid, p_email text, p_permission text)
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
    and public.qualisphere_tenant_module_enabled(t.id,'audit_management')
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
 where f.module_code='audit_management' and p.permission_code=p_permission)
 and exists(select 1 from permissions where permission_code='audit.view');
$function$;

create or replace function public.qualisphere_audit_access(p_tenant_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $$
begin
 if auth.uid() is null or p_tenant_id is null or not public.qualisphere_is_active_tenant_member(p_tenant_id)
 or not public.qualisphere_tenant_module_enabled(p_tenant_id,'audit_management') then
  return jsonb_build_object('enforced',true,'permissions',array[]::text[]);
 end if;
 return jsonb_build_object('enforced',public.qualisphere_audit_enforcement_enabled(p_tenant_id),
 'permissions',public.qualisphere_audit_permissions(p_tenant_id));
end $$;
revoke all on function public.qualisphere_audit_access(uuid) from public,anon;
grant execute on function public.qualisphere_audit_access(uuid) to authenticated;
revoke all on function public.qualisphere_audit_enforcement_enabled(uuid) from public,anon,authenticated;
revoke all on function public.qualisphere_audit_permissions(uuid) from public,anon;
grant execute on function public.qualisphere_audit_permissions(uuid) to authenticated;
revoke all on function public.qualisphere_audit_assignee_eligible(uuid,text,text) from public,anon,authenticated;
-- Existing company provisioning dynamically clones these presets for new tenants.
-- No activation row is inserted and no Audit table or workflow policy is changed.
commit;
