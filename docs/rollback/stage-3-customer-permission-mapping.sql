-- Execute only before permission editing or runtime authorization transition.
begin;
create or replace function public.qualisphere_clone_starter_roles_to_tenant(p_target_tenant_id uuid)
returns void language plpgsql security definer set search_path=public as $$
begin
 if p_target_tenant_id is null then raise exception 'Target Company Account ID is required.'; end if;
 if not exists(select 1 from public.tenants t where t.id=p_target_tenant_id) then raise exception 'Company Account % does not exist.',p_target_tenant_id; end if;
 insert into public.customer_roles(tenant_id,role_name,description,is_active)
 select p_target_tenant_id,sr.label,sr.description,coalesce(sr.is_assignable,true)
 from public.security_roles sr where coalesce(sr.is_assignable,true)=true
 on conflict(tenant_id,role_name) do nothing;
end; $$;
-- Preflight confirmed no customer mappings before Stage 3.
delete from public.customer_role_permissions p using public.customer_roles r, public.security_roles s, public.starter_role_functional_permissions m
where p.role_id=r.id and p.tenant_id=r.tenant_id and lower(trim(r.role_name))=lower(trim(s.label)) and m.role_code=s.code and m.permission_code=p.permission_code;
commit;
