-- STAGED ONLY: requires rework classification UI and persistent classification before activation.
-- Existing RPC signature, task insertion and attachments preserved.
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
    v_permission text;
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

    -- Check eligibility against the parent company, not a global user list.
    if v_type = 'ncmr_owner' then
        v_permission := 'ncmr.own';
    elsif v_type in ('correction_task','corrective_action_task','investigation_collaboration') then
        v_permission := 'ncmr.task.technical';
    elsif v_type = 'rework_task' then
        -- Explicit classification is required at cutover; do not infer from title.
        if coalesce(p_task->>'task_classification','') not in ('operational','technical') then
            raise exception 'Select the rework task classification.';
        end if;
        v_permission := 'ncmr.task.' || (p_task->>'task_classification');
    end if;
    if not exists (
        select 1 from public.ncmrs n where n.id=p_ncmr_id
        and (
          public.qualisphere_ncmr_assignee_eligible(n.tenant_id,v_assignee,v_permission)
          or (v_type <> 'ncmr_owner' and lower(trim(n.owner))=v_assignee
              and public.qualisphere_ncmr_assignee_eligible(n.tenant_id,v_assignee,'ncmr.own'))
        )
    ) then
        raise exception 'Assignee is not eligible for this NCMR task.';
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
        assignment_attachments,
        task_classification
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
        case
            when p_task ? 'assignment_attachments'
                then p_task -> 'assignment_attachments'
            else null
        end,
        case when v_permission in ('ncmr.task.technical','ncmr.task.operational') then split_part(v_permission,'.',3) else null end
    )
    returning * into v_task;

    return v_task;
end;
$function$
;
