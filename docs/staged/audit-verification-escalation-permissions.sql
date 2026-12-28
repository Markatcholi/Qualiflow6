-- Audit finding verification, controlled return cycles and escalation. No activation.
begin;
create or replace function public.qualisphere_audit_can_verify(p_tenant_id uuid,p_finding_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$
 select exists(select 1 from public.audit_findings f join public.audits a on a.id=f.audit_id and a.tenant_id=f.tenant_id
 where f.id=p_finding_id and f.tenant_id=p_tenant_id
   and lower(trim(a.lead_auditor_email))=lower(trim(auth.jwt()->>'email'))
   and public.qualisphere_audit_permissions(p_tenant_id) @> array['audit.view','audit.verify']::text[]
   and f.finding_status='response_submitted' and not coalesce(a.is_locked,false)
   and a.status is distinct from 'closed' and a.closure_approval_status is distinct from 'pending'
   and exists(select 1 from public.approval_tasks t where t.entity_type='audit_finding' and t.entity_id=f.id
     and t.task_type='audit_finding_verification' and t.status='pending'
     and lower(trim(t.assigned_to_email))=lower(trim(auth.jwt()->>'email'))
     and coalesce(t.audit_response_cycle,1)=f.response_cycle))
$$;
revoke all on function public.qualisphere_audit_can_verify(uuid,uuid) from public,anon,authenticated;
create or replace function public.qualisphere_audit_escalation_complete(p_tenant_id uuid,p_finding_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$
 select exists(select 1 from public.audit_findings f where f.id=p_finding_id and f.tenant_id=p_tenant_id
   and (nullif(trim(f.escalation_justification),'') is not null
     or exists(select 1 from public.capas c where c.id=f.linked_capa_id and c.tenant_id=f.tenant_id)
     or exists(select 1 from public.scars s where s.id=f.linked_scar_id and s.tenant_id=f.tenant_id)))
$$;
revoke all on function public.qualisphere_audit_escalation_complete(uuid,uuid) from public,anon,authenticated;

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
 if tg_op='UPDATE' and old.task_type='audit_finding_verification' then
   if old.status is distinct from 'pending'
      or lower(trim(old.assigned_to_email)) is distinct from actor
      or lower(trim(a.lead_auditor_email)) is distinct from actor
      or not (public.qualisphere_audit_permissions(f.tenant_id) @> array['audit.view','audit.verify']::text[])
      or lower(trim(new.signed_by)) is distinct from actor or new.signed_at is null
      or nullif(trim(new.approver_comment),'') is null or new.approver_comment is distinct from f.verification_notes
      or not coalesce((new.status='completed' and f.finding_status='closed' and lower(trim(f.verified_by))=actor
        and f.response_cycle=coalesce(old.audit_response_cycle,1) and new.signature_meaning='Audit finding response verified and accepted.')
        or (new.status='rejected' and f.finding_status='returned_for_action'
        and f.response_cycle=coalesce(old.audit_response_cycle,1)+1 and new.signature_meaning='Audit finding response returned for additional action.'),false)
      or (to_jsonb(new)-array['status','approver_comment','signed_by','signed_at','signature_meaning'])
         is distinct from (to_jsonb(old)-array['status','approver_comment','signed_by','signed_at','signature_meaning']) then
     raise exception 'Only the assigned authorized Lead Auditor may record verification.' using errcode='42501';
   end if;
   return new;
 elsif tg_op='INSERT' and new.task_type='audit_finding_response' and f.finding_status='returned_for_action' then
   if not (public.qualisphere_audit_permissions(f.tenant_id) @> array['audit.view','audit.verify']::text[])
      or lower(trim(a.lead_auditor_email)) is distinct from actor or lower(trim(new.assigned_by_email)) is distinct from actor
      or lower(trim(new.assigned_to_email)) is distinct from lower(trim(f.finding_owner))
      or not public.qualisphere_audit_assignee_eligible(f.tenant_id,new.assigned_to_email,'audit.respond')
      or new.status is distinct from 'pending' or new.audit_response_cycle is distinct from f.response_cycle
      or new.audit_response_snapshot is not null or new.completed_by is not null or new.completed_at is not null
      or new.signed_by is not null or new.signed_at is not null
      or not exists(select 1 from public.approval_tasks t where t.entity_type='audit_finding' and t.entity_id=f.id
         and t.task_type='audit_finding_verification' and t.status='rejected' and lower(trim(t.signed_by))=actor
         and coalesce(t.audit_response_cycle,1)=f.response_cycle-1)
      or exists(select 1 from public.approval_tasks t where t.entity_type='audit_finding' and t.entity_id=f.id and t.task_type='audit_finding_response' and t.status='pending') then
     raise exception 'Returned finding must route to its authorized Finding Owner in the new cycle.' using errcode='42501';
   end if;
   return new;
 elsif tg_op='INSERT' and new.task_type='audit_finding_response' then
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

-- Verification and any new response cycle are committed in one transaction.
create or replace function public.qualisphere_decide_audit_finding_verification(p_tenant_id uuid,p_audit_id uuid,p_finding_id uuid,p_task_id uuid,p_decision text,p_notes text)
returns void language plpgsql security invoker set search_path=''
as $$
declare
 a public.audits;
 f public.audit_findings;
 t public.approval_tasks;
 actor text:=lower(trim(auth.jwt()->>'email'));
 stamp timestamptz:=now();
 notes text:=trim(p_notes);
begin
 if auth.uid() is null or coalesce(actor,'')='' or not coalesce((public.qualisphere_audit_access(p_tenant_id)->>'enforced')::boolean,false) or not (public.qualisphere_audit_permissions(p_tenant_id) @> array['audit.view','audit.verify']::text[]) then
   raise exception 'Finding verification permission is required.' using errcode='42501';
 end if;
 if p_decision is null or p_decision not in ('accept','return') or nullif(notes,'') is null then raise exception 'A verification decision and notes are required.'; end if;
 select * into a from public.audits where id=p_audit_id and tenant_id=p_tenant_id for update;
 if not found or coalesce(a.is_locked,false) or a.status='closed' or a.closure_approval_status='pending'
    or lower(trim(a.lead_auditor_email)) is distinct from actor then raise exception 'Assigned Lead Auditor and unlocked audit required.'; end if;
 select * into f from public.audit_findings where id=p_finding_id and audit_id=p_audit_id and tenant_id=p_tenant_id for update;
 if not found or f.finding_status is distinct from 'response_submitted' then raise exception 'Submitted finding response required.'; end if;
 select * into t from public.approval_tasks where entity_type='audit_finding' and entity_id=f.id
   and task_type='audit_finding_verification' and status='pending' and lower(trim(assigned_to_email))=actor
   and (p_task_id is null or id=p_task_id) and coalesce(audit_response_cycle,1)=f.response_cycle for update;
 if not found then raise exception 'Pending assigned verification task unavailable.'; end if;
 if p_decision='accept' then
   update public.audit_findings set verification_notes=notes,verification_draft_notes=null,verification_draft_updated_at=null,
     verified_by=actor,verified_at=stamp,finding_status='closed',closed_at=stamp
     where id=f.id and tenant_id=p_tenant_id returning * into f;
 else
   update public.audit_findings set verification_notes=notes,verification_draft_notes=null,verification_draft_updated_at=null,
     verified_by=null,verified_at=null,finding_status='returned_for_action',closed_at=null,
     response_cycle=response_cycle+1,response_draft_updated_at=null
     where id=f.id and tenant_id=p_tenant_id returning * into f;
 end if;
 if not found then raise exception 'Finding verification was not saved.'; end if;
 update public.approval_tasks set status=case when p_decision='accept' then 'completed' else 'rejected' end,
   approver_comment=notes,signed_by=actor,signed_at=stamp,
   signature_meaning=case when p_decision='accept' then 'Audit finding response verified and accepted.' else 'Audit finding response returned for additional action.' end
   where id=t.id and status='pending';
 if not found then raise exception 'Verification task was not completed.'; end if;
 if p_decision='return' then
   insert into public.approval_tasks(entity_type,entity_id,task_type,required_function,assigned_to_email,assigned_by_email,status,due_date,record_number,task_title,task_instructions,audit_response_cycle)
   values ('audit_finding',f.id,'audit_finding_response','Finding Owner',lower(trim(f.finding_owner)),actor,'pending',f.response_due_date,a.audit_number,
     'Audit Finding Response — '||coalesce(a.audit_number,a.audit_title),
     'Finding returned by Lead Auditor for additional action. A new Response Cycle '||f.response_cycle||' has been opened. Previous submitted response has been carried forward as the editable starting point for revision; the prior submitted cycle remains preserved in history. Response Verification Notes: '||notes,f.response_cycle);
 end if;
 perform public.qualisphere_add_audit_log('audit_finding',f.id,
   case when p_decision='accept' then 'audit_finding_verified_closed' else 'audit_finding_returned_for_action' end,
   'Finding verification decision by '||actor||'. Verification: '||notes);
end $$;
revoke all on function public.qualisphere_decide_audit_finding_verification(uuid,uuid,uuid,uuid,text,text) from public,anon;
grant execute on function public.qualisphere_decide_audit_finding_verification(uuid,uuid,uuid,uuid,text,text) to authenticated;

-- Existing CAPA and SCAR permissions still apply; the audit role alone cannot create
-- records in a disabled or independently restricted module.
create or replace function public.qualisphere_audit_escalation_options(p_tenant_id uuid,p_audit_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare
 capa_allowed boolean:=false;
 scar_allowed boolean:=false;
 owners jsonb:='[]'::jsonb;
begin
 if auth.uid() is null or not public.qualisphere_audit_can_manage(p_tenant_id,p_audit_id) then
   return jsonb_build_object('capa_allowed',false,'scar_allowed',false,'capa_owners',owners);
 end if;
 capa_allowed:=public.qualisphere_tenant_module_enabled(p_tenant_id,'capa') and
   (not public.qualisphere_capa_enforcement_enabled(p_tenant_id) or
    public.qualisphere_capa_permissions(p_tenant_id) @> array['capa.view','capa.create']::text[]);
 scar_allowed:=public.qualisphere_tenant_module_enabled(p_tenant_id,'scar');
 if capa_allowed then
   select coalesce(jsonb_agg(distinct lower(trim(m.user_email))), '[]'::jsonb) into owners
   from public.tenant_memberships m join public.tenants t on t.id=m.tenant_id
   where m.tenant_id=p_tenant_id and m.membership_status='active' and t.status='active'
     and exists(select 1 from auth.users u where lower(trim(u.email))=lower(trim(m.user_email)))
     and (case when public.qualisphere_capa_enforcement_enabled(p_tenant_id) then
       public.qualisphere_capa_assignee_eligible(p_tenant_id,m.user_email,'capa.own')
       when t.is_internal then exists(select 1 from public.user_roles r where lower(trim(r.user_email))=lower(trim(m.user_email)) and r.account_status='active')
       else exists(select 1 from public.tenant_user_profiles p where p.tenant_id=m.tenant_id and lower(trim(p.user_email))=lower(trim(m.user_email)) and p.account_status='active') end);
 end if;
 return jsonb_build_object('capa_allowed',capa_allowed,'scar_allowed',scar_allowed,'capa_owners',owners);
end $$;
revoke all on function public.qualisphere_audit_escalation_options(uuid,uuid) from public,anon;
grant execute on function public.qualisphere_audit_escalation_options(uuid,uuid) to authenticated;

-- Generate a linked record and persist the finding linkage atomically. Invoker
-- authorization on the destination module remains in force.
create or replace function public.qualisphere_create_audit_finding_escalation(p_tenant_id uuid,p_audit_id uuid,p_finding_id uuid,p_kind text,p_capa_owner text)
returns uuid language plpgsql security invoker set search_path=''
as $$
declare
 a public.audits;
 f public.audit_findings;
 options jsonb;
 actor text:=lower(trim(auth.jwt()->>'email'));
 selected_owner text:=lower(trim(p_capa_owner));
 child_id uuid;
 description text;
 title text;
begin
 if auth.uid() is null or coalesce(actor,'')='' or not coalesce((public.qualisphere_audit_access(p_tenant_id)->>'enforced')::boolean,false) or p_kind is null or p_kind not in ('capa','scar') then raise exception 'Valid audit escalation required.'; end if;
 options:=public.qualisphere_audit_escalation_options(p_tenant_id,p_audit_id);
 if not coalesce((options->>(p_kind||'_allowed'))::boolean,false) then raise exception 'Audit management and destination-module initiation access are required.' using errcode='42501'; end if;
 select * into a from public.audits where id=p_audit_id and tenant_id=p_tenant_id for update;
 if not found or coalesce(a.is_locked,false) or a.status='closed' or a.closure_approval_status='pending' then raise exception 'Audit is not editable.'; end if;
 select * into f from public.audit_findings where id=p_finding_id and audit_id=p_audit_id and tenant_id=p_tenant_id for update;
 if not found or f.finding_status='closed' then raise exception 'Open finding required.'; end if;
 if (p_kind='capa' and f.linked_capa_id is not null) or (p_kind='scar' and f.linked_scar_id is not null) then raise exception 'Finding already has this linked record.'; end if;
 description:=concat_ws(E'\n',upper(p_kind)||' initiated from audit finding.', 'Audit Number: '||a.audit_number,'Audit Title: '||a.audit_title,
   'Audit Scope: '||a.audit_scope,'Finding: '||f.finding_title,'Description: '||f.finding_description,'Severity: '||f.finding_severity);
 title:=upper(p_kind)||' from Audit Finding - '||coalesce(f.finding_title,'Finding');
 if p_kind='capa' then
   if coalesce(selected_owner,'')='' or not coalesce((options->'capa_owners') ? selected_owner,false) then raise exception 'Select an authorized CAPA Owner.'; end if;
   insert into public.capas(tenant_id,title,problem_statement,problem_description,capa_justification,status,source_type,capa_source,capa_type,capa_classification,
     source_audit_finding_id,linked_audit_id,severity,risk_level,created_by,owner,owner_email,initiation_approval_status)
   values (p_tenant_id,title,coalesce(f.finding_title,'Audit finding'),description,'CAPA initiated from an audit finding requiring corrective action evaluation.',
     'initiation','audit',coalesce(a.audit_number,'Audit'),'corrective','corrective_action',f.id,a.id,f.finding_severity,f.finding_severity,actor,selected_owner,selected_owner,'not_submitted')
   returning id into child_id;
   update public.audit_findings set linked_capa_id=child_id,capa_evaluation_outcome='capa_opened' where id=f.id and tenant_id=p_tenant_id;
 else
   insert into public.scars(tenant_id,title,scar_title,status,scar_status,source_type,source_audit_finding_id,linked_audit_id,description,issue_summary,issue_description,problem_description,
     severity,risk_level,initiated_by,initiated_at,created_by,created_from_module)
   values (p_tenant_id,title,title,'open','open','audit_finding',f.id,a.id,description,coalesce(f.finding_description,f.finding_title,'Audit finding requiring supplier corrective action'),
     description,description,f.finding_severity,f.finding_severity,actor,now(),actor,'audit') returning id into child_id;
   update public.audit_findings set linked_scar_id=child_id,scar_evaluation_outcome='scar_opened' where id=f.id and tenant_id=p_tenant_id;
 end if;
 if not found or child_id is null then raise exception 'Linked escalation record was not saved.'; end if;
 perform public.qualisphere_add_audit_log('audit_finding',f.id,p_kind||'_created_from_audit_finding',title);
 perform public.qualisphere_add_audit_log(p_kind,child_id,p_kind||'_created_from_audit_finding','Created from audit finding '||f.id::text);
 return child_id;
end $$;
revoke all on function public.qualisphere_create_audit_finding_escalation(uuid,uuid,uuid,text,text) from public,anon;
grant execute on function public.qualisphere_create_audit_finding_escalation(uuid,uuid,uuid,text,text) to authenticated;
commit;
