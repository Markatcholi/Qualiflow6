CREATE OR REPLACE FUNCTION public.qualisphere_set_qms_authority(p_tenant_id uuid, p_user_email text, p_role_code text, p_grant boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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

  -- Assignment authority was checked above; operational coordination is not required.
  if target_module is not null and not (is_internal_company or public.qualisphere_tenant_module_enabled(p_tenant_id,target_module)) then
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
$function$;
