-- Staged only. Internal technical collaboration pilot; other task types and customer permissions unchanged.
begin;
create or replace function public.qualisphere_validate_ncmr_collaborators(p_ncmr_id uuid,p_emails text[])
returns void language plpgsql security definer set search_path='' as $$
declare v_record public.ncmrs%rowtype;
begin
 if auth.uid() is null or not public.qualisphere_can_govern_ncmr_tasks(p_ncmr_id) then
  raise exception 'Not authorized to assign NCMR collaboration.';
 end if;
 select * into v_record from public.ncmrs where id=p_ncmr_id;
 if not found or coalesce(v_record.is_locked,false) or lower(coalesce(v_record.status,''))='closed' then
  raise exception 'NCMR is closed or unavailable.';
 end if;
 if exists(select 1 from public.tenants t where t.id=v_record.tenant_id and t.is_internal)
 and exists(select 1 from unnest(coalesce(p_emails,array[]::text[])) e(email)
 where not public.qualisphere_ncmr_assignee_eligible(v_record.tenant_id,e.email,'ncmr.task.technical')) then
  raise exception 'Investigation collaborators must be active employees with NCMR technical task permission in this company.';
 end if;
end;
$$;
revoke all on function public.qualisphere_validate_ncmr_collaborators(uuid,text[]) from public,anon;
grant execute on function public.qualisphere_validate_ncmr_collaborators(uuid,text[]) to authenticated;

create or replace function public.qualisphere_guard_ncmr_collaboration_participant()
returns trigger language plpgsql security definer set search_path='' as $$
declare v_tenant uuid;
begin
 select n.tenant_id into v_tenant from public.collaboration_threads th
 join public.ncmrs n on n.id=th.record_id join public.tenants t on t.id=n.tenant_id and t.is_internal
 where th.id=new.thread_id and th.module='ncmr';
 if v_tenant is null then return new; end if;
 if new.status='active' and (tg_op='INSERT' or old.status is distinct from new.status or old.user_email is distinct from new.user_email or old.thread_id is distinct from new.thread_id) then
  if not public.qualisphere_ncmr_assignee_eligible(v_tenant,new.user_email,'ncmr.task.technical') then
   raise exception 'Investigation collaborators must be active employees with NCMR technical task permission in this company.';
  end if;
 end if;
 if new.status='completed' and (tg_op='INSERT' or old.status is distinct from new.status) then
  if auth.uid() is null or lower(trim(coalesce(auth.jwt()->>'email',''))) <> lower(trim(coalesce(new.user_email,'')))
  or not ('ncmr.task.technical'=any(public.qualisphere_ncmr_permissions(v_tenant))) then
   raise exception 'Only the assigned employee with NCMR technical task permission can complete this collaboration.';
  end if;
 end if;
 return new;
end;
$$;
revoke all on function public.qualisphere_guard_ncmr_collaboration_participant() from public,anon,authenticated;
create trigger trg_ncmr_collaboration_participant_permission before insert or update on public.collaboration_participants
for each row execute function public.qualisphere_guard_ncmr_collaboration_participant();

create or replace function public.qualisphere_guard_ncmr_collaboration_task()
returns trigger language plpgsql security definer set search_path='' as $$
declare v_tenant uuid;
begin
 if new.entity_type is distinct from 'ncmr' or coalesce(new.task_type,'') not in ('collaboration_task','investigation_collaboration') then return new; end if;
 select n.tenant_id into v_tenant from public.ncmrs n join public.tenants t on t.id=n.tenant_id and t.is_internal where n.id=new.entity_id;
 if v_tenant is null then return new; end if;
 if new.status='pending' and (tg_op='INSERT' or old.status is distinct from new.status or old.assigned_to_email is distinct from new.assigned_to_email or old.entity_id is distinct from new.entity_id or old.task_type is distinct from new.task_type) then
  if not public.qualisphere_ncmr_assignee_eligible(v_tenant,new.assigned_to_email,'ncmr.task.technical') then
   raise exception 'Investigation collaborators must be active employees with NCMR technical task permission in this company.';
  end if;
 end if;
 if new.status in ('completed','approved') and (tg_op='INSERT' or old.status is distinct from new.status) then
  if auth.uid() is null or lower(trim(coalesce(auth.jwt()->>'email',''))) <> lower(trim(coalesce(new.assigned_to_email,'')))
  or not ('ncmr.task.technical'=any(public.qualisphere_ncmr_permissions(v_tenant))) then
   raise exception 'Only the assigned employee with NCMR technical task permission can complete this collaboration.';
  end if;
 end if;
 return new;
end;
$$;
revoke all on function public.qualisphere_guard_ncmr_collaboration_task() from public,anon,authenticated;
create trigger trg_ncmr_collaboration_task_permission before insert or update on public.approval_tasks
for each row execute function public.qualisphere_guard_ncmr_collaboration_task();
commit;
