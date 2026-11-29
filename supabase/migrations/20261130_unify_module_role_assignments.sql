-- Use one assignment source for all existing module Coordinator roles.
create function public.qualisphere_module_coordinator_assignments(p_tenant_id uuid)
returns table(user_email text, role_code text)
language sql stable security definer set search_path = ''
as $$
  select distinct x.user_email,x.role_code
  from public.tenants t
  join public.tenant_memberships m on m.tenant_id=t.id
  cross join lateral (
    select lower(trim(s.user_email)) as user_email,s.role_code
    from public.user_security_roles s
    join public.user_roles u on lower(trim(u.user_email))=lower(trim(s.user_email)) and u.account_status='active'
    where t.is_internal and lower(trim(s.user_email))=lower(trim(m.user_email))
    union all
    select lower(trim(a.user_email)),s.code
    from public.tenant_user_role_assignments a
    join public.customer_roles r on r.id=a.role_id and r.tenant_id=a.tenant_id and r.is_active
    join public.security_roles s on lower(trim(s.label))=lower(trim(r.role_name))
    where not t.is_internal and a.tenant_id=t.id and a.is_active and lower(trim(a.user_email))=lower(trim(m.user_email))
  ) x
  where t.id=p_tenant_id and t.status='active' and m.membership_status='active'
    and public.qualisphere_qms_coordinator_module(x.role_code) is not null;
$$;
revoke all on function public.qualisphere_module_coordinator_assignments(uuid) from public, anon, authenticated;

create function public.qualisphere_list_module_coordinators(p_tenant_id uuid)
returns table(user_email text, role_code text)
language sql stable security definer set search_path = ''
as $$
  select a.user_email,a.role_code
  from public.qualisphere_module_coordinator_assignments(p_tenant_id) a
  where public.qualisphere_has_qms_authority(p_tenant_id,'qms_administrator');
$$;
revoke all on function public.qualisphere_list_module_coordinators(uuid) from public, anon;
grant execute on function public.qualisphere_list_module_coordinators(uuid) to authenticated;

insert into public.user_security_roles(user_email,role_code,assigned_by,assigned_at)
select a.user_email,a.role_code,a.assigned_by,a.assigned_at
from public.qms_authority_assignments a join public.tenants t on t.id=a.tenant_id and t.is_internal
where a.role_code<>'qms_administrator'
on conflict(user_email,role_code) do nothing;

insert into public.tenant_user_role_assignments(tenant_id,user_email,role_id,is_active,assigned_by,assigned_at)
select a.tenant_id,a.user_email,r.id,true,a.assigned_by,a.assigned_at
from public.qms_authority_assignments a join public.tenants t on t.id=a.tenant_id and not t.is_internal
join public.security_roles s on s.code=a.role_code
join lateral (
  select role.id from public.customer_roles role
  where role.tenant_id=a.tenant_id and lower(trim(role.role_name))=lower(trim(s.label)) and role.is_active
  order by role.id limit 1
) r on true
where a.role_code<>'qms_administrator'
on conflict(tenant_id,user_email,role_id) do update set is_active=true;

do $$
begin
  if exists (
    select 1 from public.qms_authority_assignments a join public.tenants t on t.id=a.tenant_id and not t.is_internal
    where a.role_code<>'qms_administrator' and not exists (
      select 1 from public.customer_roles r join public.security_roles s on s.code=a.role_code
      where r.tenant_id=a.tenant_id and r.is_active and lower(trim(r.role_name))=lower(trim(s.label))
    )
  ) then raise exception 'A coordinator assignment has no active matching customer role; resolve it before consolidation.'; end if;
end;
$$;

delete from public.qms_authority_assignments where role_code<>'qms_administrator';
alter table public.qms_authority_assignments drop constraint qms_authority_assignments_role_code_check;
alter table public.qms_authority_assignments add constraint qms_authority_assignments_role_code_check
  check(role_code='qms_administrator');

create or replace function public.qualisphere_has_qms_authority(p_tenant_id uuid, p_role_code text)
returns boolean language sql stable security definer set search_path = ''
as $$
  select case when p_role_code <> 'qms_administrator' then exists (
    select 1 from public.qualisphere_module_coordinator_assignments(p_tenant_id) a
    join auth.users u on u.id=auth.uid() and lower(trim(u.email))=a.user_email
    where a.role_code=p_role_code and a.user_email=lower(trim(auth.jwt()->>'email'))
  ) else exists (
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
  ) end;
$$;
revoke all on function public.qualisphere_has_qms_authority(uuid,text) from public, anon;
grant execute on function public.qualisphere_has_qms_authority(uuid,text) to authenticated;

