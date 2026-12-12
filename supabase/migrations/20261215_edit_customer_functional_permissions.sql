begin;
create or replace function public.qualisphere_edit_customer_functional_permissions(p_tenant_id uuid,p_role_id uuid,p_permissions text[])
returns void language plpgsql security invoker set search_path='' as $$
begin
 if auth.uid() is null or not public.qualisphere_is_company_admin(p_tenant_id) then raise exception 'Company administrator required'; end if;
 perform 1 from public.customer_roles where id=p_role_id and tenant_id=p_tenant_id for update;
 if not found then raise exception 'Role not found'; end if;
 if exists(select 1 from unnest(coalesce(p_permissions,array[]::text[])) p(code)
 where not exists(select 1 from public.functional_permissions f where f.code=p.code and public.qualisphere_tenant_module_enabled(p_tenant_id,f.module_code))) then raise exception 'Invalid or disabled module permission'; end if;
 delete from public.customer_role_permissions r using public.functional_permissions f
 where r.tenant_id=p_tenant_id and r.role_id=p_role_id and r.permission_code=f.code
 and public.qualisphere_tenant_module_enabled(p_tenant_id,f.module_code)
 and not (r.permission_code=any(coalesce(p_permissions,array[]::text[])));
 insert into public.customer_role_permissions(tenant_id,role_id,permission_code)
 select distinct p_tenant_id,p_role_id,p.code from unnest(coalesce(p_permissions,array[]::text[])) p(code)
 on conflict(role_id,permission_code) do nothing;
end; $$;
revoke all on function public.qualisphere_edit_customer_functional_permissions(uuid,uuid,text[]) from public,anon;
grant execute on function public.qualisphere_edit_customer_functional_permissions(uuid,uuid,text[]) to authenticated;
commit;