-- Equipment related access and compatibility. Do not activate any company.
begin;
-- The candidate lookup is private and must work for background reconciliation without a JWT.
CREATE OR REPLACE FUNCTION public.qualisphere_equipment_assignee_eligible(p_tenant_id uuid, p_email text, p_permission text)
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
    and exists(select 1 from public.tenant_module_access ma where ma.tenant_id=t.id and ma.module_code='equipment' and ma.is_enabled)
   and (t.is_internal or exists(select 1 from public.tenant_user_profiles p where p.tenant_id=t.id and lower(trim(p.user_email))=lower(trim(u.email)) and p.account_status='active'))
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
 where f.module_code='equipment' and p.permission_code=p_permission)
 and exists(select 1 from permissions where permission_code='equipment.view');
$function$;
CREATE OR REPLACE FUNCTION public.qualisphere_equipment_coordinators(p_tenant_id uuid)
 RETURNS TABLE(email text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select distinct lower(trim(m.user_email))
  from public.tenant_memberships m
  join public.tenants t on t.id=m.tenant_id and t.status='active'
  where m.tenant_id=p_tenant_id and m.membership_status='active' and nullif(trim(m.user_email),'') is not null
    and (case when public.qualisphere_equipment_enforcement_enabled(t.id) then
      public.qualisphere_equipment_assignee_eligible(t.id,m.user_email,'equipment.coordinate')
      else (
      exists (select 1 from public.equipment_governance_members g
        where g.tenant_id=t.id and lower(trim(g.user_email))=lower(trim(m.user_email))
          and g.is_active and g.role='coordinator')
      or exists (select 1 from public.qualisphere_equipment_explicit_coordinators(t.id) e where e.email=lower(trim(m.user_email)))
      or case when t.is_internal then
        coalesce((public.get_qualisphere_enterprise_authority(m.user_email)->>'is_equipment_coordinator')::boolean,false)
      else exists (
        select 1 from public.tenant_user_role_assignments a
        join public.customer_roles r on r.id=a.role_id and r.tenant_id=a.tenant_id and r.is_active
        join public.tenant_user_profiles p on p.tenant_id=a.tenant_id
          and lower(trim(p.user_email))=lower(trim(a.user_email)) and p.account_status='active'
        where a.tenant_id=t.id and lower(trim(a.user_email))=lower(trim(m.user_email)) and a.is_active
          and lower(r.role_name) in ('equipment coordinator','equipment administrator')
      ) end
    ) end);
$function$;
CREATE OR REPLACE FUNCTION public.qualisphere_reconcile_equipment_tasks()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  cycle record;
  v_assignee text;
  v_event uuid;
begin
  for cycle in
    select s.id, s.tenant_id, s.equipment_id, s.activity_type, s.nominal_due_date,
           e.equipment_number, e.owner_email
    from public.equipment_schedule_configurations s
    join public.equipment e on e.id=s.equipment_id and e.tenant_id=s.tenant_id
    join public.tenants t on t.id=s.tenant_id and t.status='active'
    where s.is_active and s.nominal_due_date <= current_date + 30 and e.record_status='released'
      and ((s.activity_type='calibration' and e.calibration_required)
        or (s.activity_type='preventive_maintenance' and e.preventive_maintenance_required))
      and not exists(select 1 from public.equipment_release_requests r
        where r.equipment_id=e.id and r.status='pending')
    order by s.id
    for no key update of s
  loop
    select nullif(lower(trim(cycle.owner_email)),'') into v_assignee
    where exists (select 1 from public.tenant_memberships m where m.tenant_id=cycle.tenant_id
      and m.membership_status='active' and lower(trim(m.user_email))=lower(trim(cycle.owner_email)));
    if public.qualisphere_equipment_enforcement_enabled(cycle.tenant_id) and v_assignee is not null
      and not (public.qualisphere_equipment_assignee_eligible(cycle.tenant_id,v_assignee,'equipment.own') and
        public.qualisphere_equipment_assignee_eligible(cycle.tenant_id,v_assignee,case when cycle.activity_type='calibration' then 'equipment.calibrate' else 'equipment.maintain' end)) then
      v_assignee:=null;
    end if;
    if v_assignee is null then
      select c.email into v_assignee from public.qualisphere_equipment_coordinators(cycle.tenant_id) c
      where not public.qualisphere_equipment_enforcement_enabled(cycle.tenant_id)
        or public.qualisphere_equipment_assignee_eligible(cycle.tenant_id,c.email,case when cycle.activity_type='calibration' then 'equipment.calibrate' else 'equipment.maintain' end)
      order by c.email limit 1;
    end if;
    if v_assignee is null then continue; end if;

    if cycle.activity_type='calibration' then
      select e.id into v_event from public.equipment_calibration_events e
      where e.tenant_id=cycle.tenant_id and e.equipment_id=cycle.equipment_id
        and e.schedule_configuration_id=cycle.id and e.nominal_due_date=cycle.nominal_due_date
        and e.status='completed' and e.performed_date is not null limit 1;
    else
      select e.id into v_event from public.equipment_maintenance_events e
      where e.tenant_id=cycle.tenant_id and e.equipment_id=cycle.equipment_id
        and e.schedule_configuration_id=cycle.id and e.nominal_due_date=cycle.nominal_due_date
        and e.maintenance_type='preventive' and e.status='completed' and e.performed_date is not null limit 1;
    end if;
    if v_event is not null then continue; end if;

    insert into public.equipment_execution_tasks
      (tenant_id,equipment_id,schedule_id,activity_type,due_date,record_number,assigned_to_email)
    values (cycle.tenant_id,cycle.equipment_id,cycle.id,cycle.activity_type,cycle.nominal_due_date,
            cycle.equipment_number,v_assignee)
    on conflict (schedule_id,due_date) do update
      set assigned_to_email=excluded.assigned_to_email,status='pending'
      where public.equipment_execution_tasks.status <> 'completed'
        and (public.equipment_execution_tasks.status <> 'pending'
          or public.equipment_execution_tasks.assigned_to_email <> excluded.assigned_to_email);
  end loop;

  update public.equipment_execution_tasks task set status='cancelled'
  where task.status='pending' and not exists (
    select 1 from public.equipment_schedule_configurations s
    join public.equipment e on e.id=s.equipment_id and e.tenant_id=s.tenant_id
    join public.tenants t on t.id=s.tenant_id and t.status='active'
    where s.id=task.schedule_id and s.is_active and s.nominal_due_date=task.due_date
      and s.nominal_due_date <= current_date + 30
      and e.record_status='released'
      and (not public.qualisphere_equipment_enforcement_enabled(e.tenant_id) or (
        public.qualisphere_equipment_assignee_eligible(e.tenant_id,task.assigned_to_email,case when s.activity_type='calibration' then 'equipment.calibrate' else 'equipment.maintain' end)
        and (public.qualisphere_equipment_assignee_eligible(e.tenant_id,task.assigned_to_email,'equipment.coordinate')
          or (lower(trim(task.assigned_to_email))=lower(trim(e.owner_email)) and public.qualisphere_equipment_assignee_eligible(e.tenant_id,task.assigned_to_email,'equipment.own')))))
      and ((s.activity_type='calibration' and e.calibration_required)
        or (s.activity_type='preventive_maintenance' and e.preventive_maintenance_required))
      and not exists(select 1 from public.equipment_release_requests r
        where r.equipment_id=e.id and r.status='pending')
  );
end;
$function$;

create or replace function public.qualisphere_equipment_can_link(p_tenant_id uuid,p_equipment_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$
  select auth.uid() is not null and exists (select 1 from public.equipment e
    where e.tenant_id=p_tenant_id and e.id=p_equipment_id and e.record_status<>'pending_release'
      and not exists(select 1 from public.equipment_release_requests r where r.equipment_id=e.id and r.status='pending')
      and 'equipment.view'=any(public.qualisphere_equipment_permissions(p_tenant_id))
      and ('equipment.coordinate'=any(public.qualisphere_equipment_permissions(p_tenant_id))
        or ('equipment.own'=any(public.qualisphere_equipment_permissions(p_tenant_id)) and lower(trim(e.owner_email))=lower(trim(auth.jwt()->>'email')))));
$$;
revoke all on function public.qualisphere_equipment_can_link(uuid,uuid) from public,anon;
grant execute on function public.qualisphere_equipment_can_link(uuid,uuid) to authenticated;
CREATE OR REPLACE FUNCTION public.get_equipment_controlled_document_links(p_equipment_id uuid)
 RETURNS SETOF equipment_document_links
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_user_email text;
  v_tenant_id uuid;
  v_authorized boolean := false;
begin
  v_user_email := lower(coalesce(auth.jwt() ->> 'email', ''));

  if v_user_email = '' then
    raise exception 'You must be signed in to view Equipment controlled-document links.';
  end if;

  select e.tenant_id
    into v_tenant_id
  from public.equipment e
  where e.id = p_equipment_id;

  if v_tenant_id is null then
    raise exception 'Equipment record not found.';
  end if;

  select exists (
    select 1
    from public.equipment_governance_members gm
    where gm.tenant_id = v_tenant_id
      and lower(gm.user_email) = v_user_email
      and gm.is_active = true
      and gm.role in ('viewer','coordinator','quality_approver','admin')
  )
  or exists (
    select 1
    from public.equipment e
    where e.id = p_equipment_id
      and e.tenant_id = v_tenant_id
      and (
        lower(coalesce(e.owner_email,'')) = v_user_email
        or lower(coalesce(e.created_by,'')) = v_user_email
      )
  )
  into v_authorized;

  if public.qualisphere_equipment_enforcement_enabled(v_tenant_id) then
    v_authorized:=public.qualisphere_equipment_can_view(v_tenant_id);
  end if;
  if not v_authorized then
    raise exception 'You are not authorized to view controlled-document links for this equipment.';
  end if;

  return query
  select l.*
  from public.equipment_document_links l
  where l.equipment_id = p_equipment_id
    and l.tenant_id = v_tenant_id
  order by l.linked_at desc;
end;
$function$;
CREATE OR REPLACE FUNCTION public.link_equipment_controlled_document(p_equipment_id uuid, p_document_id uuid, p_relationship_type text)
 RETURNS equipment_document_links
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_user_email text;
  v_tenant_id uuid;
  v_document_status text;
  v_link public.equipment_document_links;
  v_authorized boolean := false;
begin
  v_user_email := lower(coalesce(auth.jwt() ->> 'email', ''));

  if v_user_email = '' then
    raise exception 'You must be signed in to link a controlled document.';
  end if;

  if p_relationship_type not in (
    'specification',
    'operating_procedure',
    'calibration_procedure',
    'preventive_maintenance_procedure',
    'qualification_protocol',
    'work_instruction',
    'other'
  ) then
    raise exception 'Invalid Equipment document relationship type.';
  end if;

  select e.tenant_id
    into v_tenant_id
  from public.equipment e
  where e.id = p_equipment_id;

  if v_tenant_id is null then
    raise exception 'Equipment record not found.';
  end if;

  select exists (
    select 1
    from public.equipment_governance_members gm
    where gm.tenant_id = v_tenant_id
      and lower(gm.user_email) = v_user_email
      and gm.is_active = true
      and gm.role in ('coordinator','quality_approver','admin')
  )
  or exists (
    select 1
    from public.equipment e
    where e.id = p_equipment_id
      and e.tenant_id = v_tenant_id
      and (
        lower(coalesce(e.owner_email,'')) = v_user_email
        or lower(coalesce(e.created_by,'')) = v_user_email
      )
  )
  into v_authorized;

  if public.qualisphere_equipment_enforcement_enabled(v_tenant_id) then
    v_authorized:=public.qualisphere_equipment_can_link(v_tenant_id,p_equipment_id);
  end if;
  if not v_authorized then
    raise exception 'You are not authorized to maintain controlled-document links for this equipment.';
  end if;

  select lower(coalesce(cd.status,''))
    into v_document_status
  from public.controlled_documents cd
  where cd.id = p_document_id and cd.tenant_id=v_tenant_id;

  if v_document_status is null then
    raise exception 'Controlled document not found.';
  end if;

  if v_document_status not in ('effective','released','release') then
    raise exception 'Only Released or Effective controlled documents can be linked to Equipment.';
  end if;

  insert into public.equipment_document_links (
    tenant_id,
    equipment_id,
    document_id,
    relationship_type,
    is_active,
    linked_by,
    linked_at
  )
  values (
    v_tenant_id,
    p_equipment_id,
    p_document_id,
    p_relationship_type,
    true,
    v_user_email,
    now()
  )
  on conflict (equipment_id, document_id, relationship_type)
  do update set
    is_active = true,
    linked_by = excluded.linked_by,
    linked_at = excluded.linked_at
  returning * into v_link;

  return v_link;
end;
$function$;

-- Cover every directly accessible equipment relationship and ensure target company identity.
create or replace function public.qualisphere_guard_equipment_link()
returns trigger language plpgsql security definer set search_path=''
as $$
declare v jsonb; oldv jsonb; tenant uuid; eq uuid;
begin
  if tg_op='DELETE' then v:=to_jsonb(old); else v:=to_jsonb(new); end if;
  tenant:=(v->>'tenant_id')::uuid; eq:=(v->>'equipment_id')::uuid;
  if auth.uid() is null then if tg_op='DELETE' then return old; else return new; end if; end if;
  if tg_op='UPDATE' then
    oldv:=to_jsonb(old);
    if public.qualisphere_equipment_enforcement_enabled(tenant) or public.qualisphere_equipment_enforcement_enabled((oldv->>'tenant_id')::uuid) then
      if (v->'id',v->'tenant_id',v->'equipment_id',v->'document_id',v->'relationship_type',v->'oos_oot_id',v->'change_control_id')
         is distinct from (oldv->'id',oldv->'tenant_id',oldv->'equipment_id',oldv->'document_id',oldv->'relationship_type',oldv->'oos_oot_id',oldv->'change_control_id') then
        raise exception 'Equipment relationship identity cannot be changed' using errcode='42501';
      end if;
    end if;
  end if;
  if not public.qualisphere_equipment_enforcement_enabled(tenant) then
    if tg_op='DELETE' then return old; else return new; end if;
  end if;
  if not public.qualisphere_equipment_can_link(tenant,eq) then raise exception 'Equipment relationship permission is required' using errcode='42501'; end if;
  if tg_table_name='equipment_document_links' then
    if tg_op='DELETE' then raise exception 'Deactivate the document relationship to retain its history'; end if;
    if not exists(select 1 from public.controlled_documents d where d.id=(v->>'document_id')::uuid and d.tenant_id=tenant
      and ((v->>'is_active')::boolean=false or lower(d.status) in ('effective','released','release'))) then
      raise exception 'Select a released controlled document in this company' using errcode='42501';
    end if;
  elsif tg_table_name='equipment_oos_oot_links' then
    if not exists(select 1 from public.oos_oot_investigations o where o.id=(v->>'oos_oot_id')::uuid and o.tenant_id=tenant) then
      raise exception 'OOS/OOT relationship must belong to this company' using errcode='42501';
    end if;
  elsif tg_table_name='equipment_change_control_links' then
    if not exists(select 1 from public.change_controls c where c.id=(v->>'change_control_id')::uuid and c.tenant_id=tenant) then
      raise exception 'Change control relationship must belong to this company' using errcode='42501';
    end if;
  end if;
  if tg_op='DELETE' then return old; else return new; end if;
end $$;
revoke all on function public.qualisphere_guard_equipment_link() from public,anon,authenticated;
drop policy if exists equipment_functional_view on public.equipment_document_links;
create policy equipment_functional_view on public.equipment_document_links as restrictive for select to authenticated using (public.qualisphere_equipment_can_view(tenant_id)) ;
drop policy if exists equipment_functional_link_insert on public.equipment_document_links;
create policy equipment_functional_link_insert on public.equipment_document_links as restrictive for insert to authenticated  with check ((not public.qualisphere_equipment_enforcement_enabled(tenant_id) or public.qualisphere_equipment_can_link(tenant_id,equipment_id)));
drop policy if exists equipment_functional_link_update on public.equipment_document_links;
create policy equipment_functional_link_update on public.equipment_document_links as restrictive for update to authenticated using ((not public.qualisphere_equipment_enforcement_enabled(tenant_id) or public.qualisphere_equipment_can_link(tenant_id,equipment_id))) with check ((not public.qualisphere_equipment_enforcement_enabled(tenant_id) or public.qualisphere_equipment_can_link(tenant_id,equipment_id)));
drop policy if exists equipment_functional_link_delete on public.equipment_document_links;
create policy equipment_functional_link_delete on public.equipment_document_links as restrictive for delete to authenticated using ((not public.qualisphere_equipment_enforcement_enabled(tenant_id) or public.qualisphere_equipment_can_link(tenant_id,equipment_id))) ;
drop trigger if exists trg_zz_equipment_link_permission on public.equipment_document_links;
create trigger trg_zz_equipment_link_permission before insert or update or delete on public.equipment_document_links for each row execute function public.qualisphere_guard_equipment_link();
drop policy if exists equipment_functional_view on public.equipment_oos_oot_links;
create policy equipment_functional_view on public.equipment_oos_oot_links as restrictive for select to authenticated using (public.qualisphere_equipment_can_view(tenant_id)) ;
drop policy if exists equipment_functional_link_insert on public.equipment_oos_oot_links;
create policy equipment_functional_link_insert on public.equipment_oos_oot_links as restrictive for insert to authenticated  with check ((not public.qualisphere_equipment_enforcement_enabled(tenant_id) or public.qualisphere_equipment_can_link(tenant_id,equipment_id)));
drop policy if exists equipment_functional_link_update on public.equipment_oos_oot_links;
create policy equipment_functional_link_update on public.equipment_oos_oot_links as restrictive for update to authenticated using ((not public.qualisphere_equipment_enforcement_enabled(tenant_id) or public.qualisphere_equipment_can_link(tenant_id,equipment_id))) with check ((not public.qualisphere_equipment_enforcement_enabled(tenant_id) or public.qualisphere_equipment_can_link(tenant_id,equipment_id)));
drop policy if exists equipment_functional_link_delete on public.equipment_oos_oot_links;
create policy equipment_functional_link_delete on public.equipment_oos_oot_links as restrictive for delete to authenticated using ((not public.qualisphere_equipment_enforcement_enabled(tenant_id) or public.qualisphere_equipment_can_link(tenant_id,equipment_id))) ;
drop trigger if exists trg_zz_equipment_link_permission on public.equipment_oos_oot_links;
create trigger trg_zz_equipment_link_permission before insert or update or delete on public.equipment_oos_oot_links for each row execute function public.qualisphere_guard_equipment_link();
drop policy if exists equipment_functional_view on public.equipment_change_control_links;
create policy equipment_functional_view on public.equipment_change_control_links as restrictive for select to authenticated using (public.qualisphere_equipment_can_view(tenant_id)) ;
drop policy if exists equipment_functional_link_insert on public.equipment_change_control_links;
create policy equipment_functional_link_insert on public.equipment_change_control_links as restrictive for insert to authenticated  with check ((not public.qualisphere_equipment_enforcement_enabled(tenant_id) or public.qualisphere_equipment_can_link(tenant_id,equipment_id)));
drop policy if exists equipment_functional_link_update on public.equipment_change_control_links;
create policy equipment_functional_link_update on public.equipment_change_control_links as restrictive for update to authenticated using ((not public.qualisphere_equipment_enforcement_enabled(tenant_id) or public.qualisphere_equipment_can_link(tenant_id,equipment_id))) with check ((not public.qualisphere_equipment_enforcement_enabled(tenant_id) or public.qualisphere_equipment_can_link(tenant_id,equipment_id)));
drop policy if exists equipment_functional_link_delete on public.equipment_change_control_links;
create policy equipment_functional_link_delete on public.equipment_change_control_links as restrictive for delete to authenticated using ((not public.qualisphere_equipment_enforcement_enabled(tenant_id) or public.qualisphere_equipment_can_link(tenant_id,equipment_id))) ;
drop trigger if exists trg_zz_equipment_link_permission on public.equipment_change_control_links;
create trigger trg_zz_equipment_link_permission before insert or update or delete on public.equipment_change_control_links for each row execute function public.qualisphere_guard_equipment_link();

-- Completion tasks remain assigned to a single eligible owner/coordinator.
drop policy if exists equipment_functional_execution_view on public.equipment_execution_tasks;
create policy equipment_functional_execution_view on public.equipment_execution_tasks as restrictive for select to authenticated using (not public.qualisphere_equipment_enforcement_enabled(tenant_id) or public.qualisphere_equipment_can_operate(tenant_id,equipment_id,case when activity_type='calibration' then 'equipment.calibrate' else 'equipment.maintain' end,true)) ;

-- Remaining master fields and deletion are not writable by viewers/approvers.
create or replace function public.qualisphere_guard_equipment_direct_master()
returns trigger language plpgsql security invoker set search_path=''
as $$
declare permissions text[];
begin
 if current_user not in ('authenticated','anon') or not public.qualisphere_equipment_enforcement_enabled(old.tenant_id) then
   if tg_op='DELETE' then return old; else return new; end if;
 end if;
 if tg_op='DELETE' then raise exception 'Equipment master history cannot be deleted' using errcode='42501'; end if;
 permissions:=public.qualisphere_equipment_permissions(old.tenant_id);
 if old.record_status='pending_release' or exists(select 1 from public.equipment_release_requests r where r.equipment_id=old.id and r.status='pending')
   or not (permissions @> array['equipment.view']::text[] and ('equipment.coordinate'=any(permissions)
       or ('equipment.own'=any(permissions) and old.record_status='draft' and lower(trim(old.owner_email))=lower(trim(auth.jwt()->>'email'))))) then
   raise exception 'Equipment master is read-only for this user or workflow stage' using errcode='42501';
 end if;
 return new;
end $$;
revoke all on function public.qualisphere_guard_equipment_direct_master() from public,anon,authenticated;
drop trigger if exists trg_zz_equipment_direct_master on public.equipment;
create trigger trg_zz_equipment_direct_master before update or delete on public.equipment for each row execute function public.qualisphere_guard_equipment_direct_master();

-- Import staging remains separate from equipment release. Coordinator authority and
-- an eligible, independent migration approver are required.
drop policy if exists equipment_functional_import_select on public.equipment_import_batches;
create policy equipment_functional_import_select on public.equipment_import_batches as restrictive for select to authenticated using ((not public.qualisphere_equipment_enforcement_enabled(tenant_id) or public.qualisphere_equipment_permissions(tenant_id) @> array['equipment.view','equipment.coordinate']::text[])) ;
drop policy if exists equipment_functional_import_insert on public.equipment_import_batches;
create policy equipment_functional_import_insert on public.equipment_import_batches as restrictive for insert to authenticated  with check ((not public.qualisphere_equipment_enforcement_enabled(tenant_id) or public.qualisphere_equipment_permissions(tenant_id) @> array['equipment.view','equipment.coordinate']::text[]));
drop policy if exists equipment_functional_import_update on public.equipment_import_batches;
create policy equipment_functional_import_update on public.equipment_import_batches as restrictive for update to authenticated using ((not public.qualisphere_equipment_enforcement_enabled(tenant_id) or public.qualisphere_equipment_permissions(tenant_id) @> array['equipment.view','equipment.coordinate']::text[])) with check ((not public.qualisphere_equipment_enforcement_enabled(tenant_id) or public.qualisphere_equipment_permissions(tenant_id) @> array['equipment.view','equipment.coordinate']::text[]));
drop policy if exists equipment_functional_import_delete on public.equipment_import_batches;
create policy equipment_functional_import_delete on public.equipment_import_batches as restrictive for delete to authenticated using (not public.qualisphere_equipment_enforcement_enabled(tenant_id)) ;
drop policy if exists equipment_functional_import_select on public.equipment_import_rows;
create policy equipment_functional_import_select on public.equipment_import_rows as restrictive for select to authenticated using ((not public.qualisphere_equipment_enforcement_enabled(tenant_id) or public.qualisphere_equipment_permissions(tenant_id) @> array['equipment.view','equipment.coordinate']::text[])) ;
drop policy if exists equipment_functional_import_insert on public.equipment_import_rows;
create policy equipment_functional_import_insert on public.equipment_import_rows as restrictive for insert to authenticated  with check ((not public.qualisphere_equipment_enforcement_enabled(tenant_id) or public.qualisphere_equipment_permissions(tenant_id) @> array['equipment.view','equipment.coordinate']::text[]));
drop policy if exists equipment_functional_import_update on public.equipment_import_rows;
create policy equipment_functional_import_update on public.equipment_import_rows as restrictive for update to authenticated using ((not public.qualisphere_equipment_enforcement_enabled(tenant_id) or public.qualisphere_equipment_permissions(tenant_id) @> array['equipment.view','equipment.coordinate']::text[])) with check ((not public.qualisphere_equipment_enforcement_enabled(tenant_id) or public.qualisphere_equipment_permissions(tenant_id) @> array['equipment.view','equipment.coordinate']::text[]));
drop policy if exists equipment_functional_import_delete on public.equipment_import_rows;
create policy equipment_functional_import_delete on public.equipment_import_rows as restrictive for delete to authenticated using (not public.qualisphere_equipment_enforcement_enabled(tenant_id)) ;
create or replace function public.qualisphere_guard_equipment_import()
returns trigger language plpgsql security definer set search_path=''
as $$
declare actor text:=lower(trim(auth.jwt()->>'email'));
begin
 if auth.uid() is null then return new; end if;
 if tg_op='UPDATE' and (public.qualisphere_equipment_enforcement_enabled(old.tenant_id) or public.qualisphere_equipment_enforcement_enabled(new.tenant_id)) and
   (new.tenant_id,new.id) is distinct from (old.tenant_id,old.id) then raise exception 'Import identity cannot be changed'; end if;
 if not public.qualisphere_equipment_enforcement_enabled(new.tenant_id) then return new; end if;
 if not (public.qualisphere_equipment_permissions(new.tenant_id) @> array['equipment.view','equipment.coordinate']::text[]) then raise exception 'Equipment Coordinator permission is required'; end if;
 if tg_table_name='equipment_import_batches' then
   if tg_op='INSERT' then
     if new.status<>'validated' or lower(trim(new.created_by)) is distinct from actor or new.approved_by is not null or new.approved_at is not null or new.committed_by is not null or new.committed_at is not null then
       raise exception 'Equipment import must start as a validated staging batch';
     end if;
   else
     if old.status<>'validated' or new.status<>'pending_approval' or lower(trim(new.submitted_by)) is distinct from actor
       or lower(trim(new.approver_email))=actor or not public.qualisphere_equipment_assignee_eligible(new.tenant_id,new.approver_email,'equipment.approve')
       or (to_jsonb(new)-array['status','submitted_by','submitted_at','approver_email','updated_at']) is distinct from (to_jsonb(old)-array['status','submitted_by','submitted_at','approver_email','updated_at']) then
       raise exception 'Select an independent authorized Equipment Approver for the validated batch';
     end if;
   end if;
 else
   if tg_op='UPDATE' and new.batch_id is distinct from old.batch_id then raise exception 'Import row batch cannot be changed'; end if;
   if not exists(select 1 from public.equipment_import_batches b where b.id=new.batch_id and b.tenant_id=new.tenant_id and b.status='validated') or new.equipment_id is not null then
     raise exception 'Import rows must belong to a validated staging batch in this company';
   end if;
 end if;
 return new;
end $$;
revoke all on function public.qualisphere_guard_equipment_import() from public,anon,authenticated;
drop trigger if exists trg_zz_equipment_import_permission on public.equipment_import_batches;
create trigger trg_zz_equipment_import_permission before insert or update on public.equipment_import_batches for each row execute function public.qualisphere_guard_equipment_import();
drop trigger if exists trg_zz_equipment_import_permission on public.equipment_import_rows;
create trigger trg_zz_equipment_import_permission before insert or update on public.equipment_import_rows for each row execute function public.qualisphere_guard_equipment_import();

-- Keep numbering configuration administration distinct from workflow approval; counters are system maintained.
drop policy if exists equipment_functional_numbering_select on public.equipment_numbering_configurations;
create policy equipment_functional_numbering_select on public.equipment_numbering_configurations as restrictive for select to authenticated using (((not public.qualisphere_equipment_enforcement_enabled(tenant_id) or public.qualisphere_equipment_permissions(tenant_id) @> array['equipment.view','equipment.coordinate']::text[] or public.qualisphere_is_company_admin(tenant_id) or public.qualisphere_has_qms_authority(tenant_id,'qms_administrator')) or public.qualisphere_equipment_can_view(tenant_id))) ;
drop policy if exists equipment_functional_numbering_insert on public.equipment_numbering_configurations;
create policy equipment_functional_numbering_insert on public.equipment_numbering_configurations as restrictive for insert to authenticated  with check ((not public.qualisphere_equipment_enforcement_enabled(tenant_id) or public.qualisphere_equipment_permissions(tenant_id) @> array['equipment.view','equipment.coordinate']::text[] or public.qualisphere_is_company_admin(tenant_id) or public.qualisphere_has_qms_authority(tenant_id,'qms_administrator')));
drop policy if exists equipment_functional_numbering_update on public.equipment_numbering_configurations;
create policy equipment_functional_numbering_update on public.equipment_numbering_configurations as restrictive for update to authenticated using ((not public.qualisphere_equipment_enforcement_enabled(tenant_id) or public.qualisphere_equipment_permissions(tenant_id) @> array['equipment.view','equipment.coordinate']::text[] or public.qualisphere_is_company_admin(tenant_id) or public.qualisphere_has_qms_authority(tenant_id,'qms_administrator'))) with check ((not public.qualisphere_equipment_enforcement_enabled(tenant_id) or public.qualisphere_equipment_permissions(tenant_id) @> array['equipment.view','equipment.coordinate']::text[] or public.qualisphere_is_company_admin(tenant_id) or public.qualisphere_has_qms_authority(tenant_id,'qms_administrator')));
drop policy if exists equipment_functional_numbering_delete on public.equipment_numbering_configurations;
create policy equipment_functional_numbering_delete on public.equipment_numbering_configurations as restrictive for delete to authenticated using ((not public.qualisphere_equipment_enforcement_enabled(tenant_id) or public.qualisphere_equipment_permissions(tenant_id) @> array['equipment.view','equipment.coordinate']::text[] or public.qualisphere_is_company_admin(tenant_id) or public.qualisphere_has_qms_authority(tenant_id,'qms_administrator'))) ;
drop policy if exists equipment_functional_counter_select on public.equipment_event_number_counters;
create policy equipment_functional_counter_select on public.equipment_event_number_counters as restrictive for select to authenticated using (public.qualisphere_equipment_can_view(tenant_id)) ;
drop policy if exists equipment_functional_counter_insert on public.equipment_event_number_counters;
create policy equipment_functional_counter_insert on public.equipment_event_number_counters as restrictive for insert to authenticated  with check (not public.qualisphere_equipment_enforcement_enabled(tenant_id));
drop policy if exists equipment_functional_counter_update on public.equipment_event_number_counters;
create policy equipment_functional_counter_update on public.equipment_event_number_counters as restrictive for update to authenticated using (not public.qualisphere_equipment_enforcement_enabled(tenant_id)) with check (not public.qualisphere_equipment_enforcement_enabled(tenant_id));
drop policy if exists equipment_functional_counter_delete on public.equipment_event_number_counters;
create policy equipment_functional_counter_delete on public.equipment_event_number_counters as restrictive for delete to authenticated using (not public.qualisphere_equipment_enforcement_enabled(tenant_id)) ;
drop policy if exists equipment_functional_legacy_insert on public.equipment_governance_members;
create policy equipment_functional_legacy_insert on public.equipment_governance_members as restrictive for insert to authenticated  with check (not public.qualisphere_equipment_enforcement_enabled(tenant_id));
drop policy if exists equipment_functional_legacy_update on public.equipment_governance_members;
create policy equipment_functional_legacy_update on public.equipment_governance_members as restrictive for update to authenticated using (not public.qualisphere_equipment_enforcement_enabled(tenant_id)) with check (not public.qualisphere_equipment_enforcement_enabled(tenant_id));
drop policy if exists equipment_functional_legacy_delete on public.equipment_governance_members;
create policy equipment_functional_legacy_delete on public.equipment_governance_members as restrictive for delete to authenticated using (not public.qualisphere_equipment_enforcement_enabled(tenant_id)) ;
drop policy if exists audit_logs_equipment_functional_view on public.audit_logs;
create policy audit_logs_equipment_functional_view on public.audit_logs as restrictive for select to authenticated using (lower(coalesce(entity_type,''))<>'equipment' or public.qualisphere_equipment_can_view(tenant_id)) ;

-- Equipment evidence uses the shared bucket, but its own permissions, not document
-- creation/ownership permissions. Non-equipment paths and inactive companies retain
-- the pre-existing document storage checks.
create or replace function public.qualisphere_equipment_storage_allowed(p_name text,p_operation text)
returns boolean language plpgsql stable security definer set search_path=''
as $$
declare tenant uuid; eq uuid; area text; permission text;
begin
 if auth.uid() is null or split_part(p_name,'/',1)<>'tenant' or split_part(p_name,'/',3)<>'equipment' then return false; end if;
 tenant:=split_part(p_name,'/',2)::uuid; eq:=split_part(p_name,'/',4)::uuid; area:=split_part(p_name,'/',5);
 if not public.qualisphere_equipment_enforcement_enabled(tenant)
    or not exists(select 1 from public.equipment e where e.id=eq and e.tenant_id=tenant)
    or not public.qualisphere_equipment_can_view(tenant) then return false; end if;
 permission:=case area when 'calibration' then 'equipment.calibrate' when 'maintenance' then 'equipment.maintain' when 'qualification' then 'equipment.qualify' else null end;
 if permission is null then return false; end if;
 if p_operation='read' then return true; end if;
 if p_operation='insert' then return public.qualisphere_equipment_can_operate(tenant,eq,permission,true); end if;
 if p_operation='delete' then
   return public.qualisphere_equipment_can_operate(tenant,eq,permission,false) and (permission='equipment.qualify' or public.qualisphere_equipment_can_operate(tenant,eq,'equipment.configure',false));
 end if;
 return false;
exception when invalid_text_representation then return false;
end $$;
revoke all on function public.qualisphere_equipment_storage_allowed(text,text) from public,anon,authenticated;
CREATE OR REPLACE FUNCTION public.qualisphere_can_access_controlled_document_storage_object(p_name text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_tenant_text text;
  v_current_tenant uuid;
begin
  if auth.uid() is null or p_name is null then
    return false;
  end if;

  if split_part(p_name,'/',1)='tenant' and split_part(p_name,'/',3)='equipment' then
    begin
      if public.qualisphere_equipment_enforcement_enabled(split_part(p_name,'/',2)::uuid) then
        return public.qualisphere_equipment_storage_allowed(p_name,'read');
      end if;
    exception when invalid_text_representation then return false;
    end;
  end if;
  if p_name like 'tenant/%' then
    v_tenant_text := split_part(p_name, '/', 2);
    begin
      v_current_tenant := public.qualisphere_current_controlled_documents_tenant();
    exception when others then
      return false;
    end;
    return v_tenant_text = v_current_tenant::text;
  end if;

  -- Legacy paths predate tenant prefixes. Preserve them only for the Internal
  -- development/validation Company Account; customer accounts must never use them.
  begin
    v_current_tenant := public.qualisphere_current_controlled_documents_tenant();
  exception when others then
    return false;
  end;

  return exists (
    select 1 from public.tenants t
    where t.id = v_current_tenant
      and t.is_internal = true
      and lower(coalesce(t.status,'active')) = 'active'
  );
end;
$function$;
CREATE OR REPLACE FUNCTION public.qualisphere_document_storage_functional(p_name text, p_operation text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare t uuid; perms text[]; area text:=split_part(p_name,'/',5); actor text:=lower(trim(coalesce(auth.jwt()->>'email','')));
begin
 if split_part(p_name,'/',1)='tenant' and split_part(p_name,'/',3)='equipment' then
  begin
   if public.qualisphere_equipment_enforcement_enabled(split_part(p_name,'/',2)::uuid) then
    return public.qualisphere_equipment_storage_allowed(p_name,p_operation);
   end if;
  exception when invalid_text_representation then return false;
  end;
 end if;
 if not public.qualisphere_can_access_controlled_document_storage_object(p_name) then return false; end if;
 t:=public.qualisphere_current_controlled_documents_tenant();
 if not public.qualisphere_document_enforcement_enabled(t) then return true; end if;
 perms:=public.qualisphere_document_permissions(t);
 if p_operation='read' then
  return 'document.view'=any(perms) or exists(select 1 from public.controlled_documents c where c.tenant_id=t and c.status in ('release','effective','superseded','obsolete') and p_name in (c.file_path,c.release_pdf_file_path,c.controlled_copy_file_path));
 elsif p_operation='insert' then
  if not ('document.view'=any(perms)) then return false; end if;
  if area in ('release-pdfs','controlled-copies') then return 'document.coordinate'=any(perms); end if;
  if area='reviewed' then return perms && array['document.approve','document.collaborate']; end if;
  return perms && array['document.create','document.own'];
 elsif p_operation='delete' then
  return ('document.view'=any(perms) and perms && array['document.coordinate','document.own','document.create']) and not exists(select 1 from public.controlled_documents c where c.tenant_id=t and p_name in (c.file_path,c.release_pdf_file_path,c.controlled_copy_file_path)) and not exists(select 1 from public.document_change_document_files f where f.tenant_id=t and f.file_path=p_name) and not exists(select 1 from public.document_assigned_reviewers r join public.controlled_documents c on c.id=r.document_id where c.tenant_id=t and r.reviewed_file_path=p_name);
 elsif p_operation='update' then return false;
 end if;
 return false;
end $function$;
-- Number allocation RPCs must respect the same operation permissions.
CREATE OR REPLACE FUNCTION public.next_equipment_event_number(p_tenant_id uuid, p_event_type text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_prefix text;
  v_padding integer;
  v_next bigint;
begin
  if p_event_type not in ('calibration','maintenance','qualification') then
    raise exception 'Unsupported equipment event type: %', p_event_type;
  end if;

  if auth.uid() is not null and public.qualisphere_equipment_enforcement_enabled(p_tenant_id)
    and not (public.qualisphere_equipment_permissions(p_tenant_id) @> array['equipment.view',case p_event_type when 'calibration' then 'equipment.calibrate' when 'maintenance' then 'equipment.maintain' else 'equipment.qualify' end]::text[]) then
    raise exception 'Equipment service permission is required' using errcode='42501';
  end if;
  insert into public.equipment_event_number_counters (
    tenant_id, event_type, prefix, sequence_padding, next_sequence
  ) values (
    p_tenant_id,
    p_event_type,
    case p_event_type when 'calibration' then 'CAL' when 'maintenance' then 'PM' when 'qualification' then 'QUAL' end,
    6,
    1
  ) on conflict (tenant_id, event_type) do nothing;

  select prefix, sequence_padding, next_sequence
    into v_prefix, v_padding, v_next
  from public.equipment_event_number_counters
  where tenant_id = p_tenant_id and event_type = p_event_type
  for update;

  update public.equipment_event_number_counters
  set next_sequence = next_sequence + 1
  where tenant_id = p_tenant_id and event_type = p_event_type;

  return v_prefix || lpad(v_next::text, v_padding, '0');
end;
$function$;
CREATE OR REPLACE FUNCTION public.next_qualisphere_equipment_number(p_tenant_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_prefix text;
  v_padding integer;
  v_next bigint;
begin
  if auth.uid() is not null and public.qualisphere_equipment_enforcement_enabled(p_tenant_id)
    and not (public.qualisphere_equipment_permissions(p_tenant_id) @> array['equipment.view','equipment.create']::text[]) then
    raise exception 'Equipment registration permission is required' using errcode='42501';
  end if;
  insert into public.equipment_numbering_configurations (
    tenant_id, numbering_strategy, generated_prefix, sequence_padding, next_sequence
  ) values (p_tenant_id, 'allow_both', 'EQ', 6, 1)
  on conflict (tenant_id) do nothing;

  select generated_prefix, sequence_padding, next_sequence
    into v_prefix, v_padding, v_next
  from public.equipment_numbering_configurations
  where tenant_id = p_tenant_id and is_active = true
  for update;

  if not found then
    raise exception 'No active equipment numbering configuration exists for tenant %', p_tenant_id;
  end if;

  update public.equipment_numbering_configurations
  set next_sequence = next_sequence + 1
  where tenant_id = p_tenant_id;

  return coalesce(v_prefix, 'EQ') || lpad(v_next::text, v_padding, '0');
end;
$function$;
-- Prevent direct notification-queue writes that impersonate Equipment release transactions.
drop policy if exists equipment_functional_queue_select on public.notification_queue;
create policy equipment_functional_queue_select on public.notification_queue as restrictive for select to authenticated using (lower(coalesce(entity_type,''))<>'equipment' or public.qualisphere_equipment_approval_task_access(entity_id,false)) ;
drop policy if exists equipment_functional_queue_insert on public.notification_queue;
create policy equipment_functional_queue_insert on public.notification_queue as restrictive for insert to authenticated  with check (lower(coalesce(entity_type,''))<>'equipment' or public.qualisphere_equipment_approval_task_access(entity_id,true));
drop policy if exists equipment_functional_queue_update on public.notification_queue;
create policy equipment_functional_queue_update on public.notification_queue as restrictive for update to authenticated using (lower(coalesce(entity_type,''))<>'equipment' or public.qualisphere_equipment_approval_task_access(entity_id,true)) with check (lower(coalesce(entity_type,''))<>'equipment' or public.qualisphere_equipment_approval_task_access(entity_id,true));
drop policy if exists equipment_functional_queue_delete on public.notification_queue;
create policy equipment_functional_queue_delete on public.notification_queue as restrictive for delete to authenticated using (lower(coalesce(entity_type,''))<>'equipment' or public.qualisphere_equipment_approval_task_access(entity_id,true)) ;
commit;
