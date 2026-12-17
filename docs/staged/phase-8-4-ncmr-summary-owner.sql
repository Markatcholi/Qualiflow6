-- Staged for activation after the summary-page RPC client is deployed.
-- Internal-only permission enforcement; customer authorization remains unchanged.
begin;
CREATE OR REPLACE FUNCTION public.ncmr_create_governed_task(p_ncmr_id uuid, p_task jsonb)
 RETURNS approval_tasks
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
    v_email text := public.qualisphere_current_user_email();
    v_type text := lower(trim(coalesce(p_task ->> 'task_type','')));
    v_assignee text := lower(trim(coalesce(p_task ->> 'assigned_to_email','')));
    v_function text := trim(coalesce(p_task ->> 'required_function',''));
    v_due_date date;
    v_required boolean := coalesce((p_task ->> 'required')::boolean, true);
    v_task public.approval_tasks%rowtype;
begin
    if not public.qualisphere_can_govern_ncmr_tasks(p_ncmr_id) then
        raise exception 'Not authorized to create tasks for this NCMR.';
    end if;

    if v_type not in (
        'ncmr_owner',
        'correction_task',
        'corrective_action_task',
        'rework_task',
        'investigation_collaboration'
    ) then
        raise exception 'Unsupported governed NCMR task type: %.', v_type;
    end if;

    if v_assignee = '' then
        raise exception 'Task assignee email is required.';
    end if;

    if not exists (
        select 1
        from public.user_roles u
        where lower(trim(u.user_email)) = v_assignee
          and lower(coalesce(u.account_status,'active')) = 'active'
    ) then
        raise exception 'Task assignee % is not an active registered QualiSphere user.', v_assignee;
    end if;

    begin
        v_due_date := nullif(p_task ->> 'due_date','')::date;
    exception
        when invalid_text_representation then
            raise exception 'Invalid task due date.';
    end;

    insert into public.approval_tasks (
        entity_type,
        entity_id,
        task_type,
        required_function,
        task_title,
        task_instructions,
        assigned_to_email,
        assigned_by_email,
        status,
        due_date,
        comments,
        required,
        assignment_attachments
    )
    values (
        'ncmr',
        p_ncmr_id,
        v_type,
        nullif(v_function,''),
        nullif(p_task ->> 'task_title',''),
        nullif(p_task ->> 'task_instructions',''),
        v_assignee,
        v_email,
        'pending',
        v_due_date,
        nullif(p_task ->> 'comments',''),
        v_required,
        coalesce(nullif(p_task -> 'assignment_attachments', 'null'::jsonb), '[]'::jsonb)
    )
    returning * into v_task;

    return v_task;
end;
$function$
;

-- Internal pilot: direct updates to the owner must also respect functional eligibility.
create or replace function public.qualisphere_guard_ncmr_owner_change()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
 if lower(trim(coalesce(new.owner,''))) is not distinct from lower(trim(coalesce(old.owner,''))) then
   return new;
 end if;
 if exists (select 1 from public.tenants t where t.id=old.tenant_id and t.is_internal)
    and not public.qualisphere_ncmr_assignee_eligible(old.tenant_id,new.owner,'ncmr.own') then
   raise exception 'NCMR Owner must be an active employee with NCMR ownership permission in this company';
 end if;
 return new;
end;
$$;
revoke all on function public.qualisphere_guard_ncmr_owner_change() from public,anon,authenticated;

-- One transaction for the existing summary owner change, cancellation and replacement task.
create or replace function public.qualisphere_change_ncmr_owner(p_ncmr_id uuid,p_previous_owner text,p_new_owner text,p_issue_description text)
returns public.approval_tasks language plpgsql security definer set search_path = '' as $$
declare
 v_record public.ncmrs%rowtype;
 v_new_owner text := lower(trim(coalesce(p_new_owner,'')));
 v_task public.approval_tasks%rowtype;
begin
 if auth.uid() is null or not public.qualisphere_can_govern_ncmr_tasks(p_ncmr_id) then
   raise exception 'Not authorized to change the NCMR owner.';
 end if;
 select * into v_record from public.ncmrs where id=p_ncmr_id for update;
 if not found or coalesce(v_record.is_locked,false) or lower(coalesce(v_record.status,''))='closed' or v_record.mrb_approved_by is not null then
   raise exception 'Record summary cannot be edited after MRB approval or record lock.';
 end if;
 if lower(trim(coalesce(v_record.owner,''))) is distinct from lower(trim(coalesce(p_previous_owner,''))) then
   raise exception 'The NCMR owner changed. Refresh and try again.';
 end if;
 if nullif(trim(coalesce(p_issue_description,'')),'') is null then raise exception 'Issue description is required.'; end if;
 if v_new_owner='' or v_new_owner=lower(trim(coalesce(v_record.owner,''))) then
   raise exception 'Enter a different NCMR owner email.';
 end if;
 if exists(select 1 from public.tenants t where t.id=v_record.tenant_id and t.is_internal)
    and not public.qualisphere_ncmr_assignee_eligible(v_record.tenant_id,v_new_owner,'ncmr.own') then
   raise exception 'NCMR Owner must be an active employee with NCMR ownership permission in this company';
 end if;
 perform public.ncmr_cancel_pending_tasks_governed(p_ncmr_id,
   'Cancelled because NCMR ownership was reassigned to '||v_new_owner||'.',array['ncmr_owner'],null);
 select * into v_task from public.ncmr_create_governed_task(p_ncmr_id,jsonb_build_object(
   'task_type','ncmr_owner','required_function','NCMR Owner',
   'task_title','NCMR owner assignment: '||coalesce(v_record.ncmr_number,'NCMR'),
   'task_instructions','Coordinate the NCMR workflow and ensure required activities are completed on time.',
   'assigned_to_email',v_new_owner,'comments','NCMR ownership assignment.','required',true));
 update public.ncmrs set owner=v_new_owner,issue_description=p_issue_description where id=p_ncmr_id;
 return v_task;
end;
$$;
revoke all on function public.qualisphere_change_ncmr_owner(uuid,text,text,text) from public,anon;
grant execute on function public.qualisphere_change_ncmr_owner(uuid,text,text,text) to authenticated;
create trigger trg_03_ncmr_owner_change_permission before update of owner on public.ncmrs
for each row execute function public.qualisphere_guard_ncmr_owner_change();

commit;
