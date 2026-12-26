-- Equipment service functional permissions. Dormant until explicit company activation.
begin;
create or replace function public.qualisphere_equipment_can_operate(p_tenant_id uuid,p_equipment_id uuid,p_permission text,p_released_service boolean)
returns boolean language sql stable security definer set search_path=''
as $$
  select auth.uid() is not null and p_permission in ('equipment.configure','equipment.calibrate','equipment.maintain','equipment.qualify')
     and exists (
       select 1 from public.equipment e
       where e.id=p_equipment_id and e.tenant_id=p_tenant_id
         and e.record_status <> 'pending_release'
         and not exists(select 1 from public.equipment_release_requests r where r.equipment_id=e.id and r.status='pending')
         and public.qualisphere_equipment_permissions(e.tenant_id) @> array['equipment.view',p_permission]
         and (
           'equipment.coordinate'=any(public.qualisphere_equipment_permissions(e.tenant_id))
           or ('equipment.own'=any(public.qualisphere_equipment_permissions(e.tenant_id))
               and lower(trim(e.owner_email))=lower(trim(auth.jwt()->>'email'))
               and (e.record_status='draft' or (p_released_service and e.record_status='released'
                 and ((p_permission='equipment.calibrate' and e.calibration_required) or (p_permission='equipment.maintain' and e.preventive_maintenance_required)))))
         )
     );
$$;
revoke all on function public.qualisphere_equipment_can_operate(uuid,uuid,text,boolean) from public,anon;
grant execute on function public.qualisphere_equipment_can_operate(uuid,uuid,text,boolean) to authenticated;

