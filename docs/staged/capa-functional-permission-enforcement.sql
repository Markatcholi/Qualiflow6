-- Apply after foundation and UI are deployed. Enforcement remains opt-in
-- until the final rollout; no workflow data or role assignments are changed.
begin;
create table if not exists public.capa_permission_activation (
 tenant_id uuid primary key references public.tenants(id) on delete cascade
);
alter table public.capa_permission_activation enable row level security;
revoke all on public.capa_permission_activation from public, anon, authenticated;

create or replace function public.qualisphere_capa_enforcement_enabled(p_tenant_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$ select exists(select 1 from public.capa_permission_activation a where a.tenant_id=p_tenant_id) $$;

create or replace function public.qualisphere_capa_can_view_tenant(p_tenant_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$ select public.qualisphere_is_active_tenant_member(p_tenant_id)
  and public.qualisphere_tenant_module_enabled(p_tenant_id,'capa')
  and (not public.qualisphere_capa_enforcement_enabled(p_tenant_id)
       or 'capa.view'=any(public.qualisphere_capa_permissions(p_tenant_id))) $$;

CREATE OR REPLACE FUNCTION public.qualisphere_capa_authorized_users(p_purpose text DEFAULT 'owner'::text)
 RETURNS TABLE(user_email text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
declare
  v_tenant_id uuid;
  v_caller text := lower(trim(coalesce(public.current_user_email(), '')));
  v_is_internal boolean := false;
  v_purpose text := lower(trim(coalesce(p_purpose, 'owner')));
begin
  v_tenant_id := public.qualisphere_current_capa_tenant();
  if v_tenant_id is null or v_caller = '' then return; end if;

  if public.qualisphere_capa_enforcement_enabled(v_tenant_id) then
    if not (public.qualisphere_capa_permissions(v_tenant_id) && array['capa.create','capa.own','capa.coordinate','capa.approve','capa.task.complete']) then return; end if;
    return query select distinct lower(trim(m.user_email))
    from public.tenant_memberships m
    where m.tenant_id=v_tenant_id and m.membership_status='active'
      and public.qualisphere_capa_assignee_eligible(v_tenant_id,m.user_email,
        case v_purpose when 'owner' then 'capa.own' when 'approver' then 'capa.approve'
          when 'task' then 'capa.task.complete' else 'invalid' end)
    order by 1;
    return;
  end if;

  select coalesce(t.is_internal, false) into v_is_internal
  from public.tenants t where t.id = v_tenant_id;

  if v_is_internal then
    return query
    with legacy_access as (
      select lower(trim(usr.user_email)) as email
      from public.user_security_roles usr
      where lower(trim(usr.role_code)) in ('capa_user','capa_coordinator','capa_administrator','approver','administrator','vp_quality')
      union
      select lower(trim(ur.user_email))
      from public.user_roles ur
      where lower(coalesce(ur.account_status, 'active')) <> 'inactive'
        and lower(trim(ur.role)) in ('admin','administrator','approver','vp_quality')
    )
    select distinct la.email from legacy_access la where la.email <> '' order by 1;
    return;
  end if;

  if not exists (
    select 1 from public.tenant_memberships tm
    where tm.tenant_id = v_tenant_id
      and lower(trim(tm.user_email)) = v_caller
      and lower(coalesce(tm.membership_status, 'active')) = 'active'
  ) then return; end if;

  return query
  select distinct lower(trim(tura.user_email)) as user_email
  from public.tenant_user_role_assignments tura
  join public.customer_roles cr on cr.id = tura.role_id and cr.tenant_id = tura.tenant_id
  join public.tenant_memberships tm on tm.tenant_id = tura.tenant_id and lower(trim(tm.user_email)) = lower(trim(tura.user_email))
  left join public.tenant_user_profiles tup on tup.tenant_id = tura.tenant_id and lower(trim(tup.user_email)) = lower(trim(tura.user_email))
  where tura.tenant_id = v_tenant_id
    and coalesce(tura.is_active, true)
    and coalesce(cr.is_active, true)
    and lower(coalesce(tm.membership_status, 'active')) = 'active'
    and lower(coalesce(tup.account_status, 'active')) <> 'inactive'
    and (case when v_purpose = 'approver'
      then lower(trim(cr.role_name)) in ('capa user','capa coordinator','capa administrator','capa approver','approver','administrator','vp quality')
      else lower(trim(cr.role_name)) in ('capa user','capa coordinator','capa administrator','administrator','vp quality') end)
  order by 1;
end;
$function$
;
CREATE OR REPLACE FUNCTION public.qualisphere_current_capa_role_codes()
 RETURNS TABLE(role_code text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
declare
  v_tenant_id uuid;
  v_email text := lower(trim(coalesce(public.current_user_email(), '')));
  v_is_internal boolean := false;
begin
  v_tenant_id := public.qualisphere_current_capa_tenant();
  if v_tenant_id is null or v_email = '' then return; end if;

  if public.qualisphere_capa_enforcement_enabled(v_tenant_id) then
    return query select 'capa_permission_enforced'::text
    union all select case p
      when 'capa.view' then 'capa_viewer'
      when 'capa.create' then 'capa_initiator'
      when 'capa.own' then 'capa_owner'
      when 'capa.coordinate' then 'capa_coordinator'
      when 'capa.task.complete' then 'capa_task_owner'
      when 'capa.approve' then 'approver' end
    from unnest(public.qualisphere_capa_permissions(v_tenant_id)) p;
    return;
  end if;
  select coalesce(t.is_internal, false) into v_is_internal
  from public.tenants t where t.id = v_tenant_id;

  if public.qualisphere_can_coordinate_module(v_tenant_id, 'capa') then
    return query select unnest(array['capa_coordinator', 'capa_user']::text[]);
  end if;

  if v_is_internal then
    return query
    select distinct x.role_code
    from (
      select lower(trim(usr.role_code)) as role_code
      from public.user_security_roles usr
      where lower(trim(usr.user_email)) = v_email
      union all
      select case lower(trim(ur.role))
        when 'admin' then 'administrator'
        when 'administrator' then 'administrator'
        when 'coordinator' then 'capa_coordinator'
        when 'approver' then 'approver'
        when 'vp_quality' then 'vp_quality'
        else lower(trim(ur.role))
      end
      from public.user_roles ur
      where lower(trim(ur.user_email)) = v_email
        and lower(coalesce(ur.account_status, 'active')) <> 'inactive'
    ) x
    where coalesce(x.role_code, '') <> '';
    return;
  end if;

  if not exists (
    select 1
    from public.tenant_memberships tm
    left join public.tenant_user_profiles tup
      on tup.tenant_id = tm.tenant_id
     and lower(trim(tup.user_email)) = lower(trim(tm.user_email))
    where tm.tenant_id = v_tenant_id
      and lower(trim(tm.user_email)) = v_email
      and lower(coalesce(tm.membership_status, 'active')) = 'active'
      and lower(coalesce(tup.account_status, 'active')) <> 'inactive'
  ) then return; end if;

  return query
  select distinct mapped.role_code
  from public.tenant_user_role_assignments tura
  join public.customer_roles cr on cr.id = tura.role_id and cr.tenant_id = tura.tenant_id
  cross join lateral (
    select unnest(case lower(trim(cr.role_name))
      when 'administrator' then array['administrator','capa_administrator','capa_coordinator','capa_user']::text[]
      when 'capa administrator' then array['capa_administrator','capa_coordinator','capa_user']::text[]
      when 'capa coordinator' then array['capa_coordinator','capa_user']::text[]
      when 'capa user' then array['capa_user']::text[]
      when 'capa approver' then array['capa_approver','approver']::text[]
      when 'approver' then array['approver']::text[]
      when 'vp quality' then array['vp_quality','capa_approver','approver']::text[]
      else array[]::text[] end) as role_code
  ) mapped
  where tura.tenant_id = v_tenant_id
    and lower(trim(tura.user_email)) = v_email
    and coalesce(tura.is_active, true)
    and coalesce(cr.is_active, true);
end;
$function$
;

drop policy if exists capas_functional_view on public.capas;
create policy capas_functional_view on public.capas as restrictive for select to authenticated
using (public.qualisphere_capa_can_view_tenant(tenant_id));

-- Parent visibility also scopes existing restrictive child/central task policies.
-- All writes below are checked independently of the client.
create or replace function public.qualisphere_capa_owner_email(p public.capas)
returns text language sql immutable set search_path=''
as $$ select lower(trim(coalesce(nullif(p.owner_email,''),nullif(p.owner,''),p.created_by,''))) $$;

create or replace function public.qualisphere_capa_changed_keys(a jsonb,b jsonb)
returns text[] language sql immutable set search_path=''
as $$ select coalesce(array_agg(k),array[]::text[]) from jsonb_object_keys(b) k where a->k is distinct from b->k $$;

create or replace function public.qualisphere_guard_capa_record()
returns trigger language plpgsql security definer set search_path=''
as $$
declare
 c public.capas; perms text[]; actor text := lower(trim(coalesce(auth.jwt()->>'email','')));
 changes text[]; gate text; task_kind text; gate_status text;
 owner_ok boolean; coordinator boolean; approval_ok boolean := false;
 newj jsonb; oldj jsonb;
begin
 if auth.uid() is null then if tg_op='DELETE' then return old; else return new; end if; end if;
 if tg_op='INSERT' then c:=new; else c:=old; end if;
 if not public.qualisphere_capa_enforcement_enabled(c.tenant_id) then
   if tg_op='DELETE' then return old; else return new; end if;
 end if;
 perms:=public.qualisphere_capa_permissions(c.tenant_id);
 if not ('capa.view'=any(perms)) then raise exception 'CAPA view permission is required.'; end if;
 if tg_op='INSERT' then
   if not ('capa.create'=any(perms)) then raise exception 'CAPA initiation permission is required.'; end if;
   if not public.qualisphere_capa_assignee_eligible(new.tenant_id,public.qualisphere_capa_owner_email(new),'capa.own') then
     raise exception 'CAPA Owner must be an active employee with CAPA ownership permission in this company.';
   end if;
   if new.status is distinct from 'initiation' or coalesce(new.is_locked,false) then raise exception 'New CAPA must start in initiation.'; end if;
   foreach gate in array array['initiation','investigation','action_plan','implementation','effectiveness_plan','closure'] loop
     if to_jsonb(new)->>(gate||'_approval_status') in ('approved','rejected') then raise exception 'New CAPA cannot contain an approval decision.'; end if;
   end loop;
   if new.closed_at is not null or new.signed_at is not null then raise exception 'New CAPA cannot contain a closure signature.'; end if;
   return new;
 end if;
 if tg_op='DELETE' then raise exception 'CAPA records cannot be deleted through functional access.'; end if;
 owner_ok:='capa.own'=any(perms) and actor=public.qualisphere_capa_owner_email(old);
 coordinator:='capa.coordinate'=any(perms);
 oldj:=to_jsonb(old); newj:=to_jsonb(new);
 changes:=public.qualisphere_capa_changed_keys(oldj,newj);
 if cardinality(changes)=0 then return new; end if;
 if changes && array['id','tenant_id','capa_number','created_by','created_at'] then raise exception 'CAPA identity cannot be changed.'; end if;
 if changes && array['owner','owner_email'] then
   if not (owner_ok or coordinator) or coalesce(old.is_locked,false) or old.status in ('closed','cancelled') then
     raise exception 'Only the assigned CAPA owner or coordinator can reassign an open CAPA.';
   end if;
   if not public.qualisphere_capa_assignee_eligible(old.tenant_id,public.qualisphere_capa_owner_email(new),'capa.own') then
     raise exception 'CAPA Owner must be an active employee with CAPA ownership permission in this company.';
   end if;
   if not (changes <@ array['owner','owner_email']) then raise exception 'Owner changes must be saved separately.'; end if;
   return new;
 end if;
 -- Controlled return: existing workflow return log and exact coordinator identity.
 if changes && array['workflow_returned_at','workflow_returned_by','workflow_return_target','workflow_return_reason'] then
   if not coordinator or lower(coalesce(new.workflow_returned_by,''))<>actor
      or not exists(select 1 from public.capa_workflow_returns w where w.capa_id=old.id
        and lower(w.returned_by)=actor and w.returned_at=new.workflow_returned_at
        and w.target_phase=new.workflow_return_target) then raise exception 'CAPA coordination permission and a recorded workflow return are required.'; end if;
   if exists(select 1 from unnest(changes) k where k not in ('status','is_locked','locked_at','locked_by','implemented_by','implemented_at','workflow_returned_at','workflow_returned_by','workflow_return_target','workflow_return_reason')
      and k !~ '^(initiation|investigation|action_plan|implementation|effectiveness_plan|closure)_(approval_status|submitted_by|submitted_at|approved_by|approved_at|approval_comments)$') then
     raise exception 'Workflow return cannot modify CAPA content.';
   end if;
   if new.status is distinct from new.workflow_return_target or coalesce(new.is_locked,false) then raise exception 'Invalid CAPA workflow return.'; end if;
   return new;
 end if;
 -- Approval results are written by the existing task-sync trigger and review page.
 -- Require the actual actor's corresponding signed task, and all required approvals
 -- for an approved gate. Only the gate's approval fields and phase may be changed.
 foreach gate in array array['initiation','investigation','action_plan','implementation','effectiveness_plan','closure'] loop
   if changes && array[gate||'_approved_by',gate||'_approved_at',gate||'_approval_comments',gate||'_rejected_by',gate||'_rejected_at',gate||'_rejection_comments']
      or (gate||'_approval_status'=any(changes) and newj->>(gate||'_approval_status') in ('approved','rejected'))
      or ('status'=any(changes) and newj->>(gate||'_approval_status') in ('approved','rejected')
        and new.status=case gate||':'||(newj->>(gate||'_approval_status'))
          when 'initiation:approved' then 'evaluation' when 'initiation:rejected' then 'initiation'
          when 'investigation:approved' then 'action_plan' when 'investigation:rejected' then 'investigation'
          when 'action_plan:approved' then 'implementation_task_assignment' when 'action_plan:rejected' then 'action_plan'
          when 'implementation:approved' then 'effectiveness_plan' when 'implementation:rejected' then 'implementation'
          when 'effectiveness_plan:approved' then 'effectiveness_verification' when 'effectiveness_plan:rejected' then 'effectiveness_plan'
          when 'closure:approved' then 'closed' when 'closure:rejected' then 'effectiveness_verification' end
        and 'capa.approve'=any(perms) and not owner_ok)
      or (gate='closure' and old.status='closed' and new.status='closed' and changes && array['closed_at','signed_by','signed_at','signature_meaning']) then
     gate_status:=newj->>(gate||'_approval_status'); task_kind:='capa_'||gate||'_approval';
     if not ('capa.approve'=any(perms)) or coalesce(gate_status,'') not in ('approved','rejected') or not exists (
       select 1 from public.approval_tasks t where t.entity_type='capa' and t.entity_id=old.id and t.task_type=task_kind
       and lower(t.assigned_to_email)=actor and t.status=gate_status and lower(coalesce(t.signed_by,''))=actor
     ) then raise exception 'Only an assigned CAPA approver may record the approval decision.'; end if;
     if new.status is distinct from old.status and new.status not in (
       case gate||':'||gate_status
          when 'initiation:approved' then 'evaluation' when 'initiation:rejected' then 'initiation'
          when 'investigation:approved' then 'action_plan' when 'investigation:rejected' then 'investigation'
          when 'action_plan:approved' then 'implementation' when 'action_plan:rejected' then 'action_plan'
          when 'implementation:approved' then 'effectiveness_plan' when 'implementation:rejected' then 'implementation'
          when 'effectiveness_plan:approved' then 'effectiveness_verification' when 'effectiveness_plan:rejected' then 'effectiveness_plan'
          when 'closure:approved' then 'closed' when 'closure:rejected' then 'effectiveness_review' end,
       case gate||':'||gate_status when 'action_plan:approved' then 'implementation_task_assignment'
          when 'closure:rejected' then 'effectiveness_verification' else '___no_alternative___' end)
       then raise exception 'Invalid CAPA approval transition.'; end if;
     if gate_status='approved' and exists(select 1 from public.approval_tasks t
       where t.entity_type='capa' and t.entity_id=old.id and t.task_type=task_kind and coalesce(t.required,true)
       and t.status='pending') then raise exception 'Required CAPA approvals remain pending.'; end if;
     if not (changes <@ (array['status',gate||'_approval_status',gate||'_approved_by',gate||'_approved_at',gate||'_approval_comments',gate||'_rejected_by',gate||'_rejected_at',gate||'_rejection_comments']
       || case when gate='closure' then array['approved_by','approved_at','signed_by','signed_at','signature_meaning','capa_signature_meaning','capa_closed_by','closed_at','is_locked','locked_by','locked_at'] else array[]::text[] end)) then
       raise exception 'Approval may not edit CAPA content.';
     end if;
     approval_ok:=true;
   end if;
 end loop;
 if approval_ok then return new; end if;
 -- The review page may repeat the same gate update after database sync.
 if coalesce(old.is_locked,false) or old.status in ('closed','cancelled') then raise exception 'Closed or locked CAPA records are immutable.'; end if;
 if coordinator and new.status='cancelled' and changes <@ array['status','cancel_reason','cancellation_justification','cancelled_by','cancelled_at','is_locked','locked_by','locked_at'] then return new; end if;
 if not owner_ok then raise exception 'Only the assigned employee with CAPA ownership permission can edit this record.'; end if;
 foreach gate in array array['initiation','investigation','action_plan','implementation','effectiveness_plan','closure'] loop
   if oldj->>(gate||'_approval_status')='approved' and gate||'_approval_status'=any(changes) then raise exception 'Approved CAPA gates require a controlled workflow return.'; end if;
 end loop;
 if new.status='closed' or changes && array['approved_by','approved_at','signed_by','signed_at','signature_meaning','capa_signature_meaning','capa_closed_by','closed_at'] then
   raise exception 'CAPA closure requires assigned closure approval.';
 end if;
 return new;
end $$;
drop trigger if exists trg_03_capa_functional_record on public.capas;
create trigger trg_03_capa_functional_record before insert or update or delete on public.capas
for each row execute function public.qualisphere_guard_capa_record();

-- Central task authorization checks both old and new identity to prevent
-- reparenting or changing a task into/out of the CAPA module.
create or replace function public.qualisphere_guard_capa_central_task()
returns trigger language plpgsql security definer set search_path=''
as $$
declare
 t public.approval_tasks; c public.capas; perms text[]; actor text:=lower(trim(coalesce(auth.jwt()->>'email','')));
 permission text; manager boolean; assignee boolean; changes text[];
begin
 if auth.uid() is null then if tg_op='DELETE' then return old; else return new; end if; end if;
 if tg_op='UPDATE' and (new.entity_type is distinct from old.entity_type or new.entity_id is distinct from old.entity_id or new.task_type is distinct from old.task_type or new.capa_task_id is distinct from old.capa_task_id)
   and exists(select 1 from public.capas parent where
     ((lower(coalesce(old.entity_type,''))='capa' and parent.id=old.entity_id) or (lower(coalesce(new.entity_type,''))='capa' and parent.id=new.entity_id))
     and public.qualisphere_capa_enforcement_enabled(parent.tenant_id)) then
   raise exception 'CAPA task identity cannot be changed.';
 end if;
 if tg_op='INSERT' then t:=new; else t:=old; end if;
 if lower(coalesce(t.entity_type,''))<>'capa' then if tg_op='DELETE' then return old; else return new; end if; end if;
 select * into c from public.capas where id=t.entity_id;
 if c.id is null then raise exception 'CAPA task requires a valid CAPA.'; end if;
 if not public.qualisphere_capa_enforcement_enabled(c.tenant_id) then if tg_op='DELETE' then return old; else return new; end if; end if;
 perms:=public.qualisphere_capa_permissions(c.tenant_id);
 if not ('capa.view'=any(perms)) then raise exception 'CAPA view permission is required.'; end if;
 if t.entity_type<>'capa' then raise exception 'CAPA task entity type must be capa.'; end if;
 if t.task_type='capa_implementation_task' then
   permission:='capa.task.complete';
 elsif t.task_type in ('capa_initiation_approval','capa_investigation_approval','capa_action_plan_approval','capa_implementation_approval','capa_effectiveness_plan_approval','capa_closure_approval') then
   permission:='capa.approve';
 else raise exception 'Unsupported CAPA task type.'; end if;
 manager:='capa.coordinate'=any(perms) or ('capa.own'=any(perms) and actor=public.qualisphere_capa_owner_email(c));
 assignee:=permission=any(perms) and actor=lower(trim(coalesce(t.assigned_to_email,'')));
 if tg_op='INSERT' then
   if not manager or c.status in ('closed','cancelled') or coalesce(c.is_locked,false) or new.status<>'pending' then raise exception 'Only the CAPA owner or coordinator can assign pending CAPA tasks.'; end if;
   if not public.qualisphere_capa_assignee_eligible(c.tenant_id,new.assigned_to_email,permission) then raise exception 'Assigned CAPA employee must have the required task or approval permission in this company.'; end if;
   if permission='capa.task.complete' and not exists(select 1 from public.capa_tasks k where k.id=new.capa_task_id and k.capa_id=c.id and lower(coalesce(nullif(k.owner_email,''),k.owner))=lower(new.assigned_to_email)) then raise exception 'Implementation task must match the assigned CAPA task.'; end if;
   return new;
 end if;
 if tg_op='DELETE' then
   if not manager or old.status<>'pending' or c.status in ('closed','cancelled') then raise exception 'Only the CAPA owner or coordinator can remove pending tasks.'; end if;
   return old;
 end if;
 changes:=public.qualisphere_capa_changed_keys(to_jsonb(old),to_jsonb(new));
 if cardinality(changes)=0 then return new; end if;
 if old.status<>'pending' or c.status='closed' or coalesce(c.is_locked,false) then raise exception 'Completed CAPA tasks and closed records cannot be modified.'; end if;
 if permission='capa.task.complete' and not exists(select 1 from public.capa_tasks k where k.id=old.capa_task_id and k.capa_id=c.id) then raise exception 'Implementation task must match its CAPA.'; end if;
 if 'assigned_to_email'=any(changes) then
   if not (manager or assignee) or not (changes <@ array['assigned_to_email','reassigned_from_email','reassigned_by_email','reassigned_at','reassignment_reason']) then raise exception 'CAPA reassignment requires authorized task access.'; end if;
   if not public.qualisphere_capa_assignee_eligible(c.tenant_id,new.assigned_to_email,permission) then raise exception 'New CAPA assignee must have the required task or approval permission in this company.'; end if;
   return new;
 end if;
 if new.status='cancelled' and changes <@ array['status','comments','approver_comment'] then
   if manager or (permission='capa.approve' and permission=any(perms) and exists(select 1 from public.approval_tasks a where a.entity_type='capa' and a.entity_id=c.id and a.task_type=t.task_type and a.status='rejected' and lower(a.assigned_to_email)=actor and lower(a.signed_by)=actor)) then return new; end if;
 end if;
 if not assignee then raise exception 'Only the assigned employee with the required CAPA permission can complete this task.'; end if;
 if permission='capa.approve' and new.status not in ('approved','rejected') then raise exception 'CAPA approval requires an approve or reject decision.'; end if;
 if permission='capa.task.complete' and new.status not in ('approved','complete','completed') then raise exception 'CAPA implementation task must be completed by its assignee.'; end if;
 if lower(coalesce(new.signed_by,''))<>actor or new.signed_at is null
   or not (changes <@ array['status','approver_comment','comments','signature_meaning','signed_by','signed_at','completion_comment','completed_by','completed_at','completed_by_email','task_attachments']) then raise exception 'CAPA task completion requires the assigned employee electronic signature.'; end if;
 return new;
end $$;
drop trigger if exists trg_capa_functional_central_task on public.approval_tasks;
create trigger trg_capa_functional_central_task before insert or update or delete on public.approval_tasks
for each row execute function public.qualisphere_guard_capa_central_task();


-- Implementation plan and assigned task completion, including the existing
-- central approval_tasks synchronization.
create or replace function public.qualisphere_guard_capa_implementation()
returns trigger language plpgsql security definer set search_path=''
as $$
declare t public.capa_tasks; c public.capas; perms text[]; actor text:=lower(trim(coalesce(auth.jwt()->>'email','')));
 manager boolean; assigned boolean; changes text[]; target text;
begin
 if auth.uid() is null then if tg_op='DELETE' then return old; else return new; end if; end if;
 if tg_op='INSERT' then t:=new; else t:=old; end if;
 if tg_op='UPDATE' and (new.id is distinct from old.id or new.capa_id is distinct from old.capa_id)
   and exists(select 1 from public.capas p where p.id in (old.capa_id,new.capa_id) and public.qualisphere_capa_enforcement_enabled(p.tenant_id)) then raise exception 'CAPA implementation task identity cannot change.'; end if;
 select * into c from public.capas where id=t.capa_id;
 if c.id is null then raise exception 'CAPA implementation task must have a valid parent.'; end if;
 if not public.qualisphere_capa_enforcement_enabled(c.tenant_id) then if tg_op='DELETE' then return old; else return new; end if; end if;
 perms:=public.qualisphere_capa_permissions(c.tenant_id);
 if not ('capa.view'=any(perms)) or c.status in ('closed','cancelled') or coalesce(c.is_locked,false) then raise exception 'CAPA task access is locked or unauthorized.'; end if;
 manager:=('capa.own'=any(perms) and actor=public.qualisphere_capa_owner_email(c)) or 'capa.coordinate'=any(perms);
 assigned:='capa.task.complete'=any(perms) and actor=lower(trim(coalesce(nullif(t.owner_email,''),t.owner,'')));
 if tg_op='INSERT' then
   if not manager or new.status not in ('assigned','draft','open') then raise exception 'CAPA task assignment requires ownership or coordination permission.'; end if;
   if not public.qualisphere_capa_assignee_eligible(c.tenant_id,coalesce(nullif(new.owner_email,''),new.owner),'capa.task.complete') then raise exception 'CAPA task owner must be an active employee with CAPA implementation task permission in this company.'; end if;
   return new;
 end if;
 if tg_op='DELETE' then
   if not manager or old.status not in ('draft','assigned') then raise exception 'Only the CAPA owner or coordinator may remove planned implementation tasks.'; end if;
   return old;
 end if;
 changes:=public.qualisphere_capa_changed_keys(to_jsonb(old),to_jsonb(new));
 if cardinality(changes)=0 then return new; end if;
 if changes && array['owner','owner_email'] then
   target:=coalesce(nullif(new.owner_email,''),new.owner);
   if not public.qualisphere_capa_assignee_eligible(c.tenant_id,target,'capa.task.complete') then raise exception 'CAPA task owner must have implementation task permission.'; end if;
   -- Existing central task reassignment is propagated after its own authorization.
   if pg_trigger_depth()>1 and changes <@ array['owner','owner_email'] and exists(select 1 from public.approval_tasks a where a.entity_type='capa' and a.entity_id=c.id and a.capa_task_id=t.id and a.task_type='capa_implementation_task' and lower(a.assigned_to_email)=lower(target) and a.status='pending') then return new; end if;
   if not manager or old.status not in ('assigned','draft') then raise exception 'Only planned CAPA tasks may be edited or reassigned here.'; end if;
 end if;
 if new.status='complete' and old.status is distinct from 'complete' then
   if not assigned or lower(coalesce(new.completed_by,''))<>actor or new.completed_at is null
      or not (changes <@ array['status','completion_evidence','completed_by','completed_at','signature_meaning']) then raise exception 'Only the assigned CAPA implementation employee may complete this task.'; end if;
   return new;
 end if;
 if manager and (old.status in ('assigned','draft') and changes <@ array['task_type','task_title','task_description','owner','owner_email','due_date','sequence_order','status'] and new.status in ('assigned','draft','open')
   or changes <@ array['status'] and new.status in ('in_progress','blocked','pending_review','open')) then return new; end if;
 raise exception 'CAPA implementation task changes are not authorized.';
end $$;
drop trigger if exists trg_capa_functional_implementation on public.capa_tasks;
create trigger trg_capa_functional_implementation before insert or update or delete on public.capa_tasks
for each row execute function public.qualisphere_guard_capa_implementation();

-- Configuration and legacy approval rows use the same eligible employee rule.
create or replace function public.qualisphere_guard_capa_gate()
returns trigger language plpgsql security definer set search_path=''
as $$
declare a jsonb; b jsonb; c public.capas; perms text[]; actor text:=lower(trim(coalesce(auth.jwt()->>'email','')));
 manager boolean; changes text[]; gate text; decision text; status_key text; email text;
begin
 if auth.uid() is null then if tg_op='DELETE' then return old; else return new; end if; end if;
 if tg_op<>'INSERT' then a:=to_jsonb(old); end if;
 if tg_op<>'DELETE' then b:=to_jsonb(new); end if;
 if tg_op='UPDATE' and (a->'id' is distinct from b->'id' or a->'capa_id' is distinct from b->'capa_id' or a->'approval_gate' is distinct from b->'approval_gate')
   and exists(select 1 from public.capas p where p.id in ((a->>'capa_id')::uuid,(b->>'capa_id')::uuid) and public.qualisphere_capa_enforcement_enabled(p.tenant_id)) then raise exception 'CAPA gate identity cannot change.'; end if;
 select * into c from public.capas where id=(coalesce(a,b)->>'capa_id')::uuid;
 if c.id is null then raise exception 'CAPA approval row requires a valid CAPA.'; end if;
 if not public.qualisphere_capa_enforcement_enabled(c.tenant_id) then if tg_op='DELETE' then return old; else return new; end if; end if;
 perms:=public.qualisphere_capa_permissions(c.tenant_id);
 if not ('capa.view'=any(perms)) then raise exception 'CAPA view permission is required.'; end if;
 manager:=('capa.own'=any(perms) and actor=public.qualisphere_capa_owner_email(c)) or 'capa.coordinate'=any(perms);
 status_key:=case when tg_table_name='capa_gate_approvers' then 'approval_status' else 'task_status' end;
 gate:=coalesce(a,b)->>'approval_gate';
 if tg_op='UPDATE' then
   changes:=public.qualisphere_capa_changed_keys(a,b);
   if cardinality(changes)=0 then return new; end if;
   decision:=b->>status_key;
   if decision in ('approved','rejected') and changes <@ array[status_key,'updated_at','completed_by','completed_at','comments','signature_meaning'] then
     if 'capa.approve'=any(perms) and lower(a->>'approver_email')=actor and exists(select 1 from public.approval_tasks t where t.entity_type='capa' and t.entity_id=c.id and t.task_type='capa_'||gate||'_approval' and lower(t.assigned_to_email)=actor and t.status=decision and lower(t.signed_by)=actor) then return new; end if;
     raise exception 'Only the assigned CAPA approver may record a decision.';
   end if;
   if pg_trigger_depth()>1 and changes <@ array['approver_email','updated_at'] and exists(select 1 from public.approval_tasks t where t.entity_type='capa' and t.entity_id=c.id and t.task_type='capa_'||gate||'_approval' and lower(t.assigned_to_email)=lower(b->>'approver_email') and t.status='pending') then return new; end if;
 end if;
 if not manager or c.status in ('closed','cancelled') or coalesce(c.is_locked,false) then raise exception 'CAPA approver configuration requires assigned ownership or coordination permission.'; end if;
 if tg_op='DELETE' then return old; end if;
 if tg_op='INSERT' or a->'approver_email' is distinct from b->'approver_email' then
   if not public.qualisphere_capa_assignee_eligible(c.tenant_id,b->>'approver_email','capa.approve') then raise exception 'CAPA approver must be an active employee with CAPA approval permission in this company.'; end if;
 end if;
 if b->>status_key in ('approved','rejected') and (tg_op='INSERT' or a->status_key is distinct from b->status_key) then raise exception 'An approval decision requires an assigned approval task.'; end if;
 return new;
end $$;
drop trigger if exists trg_capa_functional_gate on public.capa_gate_approvers;
create trigger trg_capa_functional_gate before insert or update or delete on public.capa_gate_approvers
for each row execute function public.qualisphere_guard_capa_gate();
drop trigger if exists trg_capa_functional_legacy_gate on public.capa_approval_tasks;
create trigger trg_capa_functional_legacy_gate before insert or update or delete on public.capa_approval_tasks
for each row execute function public.qualisphere_guard_capa_gate();

-- Reassignment in My Workspace also keeps the actual implementation/gate
-- assignment aligned (previously only the central task changed).
create or replace function public.qualisphere_sync_capa_reassignment()
returns trigger language plpgsql security definer set search_path=''
as $$
declare tenant uuid; gate text;
begin
 if new.entity_type<>'capa' or new.assigned_to_email is not distinct from old.assigned_to_email then return new; end if;
 select c.tenant_id into tenant from public.capas c where c.id=new.entity_id;
 if not public.qualisphere_capa_enforcement_enabled(tenant) then return new; end if;
 if new.task_type='capa_implementation_task' then
   update public.capa_tasks set owner=new.assigned_to_email,owner_email=new.assigned_to_email
   where id=new.capa_task_id and capa_id=new.entity_id;
 else
   gate:=substring(new.task_type from '^capa_(.*)_approval$');
   update public.capa_gate_approvers set approver_email=new.assigned_to_email,updated_at=now()
   where capa_id=new.entity_id and approval_gate=gate and lower(approver_email)=lower(old.assigned_to_email);
 end if;
 return new;
end $$;
drop trigger if exists trg_capa_sync_reassignment on public.approval_tasks;
create trigger trg_capa_sync_reassignment after update of assigned_to_email on public.approval_tasks
for each row execute function public.qualisphere_sync_capa_reassignment();

create or replace function public.qualisphere_guard_capa_workflow_return()
returns trigger language plpgsql security definer set search_path=''
as $$
declare tenant uuid; actor text:=lower(trim(coalesce(auth.jwt()->>'email',''))); id_capa uuid;
begin
 if auth.uid() is null then if tg_op='DELETE' then return old; else return new; end if; end if;
 if tg_op='INSERT' then id_capa:=new.capa_id; else id_capa:=old.capa_id; end if;
 select c.tenant_id into tenant from public.capas c where c.id=id_capa;
 if not public.qualisphere_capa_enforcement_enabled(tenant) then if tg_op='DELETE' then return old; else return new; end if; end if;
 if tg_op<>'INSERT' then raise exception 'CAPA workflow return audit history is immutable.'; end if;
 if not (public.qualisphere_capa_permissions(tenant) @> array['capa.view','capa.coordinate'])
   or actor<>lower(coalesce(new.returned_by,'')) then raise exception 'CAPA workflow return requires coordination permission.'; end if;
 return new;
end $$;
drop trigger if exists trg_capa_functional_workflow_return on public.capa_workflow_returns;
create trigger trg_capa_functional_workflow_return before insert or update or delete on public.capa_workflow_returns
for each row execute function public.qualisphere_guard_capa_workflow_return();
drop policy if exists capa_workflow_returns_functional_coordinator on public.capa_workflow_returns;
create policy capa_workflow_returns_functional_coordinator on public.capa_workflow_returns for insert to authenticated
with check (lower(returned_by)=lower(auth.jwt()->>'email') and exists(select 1 from public.capas c where c.id=capa_id
  and public.qualisphere_capa_enforcement_enabled(c.tenant_id)
  and public.qualisphere_capa_permissions(c.tenant_id) @> array['capa.view','capa.coordinate']));

-- Only tenant-scoped RPCs/visibility helpers are exposed to authenticated callers.
revoke all on function public.qualisphere_guard_capa_record(),public.qualisphere_guard_capa_central_task(),public.qualisphere_guard_capa_implementation(),public.qualisphere_guard_capa_gate(),public.qualisphere_sync_capa_reassignment(),public.qualisphere_guard_capa_workflow_return() from public,anon,authenticated;
revoke all on function public.qualisphere_capa_enforcement_enabled(uuid),public.qualisphere_capa_can_view_tenant(uuid),public.qualisphere_current_capa_role_codes(),public.qualisphere_capa_authorized_users(text) from public,anon;
grant execute on function public.qualisphere_capa_enforcement_enabled(uuid),public.qualisphere_capa_can_view_tenant(uuid),public.qualisphere_current_capa_role_codes(),public.qualisphere_capa_authorized_users(text) to authenticated;
commit;
