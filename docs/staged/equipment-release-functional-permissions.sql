-- Equipment submission, assigned approval and controlled release.
-- No company activation or changes to legacy role assignments.
begin;
create or replace function public.qualisphere_assert_equipment_release_ready(p_tenant_id uuid,p_equipment_id uuid)
returns void language plpgsql security definer set search_path=''
as $$
declare e public.equipment;
begin
  select * into e from public.equipment where id=p_equipment_id and tenant_id=p_tenant_id;
  if not found then raise exception 'Equipment record unavailable'; end if;
  if nullif(trim(e.specification_document_number),'') is null then
    raise exception 'RELEASE BLOCKED: Specification Reference is required.';
  end if;
  if e.calibration_required and not exists(select 1 from public.equipment_calibration_events c
    where c.tenant_id=e.tenant_id and c.equipment_id=e.id and c.status='completed' and c.result='pass') then
    raise exception 'RELEASE BLOCKED: Calibration is required.';
  end if;
  if e.preventive_maintenance_required and not exists(select 1 from public.equipment_schedule_configurations sc
    where sc.tenant_id=e.tenant_id and sc.equipment_id=e.id and sc.activity_type='preventive_maintenance' and sc.is_active) then
    raise exception 'RELEASE BLOCKED: Preventive Maintenance schedule is required.';
  end if;
  if e.qualification_required and not exists(select 1 from public.equipment_qualification_events q
    where q.tenant_id=e.tenant_id and q.equipment_id=e.id and q.status='released' and q.qualification_result='acceptable') then
    raise exception 'RELEASE BLOCKED: Qualification is required.';
  end if;
end $$;
revoke all on function public.qualisphere_assert_equipment_release_ready(uuid,uuid) from public,anon,authenticated;

