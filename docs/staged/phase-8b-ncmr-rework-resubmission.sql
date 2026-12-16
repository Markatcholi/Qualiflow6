-- STAGED ONLY. Atomic cutover with UI and classification column.
begin;
drop function public.ncmr_resubmit_returned_rework_task(uuid,text,date,text,jsonb);
CREATE OR REPLACE FUNCTION public.ncmr_resubmit_returned_rework_task(p_task_id uuid, p_assigned_to_email text, p_due_date date, p_task_instructions text, p_assignment_attachments jsonb DEFAULT NULL::jsonb, p_task_classification text DEFAULT NULL::text)
 RETURNS approval_tasks
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
    v_email text := public.qualisphere_current_user_email();
    v_assignee text := lower(trim(coalesce(p_assigned_to_email,'')));
    v_task public.approval_tasks%rowtype;
begin
    select *
      into v_task
    from public.approval_tasks
    where id = p_task_id
      and entity_type = 'ncmr'
      and task_type = 'rework_task'
    for update;

    if not found then
        raise exception 'Rework task not found.';
    end if;

    if not public.qualisphere_can_govern_ncmr_tasks(v_task.entity_id) then
        raise exception 'Not authorized to revise this Rework task.';
    end if;

    if lower(coalesce(v_task.status,'')) <> 'returned' then
        raise exception 'Only a returned Rework task can be revised and resubmitted.';
    end if;

    if v_assignee = '' then
        raise exception 'Rework task assignee email is required.';
    end if;

    if nullif(trim(coalesce(p_task_instructions,'')), '') is null then
        raise exception 'Rework task instructions are required.';
    end if;

    if p_task_classification is null or p_task_classification not in ('operational','technical') then
        raise exception 'Select a valid Rework task classification.';
    end if;
    if v_task.task_classification is not null and v_task.task_classification <> p_task_classification then
        raise exception 'Existing Rework task classification cannot be changed during resubmission.';
    end if;
    if not exists (
        select 1 from public.ncmrs n where n.id=v_task.entity_id
        and (public.qualisphere_ncmr_assignee_eligible(n.tenant_id,v_assignee,'ncmr.task.' || p_task_classification)
        or (lower(trim(n.owner))=v_assignee and public.qualisphere_ncmr_assignee_eligible(n.tenant_id,v_assignee,'ncmr.own')))
    ) then
        raise exception 'Assignee is not eligible for this Rework task.';
    end if;

    update public.approval_tasks
    set
        task_classification = p_task_classification,
        task_instructions = trim(p_task_instructions),
        assigned_to_email = v_assignee,
        assigned_by_email = v_email,
        due_date = p_due_date,
        comments = trim(p_task_instructions),
        assignment_attachments =
            coalesce(p_assignment_attachments, assignment_attachments),
        status = 'pending',
        returned_reason = null,
        returned_by = null,
        returned_at = null,
        implementation_verification_status = 'pending',
        implementation_verification_comment = null,
        implementation_verified_by = null,
        implementation_verified_at = null
    where id = p_task_id
    returning * into v_task;

    return v_task;
end;
$function$
;
revoke all on function public.ncmr_resubmit_returned_rework_task(uuid,text,date,text,jsonb,text) from public,anon;
grant execute on function public.ncmr_resubmit_returned_rework_task(uuid,text,date,text,jsonb,text) to authenticated;
commit;
