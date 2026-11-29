create table public.qms_authority_assignments (
  tenant_id uuid not null references public.tenants(id),
  user_email text not null check (user_email = lower(trim(user_email))),
  role_code text not null check (role_code in ('qms_administrator', 'audit_coordinator', 'capa_coordinator', 'change_control_coordinator', 'complaint_coordinator', 'document_control_coordinator', 'equipment_coordinator', 'ncmr_coordinator', 'oos_oot_coordinator', 'scar_coordinator', 'training_coordinator')),
  assigned_by text not null,
  assigned_at timestamptz not null default now(),
  primary key (tenant_id, user_email, role_code)
);

alter table public.qms_authority_assignments enable row level security;
revoke all on public.qms_authority_assignments from public, anon, authenticated;
grant select on public.qms_authority_assignments to authenticated;

create function public.qualisphere_has_qms_authority(p_tenant_id uuid, p_role_code text)
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.qms_authority_assignments a
    join public.tenants t on t.id = a.tenant_id and t.status = 'active'
    join public.tenant_memberships m on m.tenant_id = a.tenant_id
      and lower(trim(m.user_email)) = a.user_email and m.membership_status = 'active'
    join auth.users u on u.id = auth.uid() and lower(trim(u.email)) = a.user_email
    where a.tenant_id = p_tenant_id and a.role_code = p_role_code
      and a.user_email = lower(trim(auth.jwt()->>'email'))
      and (not t.is_internal or exists (
        select 1 from public.user_roles r
        where lower(trim(r.user_email)) = a.user_email and r.account_status = 'active'
      ))
  );
$$;
revoke all on function public.qualisphere_has_qms_authority(uuid,text) from public, anon;
grant execute on function public.qualisphere_has_qms_authority(uuid,text) to authenticated;

create function public.qualisphere_qms_coordinator_module(p_role_code text)
returns text language sql immutable set search_path = ''
as $$
  select roles.module_code
  from (values
      ('audit_coordinator', 'audit_management'),
      ('capa_coordinator', 'capa'),
      ('change_control_coordinator', 'change_control'),
      ('complaint_coordinator', 'complaints'),
      ('document_control_coordinator', 'controlled_documents'),
      ('equipment_coordinator', 'equipment'),
      ('ncmr_coordinator', 'ncmr'),
      ('oos_oot_coordinator', 'oos_oot'),
      ('scar_coordinator', 'scar'),
      ('training_coordinator', 'training')
  ) as roles(role_code,module_code)
  where roles.role_code=p_role_code;
$$;
revoke all on function public.qualisphere_qms_coordinator_module(text) from public, anon, authenticated;

create function public.qualisphere_can_coordinate_module(p_tenant_id uuid, p_module_code text)
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.tenants t
    where t.id=p_tenant_id and t.status='active'
      and (t.is_internal or public.qualisphere_tenant_module_enabled(t.id,p_module_code))
      and (
        public.qualisphere_has_qms_authority(t.id,'qms_administrator')
        or exists (
          select 1 from public.qms_authority_assignments a
          where a.tenant_id=t.id and a.user_email=lower(trim(auth.jwt()->>'email'))
            and public.qualisphere_qms_coordinator_module(a.role_code)=p_module_code
            and public.qualisphere_has_qms_authority(t.id,a.role_code)
        )
      )
  );
$$;
revoke all on function public.qualisphere_can_coordinate_module(uuid,text) from public, anon;
grant execute on function public.qualisphere_can_coordinate_module(uuid,text) to authenticated;

create policy qms_authority_assignments_read on public.qms_authority_assignments
for select to authenticated using (
  (role_code = 'qms_administrator' and public.qualisphere_is_company_admin(tenant_id))
  or (role_code <> 'qms_administrator' and public.qualisphere_has_qms_authority(tenant_id,'qms_administrator'))
  or (user_email = lower(trim(auth.jwt()->>'email')) and public.qualisphere_has_qms_authority(tenant_id,role_code))
);

create function public.qualisphere_set_qms_authority(
  p_tenant_id uuid, p_user_email text, p_role_code text, p_grant boolean
)
returns void language plpgsql security definer set search_path = ''
as $$
declare
  actor text := lower(trim(auth.jwt()->>'email'));
  target text := lower(trim(p_user_email));
  target_module text := public.qualisphere_qms_coordinator_module(p_role_code);
