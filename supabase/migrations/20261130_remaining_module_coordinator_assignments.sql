create or replace function public.qualisphere_reassign_module_work(
  p_entity_type text,
  p_record_id uuid,
  p_previous_assignee text,
  p_assignee_email text,
  p_reason text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor text := lower(trim(auth.jwt()->>'email'));
  assignee text := lower(trim(p_assignee_email));
  reason text := trim(p_reason);
  record_table text;
  assignee_column text;
  module_code text;
  record_data jsonb;
  company_id uuid;
  record_status text;
  previous_assignee text;
begin
  if auth.uid() is null or coalesce(actor, '') = '' then
    raise exception 'Sign in to assign module work.';
  end if;
  if coalesce(assignee, '') = '' or coalesce(length(reason), 0) not between 3 and 1000 then
    raise exception 'Enter an employee email and a reason of 3 to 1000 characters.';
  end if;

  -- These identifiers are fixed. The caller cannot select a table or write arbitrary fields.
  select mapping.record_table, mapping.assignee_column, mapping.module_code
    into record_table, assignee_column, module_code
  from (values
    ('audit', 'audits', 'owner_email', 'audit_management'),
    ('change_control', 'change_controls', 'owner_email', 'change_control'),
    ('complaint', 'complaints', 'investigator', 'complaints'),
    ('oos_oot', 'oos_oot_investigations', 'containment_owner', 'oos_oot'),
    ('scar', 'scars', 'effectiveness_owner', 'scar')
  ) as mapping(entity_type, record_table, assignee_column, module_code)
  where mapping.entity_type = p_entity_type;
  if not found then raise exception 'Unsupported workflow.'; end if;

  execute format('select to_jsonb(r) from public.%I r where id = $1 and public.qualisphere_can_coordinate_module(tenant_id, $2) for update', record_table)
    into record_data using p_record_id, module_code;
  if record_data is null then raise exception 'Module Coordinator or QMS Administrator access is required.'; end if;

  company_id := (record_data->>'tenant_id')::uuid;
  record_status := lower(trim(coalesce(record_data->>'status', '')));
  if (record_data->>'is_locked')::boolean is true
    or record_data->>'closed_at' is not null
    or record_status in ('closed', 'cancelled', 'canceled', 'completed', 'finalized', 'obsolete', 'implemented', 'withdrawn', 'pending_closure_approval', 'pending_approval', 'closure_approval')
    or lower(record_data->>'closure_approval_status') = 'pending'
    or lower(record_data->>'scar_status') in ('closed', 'completed', 'cancelled', 'canceled')
  then
    raise exception 'Assignments cannot change on closed, locked, or submitted records.';
  end if;

  if p_entity_type = 'audit' and exists (
    select 1 from public.approval_tasks
    where entity_type = 'audit' and entity_id = p_record_id
      and task_type = 'audit_closure_rework' and status = 'pending'
  ) then
    raise exception 'Finish the assigned audit closure rework before changing the audit owner.';
  end if;

  previous_assignee := record_data->>assignee_column;
  if previous_assignee is distinct from p_previous_assignee then
    raise exception 'The assignment changed. Refresh the record and try again.';
  end if;
  if lower(trim(previous_assignee)) = assignee then
    raise exception 'Select a different employee.';
  end if;

  if not exists (
    select 1 from public.tenant_memberships m
    join public.tenants t on t.id = m.tenant_id
    where m.tenant_id = company_id
      and lower(trim(m.user_email)) = assignee
      and m.membership_status = 'active'
      and (not t.is_internal or exists (
        select 1 from public.user_roles r
        where lower(trim(r.user_email)) = assignee and r.account_status = 'active'
      ))
  ) then raise exception 'Select an active employee in this company.'; end if;

  execute format('update public.%I set %I = $1 where id = $2 and tenant_id = $3', record_table, assignee_column)
    using assignee, p_record_id, company_id;

  insert into public.audit_logs (tenant_id, entity_type, entity_id, action, details, user_email)
  values (company_id, p_entity_type, p_record_id, 'module_work_reassigned',
    format('%s changed from %s to %s. Reason: %s', replace(assignee_column, '_', ' '),
      coalesce(nullif(previous_assignee, ''), 'unassigned'), assignee, reason), actor);
end;
$$;

revoke all on function public.qualisphere_reassign_module_work(text, uuid, text, text, text) from public, anon;
grant execute on function public.qualisphere_reassign_module_work(text, uuid, text, text, text) to authenticated;