create or replace function public.qualisphere_can_coordinate_module(p_tenant_id uuid, p_module_code text)
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.tenants t
    where t.id=p_tenant_id and t.status='active'
      and (t.is_internal or public.qualisphere_tenant_module_enabled(t.id,p_module_code))
      and (
        public.qualisphere_has_qms_authority(t.id,'qms_administrator')
        or exists (
          select 1 from public.qualisphere_module_coordinator_assignments(t.id) a
          where a.user_email=lower(trim(auth.jwt()->>'email'))
            and public.qualisphere_qms_coordinator_module(a.role_code)=p_module_code
            and public.qualisphere_has_qms_authority(t.id,a.role_code)
        )
      )
  );
$$;
revoke all on function public.qualisphere_can_coordinate_module(uuid,text) from public, anon;
grant execute on function public.qualisphere_can_coordinate_module(uuid,text) to authenticated;

create or replace function public.qualisphere_set_qms_authority(
  p_tenant_id uuid, p_user_email text, p_role_code text, p_grant boolean
)
returns void language plpgsql security definer set search_path = ''
as $$
declare
  actor text := lower(trim(auth.jwt()->>'email'));
  target text := lower(trim(p_user_email));
  is_internal_company boolean;
  coordinator_label text;
  coordinator_role_id uuid;
  target_module text := public.qualisphere_qms_coordinator_module(p_role_code);
begin
  if not exists(select 1 from auth.users u where u.id=auth.uid() and lower(trim(u.email))=actor) then
    raise exception 'Sign in before changing QMS authority.';
  end if;
  if p_role_code is null or (p_role_code <> 'qms_administrator' and target_module is null)
      or p_grant is null or coalesce(target,'')='' then
    raise exception 'Select an employee and valid QMS role.';
  end if;

  select t.is_internal into is_internal_company from public.tenants t where t.id=p_tenant_id and t.status='active' for update;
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
    if p_role_code='qms_administrator' then
      delete from public.qms_authority_assignments
      where tenant_id=p_tenant_id and user_email=target and role_code=p_role_code;
    elsif is_internal_company then
      delete from public.user_security_roles
      where lower(trim(user_email))=target and role_code=p_role_code;
    else
      delete from public.tenant_user_role_assignments a
      using public.customer_roles r, public.security_roles s
      where r.id=a.role_id and r.tenant_id=a.tenant_id and a.tenant_id=p_tenant_id
        and lower(trim(a.user_email))=target and s.code=p_role_code and lower(trim(s.label))=lower(trim(r.role_name));
    end if;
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

  if target_module is not null then
    select s.label into strict coordinator_label from public.security_roles s where s.code=p_role_code;
    if is_internal_company then
      insert into public.user_security_roles(user_email,role_code,assigned_by,assigned_at)
      values(target,p_role_code,actor,now())
      on conflict(user_email,role_code) do nothing;
    else
      select r.id into coordinator_role_id from public.customer_roles r
      where r.tenant_id=p_tenant_id and lower(trim(r.role_name))=lower(trim(coordinator_label)) and r.is_active
      order by r.id limit 1;
      if coordinator_role_id is null then raise exception 'Activate the existing Coordinator role for this company first.'; end if;
      insert into public.tenant_user_role_assignments(tenant_id,user_email,role_id,is_active,assigned_by,assigned_at)
      values(p_tenant_id,target,coordinator_role_id,true,actor,now())
      on conflict(tenant_id,user_email,role_id) do update set is_active=true,assigned_by=excluded.assigned_by,assigned_at=excluded.assigned_at;
    end if;
    return;
  end if;

  insert into public.qms_authority_assignments(tenant_id,user_email,role_code,assigned_by)
  values(p_tenant_id,target,p_role_code,actor)
  on conflict (tenant_id,user_email,role_code) do nothing;
end;
$$;
revoke all on function public.qualisphere_set_qms_authority(uuid,text,text,boolean) from public, anon;
grant execute on function public.qualisphere_set_qms_authority(uuid,text,text,boolean) to authenticated;

-- Explicit Equipment coordinators can perform coordination duties without acquiring release approval.
create function public.qualisphere_equipment_explicit_coordinators(p_tenant_id uuid)
returns table(email text)
language sql stable security definer set search_path = ''
as $$
  select distinct a.user_email
  from public.qms_authority_assignments a
  join public.tenants t on t.id=a.tenant_id and t.status='active'
  join public.tenant_memberships m on m.tenant_id=a.tenant_id
    and lower(trim(m.user_email))=a.user_email and m.membership_status='active'
  where a.tenant_id=p_tenant_id and a.role_code='qms_administrator'
    and (t.is_internal or exists (
      select 1 from public.tenant_module_access x
      where x.tenant_id=t.id and x.module_code='equipment' and x.is_enabled
    ))
    and (not t.is_internal or exists (
      select 1 from public.user_roles r where lower(trim(r.user_email))=a.user_email and r.account_status='active'
    ) )
  union
  select c.user_email from public.qualisphere_module_coordinator_assignments(p_tenant_id) c
  join public.tenants t on t.id=p_tenant_id
  where c.role_code='equipment_coordinator' and (t.is_internal or exists (
    select 1 from public.tenant_module_access x where x.tenant_id=t.id and x.module_code='equipment' and x.is_enabled
  ));
