-- Emergency rollback only: restores previously identified security exposure.
begin;
alter table public.customer_role_permissions drop constraint if exists customer_role_permissions_permission_code_fkey;
grant execute on function public.qualisphere_clone_starter_roles_to_tenant(uuid) to anon, authenticated;
grant all privileges on table public.customer_roles, public.customer_role_permissions, public.tenant_user_role_assignments to anon;
commit;
