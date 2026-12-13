begin;
alter table public.customer_roles add column category text not null default 'General';
update public.customer_roles cr set category=coalesce(nullif(sr.category,''),'General') from public.security_roles sr where lower(trim(cr.role_name))=lower(trim(sr.label));
create or replace function public.qualisphere_clone_starter_roles_to_tenant(p_target_tenant_id uuid)
returns void language plpgsql security definer set search_path='' as $$
begin
 if p_target_tenant_id is null or not exists(select 1 from public.tenants where id=p_target_tenant_id) then
 raise exception 'Valid Company Account ID is required.';
 end if;
 with inserted as (
 insert into public.customer_roles(tenant_id,role_name,description,is_active,category)
 select p_target_tenant_id,sr.label,sr.description,coalesce(sr.is_assignable,true),coalesce(nullif(sr.category,''),'General')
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
create or replace function public.qualisphere_create_customer_functional_role(p_tenant_id uuid,p_name text,p_description text,p_permissions text[],p_category text default 'General')
returns uuid language plpgsql security invoker set search_path='' as $$
declare v_id uuid;
begin
 if auth.uid() is null or not public.qualisphere_is_company_admin(p_tenant_id) then raise exception 'Company administrator required'; end if;
 if nullif(trim(p_name),'') is null then raise exception 'Role name required'; end if;
 if exists(select 1 from unnest(coalesce(p_permissions,array[]::text[])) p(code)
 where not exists(select 1 from public.functional_permissions f where f.code=p.code and public.qualisphere_tenant_module_enabled(p_tenant_id,f.module_code))) then raise exception 'Invalid or disabled module permission'; end if;
 insert into public.customer_roles(tenant_id,role_name,description,is_active,category) values(p_tenant_id,trim(p_name),nullif(trim(p_description),''),true,coalesce(nullif(trim(p_category),''),'General')) returning id into v_id;
 insert into public.customer_role_permissions(tenant_id,role_id,permission_code)
 select distinct p_tenant_id,v_id,p.code from unnest(coalesce(p_permissions,array[]::text[])) p(code);
 return v_id;
end; $$;
revoke all on function public.qualisphere_create_customer_functional_role(uuid,text,text,text[],text) from public,anon;
grant execute on function public.qualisphere_create_customer_functional_role(uuid,text,text,text[],text) to authenticated;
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