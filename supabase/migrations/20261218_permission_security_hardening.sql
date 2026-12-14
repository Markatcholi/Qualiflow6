begin;
-- SEC-01: preserve owner/service execution and automatic tenant trigger.
revoke execute on function public.qualisphere_clone_starter_roles_to_tenant(uuid) from public, anon, authenticated;
-- SEC-04: authenticated policies remain unchanged.
revoke all privileges on table public.customer_roles, public.customer_role_permissions, public.tenant_user_role_assignments from anon;
-- SEC-03: reject unknown permission codes.
alter table public.customer_role_permissions add constraint customer_role_permissions_permission_code_fkey foreign key (permission_code) references public.functional_permissions(code);
-- SEC-02 intentionally deferred until commercial readiness.
commit;
