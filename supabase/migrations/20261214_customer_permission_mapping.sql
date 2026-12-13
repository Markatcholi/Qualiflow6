begin;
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
-- Preserve existing provisioning grants in this stage; review separately.

commit;