-- Preserve the old service policies for unactivated companies, and evaluate the
-- specific operation's permission for activated companies.
drop policy if exists equipment_calibration_execution_insert on public.equipment_calibration_events;
create policy equipment_calibration_execution_insert on public.equipment_calibration_events as restrictive for insert to authenticated with check (case when public.qualisphere_equipment_enforcement_enabled(tenant_id) then public.qualisphere_equipment_can_operate(tenant_id,equipment_id,'equipment.calibrate',(event_source = 'scheduled' and exists(select 1 from public.equipment_schedule_configurations s where s.id=equipment_calibration_events.schedule_configuration_id and s.equipment_id=equipment_calibration_events.equipment_id and s.tenant_id=equipment_calibration_events.tenant_id and s.activity_type='calibration' and s.is_active and s.nominal_due_date is not distinct from equipment_calibration_events.nominal_due_date))) else public.qualisphere_can_record_equipment_service(tenant_id,equipment_id,(event_source = 'scheduled' and exists(select 1 from public.equipment_schedule_configurations s where s.id=equipment_calibration_events.schedule_configuration_id and s.equipment_id=equipment_calibration_events.equipment_id and s.tenant_id=equipment_calibration_events.tenant_id and s.activity_type='calibration' and s.is_active and s.nominal_due_date is not distinct from equipment_calibration_events.nominal_due_date))) end);
drop policy if exists equipment_calibration_execution_update on public.equipment_calibration_events;
create policy equipment_calibration_execution_update on public.equipment_calibration_events as restrictive for update to authenticated using (case when public.qualisphere_equipment_enforcement_enabled(tenant_id) then public.qualisphere_equipment_can_operate(tenant_id,equipment_id,'equipment.calibrate',false) else public.qualisphere_can_record_equipment_service(tenant_id,equipment_id,false) end) with check (case when public.qualisphere_equipment_enforcement_enabled(tenant_id) then public.qualisphere_equipment_can_operate(tenant_id,equipment_id,'equipment.calibrate',false) else public.qualisphere_can_record_equipment_service(tenant_id,equipment_id,false) end);
drop policy if exists equipment_maintenance_execution_insert on public.equipment_maintenance_events;
create policy equipment_maintenance_execution_insert on public.equipment_maintenance_events as restrictive for insert to authenticated with check (case when public.qualisphere_equipment_enforcement_enabled(tenant_id) then public.qualisphere_equipment_can_operate(tenant_id,equipment_id,'equipment.maintain',(maintenance_type = 'preventive' and exists(select 1 from public.equipment_schedule_configurations s where s.id=equipment_maintenance_events.schedule_configuration_id and s.equipment_id=equipment_maintenance_events.equipment_id and s.tenant_id=equipment_maintenance_events.tenant_id and s.activity_type='preventive_maintenance' and s.is_active and s.nominal_due_date is not distinct from equipment_maintenance_events.nominal_due_date))) else public.qualisphere_can_record_equipment_service(tenant_id,equipment_id,(maintenance_type = 'preventive' and exists(select 1 from public.equipment_schedule_configurations s where s.id=equipment_maintenance_events.schedule_configuration_id and s.equipment_id=equipment_maintenance_events.equipment_id and s.tenant_id=equipment_maintenance_events.tenant_id and s.activity_type='preventive_maintenance' and s.is_active and s.nominal_due_date is not distinct from equipment_maintenance_events.nominal_due_date))) end);
drop policy if exists equipment_maintenance_execution_update on public.equipment_maintenance_events;
create policy equipment_maintenance_execution_update on public.equipment_maintenance_events as restrictive for update to authenticated using (case when public.qualisphere_equipment_enforcement_enabled(tenant_id) then public.qualisphere_equipment_can_operate(tenant_id,equipment_id,'equipment.maintain',false) else public.qualisphere_can_record_equipment_service(tenant_id,equipment_id,false) end) with check (case when public.qualisphere_equipment_enforcement_enabled(tenant_id) then public.qualisphere_equipment_can_operate(tenant_id,equipment_id,'equipment.maintain',false) else public.qualisphere_can_record_equipment_service(tenant_id,equipment_id,false) end);
-- The activation lookup must be callable by authenticated RLS expressions.
grant execute on function public.qualisphere_equipment_enforcement_enabled(uuid) to authenticated;
CREATE OR REPLACE FUNCTION public.qualisphere_save_equipment_schedule(p_schedule_id uuid, p_schedule jsonb, p_rules jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_input public.equipment_schedule_configurations;
  v_schedule_id uuid;
  v_equipment public.equipment;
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
CREATE OR REPLACE FUNCTION public.qualisphere_complete_equipment_task()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_actor text := lower(trim(auth.jwt()->>'email'));
begin
  if new.status <> 'completed' or new.performed_date is null
    or new.nominal_due_date is null or new.schedule_configuration_id is null then
    return new;
  end if;
  if tg_table_name='equipment_maintenance_events' then
    if new.maintenance_type <> 'preventive' then return new; end if;
  end if;
  if v_actor is null or not exists (
    select 1 from public.equipment e
    where e.id=new.equipment_id and e.tenant_id=new.tenant_id and e.record_status='released'
      and not exists (select 1 from public.equipment_release_requests r where r.equipment_id=e.id and r.status='pending')
      and (case when public.qualisphere_equipment_enforcement_enabled(e.tenant_id) then
        public.qualisphere_equipment_can_operate(e.tenant_id,e.id,
          case when tg_table_name='equipment_calibration_events' then 'equipment.calibrate' else 'equipment.maintain' end,true)
        else (exists (select 1 from public.qualisphere_equipment_coordinators(e.tenant_id) c where c.email=v_actor)
        or (lower(trim(e.owner_email))=v_actor and exists (select 1 from public.tenant_memberships m
          where m.tenant_id=e.tenant_id and lower(trim(m.user_email))=v_actor and m.membership_status='active'))) end)
  ) then return new; end if;

  perform 1 from public.equipment_schedule_configurations s
    where s.id=new.schedule_configuration_id and s.equipment_id=new.equipment_id
      and s.tenant_id=new.tenant_id
      and s.activity_type=case when tg_table_name='equipment_calibration_events' then 'calibration' else 'preventive_maintenance' end
    for no key update;
  if not found then return new; end if;

  update public.equipment_execution_tasks
  set status='completed', completed_event_id=new.id, completed_by_email=v_actor, completed_at=now()
  where schedule_id=new.schedule_configuration_id and tenant_id=new.tenant_id
    and equipment_id=new.equipment_id and due_date=new.nominal_due_date and status='pending';

  update public.notifications
  set delivery_status='not_required'
  where related_module='equipment' and related_record_id=new.equipment_id
    and created_by='equipment_scheduler' and notification_type='equipment_schedule_reminder'
    and (delivery_status is null or delivery_status='pending')
    and deduplication_key like new.tenant_id::text||':'||new.schedule_configuration_id::text||':'||new.nominal_due_date::text||':%';
  return new;
end;
$function$;

create or replace function public.qualisphere_guard_equipment_service()
returns trigger language plpgsql security definer set search_path=''
as $$
declare
  v jsonb;
  previous jsonb;
  tenant uuid;
  equipment uuid;
  schedule_id uuid;
  parent_event uuid;
  action text;
  scheduled boolean := false;
  can_config boolean := false;
  actor text := lower(trim(auth.jwt()->>'email'));
  schedule_row public.equipment_schedule_configurations;
  maintenance_row public.equipment_maintenance_events;
  event_date date;
  expected_due date;
  expected_hard date;
begin
  if tg_op='DELETE' then v:=to_jsonb(old); else v:=to_jsonb(new); end if;
  tenant:=(v->>'tenant_id')::uuid;
  if auth.uid() is null then if tg_op='DELETE' then return old; else return new; end if; end if;
  if tg_op='UPDATE' then
    previous:=to_jsonb(old);
    if public.qualisphere_equipment_enforcement_enabled((previous->>'tenant_id')::uuid)
       or public.qualisphere_equipment_enforcement_enabled(tenant) then
      if (v->'tenant_id',v->'id',v->'equipment_id',v->'schedule_configuration_id',v->'maintenance_event_id',v->'activity_type')
         is distinct from
         (previous->'tenant_id',previous->'id',previous->'equipment_id',previous->'schedule_configuration_id',previous->'maintenance_event_id',previous->'activity_type') then
        raise exception 'Equipment service record identity cannot be changed' using errcode='42501';
      end if;
    end if;
  end if;
  if not public.qualisphere_equipment_enforcement_enabled(tenant) then
    if tg_op='DELETE' then return old; else return new; end if;
  end if;
  equipment:=(v->>'equipment_id')::uuid;
  schedule_id:=(v->>'schedule_configuration_id')::uuid;
  if tg_table_name='equipment_schedule_notifications' then
    select s.* into schedule_row from public.equipment_schedule_configurations s where s.id=schedule_id and s.tenant_id=tenant;
    equipment:=schedule_row.equipment_id;
    action:='equipment.configure';
  elsif tg_table_name='equipment_schedule_configurations' then
    action:='equipment.configure';
    if tg_op='UPDATE' and not public.qualisphere_equipment_can_operate(tenant,equipment,action,false) then
      -- Only the existing due-date advance is permitted without configure authority.
      if (v - array['nominal_due_date','hard_due_date','scheduled_service_date','updated_at']) is distinct from
         (previous - array['nominal_due_date','hard_due_date','scheduled_service_date','updated_at'])
         or v->>'scheduled_service_date' is not null or not old.is_active then
        raise exception 'Equipment schedule configuration permission is required' using errcode='42501';
      end if;
      if old.activity_type='calibration' then
        action:='equipment.calibrate';
        select e.performed_date into event_date from public.equipment_calibration_events e
        where e.tenant_id=tenant and e.equipment_id=equipment and e.schedule_configuration_id=old.id
          and e.nominal_due_date is not distinct from old.nominal_due_date and e.status='completed' and e.event_source='scheduled'
          and lower(trim(e.created_by))=actor and e.next_nominal_due_date=new.nominal_due_date
        order by e.created_at desc limit 1;
      elsif old.activity_type='preventive_maintenance' then
        action:='equipment.maintain';
        select e.performed_date into event_date from public.equipment_maintenance_events e
        where e.tenant_id=tenant and e.equipment_id=equipment and e.schedule_configuration_id=old.id
          and e.nominal_due_date is not distinct from old.nominal_due_date and e.status='completed' and e.maintenance_type='preventive'
          and lower(trim(e.created_by))=actor and e.next_nominal_due_date=new.nominal_due_date
        order by e.created_at desc limit 1;
      else raise exception 'Invalid equipment schedule activity';
      end if;
      expected_due:=case old.frequency_unit when 'years' then (event_date+make_interval(years=>old.frequency_value))::date
        when 'months' then (event_date+make_interval(months=>old.frequency_value))::date
        when 'weeks' then event_date+7*old.frequency_value when 'days' then event_date+old.frequency_value else null end;
      expected_hard:=case when old.activity_type='calibration' then (date_trunc('month',expected_due)+interval '1 month - 1 day')::date
        else expected_due+greatest(0,coalesce(old.hard_due_date-old.nominal_due_date,0)) end;
      if expected_due is null or new.nominal_due_date is distinct from expected_due or new.hard_due_date is distinct from expected_hard then
        raise exception 'Schedule advancement must match the completed scheduled service' using errcode='42501';
      end if;
      scheduled:=true;
    end if;
  elsif tg_table_name='equipment_calibration_events' then
    action:='equipment.calibrate';
    if tg_op='INSERT' then
      scheduled:=v->>'event_source'='scheduled' and exists(select 1 from public.equipment_schedule_configurations s where s.id=schedule_id and s.tenant_id=tenant and s.equipment_id=equipment and s.activity_type='calibration' and s.is_active and s.nominal_due_date is not distinct from (v->>'nominal_due_date')::date);
    end if;
  elsif tg_table_name='equipment_maintenance_events' then
    action:='equipment.maintain';
    if tg_op='INSERT' then
      scheduled:=v->>'maintenance_type'='preventive' and exists(select 1 from public.equipment_schedule_configurations s where s.id=schedule_id and s.tenant_id=tenant and s.equipment_id=equipment and s.activity_type='preventive_maintenance' and s.is_active and s.nominal_due_date is not distinct from (v->>'nominal_due_date')::date);
    end if;
  elsif tg_table_name='equipment_qualification_events' then
    action:='equipment.qualify';
  elsif tg_table_name in ('equipment_maintenance_components','equipment_post_maintenance_assessments') then
    action:='equipment.maintain';
    parent_event:=(v->>'maintenance_event_id')::uuid;
    select e.* into maintenance_row from public.equipment_maintenance_events e where e.id=parent_event and e.tenant_id=tenant;
    if maintenance_row.id is null or (equipment is not null and equipment<>maintenance_row.equipment_id) then
      raise exception 'Maintenance event is unavailable' using errcode='42501';
    end if;
    equipment:=maintenance_row.equipment_id;
    scheduled:=tg_table_name='equipment_maintenance_components' and tg_op='INSERT' and maintenance_row.maintenance_type='preventive'
      and lower(trim(maintenance_row.created_by))=actor and exists(select 1 from public.equipment_schedule_configurations s
        where s.id=maintenance_row.schedule_configuration_id and s.tenant_id=tenant and s.equipment_id=equipment and s.is_active
        and s.nominal_due_date is not distinct from maintenance_row.nominal_due_date);
  end if;
  if tg_table_name in ('equipment_calibration_events','equipment_maintenance_events') and schedule_id is not null
    and not exists(select 1 from public.equipment_schedule_configurations sc where sc.id=schedule_id and sc.tenant_id=tenant
      and sc.equipment_id=equipment and sc.activity_type=case when tg_table_name='equipment_calibration_events' then 'calibration' else 'preventive_maintenance' end) then
    raise exception 'Equipment service schedule is unavailable' using errcode='42501';
  end if;
  if action is null or not public.qualisphere_equipment_can_operate(tenant,equipment,action,coalesce(scheduled,false)) then
    raise exception 'Assigned Equipment service permission is required' using errcode='42501';
  end if;
  if tg_table_name in ('equipment_calibration_events','equipment_maintenance_events','equipment_maintenance_components','equipment_post_maintenance_assessments') then
    can_config:=public.qualisphere_equipment_can_operate(tenant,equipment,'equipment.configure',false);
    if not can_config and not coalesce(scheduled,false) then raise exception 'Only scheduled service completion is permitted' using errcode='42501'; end if;
  end if;
  if tg_op='INSERT' and lower(trim(v->>'created_by')) is distinct from actor then
    raise exception 'Equipment service must be recorded by the authenticated user' using errcode='42501';
  end if;
  -- No new delete workflow for permanent event histories.
  if tg_op='DELETE' and tg_table_name in ('equipment_calibration_events','equipment_maintenance_events','equipment_qualification_events') then
    raise exception 'Equipment service history cannot be deleted' using errcode='42501';
  end if;
  if tg_op='DELETE' then return old; else return new; end if;
end $$;
revoke all on function public.qualisphere_guard_equipment_service() from public,anon,authenticated;
drop trigger if exists trg_zz_equipment_service_permission on public.equipment_schedule_configurations;
create trigger trg_zz_equipment_service_permission before insert or update or delete on public.equipment_schedule_configurations
for each row execute function public.qualisphere_guard_equipment_service();
drop policy if exists equipment_functional_view on public.equipment_schedule_configurations;
create policy equipment_functional_view on public.equipment_schedule_configurations as restrictive for select to authenticated using (public.qualisphere_equipment_can_view(tenant_id));
drop trigger if exists trg_zz_equipment_service_permission on public.equipment_schedule_notifications;
create trigger trg_zz_equipment_service_permission before insert or update or delete on public.equipment_schedule_notifications
for each row execute function public.qualisphere_guard_equipment_service();
drop policy if exists equipment_functional_view on public.equipment_schedule_notifications;
create policy equipment_functional_view on public.equipment_schedule_notifications as restrictive for select to authenticated using (public.qualisphere_equipment_can_view(tenant_id));
drop trigger if exists trg_zz_equipment_service_permission on public.equipment_calibration_events;
create trigger trg_zz_equipment_service_permission before insert or update or delete on public.equipment_calibration_events
for each row execute function public.qualisphere_guard_equipment_service();
drop policy if exists equipment_functional_view on public.equipment_calibration_events;
create policy equipment_functional_view on public.equipment_calibration_events as restrictive for select to authenticated using (public.qualisphere_equipment_can_view(tenant_id));
drop trigger if exists trg_zz_equipment_service_permission on public.equipment_maintenance_events;
create trigger trg_zz_equipment_service_permission before insert or update or delete on public.equipment_maintenance_events
for each row execute function public.qualisphere_guard_equipment_service();
drop policy if exists equipment_functional_view on public.equipment_maintenance_events;
create policy equipment_functional_view on public.equipment_maintenance_events as restrictive for select to authenticated using (public.qualisphere_equipment_can_view(tenant_id));
drop trigger if exists trg_zz_equipment_service_permission on public.equipment_maintenance_components;
create trigger trg_zz_equipment_service_permission before insert or update or delete on public.equipment_maintenance_components
for each row execute function public.qualisphere_guard_equipment_service();
drop policy if exists equipment_functional_view on public.equipment_maintenance_components;
create policy equipment_functional_view on public.equipment_maintenance_components as restrictive for select to authenticated using (public.qualisphere_equipment_can_view(tenant_id));
drop trigger if exists trg_zz_equipment_service_permission on public.equipment_post_maintenance_assessments;
create trigger trg_zz_equipment_service_permission before insert or update or delete on public.equipment_post_maintenance_assessments
for each row execute function public.qualisphere_guard_equipment_service();
drop policy if exists equipment_functional_view on public.equipment_post_maintenance_assessments;
create policy equipment_functional_view on public.equipment_post_maintenance_assessments as restrictive for select to authenticated using (public.qualisphere_equipment_can_view(tenant_id));
drop trigger if exists trg_zz_equipment_service_permission on public.equipment_qualification_events;
create trigger trg_zz_equipment_service_permission before insert or update or delete on public.equipment_qualification_events
for each row execute function public.qualisphere_guard_equipment_service();
drop policy if exists equipment_functional_view on public.equipment_qualification_events;
create policy equipment_functional_view on public.equipment_qualification_events as restrictive for select to authenticated using (public.qualisphere_equipment_can_view(tenant_id));
commit;
