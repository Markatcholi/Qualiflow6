-- Staged only: Internal correction and corrective action implementation permission.
begin;

create or replace function public.qualisphere_validate_ncmr_implementation_assignee(p_ncmr_id uuid,p_email text)
returns void language plpgsql security definer set search_path='' as $$
declare v_tenant uuid;
begin
 if auth.uid() is null or not public.qualisphere_can_govern_ncmr_tasks(p_ncmr_id) then
  raise exception 'Not authorized to assign NCMR implementation tasks.';
 end if;
 select n.tenant_id into v_tenant from public.ncmrs n
 join public.tenants t on t.id=n.tenant_id and t.is_internal
 where n.id=p_ncmr_id and not coalesce(n.is_locked,false) and lower(coalesce(n.status,''))<>'closed';
 if v_tenant is not null and not public.qualisphere_ncmr_assignee_eligible(v_tenant,p_email,'ncmr.task.technical') then
  raise exception 'Correction and corrective action assignees must be active employees with NCMR technical task permission in this company.';
 end if;
end;
$$;
revoke all on function public.qualisphere_validate_ncmr_implementation_assignee(uuid,text) from public,anon;
grant execute on function public.qualisphere_validate_ncmr_implementation_assignee(uuid,text) to authenticated;

create or replace function public.qualisphere_validate_ncmr_implementation_completion(p_task_id uuid)
returns void language plpgsql security definer set search_path='' as $$
declare v_task public.approval_tasks%rowtype; v_tenant uuid;
begin
 select * into v_task from public.approval_tasks where id=p_task_id
  and entity_type='ncmr' and task_type in ('correction_task','corrective_action_task') and status='pending';
 if not found or auth.uid() is null or lower(trim(coalesce(auth.jwt()->>'email',''))) <> lower(trim(coalesce(v_task.assigned_to_email,''))) then
  raise exception 'Only the assigned employee can complete this active implementation task.';
 end if;
 select n.tenant_id into v_tenant from public.ncmrs n join public.tenants t on t.id=n.tenant_id and t.is_internal where n.id=v_task.entity_id;
 if v_tenant is not null and not ('ncmr.task.technical'=any(public.qualisphere_ncmr_permissions(v_tenant))) then
  raise exception 'Only the assigned employee with NCMR technical task permission can complete this implementation task.';
 end if;
end;
$$;
revoke all on function public.qualisphere_validate_ncmr_implementation_completion(uuid) from public,anon;
grant execute on function public.qualisphere_validate_ncmr_implementation_completion(uuid) to authenticated;

create or replace function public.qualisphere_guard_ncmr_implementation_task()
returns trigger language plpgsql security definer set search_path='' as $$
declare v_tenant uuid;
begin
 if new.entity_type is distinct from 'ncmr' or coalesce(new.task_type,'') not in ('correction_task','corrective_action_task') then return new; end if;
 select n.tenant_id into v_tenant from public.ncmrs n join public.tenants t on t.id=n.tenant_id and t.is_internal where n.id=new.entity_id;
 if v_tenant is null then return new; end if;
 if new.status='pending' and (tg_op='INSERT' or old.status is distinct from new.status or old.assigned_to_email is distinct from new.assigned_to_email or old.entity_id is distinct from new.entity_id or old.entity_type is distinct from new.entity_type or old.task_type is distinct from new.task_type) then
  if not public.qualisphere_ncmr_assignee_eligible(v_tenant,new.assigned_to_email,'ncmr.task.technical') then
   raise exception 'Correction and corrective action assignees must be active employees with NCMR technical task permission in this company.';
  end if;
 end if;
 if new.status in ('completed','approved') and (tg_op='INSERT' or old.status is distinct from new.status) then
  if auth.uid() is null or lower(trim(coalesce(auth.jwt()->>'email',''))) <> lower(trim(coalesce(new.assigned_to_email,'')))
  or not ('ncmr.task.technical'=any(public.qualisphere_ncmr_permissions(v_tenant)))
  or (tg_op='UPDATE' and (old.assigned_to_email is distinct from new.assigned_to_email or old.entity_id is distinct from new.entity_id or old.entity_type is distinct from new.entity_type or old.task_type is distinct from new.task_type)) then
   raise exception 'Only the assigned employee with NCMR technical task permission can complete this implementation task.';
  end if;
 end if;
 return new;
end;
$$;
revoke all on function public.qualisphere_guard_ncmr_implementation_task() from public,anon,authenticated;
create trigger trg_ncmr_implementation_task_permission before insert or update on public.approval_tasks
for each row execute function public.qualisphere_guard_ncmr_implementation_task();
commit;
