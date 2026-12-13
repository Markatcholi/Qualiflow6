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
-- Internal mappings are independent of customer presets.
create table public.internal_role_functional_permissions (
 role_code text not null references public.security_roles(code),
 permission_code text not null references public.functional_permissions(code),
 primary key(role_code,permission_code)
);
alter table public.internal_role_functional_permissions enable row level security;
revoke all on public.internal_role_functional_permissions from public,anon,authenticated;
insert into public.internal_role_functional_permissions select * from public.starter_role_functional_permissions;
commit;
