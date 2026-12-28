-- Audit finding assignment and response permissions. No activation.
begin;
create or replace function public.qualisphere_audit_eligible_finding_owners(p_tenant_id uuid,p_audit_id uuid)
returns table(email text) language sql stable security definer set search_path=''
as $$
 select distinct lower(trim(m.user_email)) from public.tenant_memberships m
 where m.tenant_id=p_tenant_id and m.membership_status='active'
   and public.qualisphere_audit_can_manage(p_tenant_id,p_audit_id)
   and public.qualisphere_audit_assignee_eligible(p_tenant_id,m.user_email,'audit.respond')
 order by 1
$$;
revoke all on function public.qualisphere_audit_eligible_finding_owners(uuid,uuid) from public,anon;
grant execute on function public.qualisphere_audit_eligible_finding_owners(uuid,uuid) to authenticated;

-- Audit finding tasks must resolve to a finding and parent audit in the active company.
-- The same predicate applies to reads and writes; other modules' policies are unchanged.
create or replace function public.qualisphere_audit_finding_task_visible(p_finding_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$
 select exists(select 1 from public.audit_findings f join public.audits a on a.id=f.audit_id and a.tenant_id=f.tenant_id
 where f.id=p_finding_id and public.qualisphere_is_active_tenant_member(f.tenant_id)
   and public.qualisphere_tenant_module_enabled(f.tenant_id,'audit_management')
   and public.qualisphere_audit_can_view(f.tenant_id))
$$;
revoke all on function public.qualisphere_audit_finding_task_visible(uuid) from public,anon;
grant execute on function public.qualisphere_audit_finding_task_visible(uuid) to authenticated;
drop policy if exists audit_finding_task_company_boundary on public.approval_tasks;
create policy audit_finding_task_company_boundary on public.approval_tasks as restrictive for all to authenticated
 using (lower(coalesce(entity_type,''))<>'audit_finding' or public.qualisphere_audit_finding_task_visible(entity_id))
 with check (lower(coalesce(entity_type,''))<>'audit_finding' or public.qualisphere_audit_finding_task_visible(entity_id));

create or replace function public.qualisphere_audit_can_respond(p_tenant_id uuid,p_finding_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$
 select exists(select 1 from public.audit_findings f join public.audits a on a.id=f.audit_id and a.tenant_id=f.tenant_id
 where f.id=p_finding_id and f.tenant_id=p_tenant_id
   and lower(trim(f.finding_owner))=lower(trim(auth.jwt()->>'email'))
   and public.qualisphere_audit_permissions(p_tenant_id) @> array['audit.view','audit.respond']::text[]
   and f.finding_status in ('open','returned_for_action')
   and not coalesce(a.is_locked,false) and a.status is distinct from 'closed'
   and a.closure_approval_status is distinct from 'pending'
   and exists(select 1 from public.approval_tasks t where lower(t.entity_type)='audit_finding' and t.entity_id=f.id
     and t.task_type='audit_finding_response' and t.status='pending'
     and lower(trim(t.assigned_to_email))=lower(trim(auth.jwt()->>'email'))
     and coalesce(t.audit_response_cycle,1)=f.response_cycle))
$$;
revoke all on function public.qualisphere_audit_can_respond(uuid,uuid) from public,anon,authenticated;

create or replace function public.qualisphere_guard_audit_finding()
returns trigger language plpgsql security definer set search_path=''
as $$
declare
 a public.audits;
 tenant uuid;
 parent_id uuid;
begin
 if auth.uid() is null then if tg_op='DELETE' then return old; else return new; end if; end if;
 tenant:=case when tg_op='DELETE' then old.tenant_id else new.tenant_id end;
 parent_id:=case when tg_op='DELETE' then old.audit_id else new.audit_id end;
 if tg_op='UPDATE' then
   if not (public.qualisphere_audit_enforcement_enabled(old.tenant_id) or public.qualisphere_audit_enforcement_enabled(new.tenant_id)) then return new; end if;
   if new.tenant_id is distinct from old.tenant_id or new.audit_id is distinct from old.audit_id or new.id is distinct from old.id
      or new.created_at is distinct from old.created_at or new.finding_owner is distinct from old.finding_owner then
     raise exception 'Finding identity and assignment cannot be changed directly.' using errcode='42501';
   end if;
 elsif not public.qualisphere_audit_enforcement_enabled(tenant) then
   if tg_op='DELETE' then return old; else return new; end if;
 end if;
 select * into a from public.audits where id=parent_id and tenant_id=tenant;
 if not found or coalesce(a.is_locked,false) or a.status='closed' or a.closure_approval_status='pending' then
   raise exception 'Submitted or closed audit findings are read-only.' using errcode='42501';
 end if;
 if tg_op='INSERT' then
   if not public.qualisphere_audit_can_manage(tenant,parent_id) or
      not public.qualisphere_audit_assignee_eligible(tenant,new.finding_owner,'audit.respond') then
     raise exception 'Assigned audit management permission and an eligible Finding Owner are required.' using errcode='42501';
   end if;
   if new.finding_status is distinct from 'open' or new.response_cycle<>1 or new.response_due_date is null
      or nullif(trim(new.finding_title),'') is null or nullif(trim(new.finding_description),'') is null
      or nullif(trim(new.clause_reference),'') is null or nullif(trim(new.evidence),'') is null
      or new.finding_severity is null or new.finding_severity not in ('observation','minor','major')
      or new.auditee_response is not null or new.correction is not null or new.corrective_action is not null
      or new.response_attachments<>'[]'::jsonb or new.finding_attachments<>'[]'::jsonb
      or new.verification_notes is not null or new.verification_draft_notes is not null or new.verified_by is not null
      or new.verified_at is not null or new.closed_at is not null or new.response_draft_updated_at is not null
      or new.verification_draft_updated_at is not null or new.linked_capa_id is not null or new.linked_scar_id is not null
      or new.capa_id is not null or coalesce(new.capa_required,false) or new.escalation_justification is not null
      or new.scar_evaluation_outcome is not null or new.capa_evaluation_outcome is not null then
     raise exception 'New findings must start open without response, escalation or verification data.' using errcode='42501';
   end if;
   return new;
 elsif tg_op='DELETE' then
   -- Only permit rollback of an unassigned, untouched new finding.
   if not public.qualisphere_audit_can_manage(tenant,parent_id) or old.finding_status is distinct from 'open'
      or old.auditee_response is not null or old.correction is not null or old.corrective_action is not null
      or exists(select 1 from public.approval_tasks t where lower(t.entity_type)='audit_finding' and t.entity_id=old.id) then
     raise exception 'Assigned audit findings cannot be deleted.' using errcode='42501';
   end if;
   return old;
 end if;
 -- Objective evidence belongs to the assigned auditor, not the Finding Owner.
 if (to_jsonb(new)-'finding_attachments')=(to_jsonb(old)-'finding_attachments')
    and old.finding_status='open' and public.qualisphere_audit_can_manage(tenant,parent_id) then return new; end if;
 if public.qualisphere_audit_can_respond(tenant,old.id) and
    (to_jsonb(new)-array['auditee_response','correction','corrective_action','response_attachments','response_draft_updated_at','finding_status'])
    =(to_jsonb(old)-array['auditee_response','correction','corrective_action','response_attachments','response_draft_updated_at','finding_status']) then
   if new.finding_status is distinct from old.finding_status then
     if new.finding_status is distinct from 'response_submitted' or nullif(trim(new.auditee_response),'') is null
        or nullif(trim(new.correction),'') is null or (new.finding_severity<>'observation' and nullif(trim(new.corrective_action),'') is null)
        or not public.qualisphere_audit_assignee_eligible(tenant,a.lead_auditor_email,'audit.verify') then
       raise exception 'Complete the response and ensure the assigned Lead Auditor has verification permission.' using errcode='42501';
     end if;
   end if;
   return new;
 end if;
 -- Verification, return cycles and escalation will be added in the next phase.
 raise exception 'Only the assigned Finding Owner may update the pending response.' using errcode='42501';
end $$;
revoke all on function public.qualisphere_guard_audit_finding() from public,anon,authenticated;
drop trigger if exists zz_audit_finding_permission_guard on public.audit_findings;
create trigger zz_audit_finding_permission_guard before insert or update or delete on public.audit_findings
 for each row execute function public.qualisphere_guard_audit_finding();

-- Rollback of a just-created finding if evidence upload or assignment fails.
create or replace function public.qualisphere_audit_can_rollback_finding(p_tenant_id uuid,p_audit_id uuid,p_finding_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$ select public.qualisphere_audit_enforcement_enabled(p_tenant_id)
 and public.qualisphere_audit_can_manage(p_tenant_id,p_audit_id)
 and exists(select 1 from public.audit_findings f where f.id=p_finding_id and f.audit_id=p_audit_id and f.tenant_id=p_tenant_id
   and f.finding_status='open' and f.auditee_response is null and f.correction is null and f.corrective_action is null
   and not exists(select 1 from public.approval_tasks t where lower(t.entity_type)='audit_finding' and t.entity_id=f.id))
$$;
revoke all on function public.qualisphere_audit_can_rollback_finding(uuid,uuid,uuid) from public,anon;
grant execute on function public.qualisphere_audit_can_rollback_finding(uuid,uuid,uuid) to authenticated;
drop policy if exists audit_unassigned_finding_rollback on public.audit_findings;
create policy audit_unassigned_finding_rollback on public.audit_findings for delete to authenticated
 using (public.qualisphere_audit_can_rollback_finding(tenant_id,audit_id,id));

-- Protect response task assignment, ownership, completion and immutable history.
create or replace function public.qualisphere_guard_audit_finding_task()
returns trigger language plpgsql security definer set search_path=''
as $$
declare
 f public.audit_findings;
 a public.audits;
 old_tenant uuid;
 new_tenant uuid;
 actor text:=lower(trim(auth.jwt()->>'email'));
 old_is_finding boolean:=false;
 new_is_finding boolean:=false;
begin
 if auth.uid() is null then if tg_op='DELETE' then return old; else return new; end if; end if;
 if tg_op<>'INSERT' then
   old_is_finding:=lower(coalesce(old.entity_type,''))='audit_finding';
   if old_is_finding then select tenant_id into old_tenant from public.audit_findings where id=old.entity_id; end if;
 end if;
 if tg_op<>'DELETE' then
   new_is_finding:=lower(coalesce(new.entity_type,''))='audit_finding';
   if new_is_finding then select tenant_id into new_tenant from public.audit_findings where id=new.entity_id; end if;
 end if;
 if not (public.qualisphere_audit_enforcement_enabled(old_tenant) or public.qualisphere_audit_enforcement_enabled(new_tenant)) then
   if tg_op='DELETE' then return old; else return new; end if;
 end if;
 if tg_op='DELETE' then raise exception 'Audit finding task history cannot be deleted.' using errcode='42501'; end if;
 if new.entity_type is distinct from 'audit_finding' then raise exception 'Invalid audit finding task identity.' using errcode='42501'; end if;
 if tg_op='UPDATE' then
   if old.entity_type is distinct from new.entity_type or old.entity_id is distinct from new.entity_id
      or old.task_type is distinct from new.task_type or old.id is distinct from new.id
      or old.assigned_to_email is distinct from new.assigned_to_email or old.assigned_by_email is distinct from new.assigned_by_email then
     raise exception 'Audit finding task identity and assignment cannot be changed directly.' using errcode='42501';
   end if;
 end if;
 select * into f from public.audit_findings where id=new.entity_id and tenant_id=new_tenant;
 select * into a from public.audits where id=f.audit_id and tenant_id=f.tenant_id;
 if not found or coalesce(a.is_locked,false) or a.status='closed' or a.closure_approval_status='pending' then
   raise exception 'Audit finding task is not available for editing.' using errcode='42501';
 end if;
 if tg_op='INSERT' and new.task_type='audit_finding_response' then
   if not public.qualisphere_audit_can_manage(f.tenant_id,a.id) or f.finding_status is distinct from 'open'
      or lower(trim(new.assigned_to_email)) is distinct from lower(trim(f.finding_owner))
      or not public.qualisphere_audit_assignee_eligible(f.tenant_id,new.assigned_to_email,'audit.respond')
      or lower(trim(new.assigned_by_email)) is distinct from actor or new.status is distinct from 'pending'
      or coalesce(new.audit_response_cycle,1)<>f.response_cycle or new.audit_response_snapshot is not null
      or new.completed_by is not null or new.completed_at is not null or new.signed_by is not null or new.signed_at is not null
      or exists(select 1 from public.approval_tasks t where t.entity_type='audit_finding' and t.entity_id=f.id and t.task_type='audit_finding_response' and t.status='pending') then
     raise exception 'An eligible assigned Finding Owner and open finding are required.' using errcode='42501';
   end if;
   return new;
 elsif tg_op='UPDATE' and old.task_type='audit_finding_response' then
   if old.status is distinct from 'pending' or new.status is distinct from 'completed'
      or f.finding_status is distinct from 'response_submitted' or lower(trim(f.finding_owner)) is distinct from actor
      or lower(trim(old.assigned_to_email)) is distinct from actor
      or not (public.qualisphere_audit_permissions(f.tenant_id) @> array['audit.view','audit.respond']::text[])
      or lower(trim(new.completed_by)) is distinct from actor or new.completed_at is null
      or coalesce(old.audit_response_cycle,1)<>f.response_cycle or new.audit_response_cycle is distinct from f.response_cycle
      or new.audit_response_snapshot is null
      or new.audit_response_snapshot->>'submitted_by' is distinct from actor
      or new.audit_response_snapshot->>'auditee_response' is distinct from f.auditee_response
      or new.audit_response_snapshot->>'correction' is distinct from f.correction
      or new.audit_response_snapshot->>'corrective_action' is distinct from f.corrective_action
      or new.audit_response_snapshot->'response_attachments' is distinct from f.response_attachments
      or (to_jsonb(new)-array['status','completed_by','completed_at','completion_comment','audit_response_snapshot','audit_response_cycle'])
         is distinct from (to_jsonb(old)-array['status','completed_by','completed_at','completion_comment','audit_response_snapshot','audit_response_cycle']) then
     raise exception 'Only the assigned Finding Owner may complete the submitted response task.' using errcode='42501';
   end if;
   return new;
 elsif tg_op='INSERT' and new.task_type='audit_finding_verification' then
   if f.finding_status is distinct from 'response_submitted' or lower(trim(f.finding_owner)) is distinct from actor
      or not (public.qualisphere_audit_permissions(f.tenant_id) @> array['audit.view','audit.respond']::text[])
      or lower(trim(new.assigned_to_email)) is distinct from lower(trim(a.lead_auditor_email))
      or not public.qualisphere_audit_assignee_eligible(f.tenant_id,new.assigned_to_email,'audit.verify')
      or lower(trim(new.assigned_by_email)) is distinct from actor or new.status is distinct from 'pending'
      or new.audit_response_cycle is distinct from f.response_cycle or new.audit_response_snapshot is null
      or new.completed_by is not null or new.completed_at is not null or new.signed_by is not null or new.signed_at is not null
      or not exists(select 1 from public.approval_tasks t where t.entity_type='audit_finding' and t.entity_id=f.id
        and t.task_type='audit_finding_response' and t.status='completed' and t.audit_response_cycle=f.response_cycle
        and lower(trim(t.assigned_to_email))=actor and t.audit_response_snapshot=new.audit_response_snapshot)
      or exists(select 1 from public.approval_tasks t where t.entity_type='audit_finding' and t.entity_id=f.id and t.task_type='audit_finding_verification' and t.status='pending') then
     raise exception 'Verification must be routed to the authorized Lead Auditor from the submitted response.' using errcode='42501';
   end if;
   return new;
 end if;
 raise exception 'Audit finding task operation is not authorized.' using errcode='42501';
end $$;
revoke all on function public.qualisphere_guard_audit_finding_task() from public,anon,authenticated;
drop trigger if exists trg_zz_audit_finding_task_permission on public.approval_tasks;
create trigger trg_zz_audit_finding_task_permission before insert or update or delete on public.approval_tasks
 for each row execute function public.qualisphere_guard_audit_finding_task();

-- Submit the response, preserve the exact submitted cycle, and route verification together.
-- Security invoker: existing RLS and both permission triggers still apply.
create or replace function public.qualisphere_submit_audit_finding_response(p_tenant_id uuid,p_audit_id uuid,p_finding_id uuid,p_task_id uuid,p_response text,p_correction text,p_corrective_action text)
returns void language plpgsql security invoker set search_path=''
as $$
declare
 a public.audits;
 f public.audit_findings;
 t public.approval_tasks;
 actor text:=lower(trim(auth.jwt()->>'email'));
 stamp timestamptz:=now();
 snapshot jsonb;
begin
 if auth.uid() is null or coalesce(actor,'')='' or not (public.qualisphere_audit_permissions(p_tenant_id) @> array['audit.view','audit.respond']::text[]) then
   raise exception 'Finding response permission is required.' using errcode='42501';
 end if;
 select * into a from public.audits where id=p_audit_id and tenant_id=p_tenant_id for update;
 if not found or coalesce(a.is_locked,false) or a.status='closed' or a.closure_approval_status='pending' then raise exception 'Audit unavailable for response.'; end if;
 select * into f from public.audit_findings where id=p_finding_id and audit_id=p_audit_id and tenant_id=p_tenant_id for update;
 if not found or lower(trim(f.finding_owner)) is distinct from actor or f.finding_status not in ('open','returned_for_action') then raise exception 'Assigned pending finding required.'; end if;
 select * into t from public.approval_tasks where entity_type='audit_finding' and entity_id=f.id and task_type='audit_finding_response' and status='pending'
   and lower(trim(assigned_to_email))=actor and (p_task_id is null or id=p_task_id) and coalesce(audit_response_cycle,1)=f.response_cycle for update;
 if not found then raise exception 'Pending Finding Owner task unavailable.'; end if;
 if nullif(trim(p_response),'') is null or nullif(trim(p_correction),'') is null
    or (f.finding_severity<>'observation' and nullif(trim(p_corrective_action),'') is null) then raise exception 'Complete all required response fields.'; end if;
 update public.audit_findings set auditee_response=trim(p_response),correction=trim(p_correction),corrective_action=nullif(trim(p_corrective_action),''),
   finding_status='response_submitted' where id=f.id and tenant_id=p_tenant_id returning * into f;
 if not found then raise exception 'Finding response not saved.'; end if;
 snapshot:=jsonb_build_object('cycle',f.response_cycle,'auditee_response',f.auditee_response,'correction',f.correction,
   'corrective_action',f.corrective_action,'response_attachments',f.response_attachments,'submitted_by',actor,'submitted_at',stamp);
 update public.approval_tasks set status='completed',completed_by=actor,completed_at=stamp,
   completion_comment='Finding response submitted for Lead Auditor verification.',audit_response_snapshot=snapshot,audit_response_cycle=f.response_cycle
   where id=t.id and status='pending';
 if not found then raise exception 'Finding response task not completed.'; end if;
 insert into public.approval_tasks(entity_type,entity_id,task_type,required_function,assigned_to_email,assigned_by_email,status,due_date,record_number,task_title,task_instructions,audit_response_snapshot,audit_response_cycle)
 values ('audit_finding',f.id,'audit_finding_verification','Lead Auditor',lower(trim(a.lead_auditor_email)),actor,'pending',f.response_due_date,a.audit_number,
   'Audit Finding Response Verification — '||coalesce(a.audit_number,a.audit_title),
   'Review response cycle '||f.response_cycle||', correction, corrective action, evidence, and escalation evaluation for finding: '||coalesce(f.finding_title,''),
   snapshot,f.response_cycle);
 perform public.qualisphere_add_audit_log('audit_finding',f.id,'audit_finding_response_submitted','Finding response submitted for Lead Auditor verification.');
end $$;
revoke all on function public.qualisphere_submit_audit_finding_response(uuid,uuid,uuid,uuid,text,text,text) from public,anon;
grant execute on function public.qualisphere_submit_audit_finding_response(uuid,uuid,uuid,uuid,text,text,text) to authenticated;
commit;
