-- Formal Audit closure permissions and atomic signed decisions. No tenant activation.
begin;
-- A transaction-scoped private authorization marker permits only the two validated
-- closure RPCs to change protected audit and task rows. No client grants or policies.
create table if not exists public.audit_closure_write_context (
 transaction_id bigint not null,
 audit_id uuid not null,
 actor_id uuid not null,
 primary key(transaction_id,audit_id,actor_id)
);
alter table public.audit_closure_write_context enable row level security;
revoke all on public.audit_closure_write_context from public,anon,authenticated;

create or replace function public.qualisphere_audit_closure_task_visible(p_audit_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$
 select exists(select 1 from public.audits a where a.id=p_audit_id
   and public.qualisphere_is_active_tenant_member(a.tenant_id)
   and public.qualisphere_tenant_module_enabled(a.tenant_id,'audit_management')
   and public.qualisphere_audit_can_view(a.tenant_id))
$$;
revoke all on function public.qualisphere_audit_closure_task_visible(uuid) from public,anon;
grant execute on function public.qualisphere_audit_closure_task_visible(uuid) to authenticated;
drop policy if exists audit_closure_task_company_boundary on public.approval_tasks;
create policy audit_closure_task_company_boundary on public.approval_tasks as restrictive for all to authenticated
 using (lower(coalesce(entity_type,''))<>'audit' or public.qualisphere_audit_closure_task_visible(entity_id))
 with check (lower(coalesce(entity_type,''))<>'audit' or public.qualisphere_audit_closure_task_visible(entity_id));

create or replace function public.qualisphere_guard_audit_closure_task()
returns trigger language plpgsql security definer set search_path=''
as $$
declare old_audit_id uuid; new_audit_id uuid; protected_id uuid;
begin
 if auth.uid() is null then if tg_op='DELETE' then return old; else return new; end if; end if;
 if tg_op<>'INSERT' and lower(old.entity_type)='audit' then old_audit_id:=old.entity_id; end if;
 if tg_op<>'DELETE' and lower(new.entity_type)='audit' then new_audit_id:=new.entity_id; end if;
 for protected_id in select a.id from public.audits a
   where a.id in (old_audit_id,new_audit_id) and public.qualisphere_audit_enforcement_enabled(a.tenant_id)
 loop
   if tg_op='DELETE' or (tg_op='UPDATE' and
       (old.entity_id is distinct from new.entity_id or old.entity_type is distinct from new.entity_type or
        old.task_type is distinct from new.task_type or old.id is distinct from new.id))
      or not exists(select 1 from public.audit_closure_write_context c where c.transaction_id=txid_current()
          and c.audit_id=protected_id and c.actor_id=auth.uid()) then
     raise exception 'Use the assigned Audit closure workflow. Task history cannot be changed directly.' using errcode='42501';
   end if;
 end loop;
 if tg_op='DELETE' then return old; else return new; end if;
end $$;
revoke all on function public.qualisphere_guard_audit_closure_task() from public,anon,authenticated;
drop trigger if exists guard_audit_closure_task on public.approval_tasks;
create trigger guard_audit_closure_task before insert or update or delete on public.approval_tasks
 for each row execute function public.qualisphere_guard_audit_closure_task();

create or replace function public.qualisphere_guard_audit_record()
returns trigger language plpgsql security definer set search_path=''
as $$
declare
 perms text[];
 actor text:=lower(trim(auth.jwt()->>'email'));
begin
 -- Privileged maintenance and unactivated company workflows remain unchanged.
 if auth.uid() is null then return new; end if;
 if tg_op='UPDATE' then
   if not (public.qualisphere_audit_enforcement_enabled(old.tenant_id) or public.qualisphere_audit_enforcement_enabled(new.tenant_id)) then return new; end if;
   if new.id is distinct from old.id or new.tenant_id is distinct from old.tenant_id
      or new.audit_number is distinct from old.audit_number or new.created_at is distinct from old.created_at then
     raise exception 'Audit identity and creation history cannot be changed.' using errcode='42501';
   end if;
 elsif not public.qualisphere_audit_enforcement_enabled(new.tenant_id) then return new;
 end if;
 perms:=public.qualisphere_audit_permissions(new.tenant_id);
 if tg_op='INSERT' then
   if not (perms @> array['audit.view','audit.create']::text[]) then
     raise exception 'Audit initiation permission is required.' using errcode='42501';
   end if;
   if not public.qualisphere_audit_owner_eligible(new.tenant_id,new.owner_email)
      or lower(trim(new.lead_auditor_email)) is distinct from lower(trim(new.owner_email)) then
     raise exception 'Select an active employee authorized to manage audits and verify findings as the Audit Owner / Lead Auditor.' using errcode='42501';
   end if;
   if new.status is distinct from 'open' or coalesce(new.is_locked,false)
      or coalesce(new.closure_approval_status,'not_submitted')<>'not_submitted'
      or new.closed_at is not null or new.closed_by is not null or new.signed_by is not null or new.signed_at is not null
      or new.signature_meaning is not null or new.signature_email_entered is not null or new.locked_at is not null
      or new.locked_by is not null or new.closure_approver_email is not null or new.closure_submitted_by is not null
      or new.closure_submitted_at is not null or new.closure_decision_comment is not null
      or new.actual_start_date is not null or new.actual_end_date is not null
      or new.execution_notes is not null or new.execution_attachments<>'[]'::jsonb then
     raise exception 'New audit records must start open without execution or closure decisions.' using errcode='42501';
   end if;
   return new;
 end if;
 -- Only the validated closure RPCs may change closure fields.
 if exists(select 1 from public.audit_closure_write_context c
   where c.transaction_id=txid_current() and c.audit_id=old.id and c.actor_id=auth.uid()) then
   return new;
 end if;
 if coalesce(old.is_locked,false) or old.status='closed' or old.closure_approval_status='pending' then
   raise exception 'Submitted or closed audit records are read-only.' using errcode='42501';
 end if;
 if new.owner_email is distinct from old.owner_email then
   if not (perms @> array['audit.view','audit.coordinate']::text[])
      or not public.qualisphere_audit_owner_eligible(new.tenant_id,new.owner_email) then
     raise exception 'Only an Audit Coordinator may assign an eligible Audit Owner.' using errcode='42501';
   end if;
   if (to_jsonb(new)-'owner_email') is distinct from (to_jsonb(old)-'owner_email') then
     raise exception 'Save the owner reassignment separately.' using errcode='42501';
   end if;
   if exists(select 1 from public.approval_tasks t where t.entity_type='audit' and t.entity_id=old.id
     and t.task_type='audit_closure_rework' and t.status='pending') or exists(
     select 1 from public.audit_findings f join public.approval_tasks t on t.entity_type='audit_finding' and t.entity_id=f.id
     where f.audit_id=old.id and f.tenant_id=old.tenant_id and t.task_type='audit_finding_verification' and t.status='pending') then
     raise exception 'Finish pending verification or closure rework before reassigning the Audit Owner.' using errcode='42501';
   end if;
   new.lead_auditor_email:=lower(trim(new.owner_email));
   new.lead_auditor:=new.lead_auditor_email;
   new.auditor:=new.lead_auditor_email;
   return new;
 end if;
 if not public.qualisphere_audit_can_manage(old.tenant_id,old.id) then
   raise exception 'Assigned audit management permission is required.' using errcode='42501';
 end if;
 if (to_jsonb(new)-array['audit_title','audit_type','audit_objectives','audit_scope','audit_criteria','lead_auditor','auditor','audit_team',
    'scheduled_start_date','scheduled_end_date','audit_date','actual_start_date','actual_end_date','execution_notes','execution_attachments','status'])
   is distinct from
    (to_jsonb(old)-array['audit_title','audit_type','audit_objectives','audit_scope','audit_criteria','lead_auditor','auditor','audit_team',
    'scheduled_start_date','scheduled_end_date','audit_date','actual_start_date','actual_end_date','execution_notes','execution_attachments','status']) then
   raise exception 'Planning and execution cannot change assignments or closure decisions.' using errcode='42501';
 end if;
 if new.status is distinct from old.status and (new.status is null or new.status not in ('open','planned','in_progress','execution_complete')) then
   raise exception 'Use the audit closure approval workflow.' using errcode='42501';
 end if;
 return new;
end $$;

-- Serialize finding edits with closure submission so a pending audit cannot gain an open finding.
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
 select * into a from public.audits where id=parent_id and tenant_id=tenant for update;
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
 -- An assigned Lead Auditor can save verification notes and make the decision.
 if public.qualisphere_audit_can_verify(tenant,old.id) then
   if (to_jsonb(new)-array['verification_draft_notes','verification_draft_updated_at'])=
      (to_jsonb(old)-array['verification_draft_notes','verification_draft_updated_at']) then return new; end if;
   if (to_jsonb(new)-array['verification_notes','verification_draft_notes','verification_draft_updated_at','verified_by','verified_at','finding_status','closed_at','response_cycle','response_draft_updated_at'])=
      (to_jsonb(old)-array['verification_notes','verification_draft_notes','verification_draft_updated_at','verified_by','verified_at','finding_status','closed_at','response_cycle','response_draft_updated_at']) then
     if nullif(trim(new.verification_notes),'') is null or new.verification_draft_notes is not null or new.verification_draft_updated_at is not null
        or (old.finding_severity='major' and not public.qualisphere_audit_escalation_complete(old.tenant_id,old.id)) then
       raise exception 'Verification notes and the required major-finding escalation evaluation are required.' using errcode='42501';
     end if;
     if new.finding_status='closed' and new.response_cycle=old.response_cycle
        and lower(trim(new.verified_by))=lower(trim(auth.jwt()->>'email')) and new.verified_at is not null and new.closed_at is not null
        and new.response_draft_updated_at is not distinct from old.response_draft_updated_at then return new;
     elsif new.finding_status='returned_for_action' and new.response_cycle=old.response_cycle+1
        and new.verified_by is null and new.verified_at is null and new.closed_at is null and new.response_draft_updated_at is null
        and public.qualisphere_audit_assignee_eligible(tenant,old.finding_owner,'audit.respond') then return new;
     else raise exception 'Invalid finding verification decision or response cycle.' using errcode='42501';
     end if;
   end if;
 end if;
 -- Audit managers evaluate escalation; assigned verifiers may save justification.
 -- Existing links cannot be replaced; a new link must point to a valid, same-company child.
 if old.finding_status is distinct from 'closed' and
    (public.qualisphere_audit_can_manage(tenant,parent_id) or public.qualisphere_audit_can_verify(tenant,old.id))
    and (to_jsonb(new)-array['linked_scar_id','linked_capa_id','scar_evaluation_outcome','capa_evaluation_outcome','escalation_justification'])=
        (to_jsonb(old)-array['linked_scar_id','linked_capa_id','scar_evaluation_outcome','capa_evaluation_outcome','escalation_justification']) then
   if new.linked_capa_id is distinct from old.linked_capa_id and
      (old.linked_capa_id is not null or new.linked_capa_id is null or not public.qualisphere_audit_can_manage(tenant,parent_id)
       or not exists(select 1 from public.capas c where c.id=new.linked_capa_id and c.tenant_id=tenant
         and c.source_audit_finding_id=old.id and c.linked_audit_id=parent_id) or new.capa_evaluation_outcome is distinct from 'capa_opened') then
     raise exception 'CAPA link must be a same-company CAPA initiated from this finding.' using errcode='42501';
   end if;
   if new.linked_scar_id is distinct from old.linked_scar_id and
      (old.linked_scar_id is not null or new.linked_scar_id is null or not public.qualisphere_audit_can_manage(tenant,parent_id)
       or not exists(select 1 from public.scars s where s.id=new.linked_scar_id and s.tenant_id=tenant
         and s.source_audit_finding_id=old.id and s.linked_audit_id=parent_id) or new.scar_evaluation_outcome is distinct from 'scar_opened') then
     raise exception 'SCAR link must be a same-company SCAR initiated from this finding.' using errcode='42501';
   end if;
   if new.capa_evaluation_outcome is distinct from old.capa_evaluation_outcome and
      not coalesce((new.linked_capa_id is not null and new.capa_evaluation_outcome='capa_opened') or
       (new.linked_capa_id is null and new.capa_evaluation_outcome='not_opened_with_justification' and nullif(trim(new.escalation_justification),'') is not null),false) then
     raise exception 'Invalid CAPA escalation evaluation.' using errcode='42501';
   end if;
   if new.scar_evaluation_outcome is distinct from old.scar_evaluation_outcome and
      not coalesce((new.linked_scar_id is not null and new.scar_evaluation_outcome='scar_opened') or
       (new.linked_scar_id is null and new.scar_evaluation_outcome='not_opened_with_justification' and nullif(trim(new.escalation_justification),'') is not null),false) then
     raise exception 'Invalid SCAR escalation evaluation.' using errcode='42501';
   end if;
   return new;
 end if;
 raise exception 'The requested finding operation is not authorized.' using errcode='42501';
end $$;

create or replace function public.qualisphere_audit_closure_ready(p_tenant_id uuid,p_audit_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$
 select not exists(select 1 from public.audit_findings f where f.tenant_id=p_tenant_id and f.audit_id=p_audit_id
   and (f.finding_status is distinct from 'closed' or nullif(trim(f.verified_by),'') is null
       or f.verified_at is null or f.closed_at is null or (f.finding_severity='major' and not public.qualisphere_audit_escalation_complete(p_tenant_id,f.id))))
 and not exists(select 1 from public.audit_findings f join public.approval_tasks t
   on t.entity_id=f.id and t.entity_type='audit_finding'
   where f.tenant_id=p_tenant_id and f.audit_id=p_audit_id and t.status='pending')
$$;
revoke all on function public.qualisphere_audit_closure_ready(uuid,uuid) from public,anon,authenticated;

create or replace function public.qualisphere_audit_can_submit_closure(p_tenant_id uuid,p_audit_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$
 select exists(select 1 from public.audits a where a.id=p_audit_id and a.tenant_id=p_tenant_id
   and public.qualisphere_audit_enforcement_enabled(p_tenant_id)
   and public.qualisphere_audit_permissions(p_tenant_id) @> array['audit.view','audit.submit']::text[]
   and (lower(trim(a.owner_email))=lower(trim(auth.jwt()->>'email'))
        or 'audit.coordinate'=any(public.qualisphere_audit_permissions(p_tenant_id)))
   and not coalesce(a.is_locked,false) and a.status is distinct from 'closed'
   and coalesce(a.closure_approval_status,'not_submitted') in ('not_submitted','rejected'))
$$;
revoke all on function public.qualisphere_audit_can_submit_closure(uuid,uuid) from public,anon,authenticated;

create or replace function public.qualisphere_audit_eligible_closure_approvers(p_tenant_id uuid,p_audit_id uuid)
returns table(email text) language sql stable security definer set search_path=''
as $$
 select distinct lower(trim(m.user_email)) from public.tenant_memberships m
 join public.audits a on a.tenant_id=m.tenant_id and a.id=p_audit_id
 where m.tenant_id=p_tenant_id and m.membership_status='active'
  and public.qualisphere_audit_can_submit_closure(p_tenant_id,p_audit_id)
  and public.qualisphere_audit_assignee_eligible(p_tenant_id,m.user_email,'audit.approve')
  and lower(trim(m.user_email)) is distinct from lower(trim(a.owner_email))
  and lower(trim(m.user_email)) is distinct from lower(trim(a.lead_auditor_email))
  and lower(trim(m.user_email)) is distinct from lower(trim(auth.jwt()->>'email'))
 order by 1
$$;
revoke all on function public.qualisphere_audit_eligible_closure_approvers(uuid,uuid) from public,anon;
grant execute on function public.qualisphere_audit_eligible_closure_approvers(uuid,uuid) to authenticated;

create or replace function public.qualisphere_submit_audit_closure(p_tenant_id uuid,p_audit_id uuid,p_approver_email text,p_due_date date)
returns void language plpgsql security definer set search_path=''
as $$
declare
 a public.audits;
 actor text:=lower(trim(auth.jwt()->>'email'));
 approver text:=lower(trim(p_approver_email));
 stamp timestamptz:=now();
begin
 if auth.uid() is null or coalesce(actor,'')='' then raise exception 'Authentication required.' using errcode='42501'; end if;
 select * into a from public.audits where id=p_audit_id and tenant_id=p_tenant_id for update;
 if not found or not public.qualisphere_audit_can_submit_closure(p_tenant_id,p_audit_id) then
   raise exception 'Assigned Audit Owner or Coordinator with closure submission permission required.' using errcode='42501';
 end if;
 if p_due_date is null or not exists(select 1 from public.qualisphere_audit_eligible_closure_approvers(p_tenant_id,p_audit_id) e where e.email=approver) then
   raise exception 'Select an eligible independent Audit Approver and due date.';
 end if;
 if not public.qualisphere_audit_closure_ready(p_tenant_id,p_audit_id) then
   raise exception 'All findings must be verified and closed before closure approval.';
 end if;
 if exists(select 1 from public.approval_tasks where entity_type='audit' and entity_id=a.id and task_type='audit_closure_approval' and status='pending') then
   raise exception 'A closure approval is already pending.';
 end if;
 if exists(select 1 from public.approval_tasks where entity_type='audit' and entity_id=a.id and task_type='audit_closure_rework'
    and status='pending' and lower(trim(assigned_to_email)) is distinct from actor) then
   raise exception 'The assigned closure rework owner must resubmit.';
 end if;
 insert into public.audit_closure_write_context values(txid_current(),a.id,auth.uid());
 update public.approval_tasks set status='completed',completion_comment='Audit closure rejection addressed and resubmitted for approval.',
   completed_by=actor,completed_at=stamp
   where entity_type='audit' and entity_id=a.id and task_type='audit_closure_rework' and status='pending';
 insert into public.approval_tasks(entity_type,entity_id,task_type,required_function,assigned_to_email,assigned_by_email,status,due_date,record_number,task_title,task_instructions)
 values('audit',a.id,'audit_closure_approval','Audit Closure Approver',approver,actor,'pending',p_due_date,a.audit_number,
   'Audit Closure Approval — '||coalesce(a.audit_number,a.audit_title),
   'Review the complete audit record, verified findings, responses, corrective actions, and escalation decisions. Approve or reject audit closure.');
 update public.audits set closure_approval_status='pending',closure_approver_email=approver,closure_submitted_by=actor,
   closure_submitted_at=stamp,closure_decision_comment=null,status='pending_closure_approval'
   where id=a.id and tenant_id=p_tenant_id;
 delete from public.audit_closure_write_context where transaction_id=txid_current() and audit_id=a.id and actor_id=auth.uid();
 perform public.qualisphere_add_audit_log('audit',a.id,'audit_closure_submitted_for_approval','Audit closure submitted to '||approver||'.');
end $$;
revoke all on function public.qualisphere_submit_audit_closure(uuid,uuid,text,date) from public,anon;
grant execute on function public.qualisphere_submit_audit_closure(uuid,uuid,text,date) to authenticated;

create or replace function public.qualisphere_decide_audit_closure(p_tenant_id uuid,p_audit_id uuid,p_task_id uuid,p_decision text,p_comment text,p_signature_email text)
returns void language plpgsql security definer set search_path=''
as $$
declare
 a public.audits;
 t public.approval_tasks;
 actor text:=lower(trim(auth.jwt()->>'email'));
 stamp timestamptz:=now();
 comment_text text:=coalesce(trim(p_comment),'');
 return_owner text;
begin
 if auth.uid() is null or coalesce(actor,'')='' or not public.qualisphere_audit_enforcement_enabled(p_tenant_id)
    or not (public.qualisphere_audit_permissions(p_tenant_id) @> array['audit.view','audit.approve']::text[]) then
   raise exception 'Audit closure approval permission required.' using errcode='42501';
 end if;
 if p_decision is null or p_decision not in ('approved','rejected') or lower(trim(p_signature_email)) is distinct from actor
    or (p_decision='rejected' and comment_text='') then raise exception 'A valid electronic signature and rejection comment are required.'; end if;
 select * into a from public.audits where id=p_audit_id and tenant_id=p_tenant_id for update;
 if not found or coalesce(a.is_locked,false) or a.status is distinct from 'pending_closure_approval'
   or a.closure_approval_status is distinct from 'pending'
   or lower(trim(a.closure_approver_email)) is distinct from actor
   or lower(trim(a.owner_email))=actor or lower(trim(a.lead_auditor_email))=actor
   or lower(trim(a.closure_submitted_by))=actor then
   raise exception 'Only the independent assigned closure approver may decide.' using errcode='42501';
 end if;
 select * into t from public.approval_tasks where id=p_task_id and entity_type='audit' and entity_id=a.id
   and task_type='audit_closure_approval' and status='pending' and lower(trim(assigned_to_email))=actor
   and lower(trim(assigned_by_email))=lower(trim(a.closure_submitted_by)) for update;
 if not found then raise exception 'Pending assigned closure task unavailable.'; end if;
 if exists(select 1 from public.approval_tasks where entity_type='audit' and entity_id=a.id and task_type='audit_closure_approval' and status='pending' and id<>t.id)
    or exists(select 1 from public.approval_tasks where entity_type='audit' and entity_id=a.id and task_type='audit_closure_rework' and status='pending') then
   raise exception 'Conflicting pending closure tasks require correction.';
 end if;
 if p_decision='approved' and not public.qualisphere_audit_closure_ready(p_tenant_id,p_audit_id) then
   raise exception 'All findings must be verified and closed before closure approval.';
 end if;
 return_owner:=lower(trim(a.closure_submitted_by));
 if p_decision='rejected' then
   if not public.qualisphere_audit_assignee_eligible(p_tenant_id,return_owner,'audit.submit')
      or (return_owner is distinct from lower(trim(a.owner_email)) and not public.qualisphere_audit_assignee_eligible(p_tenant_id,return_owner,'audit.coordinate')) then
     return_owner:=lower(trim(a.owner_email));
   end if;
   if not public.qualisphere_audit_assignee_eligible(p_tenant_id,return_owner,'audit.submit') then
      raise exception 'An eligible Audit Owner is required for closure rework.';
   end if;
 end if;
 insert into public.audit_closure_write_context values(txid_current(),a.id,auth.uid());
 update public.approval_tasks set status=p_decision,approver_comment=comment_text,
   signature_meaning=case when p_decision='approved' then 'I approve closure of this audit.' else 'I reject closure of this audit.' end,
   signed_by=actor,signed_at=stamp where id=t.id;
 if p_decision='approved' then
   update public.audits set closure_approval_status='approved',closure_decision_comment=comment_text,status='closed',
    closed_at=stamp,closed_by=actor,signed_by=actor,signed_at=stamp,signature_meaning='Audit closure approved through Audit Review Package.',
    signature_email_entered=actor,is_locked=true,locked_at=stamp,locked_by=actor where id=a.id and tenant_id=p_tenant_id;
 else
   update public.audits set closure_approval_status='rejected',closure_decision_comment=comment_text,status='execution_complete'
    where id=a.id and tenant_id=p_tenant_id;
   insert into public.approval_tasks(entity_type,entity_id,task_type,required_function,assigned_to_email,assigned_by_email,status,record_number,task_title,task_instructions)
   values('audit',a.id,'audit_closure_rework','Audit Owner',return_owner,actor,'pending',a.audit_number,
    'Audit Closure Rework — '||coalesce(a.audit_number,a.audit_title),
    'Address the rejection and resubmit the audit for closure approval. Reviewer comment: '||comment_text);
 end if;
 delete from public.audit_closure_write_context where transaction_id=txid_current() and audit_id=a.id and actor_id=auth.uid();
 perform public.qualisphere_add_audit_log('audit',a.id,'audit_closure_'||p_decision,'Audit closure '||p_decision||' by '||actor||'. Comment: '||comment_text);
end $$;
revoke all on function public.qualisphere_decide_audit_closure(uuid,uuid,uuid,text,text,text) from public,anon;
grant execute on function public.qualisphere_decide_audit_closure(uuid,uuid,uuid,text,text,text) to authenticated;
commit;
