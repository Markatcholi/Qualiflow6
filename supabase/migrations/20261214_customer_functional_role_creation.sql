begin;
create or replace function public.qualisphere_create_customer_functional_role(p_tenant_id uuid,p_name text,p_description text,p_permissions text[])
returns uuid language plpgsql security invoker set search_path='' as $$
declare v_id uuid;
begin
 if auth.uid() is null or not public.qualisphere_is_company_admin(p_tenant_id) then raise exception 'Company administrator required'; end if;
 if nullif(trim(p_name),'') is null then raise exception 'Role name required'; end if;
 if exists(select 1 from unnest(coalesce(p_permissions,array[]::text[])) p(code)
 where not exists(select 1 from public.functional_permissions f where f.code=p.code and public.qualisphere_tenant_module_enabled(p_tenant_id,f.module_code))) then raise exception 'Invalid or disabled module permission'; end if;
 insert into public.customer_roles(tenant_id,role_name,description,is_active) values(p_tenant_id,trim(p_name),nullif(trim(p_description),''),true) returning id into v_id;
 insert into public.customer_role_permissions(tenant_id,role_id,permission_code)
 select distinct p_tenant_id,v_id,p.code from unnest(coalesce(p_permissions,array[]::text[])) p(code);
 return v_id;
end; $$;
revoke all on function public.qualisphere_create_customer_functional_role(uuid,text,text,text[]) from public,anon;
grant execute on function public.qualisphere_create_customer_functional_role(uuid,text,text,text[]) to authenticated;
commit;