CREATE OR REPLACE FUNCTION public.get_equipment_company_authority(p_tenant_id uuid, p_user_email text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_email text:=lower(trim(p_user_email)); v_internal boolean; v_admin boolean:=false; v_coord boolean:=false; v_approve boolean:=false; v_explicit_coord boolean:=false; v_authority jsonb;
begin
 if auth.uid() is null or not exists(select 1 from auth.users where id=auth.uid() and lower(email)=lower(auth.jwt()->>'email')) then raise exception 'Authentication required.'; end if;
 select is_internal into v_internal from tenants where id=p_tenant_id and status='active';
 if not found or not exists(select 1 from tenant_memberships where tenant_id=p_tenant_id and lower(user_email)=lower(auth.jwt()->>'email') and membership_status='active') then raise exception 'Active company membership required.'; end if;
 if not exists(select 1 from tenant_memberships where tenant_id=p_tenant_id and lower(user_email)=v_email and membership_status='active') then return jsonb_build_object('is_admin',false,'is_equipment_coordinator',false,'is_equipment_approver',false); end if;
 if public.qualisphere_equipment_enforcement_enabled(p_tenant_id) then
   return jsonb_build_object('account_active',public.qualisphere_equipment_assignee_eligible(p_tenant_id,v_email,'equipment.view'),
     'is_admin',false,
     'is_equipment_coordinator',public.qualisphere_equipment_assignee_eligible(p_tenant_id,v_email,'equipment.coordinate'),
     'is_equipment_approver',public.qualisphere_equipment_assignee_eligible(p_tenant_id,v_email,'equipment.approve'),
     'is_quality_approver',false);
 end if;
 select exists(select 1 from public.qualisphere_equipment_explicit_coordinators(p_tenant_id) c where c.email=v_email)
 into v_explicit_coord;
 if v_internal then
   v_authority:=public.get_qualisphere_enterprise_authority(v_email);
   return v_authority || jsonb_build_object('is_equipment_coordinator',
     v_explicit_coord or coalesce((v_authority->>'is_equipment_coordinator')::boolean,false));
 end if;
 if not exists(select 1 from tenant_user_profiles where tenant_id=p_tenant_id and lower(user_email)=v_email and account_status='active') then return jsonb_build_object('is_admin',false,'is_equipment_coordinator',false,'is_equipment_approver',false); end if;
 select coalesce(bool_or(lower(r.role_name)='equipment administrator'),false),
 coalesce(bool_or(lower(r.role_name) in ('equipment coordinator','equipment administrator')),false),
 coalesce(bool_or(lower(r.role_name) in ('equipment approver','equipment administrator')),false)
 into v_admin,v_coord,v_approve
 from tenant_user_role_assignments a join customer_roles r on r.id=a.role_id and r.tenant_id=a.tenant_id
 where a.tenant_id=p_tenant_id and lower(a.user_email)=v_email and a.is_active and r.is_active;
 return jsonb_build_object('account_active',true,'is_admin',v_admin,'is_equipment_coordinator',v_coord or v_explicit_coord,'is_equipment_approver',v_approve,'is_quality_approver',false);
end $function$;
CREATE OR REPLACE FUNCTION public.submit_equipment_record_for_release(p_equipment_id uuid, p_approver_email text)
 RETURNS equipment_release_requests
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_user_email text := lower(coalesce(auth.jwt()->>'email',''));
  v_approver_email text := lower(trim(coalesce(p_approver_email,'')));
  v_equipment public.equipment;
  v_submitter_authority jsonb;
  v_approver_authority jsonb;
  v_can_submit boolean := false;
  v_request public.equipment_release_requests;
  v_task_id uuid;
begin
  if auth.uid() is null or v_user_email='' then
    raise exception 'You must be signed in to submit Equipment Record Release.';
  end if;

  if v_approver_email='' then
    raise exception 'Equipment Approver is required.';
  end if;

  select * into v_equipment
  from public.equipment
  where id=p_equipment_id for update;

  if not found then
    raise exception 'Equipment record not found.';
  end if;

  v_submitter_authority := public.get_equipment_company_authority(v_equipment.tenant_id,v_user_email);

  -- Preserve current behavior: owner and creator remain allowed. Central Equipment
  -- Coordinator / Equipment Administrator authority is added as the enterprise path.
  v_can_submit :=
       lower(coalesce(v_equipment.owner_email,''))=v_user_email
    or lower(coalesce(v_equipment.created_by,''))=v_user_email
    or coalesce((v_submitter_authority->>'is_equipment_coordinator')::boolean,false)
    or exists (
      select 1
      from public.equipment_governance_members gm
      where gm.tenant_id=v_equipment.tenant_id
        and lower(gm.user_email)=v_user_email
        and gm.is_active=true
        and gm.role='coordinator'
    );

  if public.qualisphere_equipment_enforcement_enabled(v_equipment.tenant_id) then
    v_can_submit := public.qualisphere_equipment_permissions(v_equipment.tenant_id) @> array['equipment.view','equipment.submit']::text[]
      and ('equipment.coordinate'=any(public.qualisphere_equipment_permissions(v_equipment.tenant_id))
        or ('equipment.own'=any(public.qualisphere_equipment_permissions(v_equipment.tenant_id))
          and lower(trim(coalesce(v_equipment.owner_email,'')))=v_user_email));
    if not v_can_submit then
      raise exception 'Assigned Equipment submission permission is required.' using errcode='42501';
    end if;
  end if;

  if not v_can_submit then
    raise exception 'Only the Equipment Owner, record creator, Equipment Coordinator, or Equipment Administrator may submit this Equipment record for release.';
  end if;

  v_approver_authority := public.get_equipment_company_authority(v_equipment.tenant_id,v_approver_email);

  if not coalesce((v_approver_authority->>'is_equipment_approver')::boolean,false) then
    raise exception 'The selected user is not an authorized Equipment Approver or Administrator in User Administration.';
  end if;

  if v_equipment.record_status <> 'draft' then raise exception 'Only draft equipment can be submitted.'; end if;
  if v_approver_email=v_user_email or v_approver_email=lower(coalesce(v_equipment.owner_email,'')) then raise exception 'The Equipment Owner or submitter cannot approve their own record.'; end if;
  if exists (
    select 1
    from public.equipment_release_requests r
    where r.equipment_id=p_equipment_id
      and r.status='pending'
  ) then
    raise exception 'A pending Equipment Record Release request already exists for this equipment.';
  end if;

  if public.qualisphere_equipment_enforcement_enabled(v_equipment.tenant_id) then
    perform public.qualisphere_assert_equipment_release_ready(v_equipment.tenant_id,v_equipment.id);
  end if;
  insert into public.equipment_release_requests
    (tenant_id,equipment_id,submitted_by,approver_email,status)
  values
    (v_equipment.tenant_id,p_equipment_id,v_user_email,v_approver_email,'pending')
  returning * into v_request;

  update public.equipment
  set
    record_status='pending_release',
    equipment_status='pending_production_release',
    use_status='restricted',
    use_status_reason='Equipment is not authorized for operational use while Equipment Record Release is pending.'
  where id=p_equipment_id;

  -- Create one central My Workspace approval task for this release request.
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
    required,
    comments
  )
  values (
    'equipment',
    p_equipment_id,
    'equipment_record_release',
    'Equipment Approver',
    'Equipment Record Release: ' || coalesce(v_equipment.equipment_number,'Equipment'),
    'Review Equipment Master readiness and approve or reject the controlled Equipment Record Release.',
    v_approver_email,
    v_user_email,
    'pending',
    true,
    'Controlled Equipment Record Release approval.'
  )
  returning id into v_task_id;

  insert into public.notification_queue (
    recipient_email,
    subject,
    body,
    entity_type,
    entity_id,
    task_id,
    status
  )
  values (
    v_approver_email,
    'Equipment Record Release assigned: ' || coalesce(v_equipment.equipment_number,'Equipment'),
    'You have been assigned an Equipment Record Release approval. Please open My Workspace.',
    'equipment',
    p_equipment_id,
    v_task_id,
    'pending'
  );

  return v_request;