$$;
revoke all on function public.qualisphere_equipment_explicit_coordinators(uuid) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.get_equipment_company_authority(p_tenant_id uuid, p_user_email text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_email text:=lower(trim(p_user_email)); v_internal boolean; v_admin boolean:=false; v_coord boolean:=false; v_approve boolean:=false; v_explicit_coord boolean:=false; v_authority jsonb;
begin
 if auth.uid() is null or not exists(select 1 from auth.users where id=auth.uid() and lower(email)=lower(auth.jwt()->>'email')) then raise exception 'Authentication required.'; end if;
 select is_internal into v_internal from tenants where id=p_tenant_id and status='active';
 if not found or not exists(select 1 from tenant_memberships where tenant_id=p_tenant_id and lower(user_email)=lower(auth.jwt()->>'email') and membership_status='active') then raise exception 'Active company membership required.'; end if;
 if not exists(select 1 from tenant_memberships where tenant_id=p_tenant_id and lower(user_email)=v_email and membership_status='active') then return jsonb_build_object('is_admin',false,'is_equipment_coordinator',false,'is_equipment_approver',false); end if;
 select exists(select 1 from public.qualisphere_equipment_explicit_coordinators(p_tenant_id) c where c.email=v_email)
 into v_explicit_coord;
 if v_internal then
   v_authority:=public.get_qualisphere_enterprise_authority(v_email);
   return v_authority || jsonb_build_object('is_equipment_coordinator',
     v_explicit_coord or coalesce((v_authority->>'is_equipment_coordinator')::boolean,false));
 end if;
 if not exists(select 1 from tenant_user_profiles where tenant_id=p_tenant_id and lower(user_email)=v_email and account_status='active') then return jsonb_build_object('is_admin',false,'is_equipment_coordinator',false,'is_equipment_approver',false); end if;
 select coalesce(bool_or(lower(r.role_name)='equipment administrator'),false),
 coalesce(bool_or(lower(r.role_name) in ('equipment coordinator','equipment administrator')),false),
 coalesce(bool_or(lower(r.role_name) in ('equipment approver','equipment administrator')),false)
 into v_admin,v_coord,v_approve
 from tenant_user_role_assignments a join customer_roles r on r.id=a.role_id and r.tenant_id=a.tenant_id
 where a.tenant_id=p_tenant_id and lower(a.user_email)=v_email and a.is_active and r.is_active;
 return jsonb_build_object('account_active',true,'is_admin',v_admin,'is_equipment_coordinator',v_coord or v_explicit_coord,'is_equipment_approver',v_approve,'is_quality_approver',false);
end $function$;

CREATE OR REPLACE FUNCTION public.qualisphere_equipment_coordinators(p_tenant_id uuid)
 RETURNS TABLE(email text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select distinct lower(trim(m.user_email))
  from public.tenant_memberships m
  join public.tenants t on t.id=m.tenant_id and t.status='active'
  where m.tenant_id=p_tenant_id and m.membership_status='active' and nullif(trim(m.user_email),'') is not null
    and (
      exists (select 1 from public.equipment_governance_members g
        where g.tenant_id=t.id and lower(trim(g.user_email))=lower(trim(m.user_email))
          and g.is_active and g.role='coordinator')
      or exists (select 1 from public.qualisphere_equipment_explicit_coordinators(t.id) e where e.email=lower(trim(m.user_email)))
      or case when t.is_internal then
        coalesce((public.get_qualisphere_enterprise_authority(m.user_email)->>'is_equipment_coordinator')::boolean,false)
      else exists (
        select 1 from public.tenant_user_role_assignments a
        join public.customer_roles r on r.id=a.role_id and r.tenant_id=a.tenant_id and r.is_active
        join public.tenant_user_profiles p on p.tenant_id=a.tenant_id
          and lower(trim(p.user_email))=lower(trim(a.user_email)) and p.account_status='active'
        where a.tenant_id=t.id and lower(trim(a.user_email))=lower(trim(m.user_email)) and a.is_active
          and lower(r.role_name) in ('equipment coordinator','equipment administrator')
      ) end
    );
$function$;


notify pgrst, 'reload schema';
