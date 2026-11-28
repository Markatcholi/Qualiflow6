create function public.qualisphere_manage_internal_access_role(
  p_tenant_id uuid,
  p_code text,
  p_assignable boolean,
  p_label text default null,
  p_category text default null,
  p_description text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_email text := lower(trim(auth.jwt()->>'email'));
begin
  if auth.uid() is null or not exists (
    select 1 from auth.users u
    join public.user_roles r on lower(r.user_email)=v_email
    join public.tenant_memberships m on lower(m.user_email)=v_email
    join public.tenants t on t.id=m.tenant_id
    where u.id=auth.uid() and lower(u.email)=v_email
      and t.id=p_tenant_id and t.is_internal and t.status='active'
      and m.membership_status='active' and r.account_status='active'
      and r.role in ('administrator','admin','vp_quality')
  ) then
    raise exception 'Active Internal Administrator or VP Quality access is required.';
  end if;

  if p_code is null or p_code !~ '^[a-z0-9]+(_[a-z0-9]+)*$' or p_assignable is null then
    raise exception 'A valid module access role code and status are required.';
  end if;

  if p_label is null then
    update public.security_roles set is_assignable=p_assignable where code=p_code;
    if not found then raise exception 'Module access role was not found.'; end if;
    return;
  end if;

  if trim(p_label)='' then raise exception 'Module access role name is required.'; end if;
  insert into public.security_roles (code,label,category,description,is_assignable)
  values (p_code,trim(p_label),coalesce(nullif(trim(p_category),''),'General'),nullif(trim(p_description),''),p_assignable)
  on conflict (code) do nothing;
  if not found then raise exception 'A module access role with this name already exists.'; end if;
end;
$$;
revoke all on function public.qualisphere_manage_internal_access_role(uuid,text,boolean,text,text,text) from public, anon;
grant execute on function public.qualisphere_manage_internal_access_role(uuid,text,boolean,text,text,text) to authenticated;
notify pgrst,'reload schema';