end;
$function$;
CREATE OR REPLACE FUNCTION public.decide_equipment_record_release(p_release_request_id uuid, p_decision text, p_comment text DEFAULT NULL::text)
 RETURNS equipment_release_requests
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_user_email text := lower(coalesce(auth.jwt()->>'email',''));
  v_decision text := lower(trim(coalesce(p_decision,'')));
  v_request public.equipment_release_requests;
  v_authority jsonb;
  v_is_admin boolean := false;
  v_is_equipment_approver boolean := false;
  v_now timestamptz := now();
begin
  if auth.uid() is null or v_user_email='' then
    raise exception 'You must be signed in to process Equipment Record Release.';
  end if;

  if v_decision not in ('approved','rejected') then
    raise exception 'Decision must be approved or rejected.';
  end if;

  if v_decision='rejected' and trim(coalesce(p_comment,''))='' then
    raise exception 'A comment is required when rejecting an Equipment Record Release.';
  end if;

  select * into v_request
  from public.equipment_release_requests
  where id=p_release_request_id for update;

  if not found then
    raise exception 'Equipment Record Release request not found.';
  end if;

  if v_request.status<>'pending' then
    raise exception 'This Equipment Record Release request is no longer pending.';
  end if;

  v_authority:=public.get_equipment_company_authority(v_request.tenant_id,v_user_email);
  v_is_admin:=coalesce((v_authority->>'is_admin')::boolean,false);
  v_is_equipment_approver:=coalesce((v_authority->>'is_equipment_approver')::boolean,false);

  if public.qualisphere_equipment_enforcement_enabled(v_request.tenant_id) then
    v_is_equipment_approver := public.qualisphere_equipment_permissions(v_request.tenant_id) @> array['equipment.view','equipment.approve']::text[];
    if not exists(select 1 from public.equipment e where e.id=v_request.equipment_id and e.tenant_id=v_request.tenant_id and e.record_status='pending_release' for update) then
      raise exception 'The Equipment record is not pending its assigned release approval.' using errcode='42501';
    end if;
  end if;

  if not v_is_equipment_approver then
    raise exception 'Only an authorized Equipment Approver or Administrator may process Equipment Record Release.';
  end if;

  if lower(coalesce(v_request.approver_email,''))<>v_user_email then
    raise exception 'This Equipment Record Release request is assigned to another Equipment Approver.';
  end if;

  if lower(v_request.submitted_by)=v_user_email or exists(select 1 from equipment where id=v_request.equipment_id and lower(owner_email)=v_user_email) then raise exception 'Self approval is not permitted.'; end if;
  if public.qualisphere_equipment_enforcement_enabled(v_request.tenant_id) and v_decision='approved' then
    perform public.qualisphere_assert_equipment_release_ready(v_request.tenant_id,v_request.equipment_id);
  end if;
  update public.equipment_release_requests
  set
    status=v_decision,
    decision_by=v_user_email,
    decision_at=v_now,
    decision_comment=nullif(trim(coalesce(p_comment,'')),'')
  where id=p_release_request_id
  returning * into v_request;

  if v_decision='approved' then
    update public.equipment
    set
      record_status='released',
      lifecycle_phase='operation_maintenance',
      equipment_status='active',
      lifecycle_status='released',
      use_status='available_for_use',
      use_status_reason='Equipment Master released through controlled Equipment Record Release.',
      released_by=v_user_email,
      released_at=v_now
    where id=v_request.equipment_id and tenant_id=v_request.tenant_id;
  else
    update public.equipment
    set
      record_status='draft',
      equipment_status='pending_production_release',
      use_status='restricted',
      use_status_reason=nullif(trim(coalesce(p_comment,'')),'')
    where id=v_request.equipment_id and tenant_id=v_request.tenant_id;
  end if;

  -- Close the corresponding central task so it no longer appears as pending.
  update public.approval_tasks
  set
    status=v_decision,
    comments=case
      when nullif(trim(coalesce(p_comment,'')),'') is not null
        then trim(p_comment)
      else comments
    end
  where entity_type='equipment'
    and entity_id=v_request.equipment_id
    and task_type='equipment_record_release'
    and lower(coalesce(assigned_to_email,''))=lower(coalesce(v_request.approver_email,''))
    and status='pending';



  return v_request;
