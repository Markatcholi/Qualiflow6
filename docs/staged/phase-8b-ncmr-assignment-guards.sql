-- STAGED ONLY: activate after role reconciliation and regression testing.
create or replace function public.qualisphere_guard_ncmr_owner_assignment()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
 if tg_op='INSERT' then
   if not ('ncmr.create'=any(public.qualisphere_ncmr_permissions(new.tenant_id))) then
     raise exception 'NCMR initiation permission required.';
   end if;
 end if;
 if tg_op='UPDATE' then
   if new.owner is not distinct from old.owner and new.tenant_id is not distinct from old.tenant_id then return new; end if;
   if not public.qualisphere_can_govern_ncmr_tasks(old.id) then raise exception 'NCMR owner reassignment denied.'; end if;
 end if;
 if not public.qualisphere_ncmr_assignee_eligible(new.tenant_id,new.owner,'ncmr.own') then
   raise exception 'Select an eligible NCMR owner in this company.';
 end if;
 return new;
end; $$;
revoke all on function public.qualisphere_guard_ncmr_owner_assignment() from public,anon,authenticated;
-- Trigger ordering must follow existing tenant resolution.
create trigger zz_ncmr_owner_eligibility before insert or update of owner,tenant_id on public.ncmrs
for each row execute function public.qualisphere_guard_ncmr_owner_assignment();

create or replace function public.qualisphere_guard_ncmr_task_assignment()
returns trigger language plpgsql security definer set search_path to '' as $$
declare n public.ncmrs%rowtype; p text; actor text; changed boolean;
begin
 if tg_op='UPDATE' then
   if lower(old.entity_type)='ncmr' and (new.entity_type is distinct from old.entity_type or new.entity_id is distinct from old.entity_id or new.task_type is distinct from old.task_type) then
     raise exception 'NCMR task identity cannot change.';
   end if;
 end if;
 if lower(new.entity_type)<>'ncmr' then return new; end if;
 if tg_op='UPDATE' and lower(old.entity_type)<>'ncmr' then raise exception 'Cannot convert another module task into NCMR.'; end if;
 select * into n from public.ncmrs where id=new.entity_id;
 if not found or not public.qualisphere_can_access_ncmr(n.id) then raise exception 'NCMR task access denied.'; end if;
 actor := lower(trim(public.qualisphere_current_user_email()));
 changed := tg_op='INSERT';
 if tg_op='UPDATE' then
   changed := new.assigned_to_email is distinct from old.assigned_to_email or new.task_classification is distinct from old.task_classification or (old.status='returned' and new.status='pending');
   if old.task_classification is not null and new.task_classification is distinct from old.task_classification then raise exception 'Task classification cannot change.'; end if;
 end if;
 case lower(new.task_type)
 when 'ncmr_owner' then p:='ncmr.own';
 when 'investigation_collaboration' then p:='ncmr.task.technical';
 when 'correction_task' then p:='ncmr.task.technical';
 when 'corrective_action_task' then p:='ncmr.task.technical';
 when 'rework_task' then p:='ncmr.task.'||new.task_classification;
 when 'mrb_approval' then p:='ncmr.mrb.approve';
 when 'ncmr_mrb_approval' then p:='ncmr.mrb.approve';
 when 'ncmr_mrb_review' then p:='ncmr.mrb.approve';
 else return new; -- other legacy task types require separate dependency review
 end case;
 if changed then
   if not public.qualisphere_can_govern_ncmr_tasks(n.id) then raise exception 'NCMR task assignment denied.'; end if;
   if not (public.qualisphere_ncmr_assignee_eligible(n.tenant_id,new.assigned_to_email,p)
      or (p in ('ncmr.task.technical','ncmr.task.operational') and lower(trim(n.owner))=lower(trim(new.assigned_to_email)) and public.qualisphere_ncmr_assignee_eligible(n.tenant_id,new.assigned_to_email,'ncmr.own'))) then
      raise exception 'NCMR task assignee is not eligible.';
   end if;
 end if;
 if tg_op='UPDATE' then
   if new.implementation_verification_status is distinct from old.implementation_verification_status
      and lower(coalesce(new.implementation_verification_status,''))='verified' then
     if not public.qualisphere_can_govern_ncmr_tasks(n.id) or lower(coalesce(old.status,''))<>'completed' then
       raise exception 'Task verification requires authorized governance and a completed task.';
     end if;
   end if;
   if new.status is distinct from old.status and lower(new.status)='returned' and lower(new.task_type) in ('correction_task','corrective_action_task','rework_task') and public.qualisphere_can_govern_ncmr_tasks(n.id) then
     return new;
   end if;
   if new.status is distinct from old.status and lower(new.status) in ('completed','approved','rejected','returned') then
     if actor is distinct from lower(trim(old.assigned_to_email)) or not (public.qualisphere_ncmr_assignee_eligible(n.tenant_id,actor,p)
       or (p in ('ncmr.task.technical','ncmr.task.operational') and lower(trim(n.owner))=actor and public.qualisphere_ncmr_assignee_eligible(n.tenant_id,actor,'ncmr.own'))) then
       raise exception 'Only the eligible assigned employee may complete or decide this task.';
     end if;
   end if;
 end if;
 return new;
end; $$;
revoke all on function public.qualisphere_guard_ncmr_task_assignment() from public,anon,authenticated;
create trigger zz_ncmr_task_eligibility before insert or update on public.approval_tasks
for each row execute function public.qualisphere_guard_ncmr_task_assignment();
-- Before activation: review owner task completion, owner return/verification paths,
-- legacy collaboration, MRB special approver rules and direct mutation policies.
