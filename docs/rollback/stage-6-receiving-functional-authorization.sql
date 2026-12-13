begin;
CREATE OR REPLACE FUNCTION public.qualisphere_receiving_inspection_permissions()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with company as (
    select t.id,t.is_internal,lower(trim(u.email)) as email
    from public.tenants t
    join auth.users u on u.id=auth.uid() and lower(trim(u.email))=lower(trim(auth.jwt()->>'email'))
    join public.tenant_memberships m on m.tenant_id=t.id and lower(trim(m.user_email))=lower(trim(u.email))
      and m.membership_status='active'
    where t.id=public.qualisphere_resolve_supplier_quality_tenant()
      and t.status='active'
      and (t.is_internal or public.qualisphere_tenant_module_enabled(t.id,'suppliers'))
      and (not t.is_internal or exists (
        select 1 from public.user_roles p where lower(trim(p.user_email))=lower(trim(u.email)) and p.account_status='active'
      ))
  ), roles as (
    select r.code
    from company c join public.security_roles r on r.is_active
    where (c.is_internal and exists (
      select 1 from public.user_security_roles a where lower(trim(a.user_email))=c.email and a.role_code=r.code
    )) or (not c.is_internal and exists (
      select 1 from public.tenant_user_role_assignments a
      join public.customer_roles cr on cr.id=a.role_id and cr.tenant_id=c.id
        and cr.is_active and lower(trim(cr.role_name))=lower(trim(r.label))
      where a.tenant_id=c.id and a.is_active and lower(trim(a.user_email))=c.email
    ))
  )
  select jsonb_build_object(
    'create', exists(select 1 from roles where code in ('supply_chain_specialist','supplier_coordinator')),
    'inspect', exists(select 1 from roles where code in ('receiving_inspector','supplier_coordinator'))
  );
$function$;
commit;
