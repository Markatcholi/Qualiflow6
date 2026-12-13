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
  ), permissions as (
 select p.permission_code as code from company c
 join public.user_security_roles a on lower(trim(a.user_email))=c.email
 join public.security_roles r on r.code=a.role_code and r.is_active
 join public.internal_role_functional_permissions p on p.role_code=r.code
 where c.is_internal
 union
 select p.permission_code as code from company c
 join public.tenant_user_role_assignments a on a.tenant_id=c.id and a.is_active and lower(trim(a.user_email))=c.email
 join public.customer_roles r on r.id=a.role_id and r.tenant_id=c.id and r.is_active
 join public.customer_role_permissions p on p.role_id=r.id and p.tenant_id=c.id
 where not c.is_internal
 )
 select jsonb_build_object(
 'create', exists(select 1 from permissions where code='receiving.create'),
 'inspect', exists(select 1 from permissions where code='receiving.inspect')
 );
$function$;

commit;
