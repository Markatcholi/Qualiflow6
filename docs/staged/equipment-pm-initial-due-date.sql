-- Initialize missing preventive-maintenance due dates from the latest completed preventive record.
-- Keep existing schedule dates, authorization checks and reminder rules unchanged.
CREATE OR REPLACE FUNCTION public.qualisphere_save_equipment_schedule(p_schedule_id uuid, p_schedule jsonb, p_rules jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_input public.equipment_schedule_configurations;
  v_schedule_id uuid;
  v_equipment public.equipment;
  v_pm_initial_due date;
  v_email text := lower(trim(auth.jwt()->>'email'));
begin
  if auth.uid() is null or coalesce(v_email, '') = '' then
    raise exception 'Authentication required';
  end if;
  v_input := jsonb_populate_record(null::public.equipment_schedule_configurations, p_schedule);
  v_input.created_by := v_email;

  select e.* into v_equipment from public.equipment e
  where e.id = v_input.equipment_id and e.tenant_id = v_input.tenant_id
  for update;
  if not found or v_equipment.record_status = 'pending_release' or exists (
    select 1 from public.equipment_release_requests r
    where r.equipment_id = v_equipment.id and r.status = 'pending'
  ) then
    raise exception 'Equipment is unavailable for schedule configuration';
  end if;

  if public.qualisphere_equipment_enforcement_enabled(v_input.tenant_id) then
    if not public.qualisphere_equipment_can_operate(v_input.tenant_id,v_input.equipment_id,'equipment.configure',false) then
      raise exception 'Equipment schedule configuration permission is required' using errcode='42501';
    end if;
  elsif not (
    coalesce(v_equipment.record_status = 'draft' and lower(trim(v_equipment.owner_email)) = v_email, false)
    or exists (
      select 1 from public.equipment_governance_members g
      where g.tenant_id = v_input.tenant_id and lower(g.user_email) = v_email
        and g.is_active and g.role = 'coordinator'
    )
    or coalesce((public.get_equipment_company_authority(v_input.tenant_id, v_email)->>'is_equipment_coordinator')::boolean, false)
  ) then
    raise exception 'Equipment schedule configuration requires coordinator access';
  end if;

  if v_input.activity_type is null or v_input.activity_type not in ('calibration', 'preventive_maintenance') then
    raise exception 'Invalid Equipment schedule activity';
  end if;

  if v_input.activity_type = 'preventive_maintenance' then
    -- Do not use an older event when the most recent completed record has no next date.
    select case when m.next_nominal_due_date >= m.performed_date
                then m.next_nominal_due_date end
      into v_pm_initial_due
    from public.equipment_maintenance_events m
    where m.tenant_id = v_input.tenant_id
      and m.equipment_id = v_input.equipment_id
      and m.maintenance_type = 'preventive'
      and m.status = 'completed'
      and m.performed_date is not null
    order by m.performed_date desc, m.created_at desc, m.id desc
    limit 1;
    if v_input.nominal_due_date is null and v_input.hard_due_date is null then
      v_input.nominal_due_date := v_pm_initial_due;
      v_input.hard_due_date := v_pm_initial_due;
    end if;
  end if;

  if p_schedule_id is null then
    insert into public.equipment_schedule_configurations (
      tenant_id, equipment_id, activity_type, is_active, frequency_value,
      frequency_unit, schedule_mode, nominal_due_date, scheduled_service_date, hard_due_date,
      early_window_days, late_window_days, equipment_family, max_events_per_day, max_events_per_week,
      provider_type, provider_name, procedure_document_number, procedure_revision, overdue_use_action,
      created_by
    ) values (
      v_input.tenant_id, v_input.equipment_id, v_input.activity_type,
      v_input.is_active, v_input.frequency_value, v_input.frequency_unit,
      v_input.schedule_mode, v_input.nominal_due_date, v_input.scheduled_service_date,
      v_input.hard_due_date, v_input.early_window_days, v_input.late_window_days,
      v_input.equipment_family, v_input.max_events_per_day, v_input.max_events_per_week,
      v_input.provider_type, v_input.provider_name, v_input.procedure_document_number,
      v_input.procedure_revision, v_input.overdue_use_action, v_input.created_by
    ) returning id into v_schedule_id;
  else
    update public.equipment_schedule_configurations s
    set is_active = v_input.is_active,
        frequency_value = v_input.frequency_value,
        frequency_unit = v_input.frequency_unit,
        schedule_mode = v_input.schedule_mode,
        nominal_due_date = case
          when s.activity_type = 'preventive_maintenance'
            and s.nominal_due_date is null and s.hard_due_date is null
          then v_pm_initial_due else s.nominal_due_date end,
        hard_due_date = case
          when s.activity_type = 'preventive_maintenance'
            and s.nominal_due_date is null and s.hard_due_date is null
          then v_pm_initial_due else s.hard_due_date end,
        scheduled_service_date = v_input.scheduled_service_date,
        early_window_days = v_input.early_window_days,
        late_window_days = v_input.late_window_days,
        equipment_family = v_input.equipment_family,
        max_events_per_day = v_input.max_events_per_day,
        max_events_per_week = v_input.max_events_per_week,
        provider_type = v_input.provider_type,
        provider_name = v_input.provider_name,
        overdue_use_action = v_input.overdue_use_action,
        created_by = v_input.created_by,
        procedure_document_number = case when p_schedule ? 'procedure_document_number' then v_input.procedure_document_number else s.procedure_document_number end,
        procedure_revision = case when p_schedule ? 'procedure_revision' then v_input.procedure_revision else s.procedure_revision end
    where s.id = p_schedule_id and s.tenant_id = v_input.tenant_id
      and s.equipment_id = v_input.equipment_id and s.activity_type = v_input.activity_type
    returning s.id into v_schedule_id;
    if not found then raise exception 'Equipment schedule is unavailable'; end if;
  end if;

  delete from public.equipment_schedule_notifications
  where schedule_configuration_id = v_schedule_id and tenant_id = v_input.tenant_id
    and is_enabled;

  insert into public.equipment_schedule_notifications (
    tenant_id, schedule_configuration_id, days_before_due, is_enabled,
    recipient_type, recipient_email, notification_type, created_by
  )
  select v_input.tenant_id, v_schedule_id, r.days_before_due, true,
         r.recipient_type, nullif(lower(trim(r.recipient_email)), ''), r.notification_type, v_email
  from jsonb_to_recordset(p_rules) as r(
    days_before_due integer, recipient_type text, recipient_email text, notification_type text
  )
  on conflict (schedule_configuration_id, days_before_due, recipient_type, recipient_email)
  do update set is_enabled = true, notification_type = excluded.notification_type;
end;
$function$;
