CREATE OR REPLACE FUNCTION public.qualisphere_current_capa_role_codes()
 RETURNS TABLE(role_code text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
declare
  v_tenant_id uuid;
  v_email text := lower(trim(coalesce(public.current_user_email(), '')));
  v_is_internal boolean := false;
begin
  v_tenant_id := public.qualisphere_current_capa_tenant();
  if v_tenant_id is null or v_email = '' then return; end if;

  select coalesce(t.is_internal, false) into v_is_internal
  from public.tenants t where t.id = v_tenant_id;

  if public.qualisphere_can_coordinate_module(v_tenant_id, 'capa') then
    return query select unnest(array['capa_coordinator', 'capa_user']::text[]);
  end if;

  if v_is_internal then
    return query
    select distinct x.role_code
    from (
      select lower(trim(usr.role_code)) as role_code
      from public.user_security_roles usr
      where lower(trim(usr.user_email)) = v_email
      union all
      select case lower(trim(ur.role))
        when 'admin' then 'administrator'
        when 'administrator' then 'administrator'
        when 'coordinator' then 'capa_coordinator'
        when 'approver' then 'approver'
        when 'vp_quality' then 'vp_quality'
        else lower(trim(ur.role))
      end
      from public.user_roles ur
      where lower(trim(ur.user_email)) = v_email
        and lower(coalesce(ur.account_status, 'active')) <> 'inactive'
    ) x
    where coalesce(x.role_code, '') <> '';
    return;
  end if;

  if not exists (
    select 1
    from public.tenant_memberships tm
    left join public.tenant_user_profiles tup
      on tup.tenant_id = tm.tenant_id
     and lower(trim(tup.user_email)) = lower(trim(tm.user_email))
    where tm.tenant_id = v_tenant_id
      and lower(trim(tm.user_email)) = v_email
      and lower(coalesce(tm.membership_status, 'active')) = 'active'
      and lower(coalesce(tup.account_status, 'active')) <> 'inactive'
  ) then return; end if;

  return query
  select distinct mapped.role_code
  from public.tenant_user_role_assignments tura
  join public.customer_roles cr on cr.id = tura.role_id and cr.tenant_id = tura.tenant_id
  cross join lateral (
    select unnest(case lower(trim(cr.role_name))
      when 'administrator' then array['administrator','capa_administrator','capa_coordinator','capa_user']::text[]
      when 'capa administrator' then array['capa_administrator','capa_coordinator','capa_user']::text[]
      when 'capa coordinator' then array['capa_coordinator','capa_user']::text[]
      when 'capa user' then array['capa_user']::text[]
      when 'capa approver' then array['capa_approver','approver']::text[]
      when 'approver' then array['approver']::text[]
      when 'vp quality' then array['vp_quality','capa_approver','approver']::text[]
      else array[]::text[] end) as role_code
  ) mapped
  where tura.tenant_id = v_tenant_id
    and lower(trim(tura.user_email)) = v_email
    and coalesce(tura.is_active, true)
    and coalesce(cr.is_active, true);
end;
$function$;

create policy capa_workflow_returns_explicit_coordinator_insert
on public.capa_workflow_returns for insert to authenticated
with check (
  lower(returned_by) = lower(auth.jwt()->>'email')
  and exists (
    select 1 from public.capas c
    where c.id=capa_workflow_returns.capa_id
      and public.qualisphere_can_coordinate_module(c.tenant_id,'capa')
  )
);

notify pgrst, 'reload schema';
