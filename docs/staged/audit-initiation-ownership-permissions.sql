-- Audit initiation, assigned ownership, planning and execution. No activation.
begin;
create or replace function public.qualisphere_audit_can_view(p_tenant_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$ select not public.qualisphere_audit_enforcement_enabled(p_tenant_id)
  or 'audit.view'=any(public.qualisphere_audit_permissions(p_tenant_id)) $$;
revoke all on function public.qualisphere_audit_can_view(uuid) from public,anon;
grant execute on function public.qualisphere_audit_can_view(uuid) to authenticated;

create or replace function public.qualisphere_audit_owner_eligible(p_tenant_id uuid,p_email text)
returns boolean language sql stable security definer set search_path=''
as $$ select public.qualisphere_audit_assignee_eligible(p_tenant_id,p_email,'audit.own')
 and public.qualisphere_audit_assignee_eligible(p_tenant_id,p_email,'audit.verify') $$;
revoke all on function public.qualisphere_audit_owner_eligible(uuid,text) from public,anon,authenticated;

create or replace function public.qualisphere_audit_eligible_owners(p_tenant_id uuid)
returns table(email text) language sql stable security definer set search_path=''
as $$
 select distinct lower(trim(m.user_email)) from public.tenant_memberships m
 where m.tenant_id=p_tenant_id and m.membership_status='active'
   and 'audit.view'=any(public.qualisphere_audit_permissions(p_tenant_id))
   and public.qualisphere_audit_permissions(p_tenant_id) && array['audit.create','audit.coordinate']::text[]
   and public.qualisphere_audit_owner_eligible(p_tenant_id,m.user_email)
 order by 1
$$;
revoke all on function public.qualisphere_audit_eligible_owners(uuid) from public,anon;
grant execute on function public.qualisphere_audit_eligible_owners(uuid) to authenticated;

create or replace function public.qualisphere_audit_can_manage(p_tenant_id uuid,p_audit_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$
 select exists(select 1 from public.audits a where a.tenant_id=p_tenant_id and a.id=p_audit_id
   and public.qualisphere_audit_permissions(p_tenant_id) @> array['audit.view','audit.own']::text[]
   and ('audit.coordinate'=any(public.qualisphere_audit_permissions(p_tenant_id))
     or lower(trim(a.owner_email))=lower(trim(auth.jwt()->>'email'))))
$$;
revoke all on function public.qualisphere_audit_can_manage(uuid,uuid) from public,anon,authenticated;

-- Preserve existing tenant policies; add a restrictive view check for activated companies.
drop policy if exists audit_functional_view on public.audits;
create policy audit_functional_view on public.audits as restrictive for select to authenticated
 using (public.qualisphere_audit_can_view(tenant_id));
drop policy if exists audit_finding_functional_view on public.audit_findings;
create policy audit_finding_functional_view on public.audit_findings as restrictive for select to authenticated
 using (public.qualisphere_audit_can_view(tenant_id));

-- Existing shared coordinator assignment RPC consults this function. Extend only the Audit branch.
CREATE OR REPLACE FUNCTION public.qualisphere_can_coordinate_module(p_tenant_id uuid, p_module_code text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select case when p_module_code='controlled_documents' and public.qualisphere_document_enforcement_enabled(p_tenant_id)
 then public.qualisphere_document_permissions(p_tenant_id) @> array['document.view','document.coordinate']
 when p_module_code='ncmr' and public.qualisphere_ncmr_enforcement_enabled(p_tenant_id)
    then 'ncmr.coordinate'=any(public.qualisphere_ncmr_permissions(p_tenant_id))
 when p_module_code='audit_management' and public.qualisphere_audit_enforcement_enabled(p_tenant_id)
    then public.qualisphere_audit_permissions(p_tenant_id) @> array['audit.view','audit.coordinate']::text[]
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
$function$;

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
 -- The later closure stage will add an independently authorized decision branch.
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
revoke all on function public.qualisphere_guard_audit_record() from public,anon,authenticated;
drop trigger if exists zz_audit_permission_guard on public.audits;
create trigger zz_audit_permission_guard before insert or update on public.audits for each row execute function public.qualisphere_guard_audit_record();
commit;
