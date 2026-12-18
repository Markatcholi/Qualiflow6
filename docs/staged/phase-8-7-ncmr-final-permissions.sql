-- Staged Internal NCMR operational, MRB, coordination and viewing permissions.
begin;
create or replace function public.qualisphere_ncmr_can_view_tenant(p_tenant_id uuid)
returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.tenants t where t.id=p_tenant_id and
  public.qualisphere_is_active_tenant_member(t.id)
  and public.qualisphere_tenant_module_enabled(t.id,'ncmr')
  and (not t.is_internal or 'ncmr.view'=any(public.qualisphere_ncmr_permissions(t.id))));
$$;
revoke all on function public.qualisphere_ncmr_can_view_tenant(uuid) from public,anon;
grant execute on function public.qualisphere_ncmr_can_view_tenant(uuid) to authenticated;
CREATE OR REPLACE FUNCTION public.qualisphere_can_access_ncmr(p_ncmr_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
  select exists (
    select 1
    from public.ncmrs n
    where n.id = p_ncmr_id
      and public.qualisphere_is_active_tenant_member(n.tenant_id)
      and public.qualisphere_tenant_module_enabled(n.tenant_id, 'ncmr')
      and public.qualisphere_ncmr_can_view_tenant(n.tenant_id)
  );
$function$
;
CREATE OR REPLACE FUNCTION public.qualisphere_can_coordinate_module(p_tenant_id uuid, p_module_code text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select case when p_module_code='ncmr' and exists(select 1 from public.tenants t where t.id=p_tenant_id and t.is_internal)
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
$function$
;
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
    if exists (select 1 from public.ncmrs n join public.tenants t on t.id=n.tenant_id and t.is_internal where n.id=p_ncmr_id) then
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
$function$
;
create or replace function public.qualisphere_ncmr_role_context(p_ncmr_id uuid)
returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('is_internal',t.is_internal,'permissions',public.qualisphere_ncmr_permissions(t.id))
 from public.ncmrs n join public.tenants t on t.id=n.tenant_id
 where n.id=p_ncmr_id and public.qualisphere_can_access_ncmr(n.id);
$$;
revoke all on function public.qualisphere_ncmr_role_context(uuid) from public,anon;
grant execute on function public.qualisphere_ncmr_role_context(uuid) to authenticated;

create or replace function public.qualisphere_validate_ncmr_remaining_assignees(p_ncmr_id uuid,p_emails text[],p_task_type text)
returns void language plpgsql security definer set search_path='' as $$
declare v_tenant uuid; v_permission text;
begin
 if auth.uid() is null or not public.qualisphere_can_govern_ncmr_tasks(p_ncmr_id) then
  raise exception 'Not authorized to assign NCMR tasks.';
 end if;
 v_permission:=case p_task_type when 'rework_task' then 'ncmr.task.operational' when 'mrb_approval' then 'ncmr.mrb.approve' end;
 if v_permission is null then raise exception 'Unsupported NCMR task type.'; end if;
 select n.tenant_id into v_tenant from public.ncmrs n join public.tenants t on t.id=n.tenant_id and t.is_internal where n.id=p_ncmr_id;
 if v_tenant is not null and exists(select 1 from unnest(coalesce(p_emails,array[]::text[])) e(email)
   where not public.qualisphere_ncmr_assignee_eligible(v_tenant,e.email,v_permission)) then
  raise exception '%',case when p_task_type='rework_task' then 'Rework assignees must be active employees with NCMR operational task permission in this company.' else 'MRB reviewers must be active employees with NCMR/MRB approval permission in this company.' end;
 end if;
end;
$$;
revoke all on function public.qualisphere_validate_ncmr_remaining_assignees(uuid,text[],text) from public,anon;
grant execute on function public.qualisphere_validate_ncmr_remaining_assignees(uuid,text[],text) to authenticated;

create or replace function public.qualisphere_validate_ncmr_rework_completion(p_task_id uuid)
returns void language plpgsql security definer set search_path='' as $$
declare v_task public.approval_tasks%rowtype; v_tenant uuid;
begin
 select * into v_task from public.approval_tasks where id=p_task_id and entity_type='ncmr' and task_type='rework_task' and status='pending';
 if not found or auth.uid() is null or lower(trim(coalesce(auth.jwt()->>'email',''))) <> lower(trim(coalesce(v_task.assigned_to_email,''))) then
  raise exception 'Only the assigned employee can complete or return this active Rework task.';
 end if;
 select n.tenant_id into v_tenant from public.ncmrs n join public.tenants t on t.id=n.tenant_id and t.is_internal where n.id=v_task.entity_id;
 if v_tenant is not null and not ('ncmr.task.operational'=any(public.qualisphere_ncmr_permissions(v_tenant))) then
  raise exception 'Only the assigned employee with NCMR operational task permission can complete or return this Rework task.';
 end if;
end;
$$;
revoke all on function public.qualisphere_validate_ncmr_rework_completion(uuid) from public,anon;
grant execute on function public.qualisphere_validate_ncmr_rework_completion(uuid) to authenticated;

create or replace function public.qualisphere_guard_ncmr_remaining_tasks()
returns trigger language plpgsql security definer set search_path='' as $$
declare v_tenant uuid; v_permission text; v_is_rework boolean;
begin
 if new.entity_type is distinct from 'ncmr' or coalesce(new.task_type,'') not in ('rework_task','mrb_approval','ncmr_mrb_approval','ncmr_mrb_review') then return new; end if;
 select n.tenant_id into v_tenant from public.ncmrs n join public.tenants t on t.id=n.tenant_id and t.is_internal where n.id=new.entity_id;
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
$$;
revoke all on function public.qualisphere_guard_ncmr_remaining_tasks() from public,anon,authenticated;
create trigger trg_ncmr_remaining_task_permission before insert or update on public.approval_tasks
for each row execute function public.qualisphere_guard_ncmr_remaining_tasks();

-- Restrictive read policies retain the existing company boundary, including child records.
create policy ncmrs_functional_view on public.ncmrs as restrictive for select to authenticated
 using (public.qualisphere_ncmr_can_view_tenant(tenant_id));
create policy ncmr_affected_items_functional_view on public.ncmr_affected_items as restrictive for select to authenticated using (public.qualisphere_can_access_ncmr(ncmr_id));
create policy ncmr_comments_functional_view on public.ncmr_comments as restrictive for select to authenticated using (public.qualisphere_can_access_ncmr(ncmr_id));
create policy ncmr_mrb_approvers_functional_view on public.ncmr_mrb_approvers as restrictive for select to authenticated using (public.qualisphere_can_access_ncmr(ncmr_id));
create policy ncmr_mrb_reviewers_functional_view on public.ncmr_mrb_reviewers as restrictive for select to authenticated using (public.qualisphere_can_access_ncmr(ncmr_id::uuid));

-- Prevent non-governing employees from saving the owner workflow. Preserve the
-- intake attachment write and the assigned reviewer's existing decision summary write.
create or replace function public.qualisphere_guard_ncmr_workflow_update()
returns trigger language plpgsql security definer set search_path='' as $$
declare v_permissions text[];
begin
 if not exists(select 1 from public.tenants t where t.id=old.tenant_id and t.is_internal) then return new; end if;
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
$$;
revoke all on function public.qualisphere_guard_ncmr_workflow_update() from public,anon,authenticated;
create trigger trg_04_ncmr_workflow_update_permission before update on public.ncmrs for each row execute function public.qualisphere_guard_ncmr_workflow_update();

-- Child record mutations: existing owners/coordinators, intake creation, assigned
-- rework results, and assigned MRB rejection configuration updates.
create or replace function public.qualisphere_guard_ncmr_child_function()
returns trigger language plpgsql security definer set search_path='' as $$
declare v_id uuid; v_tenant uuid; v_permissions text[]; v_email text:=lower(trim(coalesce(auth.jwt()->>'email','')));
begin
 if tg_op='DELETE' then v_id:=old.ncmr_id::uuid; else v_id:=new.ncmr_id::uuid; end if;
 select n.tenant_id into v_tenant from public.ncmrs n join public.tenants t on t.id=n.tenant_id and t.is_internal where n.id=v_id;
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
$$;
revoke all on function public.qualisphere_guard_ncmr_child_function() from public,anon,authenticated;
create trigger trg_ncmr_affected_items_functional_write before insert or update or delete on public.ncmr_affected_items for each row execute function public.qualisphere_guard_ncmr_child_function();
create trigger trg_ncmr_mrb_approvers_functional_write before insert or update or delete on public.ncmr_mrb_approvers for each row execute function public.qualisphere_guard_ncmr_child_function();
create trigger trg_ncmr_mrb_reviewers_functional_write before insert or update or delete on public.ncmr_mrb_reviewers for each row execute function public.qualisphere_guard_ncmr_child_function();
create trigger trg_ncmr_comments_functional_write before insert or update or delete on public.ncmr_comments for each row execute function public.qualisphere_guard_ncmr_child_function();

-- Read-only NCMR records cannot be deleted by a viewer.
create policy ncmrs_functional_delete on public.ncmrs as restrictive for delete to authenticated
 using (not exists(select 1 from public.tenants t where t.id=tenant_id and t.is_internal) or public.qualisphere_can_govern_ncmr_tasks(id));

-- Apply the Internal view permission to frozen records and linked history as well.
create or replace function public.qualisphere_ncmr_functional_record_visible(p_ncmr_id uuid)
returns boolean language sql stable security definer set search_path='' as $$
 select not exists(select 1 from public.ncmrs n join public.tenants t on t.id=n.tenant_id and t.is_internal where n.id=p_ncmr_id)
 or public.qualisphere_can_access_ncmr(p_ncmr_id);
$$;
revoke all on function public.qualisphere_ncmr_functional_record_visible(uuid) from public,anon;
grant execute on function public.qualisphere_ncmr_functional_record_visible(uuid) to authenticated;
create policy qms_record_snapshots_ncmr_functional_view on public.qms_record_snapshots as restrictive for select to authenticated
 using (lower(coalesce(module_code,''))<>'ncmr' or public.qualisphere_ncmr_functional_record_visible(record_id));
create policy qms_decision_snapshots_ncmr_functional_view on public.qms_decision_snapshots as restrictive for select to authenticated
 using (lower(coalesce(module_code,''))<>'ncmr' or public.qualisphere_ncmr_functional_record_visible(record_id));
create policy audit_logs_ncmr_functional_view on public.audit_logs as restrictive for select to authenticated
 using (lower(coalesce(entity_type,''))<>'ncmr' or public.qualisphere_ncmr_functional_record_visible(entity_id));
create policy collaboration_threads_ncmr_functional_view on public.collaboration_threads as restrictive for select to authenticated
 using (lower(coalesce(module,''))<>'ncmr' or public.qualisphere_ncmr_functional_record_visible(record_id));
create or replace function public.qualisphere_ncmr_thread_visible(p_thread_id uuid)
returns boolean language sql stable security definer set search_path='' as $$
 select not exists(select 1 from public.collaboration_threads th where th.id=p_thread_id and lower(th.module)='ncmr' and not public.qualisphere_ncmr_functional_record_visible(th.record_id));
$$;
revoke all on function public.qualisphere_ncmr_thread_visible(uuid) from public,anon;
grant execute on function public.qualisphere_ncmr_thread_visible(uuid) to authenticated;
create policy collaboration_participants_ncmr_functional_view on public.collaboration_participants as restrictive for select to authenticated
 using (public.qualisphere_ncmr_thread_visible(thread_id));
create policy collaboration_comments_ncmr_functional_view on public.collaboration_comments as restrictive for select to authenticated
 using (public.qualisphere_ncmr_thread_visible(thread_id));

create or replace function public.qualisphere_guard_ncmr_view_only_task_write()
returns trigger language plpgsql security definer set search_path='' as $$
declare v_type text; v_id uuid; v_tenant uuid;
begin
 if tg_op='DELETE' then v_type:=old.entity_type; v_id:=old.entity_id;
 else v_type:=new.entity_type; v_id:=new.entity_id; end if;
 if v_type='ncmr' and auth.uid() is not null then
  select n.tenant_id into v_tenant from public.ncmrs n join public.tenants t on t.id=n.tenant_id and t.is_internal where n.id=v_id;
  if v_tenant is not null and not (public.qualisphere_ncmr_permissions(v_tenant) && array['ncmr.create','ncmr.own','ncmr.coordinate','ncmr.task.operational','ncmr.task.technical','ncmr.mrb.approve']) then
   raise exception 'View-only NCMR access does not authorize task changes.';
  end if;
 end if;
 if tg_op='DELETE' then return old; end if;
 return new;
end;
$$;
revoke all on function public.qualisphere_guard_ncmr_view_only_task_write() from public,anon,authenticated;
create trigger trg_ncmr_view_only_task_write before insert or update or delete on public.approval_tasks for each row execute function public.qualisphere_guard_ncmr_view_only_task_write();
commit;
