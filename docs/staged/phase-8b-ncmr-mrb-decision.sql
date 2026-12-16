-- Staged only. Preserve existing approval cycle and signature logic.
CREATE OR REPLACE FUNCTION public.ncmr_decide_mrb_approval_task(p_task_id uuid, p_decision text, p_comment text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
    v_email text := public.qualisphere_current_user_email();
    v_decision text := lower(trim(coalesce(p_decision,'')));
    v_task public.approval_tasks%rowtype;
    v_current_cycle_id uuid;
    v_is_assignee boolean := false;
    v_governance boolean := false;
    v_now timestamptz := now();
    v_cancelled integer := 0;
    v_all_approved boolean := false;
    v_reviewer_emails text[] := array[]::text[];
begin
    if v_email = '' then
        raise exception 'Authentication required.';
    end if;

    if v_decision not in ('approved','rejected') then
        raise exception 'Decision must be approved or rejected.';
    end if;

    select *
      into v_task
    from public.approval_tasks
    where id = p_task_id
      and entity_type = 'ncmr'
      and task_type in ('mrb_approval','ncmr_mrb_approval','ncmr_mrb_review')
    for update;

    if not found then
        raise exception 'MRB approval task not found.';
    end if;

    select current_mrb_approval_cycle_id
      into v_current_cycle_id
    from public.ncmrs
    where id = v_task.entity_id;

    if v_current_cycle_id is null
       or v_task.approval_cycle_id is distinct from v_current_cycle_id
       or lower(coalesce(v_task.approval_cycle_state,'active')) <> 'active' then
        raise exception 'This MRB approval task belongs to a superseded approval cycle.';
    end if;

    if lower(coalesce(v_task.status,'')) <> 'pending' then
        raise exception 'This MRB approval task is no longer pending.';
    end if;

    v_is_assignee :=
        lower(trim(coalesce(v_task.assigned_to_email,''))) = v_email;

    v_governance :=
        public.qualisphere_can_govern_ncmr_tasks(v_task.entity_id);

    if not v_is_assignee or not exists (select 1 from public.ncmrs n where n.id=v_task.entity_id and public.qualisphere_can_access_ncmr(n.id) and public.qualisphere_ncmr_assignee_eligible(n.tenant_id,v_email,'ncmr.mrb.approve')) then
        raise exception 'This MRB approval task is assigned to another reviewer.';
    end if;

    if v_decision = 'rejected'
       and nullif(trim(coalesce(p_comment,'')), '') is null then
        raise exception 'A rejection rationale is required.';
    end if;

    update public.approval_tasks
    set
        status = v_decision,
        approver_comment = nullif(trim(coalesce(p_comment,'')), ''),
        signature_meaning =
            case
                when v_decision = 'approved'
                    then 'MRB Approval: I approve the submitted MRB review package.'
                else 'MRB Approval: I reject the submitted MRB review package.'
            end,
        signed_by = v_email,
        signed_at = v_now
    where id = v_task.id;

    if v_decision = 'rejected' then
        update public.approval_tasks
        set
            status = 'cancelled',
            comments =
                'Cancelled because an MRB reviewer rejected the current MRB approval package.'
        where entity_type = 'ncmr'
          and entity_id = v_task.entity_id
          and approval_cycle_id = v_current_cycle_id
          and approval_cycle_state = 'active'
          and task_type in ('mrb_approval','ncmr_mrb_approval','ncmr_mrb_review')
          and status = 'pending'
          and id <> v_task.id;

        get diagnostics v_cancelled = row_count;
    end if;

    select
        coalesce(bool_and(lower(coalesce(t.status,'')) = 'approved'), false),
        coalesce(
            array_agg(lower(trim(t.assigned_to_email)))
                filter (where lower(coalesce(t.status,'')) = 'approved'),
            array[]::text[]
        )
      into v_all_approved, v_reviewer_emails
    from public.approval_tasks t
    where t.entity_type = 'ncmr'
      and t.entity_id = v_task.entity_id
      and t.approval_cycle_id = v_current_cycle_id
      and t.approval_cycle_state = 'active'
      and t.task_type in ('mrb_approval','ncmr_mrb_approval','ncmr_mrb_review')
      and coalesce(t.required,true) = true
      and lower(coalesce(t.status,'')) not in ('cancelled','obsolete');

    return jsonb_build_object(
        'task_id', v_task.id,
        'ncmr_id', v_task.entity_id,
        'approval_cycle_id', v_current_cycle_id,
        'decision', v_decision,
        'decided_by', v_email,
        'sibling_tasks_cancelled', v_cancelled,
        'all_required_approved', v_all_approved,
        'approved_reviewer_emails', to_jsonb(v_reviewer_emails)
    );
end;
$function$
;
