begin;
-- Pilot catalog: inspection and direct approval remain a single capability.
create table public.functional_permissions (
 code text primary key, module_code text not null, label text not null
);
alter table public.functional_permissions enable row level security;
revoke all on public.functional_permissions from public, anon, authenticated;
grant select on public.functional_permissions to authenticated;
create policy functional_permissions_read on public.functional_permissions for select to authenticated using (true);
insert into public.functional_permissions values
 ('receiving.create','suppliers','Create receiving inspection request'),
 ('receiving.inspect','suppliers','Perform and approve receiving inspection');
create table public.starter_role_functional_permissions (
 role_code text not null references public.security_roles(code),
 permission_code text not null references public.functional_permissions(code),
 primary key(role_code,permission_code)
);
alter table public.starter_role_functional_permissions enable row level security;
revoke all on public.starter_role_functional_permissions from public, anon, authenticated;
grant select on public.starter_role_functional_permissions to authenticated;
create policy starter_permissions_read on public.starter_role_functional_permissions for select to authenticated using (true);
insert into public.starter_role_functional_permissions values
 ('supply_chain_specialist','receiving.create'),
 ('receiving_inspector','receiving.inspect'),
 ('supplier_coordinator','receiving.create'),
 ('supplier_coordinator','receiving.inspect');
-- One-time migration preserves existing customer access; names are not used by the new runtime resolver.
insert into public.customer_role_permissions(tenant_id,role_id,permission_code)
select cr.tenant_id,cr.id,p.permission_code
from public.customer_roles cr join public.security_roles sr on lower(trim(cr.role_name))=lower(trim(sr.label))
join public.starter_role_functional_permissions p on p.role_code=sr.code
where sr.is_active
on conflict(role_id,permission_code) do nothing;
-- Map only newly provisioned presets, never an existing customer role with a matching name.
create or replace function public.qualisphere_clone_starter_roles_to_tenant(p_target_tenant_id uuid)
returns void language plpgsql security definer set search_path='' as $$
begin
 if p_target_tenant_id is null or not exists(select 1 from public.tenants where id=p_target_tenant_id) then
 raise exception 'Valid Company Account ID is required.';
 end if;
 with inserted as (
 insert into public.customer_roles(tenant_id,role_name,description,is_active)
 select p_target_tenant_id,sr.label,sr.description,coalesce(sr.is_assignable,true)
 from public.security_roles sr where coalesce(sr.is_assignable,true)
 on conflict(tenant_id,role_name) do nothing returning id,tenant_id,role_name
 )
 insert into public.customer_role_permissions(tenant_id,role_id,permission_code)
 select i.tenant_id,i.id,p.permission_code from inserted i
 join public.security_roles sr on sr.label=i.role_name
 join public.starter_role_functional_permissions p on p.role_code=sr.code
 where sr.is_active
 on conflict(role_id,permission_code) do nothing;
end; $$;
revoke all on function public.qualisphere_clone_starter_roles_to_tenant(uuid) from public,anon,authenticated;
-- Runtime checks are scoped to the authenticated actor and resolved company.
create or replace function public.qualisphere_receiving_inspection_permissions()
returns jsonb language sql stable security definer set search_path='' as $$
 with company as (
 select t.id,t.is_internal,lower(trim(u.email)) email
 from public.tenants t join auth.users u on u.id=auth.uid() and lower(trim(u.email))=lower(trim(auth.jwt()->>'email'))
 join public.tenant_memberships m on m.tenant_id=t.id and lower(trim(m.user_email))=lower(trim(u.email)) and m.membership_status='active'
 where t.id=public.qualisphere_resolve_supplier_quality_tenant() and t.status='active'
 and (t.is_internal or public.qualisphere_tenant_module_enabled(t.id,'suppliers'))
 and (not t.is_internal or exists(select 1 from public.user_roles p where lower(trim(p.user_email))=lower(trim(u.email)) and p.account_status='active'))
 ), permissions as (
 select p.permission_code from company c
 join public.user_security_roles a on c.is_internal and lower(trim(a.user_email))=c.email
 join public.security_roles sr on sr.code=a.role_code and sr.is_active
 join public.starter_role_functional_permissions p on p.role_code=sr.code
 union
 select p.permission_code from company c
 join public.tenant_user_role_assignments a on not c.is_internal and a.tenant_id=c.id and a.is_active and lower(trim(a.user_email))=c.email
 join public.customer_roles cr on cr.id=a.role_id and cr.tenant_id=c.id and cr.is_active
 join public.customer_role_permissions p on p.role_id=cr.id and p.tenant_id=c.id
 join public.functional_permissions f on f.code=p.permission_code and f.module_code='suppliers'
 )
 select jsonb_build_object('create',exists(select 1 from permissions where permission_code='receiving.create'),
 'inspect',exists(select 1 from permissions where permission_code='receiving.inspect'));
$$;
revoke all on function public.qualisphere_receiving_inspection_permissions() from public,anon;
grant execute on function public.qualisphere_receiving_inspection_permissions() to authenticated;
commit;