begin
  if not exists(select 1 from auth.users u where u.id=auth.uid() and lower(trim(u.email))=actor) then
    raise exception 'Sign in before changing QMS authority.';
  end if;
  if p_role_code is null or (p_role_code <> 'qms_administrator' and target_module is null)
      or p_grant is null or coalesce(target,'')='' then
    raise exception 'Select an employee and valid QMS role.';
  end if;

  perform 1 from public.tenants t where t.id=p_tenant_id and t.status='active' for update;
  if not found then raise exception 'Select an active company.'; end if;
  if p_role_code='qms_administrator' then
    if not public.qualisphere_is_company_admin(p_tenant_id) then
      raise exception 'Company Administrator access is required.';
    end if;
    if exists(select 1 from public.tenants t where t.id=p_tenant_id and t.is_internal)
      and not exists(select 1 from public.user_roles r where lower(trim(r.user_email))=actor
        and r.account_status='active') then
      raise exception 'Active Internal employee status is required.';
    end if;
  elsif not public.qualisphere_has_qms_authority(p_tenant_id,'qms_administrator') then
    raise exception 'QMS Administrator access is required.';
  end if;

  if not p_grant then
    delete from public.qms_authority_assignments
    where tenant_id=p_tenant_id and user_email=target and role_code=p_role_code;
    return;
  end if;

  if target_module is not null and not public.qualisphere_can_coordinate_module(p_tenant_id,target_module) then
    raise exception 'This module is not enabled for the company.';
  end if;

  if not exists (
    select 1 from public.tenant_memberships m join public.tenants t on t.id=m.tenant_id
    where m.tenant_id=p_tenant_id and lower(trim(m.user_email))=target and m.membership_status='active'
      and (not t.is_internal or exists(select 1 from public.user_roles r
        where lower(trim(r.user_email))=target and r.account_status='active'))
  ) then raise exception 'Select an active employee in this company.'; end if;

  insert into public.qms_authority_assignments(tenant_id,user_email,role_code,assigned_by)
  values(p_tenant_id,target,p_role_code,actor)
  on conflict (tenant_id,user_email,role_code) do nothing;
end;
$$;
revoke all on function public.qualisphere_set_qms_authority(uuid,text,text,boolean) from public, anon;
grant execute on function public.qualisphere_set_qms_authority(uuid,text,text,boolean) to authenticated;

create function public.qualisphere_list_qms_assignment_candidates(p_tenant_id uuid)
returns table (user_email text)
language sql stable security definer set search_path = ''
as $$
  select distinct lower(trim(m.user_email))
  from public.tenant_memberships m
  join public.tenants t on t.id=m.tenant_id and t.status='active'
  where m.tenant_id=p_tenant_id and m.membership_status='active'
    and (public.qualisphere_is_company_admin(t.id)
      or public.qualisphere_has_qms_authority(t.id,'qms_administrator'))
    and (not t.is_internal or exists (
      select 1 from public.user_roles r
      where lower(trim(r.user_email))=lower(trim(m.user_email)) and r.account_status='active'
    ));
$$;
revoke all on function public.qualisphere_list_qms_assignment_candidates(uuid) from public, anon;
grant execute on function public.qualisphere_list_qms_assignment_candidates(uuid) to authenticated;

create or replace function public.qualisphere_training_is_coordinator(p_tenant uuid)
returns boolean
language sql
stable security definer
set search_path = ''
as $$
  select auth.uid() is not null
    and exists (
      select 1
      from public.tenants t
      join public.tenant_memberships m on m.tenant_id = t.id
      where t.id = p_tenant and t.status = 'active'
        and m.membership_status = 'active'
        and lower(m.user_email) = lower(auth.jwt()->>'email')
        and (
          public.qualisphere_can_coordinate_module(p_tenant, 'training')
          or exists (
            select 1
            from public.tenant_user_role_assignments a
            join public.customer_roles r on r.id = a.role_id and r.tenant_id = a.tenant_id
            where a.tenant_id = t.id and lower(a.user_email) = lower(m.user_email)
              and a.is_active and r.is_active
              and lower(r.role_name) in (
                'training coordinator', 'training administrator', 'document control coordinator',
                'administrator', 'vp quality'
              )
          )
          or (
            t.is_internal and exists (
              select 1 from public.user_roles ur
              where lower(ur.user_email) = lower(m.user_email) and ur.account_status = 'active'
                and (
                  lower(ur.role) in ('admin', 'training_admin', 'vp_quality')
                  or exists (
                    select 1 from public.user_security_roles sr
                    where lower(sr.user_email) = lower(m.user_email)
                      and sr.role_code in ('training_coordinator', 'training_administrator', 'document_control_coordinator')
                  )
                )
            )
          )
        )
    );
$$;

notify pgrst, 'reload schema';
