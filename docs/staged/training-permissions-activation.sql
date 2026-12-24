-- Final rollout: activate Training functional permission enforcement for existing and future companies.
-- This does not change configured permissions or employee role assignments.
-- Resolve an authenticated employee's eligible Training company; never fall back to an
-- internal company that the employee cannot access. Preserve the valid internal preference
-- for employees with multiple eligible company memberships.
create or replace function public.qualisphere_resolve_training_tenant()
returns uuid language plpgsql stable security definer set search_path='' as $$
declare
 v_count integer;
 v_tenant uuid;
begin
 if auth.uid() is null then return null; end if;
 with eligible as (
   select distinct t.id,t.is_internal
   from public.tenants t
   join auth.users u on u.id=auth.uid()
   join public.tenant_memberships m on m.tenant_id=t.id and lower(trim(m.user_email))=lower(trim(u.email))
   where t.status='active' and m.membership_status='active'
     and lower(trim(u.email))=lower(trim(auth.jwt()->>'email'))
     and exists(select 1 from public.tenant_module_access a where a.tenant_id=t.id and a.is_enabled and lower(a.module_code) in ('training','training_management'))
     and (not t.is_internal or exists(select 1 from public.user_roles r where lower(trim(r.user_email))=lower(trim(u.email)) and r.account_status='active'))
     and (t.is_internal or not exists(select 1 from public.tenant_user_profiles p where p.tenant_id=t.id and lower(trim(p.user_email))=lower(trim(u.email)) and p.account_status is distinct from 'active'))
 )
 select count(*),case when count(*)=1 then min(id::text)::uuid
                     when count(*) filter(where is_internal)=1 then min(id::text) filter(where is_internal)::uuid
                     else null end into v_count,v_tenant from eligible;
 return v_tenant;
end $$;

create or replace function public.qualisphere_activate_training_permissions_on_tenant_create()
returns trigger language plpgsql security definer set search_path='' as $$
begin
 insert into public.training_permission_activation(tenant_id) values(new.id) on conflict(tenant_id) do nothing;
 return new;
end $$;
revoke all on function public.qualisphere_activate_training_permissions_on_tenant_create() from public,anon,authenticated;
drop trigger if exists trg_activate_training_permissions_on_tenant_create on public.tenants;
create trigger trg_activate_training_permissions_on_tenant_create after insert on public.tenants
for each row execute function public.qualisphere_activate_training_permissions_on_tenant_create();

-- Include currently disabled modules so enabling Training later inherits enforcement.
insert into public.training_permission_activation(tenant_id)
select id from public.tenants on conflict(tenant_id) do nothing;
