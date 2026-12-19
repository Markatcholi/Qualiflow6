-- Staged customer NCMR rollout. Existing customer companies remain on a migration
-- hold until their administrators assign roles. Every newly created company inherits
-- the starter permission map and defaults to enforcement automatically.
begin;
create table public.ncmr_permission_rollout_holds(
 tenant_id uuid primary key references public.tenants(id) on delete cascade,
 created_at timestamptz not null default now()
);
alter table public.ncmr_permission_rollout_holds enable row level security;
revoke all on table public.ncmr_permission_rollout_holds from public,anon,authenticated;
insert into public.ncmr_permission_rollout_holds(tenant_id)
select id from public.tenants where not is_internal on conflict do nothing;
create or replace function public.qualisphere_ncmr_enforcement_enabled(p_tenant_id uuid)
returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.tenants t where t.id=p_tenant_id and
 (t.is_internal or not exists(select 1 from public.ncmr_permission_rollout_holds h where h.tenant_id=t.id)));
$$;
revoke all on function public.qualisphere_ncmr_enforcement_enabled(uuid) from public,anon;
grant execute on function public.qualisphere_ncmr_enforcement_enabled(uuid) to authenticated;

-- Seed the missing standard preset, not the Internal account's customized roles.
insert into public.starter_role_functional_permissions(role_code,permission_code)
select 'ncmr_technical_collaborator',p.code from public.functional_permissions p
where p.code in ('ncmr.task.technical','ncmr.view')
on conflict(role_code,permission_code) do nothing;

-- Existing customer role definitions are never modified. Add only a missing
-- standard role with its starter permissions, retaining any customer custom role.
with inserted as (
 insert into public.customer_roles(tenant_id,role_name,description,is_active,category)
 select t.id,r.label,r.description,true,r.category from public.tenants t
 cross join public.security_roles r where not t.is_internal and r.code='ncmr_technical_collaborator'
 on conflict(tenant_id,role_name) do nothing returning id,tenant_id
)
insert into public.customer_role_permissions(tenant_id,role_id,permission_code)
select i.tenant_id,i.id,p.permission_code from inserted i
join public.starter_role_functional_permissions p on p.role_code='ncmr_technical_collaborator'
on conflict(role_id,permission_code) do nothing;

-- Use the company employee registry, not a global Internal-only user table.
create or replace function public.qualisphere_ncmr_registered_employee(p_ncmr_id uuid,p_email text)
returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.ncmrs n join public.tenants t on t.id=n.tenant_id
 join public.tenant_memberships m on m.tenant_id=t.id and m.membership_status='active'
 join auth.users a on lower(trim(a.email))=lower(trim(m.user_email))
 where n.id=p_ncmr_id and t.status='active' and lower(trim(a.email))=lower(trim(p_email))
 and ((t.is_internal and exists(select 1 from public.user_roles u where lower(trim(u.user_email))=lower(trim(a.email)) and lower(coalesce(u.account_status,'active'))='active'))
 or (not t.is_internal and not exists(select 1 from public.tenant_user_profiles u where u.tenant_id=t.id and lower(trim(u.user_email))=lower(trim(a.email)) and u.account_status is distinct from 'active'))));
$$;
revoke all on function public.qualisphere_ncmr_registered_employee(uuid,text) from public,anon,authenticated;

create or replace function public.qualisphere_ncmr_employee_directory(p_ncmr_id uuid)
returns table(user_email text,job_title text,department text,account_status text)
language sql stable security definer set search_path='' as $$
 select distinct lower(trim(a.email)),case when t.is_internal then iu.job_title else cu.job_title end,
 case when t.is_internal then iu.department else cu.department end,'active'::text
 from public.ncmrs n join public.tenants t on t.id=n.tenant_id
 join public.tenant_memberships m on m.tenant_id=t.id and m.membership_status='active'
 join auth.users a on lower(trim(a.email))=lower(trim(m.user_email))
 left join public.user_roles iu on t.is_internal and lower(trim(iu.user_email))=lower(trim(a.email))
 left join public.tenant_user_profiles cu on not t.is_internal and cu.tenant_id=t.id and lower(trim(cu.user_email))=lower(trim(a.email))
 where n.id=p_ncmr_id and public.qualisphere_can_access_ncmr(n.id)
 and public.qualisphere_ncmr_registered_employee(n.id,a.email)
 order by 1;
$$;
revoke all on function public.qualisphere_ncmr_employee_directory(uuid) from public,anon;
grant execute on function public.qualisphere_ncmr_employee_directory(uuid) to authenticated;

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

    if not public.qualisphere_ncmr_registered_employee(p_ncmr_id,v_assignee) then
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
$function$;

