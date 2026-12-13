-- Only execute before subsequent stages; no CASCADE.
begin;
drop table public.internal_role_functional_permissions;
drop table public.starter_role_functional_permissions;
drop table public.functional_permissions;
commit;
