begin;
create table public.internal_role_functional_permissions (
 role_code text not null references public.security_roles(code),
 permission_code text not null references public.functional_permissions(code),
 primary key(role_code,permission_code)
);
alter table public.internal_role_functional_permissions enable row level security;
revoke all on public.internal_role_functional_permissions from public,anon,authenticated;
insert into public.internal_role_functional_permissions select * from public.starter_role_functional_permissions;
create function public.qualisphere_internal_permission_editor(p_tenant_id uuid,p_role_code text,p_permissions text[] default null)
returns text[] language plpgsql security definer set search_path='' as $$
declare v_email text:=lower(trim(auth.jwt()->>'email')); v_result text[];
begin
 if auth.uid() is null or not exists (
 select 1 from auth.users u join public.user_roles r on lower(r.user_email)=v_email
 join public.tenant_memberships m on lower(m.user_email)=v_email join public.tenants t on t.id=m.tenant_id
 where u.id=auth.uid() and lower(u.email)=v_email and t.id=p_tenant_id and t.is_internal and t.status='active'
 and m.membership_status='active' and r.account_status='active' and r.role in ('administrator','admin','vp_quality')
 ) then raise exception 'Active Internal Administrator or VP Quality access is required.'; end if;
 perform 1 from public.security_roles where code=p_role_code for update;
 if not found then raise exception 'Role not found'; end if;
 if p_permissions is not null then
 if exists(select 1 from unnest(p_permissions) p(code) where not exists(select 1 from public.functional_permissions f where f.code=p.code)) then raise exception 'Invalid permission'; end if;
 delete from public.internal_role_functional_permissions where role_code=p_role_code;
 insert into public.internal_role_functional_permissions select distinct p_role_code,p.code from unnest(p_permissions) p(code);
 end if;
 select coalesce(array_agg(permission_code),array[]::text[]) into v_result from public.internal_role_functional_permissions where role_code=p_role_code;
 return v_result;
end; $$;
revoke all on function public.qualisphere_internal_permission_editor(uuid,text,text[]) from public,anon;
grant execute on function public.qualisphere_internal_permission_editor(uuid,text,text[]) to authenticated;
-- Keep the customer preset catalog immutable by Internal role editing.
do $$
declare v_definition text;
begin
 select pg_get_functiondef('public.qualisphere_receiving_inspection_permissions()'::regprocedure) into v_definition;
 if position('public.starter_role_functional_permissions' in v_definition)=0 then raise exception 'Unexpected receiving resolver baseline'; end if;
 execute replace(v_definition,'public.starter_role_functional_permissions','public.internal_role_functional_permissions');
end; $$;
commit;