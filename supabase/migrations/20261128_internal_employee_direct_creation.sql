create function public.qualisphere_save_internal_employee(
  p_tenant_id uuid, p_user_email text, p_full_name text, p_job_title text,
  p_department text, p_manager_email text, p_account_status text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor text := lower(trim(auth.jwt()->>'email'));
  v_email text := lower(trim(coalesce(p_user_email,'')));
  v_manager text := nullif(lower(trim(p_manager_email)),'');
  v_membership public.tenant_memberships;
begin
  if auth.uid() is null or not exists (
    select 1 from auth.users u where u.id=auth.uid() and lower(trim(u.email))=v_actor
  ) then raise exception 'Sign in before saving an employee.'; end if;

  perform 1 from public.tenants t where t.id=p_tenant_id and t.is_internal and t.status='active' for update;
  if not found or not public.qualisphere_is_company_admin(p_tenant_id) or not exists (
    select 1 from public.user_roles r where lower(r.user_email)=v_actor
      and r.account_status='active' and r.role in ('admin','administrator','vp_quality')
  ) then
    raise exception 'Active Internal Company Administrator access is required.';
  end if;

  if v_email !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$' then
    raise exception 'Enter a valid user email address.';
  end if;
  if p_account_status is null or p_account_status not in ('active','inactive') then
    raise exception 'Select Active or Inactive for the employee.';
  end if;

  select * into v_membership from public.tenant_memberships m
  where m.tenant_id=p_tenant_id and lower(m.user_email)=v_email for update;
  if v_membership.membership_status='suspended' then
    raise exception 'Resolve the suspended membership before changing this employee.';
  end if;
  if v_membership.membership_role='company_admin' and p_account_status='inactive' and not exists (
    select 1 from public.tenant_memberships m join public.user_roles r on lower(r.user_email)=lower(m.user_email)
    where m.tenant_id=p_tenant_id and lower(m.user_email)<>v_email
      and m.membership_status='active' and m.membership_role='company_admin' and r.account_status='active'
  ) then raise exception 'Keep at least one active Company Administrator.'; end if;

  if v_manager=v_email then raise exception 'An employee cannot be their own manager.'; end if;
  if v_manager is not null then
    if not exists (
      select 1 from public.tenant_memberships m join public.user_roles r on lower(r.user_email)=lower(m.user_email)
      where m.tenant_id=p_tenant_id and lower(m.user_email)=v_manager and m.membership_status='active' and r.account_status='active'
    ) then raise exception 'Select an active manager from this tenant''s user directory.'; end if;
    if exists (
      with recursive reporting_chain(email,manager,seen,cycle) as (
        select lower(e.user_email),lower(e.manager_email),array[lower(e.user_email)],false
        from public.employee_profiles e where e.tenant_id=p_tenant_id and lower(e.user_email)=v_manager
        union all
        select lower(e.user_email),lower(e.manager_email),c.seen||lower(e.user_email),lower(e.user_email)=any(c.seen)
        from reporting_chain c join public.employee_profiles e on e.tenant_id=p_tenant_id and lower(e.user_email)=c.manager
        where not c.cycle
      )
      select 1 from reporting_chain where email=v_email or manager=v_email or cycle
    ) then raise exception 'Circular reporting relationships are not allowed.'; end if;
  end if;

  if v_membership.id is null then
    -- An existing legacy directory record without Internal membership needs explicit review.
    if exists(select 1 from public.user_roles r where lower(r.user_email)=v_email) then
      raise exception 'This email already has an Internal directory record without company membership.';
    end if;
    insert into public.user_roles(user_email,role,job_title,department,account_status)
    values(v_email,'user',nullif(trim(p_job_title),''),nullif(trim(p_department),''),p_account_status);
    insert into public.tenant_memberships(tenant_id,user_email,membership_role,membership_status,invited_by,joined_at)
    values(p_tenant_id,v_email,'member',p_account_status,v_actor,case when p_account_status='active' then now() end);
  else
    insert into public.user_roles(user_email,role,job_title,department,account_status)
    values(v_email,'user',nullif(trim(p_job_title),''),nullif(trim(p_department),''),p_account_status)
    on conflict(user_email) do update set job_title=excluded.job_title,department=excluded.department,account_status=excluded.account_status;
    update public.tenant_memberships
    set membership_status=p_account_status,
        joined_at=case when p_account_status='active' then coalesce(joined_at,now()) else joined_at end,
        updated_at=now()
    where id=v_membership.id;
    update public.tenant_user_profiles set account_status=p_account_status,updated_at=now()
    where tenant_id=p_tenant_id and lower(user_email)=v_email;
  end if;

  insert into public.employee_profiles(tenant_id,user_email,full_name,manager_email,department,active)
  values(p_tenant_id,v_email,nullif(trim(p_full_name),''),v_manager,nullif(trim(p_department),''),p_account_status='active')
  on conflict(tenant_id,user_email) do update
  set full_name=excluded.full_name,manager_email=excluded.manager_email,department=excluded.department,active=excluded.active;
end;
$$;
revoke all on function public.qualisphere_save_internal_employee(uuid,text,text,text,text,text,text) from public, anon;
grant execute on function public.qualisphere_save_internal_employee(uuid,text,text,text,text,text,text) to authenticated;
notify pgrst,'reload schema';
