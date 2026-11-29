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
          exists (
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