end;
$function$;
-- The five-argument submission overload already delegates to the two-argument
-- function above, preserving department, job title, due date and task creation.
revoke all on function public.submit_equipment_record_for_release(uuid,text) from public,anon;
revoke all on function public.submit_equipment_record_for_release(uuid,text,text,text,date) from public,anon;
revoke all on function public.decide_equipment_record_release(uuid,text,text) from public,anon;
grant execute on function public.submit_equipment_record_for_release(uuid,text),public.submit_equipment_record_for_release(uuid,text,text,text,date),public.decide_equipment_record_release(uuid,text,text) to authenticated;

-- Requests must be managed by the existing authorized transaction RPCs, not
-- direct browser writes. The postgres-owned SECURITY DEFINER RPCs bypass RLS.
drop policy if exists equipment_functional_view on public.equipment_release_requests;
create policy equipment_functional_view on public.equipment_release_requests as restrictive for select to authenticated
using (public.qualisphere_equipment_can_view(tenant_id));
drop policy if exists equipment_functional_release_insert on public.equipment_release_requests;
create policy equipment_functional_release_insert on public.equipment_release_requests as restrictive for insert to authenticated  with check (not public.qualisphere_equipment_enforcement_enabled(tenant_id));
drop policy if exists equipment_functional_release_update on public.equipment_release_requests;
create policy equipment_functional_release_update on public.equipment_release_requests as restrictive for update to authenticated using (not public.qualisphere_equipment_enforcement_enabled(tenant_id)) with check (not public.qualisphere_equipment_enforcement_enabled(tenant_id));
drop policy if exists equipment_functional_release_delete on public.equipment_release_requests;
create policy equipment_functional_release_delete on public.equipment_release_requests as restrictive for delete to authenticated using (not public.qualisphere_equipment_enforcement_enabled(tenant_id)) ;

-- Restrict direct changes to the official release status and signature fields.
-- SECURITY INVOKER intentionally distinguishes an end-user direct update from
-- the existing checked, SECURITY DEFINER release transaction.
create or replace function public.qualisphere_guard_equipment_release_fields()
returns trigger language plpgsql security invoker set search_path=''
as $$
begin
  if current_user in ('authenticated','anon') and
     (public.qualisphere_equipment_enforcement_enabled(old.tenant_id) or public.qualisphere_equipment_enforcement_enabled(new.tenant_id)) and
     (new.record_status,new.released_by,new.released_at) is distinct from (old.record_status,old.released_by,old.released_at) then
    raise exception 'Use the controlled Equipment submission or release decision.' using errcode='42501';
  end if;
  return new;
end $$;
revoke all on function public.qualisphere_guard_equipment_release_fields() from public,anon,authenticated;
drop trigger if exists trg_zz_equipment_release_fields on public.equipment;
create trigger trg_zz_equipment_release_fields before update on public.equipment
for each row execute function public.qualisphere_guard_equipment_release_fields();

-- Generic approval task writes cannot silently reassign or complete Equipment
-- release approvals without updating their authoritative request.
create or replace function public.qualisphere_equipment_approval_task_access(p_equipment_id uuid,p_write boolean)
returns boolean language sql stable security definer set search_path=''
as $$
 select auth.uid() is not null and exists(select 1 from public.equipment e where e.id=p_equipment_id
   and (not public.qualisphere_equipment_enforcement_enabled(e.tenant_id)
    or (not p_write and public.qualisphere_equipment_permissions(e.tenant_id) @> array['equipment.view']::text[])));
$$;
revoke all on function public.qualisphere_equipment_approval_task_access(uuid,boolean) from public,anon;
grant execute on function public.qualisphere_equipment_approval_task_access(uuid,boolean) to authenticated;
drop policy if exists equipment_functional_approval_select on public.approval_tasks;
create policy equipment_functional_approval_select on public.approval_tasks as restrictive for select to authenticated using (lower(coalesce(entity_type,''))<>'equipment' or public.qualisphere_equipment_approval_task_access(entity_id,false)) ;
drop policy if exists equipment_functional_approval_insert on public.approval_tasks;
create policy equipment_functional_approval_insert on public.approval_tasks as restrictive for insert to authenticated  with check (lower(coalesce(entity_type,''))<>'equipment' or public.qualisphere_equipment_approval_task_access(entity_id,true));
drop policy if exists equipment_functional_approval_update on public.approval_tasks;
create policy equipment_functional_approval_update on public.approval_tasks as restrictive for update to authenticated using (lower(coalesce(entity_type,''))<>'equipment' or public.qualisphere_equipment_approval_task_access(entity_id,true)) with check (lower(coalesce(entity_type,''))<>'equipment' or public.qualisphere_equipment_approval_task_access(entity_id,true));
drop policy if exists equipment_functional_approval_delete on public.approval_tasks;
create policy equipment_functional_approval_delete on public.approval_tasks as restrictive for delete to authenticated using (lower(coalesce(entity_type,''))<>'equipment' or public.qualisphere_equipment_approval_task_access(entity_id,true)) ;
commit;