CREATE OR REPLACE FUNCTION public.ncmr_create_mrb_approval_package(p_ncmr_id uuid, p_tasks jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
    v_email text := public.qualisphere_current_user_email();
    v_item jsonb;
    v_assignee text;
    v_function text;
    v_comments text;
    v_task_title text;
    v_due_date date;
    v_required boolean;
    v_inserted jsonb := '[]'::jsonb;
    v_task public.approval_tasks%rowtype;
    v_new_cycle_id uuid := gen_random_uuid();
    v_existing_cycle_id uuid;
    v_existing_active_count integer := 0;
begin
    if not public.qualisphere_can_govern_ncmr_tasks(p_ncmr_id) then
        raise exception 'Not authorized to create MRB approval tasks for this NCMR.';
    end if;

    if p_tasks is null
       or jsonb_typeof(p_tasks) <> 'array'
       or jsonb_array_length(p_tasks) = 0 then
        raise exception 'At least one MRB approval task is required.';
    end if;

    -- Lock the parent NCMR so two simultaneous submissions cannot create
    -- competing current cycles.
    select current_mrb_approval_cycle_id
      into v_existing_cycle_id
    from public.ncmrs
    where id = p_ncmr_id
    for update;

    if not found then
        raise exception 'NCMR not found.';
    end if;

    -- Only the explicit current ACTIVE cycle can block a duplicate submission.
    if v_existing_cycle_id is not null then
        select count(*)
          into v_existing_active_count
        from public.approval_tasks t
        where t.entity_type = 'ncmr'
          and t.entity_id::text = p_ncmr_id::text
          and t.task_type in ('mrb_approval','ncmr_mrb_approval','ncmr_mrb_review')
          and t.approval_cycle_id = v_existing_cycle_id
          and lower(coalesce(t.approval_cycle_state,'active')) = 'active'
          and lower(coalesce(t.status,'')) not in ('cancelled','obsolete');

        if v_existing_active_count > 0 then
            raise exception
                'This MRB package has already been submitted and has a current active approval cycle.';
        end if;

        -- A pointer with no active tasks is stale. Clear it before creating the
        -- new cycle rather than allowing historical data to become authority.
        update public.ncmrs
        set current_mrb_approval_cycle_id = null
        where id = p_ncmr_id;
    end if;

    -- Any legacy NULL-cycle MRB tasks are historical. Normalize them now so
    -- they can never interfere with the new approval cycle.
    update public.approval_tasks
    set approval_cycle_state = 'superseded'
    where entity_type = 'ncmr'
      and entity_id::text = p_ncmr_id::text
      and approval_cycle_id is null
      and task_type in ('mrb_approval','ncmr_mrb_approval','ncmr_mrb_review')
      and lower(coalesce(approval_cycle_state,'active')) <> 'superseded';

    -- Establish the new cycle before creating its reviewer tasks.
    update public.ncmrs
    set
        current_mrb_approval_cycle_id = v_new_cycle_id,
        review_status = 'pending_approval',
        mrb_approved_by = null,
        mrb_approved_at = null,
        mrb_signature_email_entered = null,
        mrb_signature_meaning = null
    where id = p_ncmr_id;

    for v_item in
        select value from jsonb_array_elements(p_tasks)
    loop
        v_assignee := lower(trim(coalesce(v_item ->> 'assigned_to_email','')));
        v_function := trim(coalesce(v_item ->> 'required_function',''));
        v_comments := nullif(trim(coalesce(v_item ->> 'comments','')), '');
        v_task_title := nullif(trim(coalesce(v_item ->> 'task_title','')), '');
        v_required := coalesce((v_item ->> 'required')::boolean, true);

        begin
            v_due_date := nullif(v_item ->> 'due_date','')::date;
        exception
            when invalid_text_representation then
                raise exception 'Invalid MRB approval due date for %.', v_assignee;
        end;

        if v_assignee = '' then
            raise exception 'MRB approver email is required.';
        end if;

        if v_function = '' then
            raise exception 'MRB approver function is required for %.', v_assignee;
        end if;

        if not public.qualisphere_ncmr_registered_employee(p_ncmr_id,v_assignee) then
            raise exception 'MRB approver % is not an active registered QualiSphere user.', v_assignee;
        end if;

        -- Prevent duplicate reviewer/function assignments inside this one
        -- newly-created current approval cycle.
        if exists (
            select 1
            from public.approval_tasks t
            where t.entity_type = 'ncmr'
              and t.entity_id::text = p_ncmr_id::text
              and t.approval_cycle_id = v_new_cycle_id
              and lower(coalesce(t.approval_cycle_state,'active')) = 'active'
              and t.task_type in ('mrb_approval','ncmr_mrb_approval','ncmr_mrb_review')
              and lower(trim(coalesce(t.assigned_to_email,''))) = v_assignee
              and coalesce(t.required_function,'') = v_function
        ) then
            raise exception
                'Duplicate MRB reviewer assignment in the current approval package: % / %.',
                v_function, v_assignee;
        end if;

        insert into public.approval_tasks (
            entity_type,
            entity_id,
            task_type,
            required_function,
            task_title,
            assigned_to_email,
            assigned_by_email,
            status,
            comments,
            due_date,
            required,
            approval_cycle_id,
            approval_cycle_state
        )
        values (
            'ncmr',
            p_ncmr_id,
            'mrb_approval',
            v_function,
            v_task_title,
            v_assignee,
            v_email,
            'pending',
            v_comments,
            v_due_date,
            v_required,
            v_new_cycle_id,
            'active'
        )
        returning * into v_task;

        v_inserted := v_inserted || to_jsonb(v_task);
    end loop;

    return v_inserted;
end;
$function$;

CREATE OR REPLACE FUNCTION public.ncmr_resubmit_returned_rework_task(p_task_id uuid, p_assigned_to_email text, p_due_date date, p_task_instructions text, p_assignment_attachments jsonb DEFAULT NULL::jsonb)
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

    if not public.qualisphere_ncmr_registered_employee(v_task.entity_id,v_assignee) then
        raise exception 'Rework assignee % is not an active registered QualiSphere user.', v_assignee;
    end if;

    update public.approval_tasks
    set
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
$function$;

CREATE OR REPLACE FUNCTION public.qualisphere_can_coordinate_module(p_tenant_id uuid, p_module_code text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select case when p_module_code='ncmr' and public.qualisphere_ncmr_enforcement_enabled(p_tenant_id)
    then 'ncmr.coordinate'=any(public.qualisphere_ncmr_permissions(p_tenant_id))
    else exists (
    select 1 from public.tenants t
    where t.id=p_tenant_id and t.status='active'
      and (t.is_internal or public.qualisphere_tenant_module_enabled(t.id,p_module_code))
      and (
        public.qualisphere_has_qms_authority(t.id,'qms_administrator')
        or exists (
          select 1 from public.qualisphere_module_coordinator_assignments(t.id) a
          where a.user_email=lower(trim(auth.jwt()->>'email'))
            and public.qualisphere_qms_coordinator_module(a.role_code)=p_module_code
            and public.qualisphere_has_qms_authority(t.id,a.role_code)
        )
      )
  ) end;
$function$;

CREATE OR REPLACE FUNCTION public.qualisphere_can_govern_ncmr_tasks(p_ncmr_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
    v_email text := public.qualisphere_current_user_email();
    v_owner text := '';
    v_authority jsonb := '{}'::jsonb;
begin
    if v_email = '' or p_ncmr_id is null then return false; end if;
    if not public.qualisphere_can_access_ncmr(p_ncmr_id) then return false; end if;
    select lower(trim(coalesce(owner, ''))) into v_owner from public.ncmrs where id = p_ncmr_id;
    if exists (select 1 from public.ncmrs n join public.tenants t on t.id=n.tenant_id and public.qualisphere_ncmr_enforcement_enabled(t.id) where n.id=p_ncmr_id) then
      return exists(select 1 from public.ncmrs n where n.id=p_ncmr_id and
        ('ncmr.coordinate'=any(public.qualisphere_ncmr_permissions(n.tenant_id))
          or (v_owner=v_email and 'ncmr.own'=any(public.qualisphere_ncmr_permissions(n.tenant_id)))));
    end if;
    if found and v_owner = v_email then return true; end if;
    if exists (
      select 1 from public.ncmrs n
      where n.id=p_ncmr_id and public.qualisphere_can_coordinate_module(n.tenant_id,'ncmr')
    ) then return true; end if;
    begin
        v_authority := coalesce(public.get_qualisphere_enterprise_authority(v_email), '{}'::jsonb);
    exception when others then
        v_authority := '{}'::jsonb;
    end;
    return coalesce((v_authority ->> 'is_admin')::boolean, false)
        or public.is_qms_governance_admin()
        or public.is_qualisphere_role_administrator();
end;
$function$;

CREATE OR REPLACE FUNCTION public.qualisphere_change_ncmr_owner(p_ncmr_id uuid, p_previous_owner text, p_new_owner text, p_issue_description text)
 RETURNS approval_tasks
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
 if exists(select 1 from public.tenants t where t.id=v_record.tenant_id and public.qualisphere_ncmr_enforcement_enabled(t.id))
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
$function$;

CREATE OR REPLACE FUNCTION public.qualisphere_guard_ncmr_child_function()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_id uuid; v_tenant uuid; v_permissions text[]; v_email text:=lower(trim(coalesce(auth.jwt()->>'email','')));
begin
 if tg_op='DELETE' then v_id:=old.ncmr_id::uuid; else v_id:=new.ncmr_id::uuid; end if;
 select n.tenant_id into v_tenant from public.ncmrs n join public.tenants t on t.id=n.tenant_id and public.qualisphere_ncmr_enforcement_enabled(t.id) where n.id=v_id;
 if v_tenant is null or auth.uid() is null then if tg_op='DELETE' then return old; else return new; end if; end if;
 if tg_op='UPDATE' and new.ncmr_id is distinct from old.ncmr_id then raise exception 'An NCMR child record cannot change parent.'; end if;
 if public.qualisphere_can_govern_ncmr_tasks(v_id) then if tg_op='DELETE' then return old; else return new; end if; end if;
 v_permissions:=public.qualisphere_ncmr_permissions(v_tenant);
 if tg_table_name='ncmr_affected_items' then
  if tg_op='INSERT' and 'ncmr.create'=any(v_permissions) then return new; end if;
  if tg_op='UPDATE' and 'ncmr.task.operational'=any(v_permissions)
    and (to_jsonb(new)-array['final_disposition_after_rework','final_rework_quantity_accepted','final_rework_quantity_rejected'])=(to_jsonb(old)-array['final_disposition_after_rework','final_rework_quantity_accepted','final_rework_quantity_rejected'])
    and exists(select 1 from public.approval_tasks a where a.entity_type='ncmr' and a.entity_id=v_id and a.task_type='rework_task' and a.status='pending' and lower(trim(a.assigned_to_email))=v_email)
  then return new; end if;
 elsif tg_table_name='ncmr_mrb_reviewers' and tg_op='UPDATE' and 'ncmr.mrb.approve'=any(v_permissions)
   and (to_jsonb(new)-array['approval_status','updated_at'])=(to_jsonb(old)-array['approval_status','updated_at'])
   and exists(select 1 from public.approval_tasks a join public.ncmrs n on n.id=a.entity_id and a.approval_cycle_id=n.current_mrb_approval_cycle_id where n.id=v_id and a.entity_type='ncmr' and a.task_type in ('mrb_approval','ncmr_mrb_approval','ncmr_mrb_review') and a.status='rejected' and a.approval_cycle_state='active' and lower(trim(a.assigned_to_email))=v_email)
 then return new;
 elsif tg_table_name='ncmr_comments' and tg_op='INSERT' and v_permissions && array['ncmr.create','ncmr.task.operational','ncmr.task.technical','ncmr.mrb.approve'] then return new;
 end if;
 raise exception 'Your NCMR functional permissions do not authorize this record change.';
end;
$function$;

CREATE OR REPLACE FUNCTION public.qualisphere_guard_ncmr_collaboration_participant()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_tenant uuid;
begin
 select n.tenant_id into v_tenant from public.collaboration_threads th
 join public.ncmrs n on n.id=th.record_id join public.tenants t on t.id=n.tenant_id and public.qualisphere_ncmr_enforcement_enabled(t.id)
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
$function$;

CREATE OR REPLACE FUNCTION public.qualisphere_guard_ncmr_collaboration_task()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_tenant uuid;
begin
 if new.entity_type is distinct from 'ncmr' or coalesce(new.task_type,'') not in ('collaboration_task','investigation_collaboration') then return new; end if;
 select n.tenant_id into v_tenant from public.ncmrs n join public.tenants t on t.id=n.tenant_id and public.qualisphere_ncmr_enforcement_enabled(t.id) where n.id=new.entity_id;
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
$function$;

CREATE OR REPLACE FUNCTION public.qualisphere_guard_ncmr_implementation_task()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_tenant uuid;
begin
 if new.entity_type is distinct from 'ncmr' or coalesce(new.task_type,'') not in ('correction_task','corrective_action_task') then return new; end if;
 select n.tenant_id into v_tenant from public.ncmrs n join public.tenants t on t.id=n.tenant_id and public.qualisphere_ncmr_enforcement_enabled(t.id) where n.id=new.entity_id;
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
$function$;

CREATE OR REPLACE FUNCTION public.qualisphere_guard_ncmr_initiation()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v_inspection_id uuid;
 v_actor_email text := lower(trim(coalesce(auth.jwt()->>'email','')));
begin
 if not exists (select 1 from public.tenants t where t.id=new.tenant_id and public.qualisphere_ncmr_enforcement_enabled(t.id)) then
   return new;
 end if;
 if auth.uid() is null then raise exception 'Authenticated initiator required'; end if;

 -- Preserve the established Receiving Inspection authorization and self-owner path.
 -- A text source label is not sufficient: verify the actual open inspection and
 -- supplier, same tenant, existing inspection permission, and authenticated owner.
 if new.linked_receiving_inspection_id is not null then
   if new.source_of_detection is distinct from 'Supplier / Receiving Inspection'
      or lower(trim(coalesce(new.owner,''))) <> v_actor_email
      or public.qualisphere_resolve_supplier_quality_tenant() is distinct from new.tenant_id
      or coalesce((public.qualisphere_receiving_inspection_permissions()->>'inspect')::boolean,false) is not true then
     raise exception 'Receiving Inspection permission or ownership validation failed';
   end if;
   select ri.id into v_inspection_id from public.receiving_inspections ri
   where ri.id=new.linked_receiving_inspection_id and ri.tenant_id=new.tenant_id
     and ri.supplier_id=new.supplier_id and not coalesce(ri.is_locked,false)
     and coalesce(ri.approval_status,'') not in ('approved','pending_approval')
     and ri.linked_ncmr_id is null
   for update;
   if v_inspection_id is null or exists (
     select 1 from public.ncmrs n where n.linked_receiving_inspection_id=v_inspection_id
       and n.tenant_id=new.tenant_id
   ) then
     raise exception 'An eligible unlinked Receiving Inspection is required';
   end if;
   return new;
 end if;

 if not ('ncmr.create'=any(public.qualisphere_ncmr_permissions(new.tenant_id))) then
   raise exception 'NCMR initiation permission is required';
 end if;
 if not public.qualisphere_ncmr_assignee_eligible(new.tenant_id,new.owner,'ncmr.own') then
   raise exception 'NCMR Owner must be an active employee with NCMR ownership permission in this company';
 end if;
 return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.qualisphere_guard_ncmr_owner_change()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if lower(trim(coalesce(new.owner,''))) is not distinct from lower(trim(coalesce(old.owner,''))) then
   return new;
 end if;
 if exists (select 1 from public.tenants t where t.id=old.tenant_id and public.qualisphere_ncmr_enforcement_enabled(t.id))
    and not public.qualisphere_ncmr_assignee_eligible(old.tenant_id,new.owner,'ncmr.own') then
   raise exception 'NCMR Owner must be an active employee with NCMR ownership permission in this company';
 end if;
 return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.qualisphere_guard_ncmr_remaining_tasks()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_tenant uuid; v_permission text; v_is_rework boolean;
begin
 if new.entity_type is distinct from 'ncmr' or coalesce(new.task_type,'') not in ('rework_task','mrb_approval','ncmr_mrb_approval','ncmr_mrb_review') then return new; end if;
 select n.tenant_id into v_tenant from public.ncmrs n join public.tenants t on t.id=n.tenant_id and public.qualisphere_ncmr_enforcement_enabled(t.id) where n.id=new.entity_id;
 if v_tenant is null then return new; end if;
 v_is_rework:=new.task_type='rework_task';
 v_permission:=case when v_is_rework then 'ncmr.task.operational' else 'ncmr.mrb.approve' end;
 if new.status='pending' and (tg_op='INSERT' or old.status is distinct from new.status or old.assigned_to_email is distinct from new.assigned_to_email or old.entity_id is distinct from new.entity_id or old.entity_type is distinct from new.entity_type or old.task_type is distinct from new.task_type) then
  if not public.qualisphere_ncmr_assignee_eligible(v_tenant,new.assigned_to_email,v_permission) then
   raise exception '%',case when v_is_rework then 'Rework assignees must be active employees with NCMR operational task permission in this company.' else 'MRB reviewers must be active employees with NCMR/MRB approval permission in this company.' end;
  end if;
 end if;
 if ((v_is_rework and new.status in ('completed','approved','returned')) or (not v_is_rework and new.status in ('approved','rejected','completed'))) and (tg_op='INSERT' or old.status is distinct from new.status) then
  if auth.uid() is null or lower(trim(coalesce(auth.jwt()->>'email',''))) <> lower(trim(coalesce(new.assigned_to_email,'')))
   or not (v_permission=any(public.qualisphere_ncmr_permissions(v_tenant)))
   or (tg_op='UPDATE' and (old.assigned_to_email is distinct from new.assigned_to_email or old.entity_id is distinct from new.entity_id or old.entity_type is distinct from new.entity_type or old.task_type is distinct from new.task_type)) then
   raise exception '%',case when v_is_rework then 'Only the assigned employee with NCMR operational task permission can complete or return this Rework task.' else 'Only the assigned employee with NCMR/MRB approval permission can approve or reject this MRB task.' end;
  end if;
 end if;
 return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.qualisphere_guard_ncmr_view_only_task_write()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_type text; v_id uuid; v_tenant uuid;
begin
 if tg_op='DELETE' then v_type:=old.entity_type; v_id:=old.entity_id;
 else v_type:=new.entity_type; v_id:=new.entity_id; end if;
 if v_type='ncmr' and auth.uid() is not null then
  select n.tenant_id into v_tenant from public.ncmrs n join public.tenants t on t.id=n.tenant_id and public.qualisphere_ncmr_enforcement_enabled(t.id) where n.id=v_id;
  if v_tenant is not null and not (public.qualisphere_ncmr_permissions(v_tenant) && array['ncmr.create','ncmr.own','ncmr.coordinate','ncmr.task.operational','ncmr.task.technical','ncmr.mrb.approve']) then
   raise exception 'View-only NCMR access does not authorize task changes.';
  end if;
 end if;
 if tg_op='DELETE' then return old; end if;
 return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.qualisphere_guard_ncmr_workflow_update()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_permissions text[];
begin
 if not exists(select 1 from public.tenants t where t.id=old.tenant_id and public.qualisphere_ncmr_enforcement_enabled(t.id)) then return new; end if;
 if auth.uid() is null then return new; end if;
 v_permissions:=public.qualisphere_ncmr_permissions(old.tenant_id);
 if 'ncmr.coordinate'=any(v_permissions) or ('ncmr.own'=any(v_permissions) and lower(trim(coalesce(old.owner,'')))=lower(trim(coalesce(auth.jwt()->>'email','')))) then return new; end if;
 if 'ncmr.create'=any(v_permissions) and (to_jsonb(new)-'initiation_attachments')=(to_jsonb(old)-'initiation_attachments') then return new; end if;
 if 'ncmr.mrb.approve'=any(v_permissions)
 and (to_jsonb(new)-array['review_status','mrb_approved_by','mrb_approved_at','mrb_signature_email_entered','mrb_signature_meaning'])=(to_jsonb(old)-array['review_status','mrb_approved_by','mrb_approved_at','mrb_signature_email_entered','mrb_signature_meaning'])
 and exists(select 1 from public.approval_tasks a where a.entity_type='ncmr' and a.entity_id=old.id
   and a.task_type in ('mrb_approval','ncmr_mrb_approval','ncmr_mrb_review') and a.approval_cycle_id=old.current_mrb_approval_cycle_id
   and a.approval_cycle_state='active' and lower(trim(a.assigned_to_email))=lower(trim(auth.jwt()->>'email'))
   and a.status in ('approved','rejected') and lower(trim(a.signed_by))=lower(trim(auth.jwt()->>'email')))
 and ((new.review_status='approved' and not exists(select 1 from public.approval_tasks a where a.entity_type='ncmr' and a.entity_id=old.id and a.approval_cycle_id=old.current_mrb_approval_cycle_id and a.approval_cycle_state='active' and a.required is distinct from false and a.status not in ('approved','cancelled','obsolete')))
 or (new.review_status='rejected' and exists(select 1 from public.approval_tasks a where a.entity_type='ncmr' and a.entity_id=old.id and a.approval_cycle_id=old.current_mrb_approval_cycle_id and a.approval_cycle_state='active' and a.status='rejected'))) then return new; end if;
 raise exception 'Only the assigned NCMR owner with ownership permission or an authorized NCMR coordinator may update this workflow.';
end;
$function$;

CREATE OR REPLACE FUNCTION public.qualisphere_ncmr_can_view_tenant(p_tenant_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select exists(select 1 from public.tenants t where t.id=p_tenant_id and
  public.qualisphere_is_active_tenant_member(t.id)
  and public.qualisphere_tenant_module_enabled(t.id,'ncmr')
  and (not public.qualisphere_ncmr_enforcement_enabled(t.id) or 'ncmr.view'=any(public.qualisphere_ncmr_permissions(t.id))));
$function$;

CREATE OR REPLACE FUNCTION public.qualisphere_ncmr_functional_record_visible(p_ncmr_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select not exists(select 1 from public.ncmrs n join public.tenants t on t.id=n.tenant_id and public.qualisphere_ncmr_enforcement_enabled(t.id) where n.id=p_ncmr_id)
 or public.qualisphere_can_access_ncmr(p_ncmr_id);
$function$;

CREATE OR REPLACE FUNCTION public.qualisphere_validate_ncmr_collaborators(p_ncmr_id uuid, p_emails text[])
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_record public.ncmrs%rowtype;
begin
 if auth.uid() is null or not public.qualisphere_can_govern_ncmr_tasks(p_ncmr_id) then
  raise exception 'Not authorized to assign NCMR collaboration.';
 end if;
 select * into v_record from public.ncmrs where id=p_ncmr_id;
 if not found or coalesce(v_record.is_locked,false) or lower(coalesce(v_record.status,''))='closed' then
  raise exception 'NCMR is closed or unavailable.';
 end if;
 if exists(select 1 from public.tenants t where t.id=v_record.tenant_id and public.qualisphere_ncmr_enforcement_enabled(t.id))
 and exists(select 1 from unnest(coalesce(p_emails,array[]::text[])) e(email)
 where not public.qualisphere_ncmr_assignee_eligible(v_record.tenant_id,e.email,'ncmr.task.technical')) then
  raise exception 'Investigation collaborators must be active employees with NCMR technical task permission in this company.';
 end if;
end;
$function$;

CREATE OR REPLACE FUNCTION public.qualisphere_validate_ncmr_implementation_assignee(p_ncmr_id uuid, p_email text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_tenant uuid;
begin
 if auth.uid() is null or not public.qualisphere_can_govern_ncmr_tasks(p_ncmr_id) then
  raise exception 'Not authorized to assign NCMR implementation tasks.';
 end if;
 select n.tenant_id into v_tenant from public.ncmrs n
 join public.tenants t on t.id=n.tenant_id and public.qualisphere_ncmr_enforcement_enabled(t.id)
 where n.id=p_ncmr_id and not coalesce(n.is_locked,false) and lower(coalesce(n.status,''))<>'closed';
 if v_tenant is not null and not public.qualisphere_ncmr_assignee_eligible(v_tenant,p_email,'ncmr.task.technical') then
  raise exception 'Correction and corrective action assignees must be active employees with NCMR technical task permission in this company.';
 end if;
end;
$function$;

CREATE OR REPLACE FUNCTION public.qualisphere_validate_ncmr_implementation_completion(p_task_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_task public.approval_tasks%rowtype; v_tenant uuid;
begin
 select * into v_task from public.approval_tasks where id=p_task_id
  and entity_type='ncmr' and task_type in ('correction_task','corrective_action_task') and status='pending';
 if not found or auth.uid() is null or lower(trim(coalesce(auth.jwt()->>'email',''))) <> lower(trim(coalesce(v_task.assigned_to_email,''))) then
  raise exception 'Only the assigned employee can complete this active implementation task.';
 end if;
 select n.tenant_id into v_tenant from public.ncmrs n join public.tenants t on t.id=n.tenant_id and public.qualisphere_ncmr_enforcement_enabled(t.id) where n.id=v_task.entity_id;
 if v_tenant is not null and not ('ncmr.task.technical'=any(public.qualisphere_ncmr_permissions(v_tenant))) then
  raise exception 'Only the assigned employee with NCMR technical task permission can complete this implementation task.';
 end if;
end;
$function$;

CREATE OR REPLACE FUNCTION public.qualisphere_validate_ncmr_remaining_assignees(p_ncmr_id uuid, p_emails text[], p_task_type text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_tenant uuid; v_permission text;
begin
 if auth.uid() is null or not public.qualisphere_can_govern_ncmr_tasks(p_ncmr_id) then
  raise exception 'Not authorized to assign NCMR tasks.';
 end if;
 v_permission:=case p_task_type when 'rework_task' then 'ncmr.task.operational' when 'mrb_approval' then 'ncmr.mrb.approve' end;
 if v_permission is null then raise exception 'Unsupported NCMR task type.'; end if;
 select n.tenant_id into v_tenant from public.ncmrs n join public.tenants t on t.id=n.tenant_id and public.qualisphere_ncmr_enforcement_enabled(t.id) where n.id=p_ncmr_id;
 if v_tenant is not null and exists(select 1 from unnest(coalesce(p_emails,array[]::text[])) e(email)
   where not public.qualisphere_ncmr_assignee_eligible(v_tenant,e.email,v_permission)) then
  raise exception '%',case when p_task_type='rework_task' then 'Rework assignees must be active employees with NCMR operational task permission in this company.' else 'MRB reviewers must be active employees with NCMR/MRB approval permission in this company.' end;
 end if;
end;
$function$;

CREATE OR REPLACE FUNCTION public.qualisphere_validate_ncmr_rework_completion(p_task_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_task public.approval_tasks%rowtype; v_tenant uuid;
begin
 select * into v_task from public.approval_tasks where id=p_task_id and entity_type='ncmr' and task_type='rework_task' and status='pending';
 if not found or auth.uid() is null or lower(trim(coalesce(auth.jwt()->>'email',''))) <> lower(trim(coalesce(v_task.assigned_to_email,''))) then
  raise exception 'Only the assigned employee can complete or return this active Rework task.';
 end if;
 select n.tenant_id into v_tenant from public.ncmrs n join public.tenants t on t.id=n.tenant_id and public.qualisphere_ncmr_enforcement_enabled(t.id) where n.id=v_task.entity_id;
 if v_tenant is not null and not ('ncmr.task.operational'=any(public.qualisphere_ncmr_permissions(v_tenant))) then
  raise exception 'Only the assigned employee with NCMR operational task permission can complete or return this Rework task.';
 end if;
end;
$function$;

CREATE OR REPLACE FUNCTION public.qualisphere_ncmr_role_context(p_ncmr_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select jsonb_build_object('is_internal',t.is_internal,'enforcement_active',public.qualisphere_ncmr_enforcement_enabled(t.id),'permissions',public.qualisphere_ncmr_permissions(t.id))
 from public.ncmrs n join public.tenants t on t.id=n.tenant_id
 where n.id=p_ncmr_id and public.qualisphere_can_access_ncmr(n.id);
$function$;
CREATE OR REPLACE FUNCTION public.qualisphere_ncmr_assignee_eligible(p_tenant_id uuid, p_email text, p_permission text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 with candidate as (
  select t.id,t.is_internal,lower(trim(u.email)) email
  from public.tenants t
  join public.tenant_memberships m on m.tenant_id=t.id and m.membership_status='active'
  join auth.users u on lower(trim(u.email))=lower(trim(m.user_email))
  where t.id=p_tenant_id and t.status='active'
    and lower(trim(u.email))=lower(trim(p_email))
    and public.qualisphere_tenant_module_enabled(t.id,'ncmr')
   and (t.is_internal or not exists(select 1 from public.tenant_user_profiles p where p.tenant_id=t.id and lower(trim(p.user_email))=lower(trim(u.email)) and p.account_status is distinct from 'active'))
    and (not t.is_internal or exists (
      select 1 from public.user_roles r where lower(trim(r.user_email))=lower(trim(u.email))
        and r.account_status='active'))
 ), permissions as (
  select p.permission_code from candidate c
  join public.user_security_roles a on lower(trim(a.user_email))=c.email
  join public.security_roles r on r.code=a.role_code and r.is_active and r.is_assignable
  join public.internal_role_functional_permissions p on p.role_code=r.code
  where c.is_internal
  union
  select p.permission_code from candidate c
  join public.tenant_user_role_assignments a on a.tenant_id=c.id and a.is_active
    and lower(trim(a.user_email))=c.email
  join public.customer_roles r on r.id=a.role_id and r.tenant_id=c.id and r.is_active
  join public.customer_role_permissions p on p.role_id=r.id and p.tenant_id=c.id
  where not c.is_internal
 )
 select exists(select 1 from permissions p join public.functional_permissions f on f.code=p.permission_code
 where f.module_code='ncmr' and p.permission_code=p_permission);
$function$;

CREATE OR REPLACE FUNCTION public.qualisphere_ncmr_permissions(p_tenant_id uuid)
 RETURNS text[]
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
with actor as (
 select t.id,t.is_internal,lower(trim(u.email)) as email
 from public.tenants t
 join auth.users u on u.id=auth.uid()
 join public.tenant_memberships m on m.tenant_id=t.id
   and lower(trim(m.user_email))=lower(trim(u.email))
 where t.id=p_tenant_id and t.status='active'
   and m.membership_status='active'
   and lower(trim(u.email))=lower(trim(auth.jwt()->>'email'))
   and public.qualisphere_tenant_module_enabled(t.id,'ncmr')
   and (t.is_internal or not exists(select 1 from public.tenant_user_profiles p where p.tenant_id=t.id and lower(trim(p.user_email))=lower(trim(u.email)) and p.account_status is distinct from 'active'))
   and (not t.is_internal or exists (
     select 1 from public.user_roles r where lower(trim(r.user_email))=lower(trim(u.email))
       and r.account_status='active'))
), permissions as (
 select p.permission_code from actor a
 join public.user_security_roles s on lower(trim(s.user_email))=a.email
 join public.security_roles r on r.code=s.role_code and r.is_active and r.is_assignable
 join public.internal_role_functional_permissions p on p.role_code=r.code
 where a.is_internal
 union
 select p.permission_code from actor a
 join public.tenant_user_role_assignments s on s.tenant_id=a.id and s.is_active
   and lower(trim(s.user_email))=a.email
 join public.customer_roles r on r.id=s.role_id and r.tenant_id=a.id and r.is_active
 join public.customer_role_permissions p on p.role_id=r.id and p.tenant_id=a.id
 where not a.is_internal
)
select coalesce(array_agg(distinct p.permission_code order by p.permission_code),array[]::text[])
from permissions p join public.functional_permissions f on f.code=p.permission_code
where f.module_code='ncmr';
$function$;

alter policy ncmrs_functional_delete on public.ncmrs using
 (not public.qualisphere_ncmr_enforcement_enabled(tenant_id) or public.qualisphere_can_govern_ncmr_tasks(id));
commit;
