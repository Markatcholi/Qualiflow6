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
  where a.tenant_id=p_tenant_id and a.role_code in ('qms_administrator','equipment_coordinator')
    and (t.is_internal or exists (
      select 1 from public.tenant_module_access x
      where x.tenant_id=t.id and x.module_code='equipment' and x.is_enabled
    ))
    and (not t.is_internal or exists (
      select 1 from public.user_roles r where lower(trim(r.user_email))=a.user_email and r.account_status='active'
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

notify pgrst, 'reload schema';
