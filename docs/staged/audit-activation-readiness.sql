-- Audit production rollout preparation. No existing company is activated by this migration.
begin;
-- Candidate lookup is private. It evaluates the candidate's membership and direct
-- module entitlement independently of the calling operator's authentication context.
CREATE OR REPLACE FUNCTION public.qualisphere_audit_assignee_eligible(p_tenant_id uuid, p_email text, p_permission text)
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
    and exists(select 1 from public.tenant_module_access ma where ma.tenant_id=t.id and ma.module_code='audit_management' and ma.is_enabled)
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
 where f.module_code='audit_management' and p.permission_code=p_permission)
 and exists(select 1 from permissions where permission_code='audit.view');
$function$;

revoke all on function public.qualisphere_audit_assignee_eligible(uuid,text,text) from public,anon,authenticated;

create or replace function public.qualisphere_audit_activation_readiness(p_tenant_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare
 company_active boolean;
 module_enabled boolean;
 coordinators integer;
 owners integer;
 responders integer;
 approvers integer;
 independent_pair boolean;
 owner_gaps integer;
 finding_gaps integer;
 verification_gaps integer;
 closure_gaps integer;
begin
 select t.status='active' into company_active from public.tenants t where t.id=p_tenant_id;
 if not found then raise exception 'Company Account not found'; end if;
 select exists(select 1 from public.tenant_module_access ma where ma.tenant_id=p_tenant_id and ma.module_code='audit_management' and ma.is_enabled) into module_enabled;

 select count(distinct lower(trim(m.user_email))) filter(where public.qualisphere_audit_assignee_eligible(p_tenant_id,m.user_email,'audit.coordinate')),
        count(distinct lower(trim(m.user_email))) filter(where public.qualisphere_audit_owner_eligible(p_tenant_id,m.user_email)),
        count(distinct lower(trim(m.user_email))) filter(where public.qualisphere_audit_assignee_eligible(p_tenant_id,m.user_email,'audit.respond')),
        count(distinct lower(trim(m.user_email))) filter(where public.qualisphere_audit_assignee_eligible(p_tenant_id,m.user_email,'audit.approve'))
 into coordinators,owners,responders,approvers
 from public.tenant_memberships m where m.tenant_id=p_tenant_id and m.membership_status='active';
 select exists(select 1 from public.tenant_memberships s join public.tenant_memberships a on a.tenant_id=s.tenant_id and lower(trim(a.user_email))<>lower(trim(s.user_email))
 where s.tenant_id=p_tenant_id and s.membership_status='active' and a.membership_status='active'
   and public.qualisphere_audit_owner_eligible(p_tenant_id,s.user_email)
   and public.qualisphere_audit_assignee_eligible(p_tenant_id,s.user_email,'audit.submit')
   and public.qualisphere_audit_assignee_eligible(p_tenant_id,a.user_email,'audit.approve')) into independent_pair;

 -- Historical closed audits are not rewritten, re-signed or counted as open gaps.
 select count(*) into owner_gaps from public.audits a where a.tenant_id=p_tenant_id and a.status is distinct from 'closed'
   and (not public.qualisphere_audit_owner_eligible(p_tenant_id,a.owner_email)
       or lower(trim(a.owner_email)) is distinct from lower(trim(a.lead_auditor_email))
       or not exists(select 1 from public.tenant_memberships m where m.tenant_id=p_tenant_id and m.membership_status='active'
        and lower(trim(m.user_email)) is distinct from lower(trim(a.owner_email))
        and public.qualisphere_audit_assignee_eligible(p_tenant_id,m.user_email,'audit.approve')));

 select count(*) into finding_gaps from public.audit_findings f join public.audits a on a.id=f.audit_id and a.tenant_id=f.tenant_id
 where f.tenant_id=p_tenant_id and a.status is distinct from 'closed' and f.finding_status is distinct from 'closed'
   and (not public.qualisphere_audit_assignee_eligible(p_tenant_id,f.finding_owner,'audit.respond')
    or f.finding_status is null or f.finding_status not in ('open','returned_for_action','response_submitted')
    or (select count(*) from public.approval_tasks t where t.entity_type='audit_finding' and t.entity_id=f.id and t.status='pending')<>1
    or not exists(select 1 from public.approval_tasks t where t.entity_type='audit_finding' and t.entity_id=f.id and t.status='pending'
      and coalesce(t.audit_response_cycle,1)=f.response_cycle
      and ((f.finding_status in ('open','returned_for_action') and t.task_type='audit_finding_response'
        and lower(trim(t.assigned_to_email))=lower(trim(f.finding_owner)))
        or (f.finding_status='response_submitted' and t.task_type='audit_finding_verification'
        and lower(trim(t.assigned_to_email))=lower(trim(a.lead_auditor_email))
        and public.qualisphere_audit_assignee_eligible(p_tenant_id,t.assigned_to_email,'audit.verify')))));

 select count(*) into verification_gaps from public.audit_findings f join public.audits a on a.id=f.audit_id and a.tenant_id=f.tenant_id
 where f.tenant_id=p_tenant_id and a.status is distinct from 'closed' and f.finding_status='closed'
    and (nullif(trim(f.verified_by),'') is null or f.verified_at is null or f.closed_at is null
        or (f.finding_severity='major' and not public.qualisphere_audit_escalation_complete(p_tenant_id,f.id))
        or exists(select 1 from public.approval_tasks t where t.entity_type='audit_finding' and t.entity_id=f.id and t.status='pending'));

 select count(*) into closure_gaps from public.audits a where a.tenant_id=p_tenant_id and a.status is distinct from 'closed'
 and (
   (a.closure_approval_status='pending' and
     (a.status is distinct from 'pending_closure_approval' or coalesce(a.is_locked,false)
      or not public.qualisphere_audit_closure_ready(p_tenant_id,a.id)
      or not public.qualisphere_audit_assignee_eligible(p_tenant_id,a.closure_approver_email,'audit.approve')
      or not public.qualisphere_audit_assignee_eligible(p_tenant_id,a.closure_submitted_by,'audit.submit')
      or (lower(trim(a.closure_submitted_by)) is distinct from lower(trim(a.owner_email))
        and not public.qualisphere_audit_assignee_eligible(p_tenant_id,a.closure_submitted_by,'audit.coordinate'))
      or lower(trim(a.closure_approver_email))=lower(trim(a.owner_email))
      or lower(trim(a.closure_approver_email))=lower(trim(a.lead_auditor_email))
      or lower(trim(a.closure_approver_email))=lower(trim(a.closure_submitted_by))
      or (select count(*) from public.approval_tasks t where t.entity_type='audit' and t.entity_id=a.id and t.status='pending')<>1
      or not exists(select 1 from public.approval_tasks t where t.entity_type='audit' and t.entity_id=a.id and t.task_type='audit_closure_approval'
         and t.status='pending' and lower(trim(t.assigned_to_email))=lower(trim(a.closure_approver_email))
         and lower(trim(t.assigned_by_email))=lower(trim(a.closure_submitted_by)))))
   or (a.closure_approval_status='rejected' and
     ((select count(*) from public.approval_tasks t where t.entity_type='audit' and t.entity_id=a.id and t.status='pending')<>1
      or not exists(select 1 from public.approval_tasks t where t.entity_type='audit' and t.entity_id=a.id and t.task_type='audit_closure_rework'
       and t.status='pending' and public.qualisphere_audit_assignee_eligible(p_tenant_id,t.assigned_to_email,'audit.submit')
       and (lower(trim(t.assigned_to_email))=lower(trim(a.owner_email)) or public.qualisphere_audit_assignee_eligible(p_tenant_id,t.assigned_to_email,'audit.coordinate')))))
   or (coalesce(a.closure_approval_status,'not_submitted') not in ('pending','rejected') and
       exists(select 1 from public.approval_tasks t where t.entity_type='audit' and t.entity_id=a.id and t.status='pending'))
   or (a.status='pending_closure_approval' and a.closure_approval_status is distinct from 'pending')
   or coalesce(a.closure_approval_status,'not_submitted') not in ('not_submitted','pending','rejected')
 );
 return jsonb_build_object('company_active',company_active,'module_enabled',module_enabled,
   'activated',public.qualisphere_audit_enforcement_enabled(p_tenant_id),
   'coordinators',coordinators,'lead_auditors',owners,'finding_owners',responders,'approvers',approvers,'independent_submission_pair',independent_pair,
   'open_audit_owner_gaps',owner_gaps,'open_finding_assignment_gaps',finding_gaps,'legacy_verification_gaps',verification_gaps,'closure_task_gaps',closure_gaps,
   'ready',company_active and module_enabled and coordinators>0 and owners>0 and responders>0 and approvers>0 and independent_pair
     and owner_gaps=0 and finding_gaps=0 and verification_gaps=0 and closure_gaps=0);
end $$;
revoke all on function public.qualisphere_audit_activation_readiness(uuid) from public,anon,authenticated;

create or replace function public.qualisphere_activate_existing_audit_permissions(p_tenant_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare readiness jsonb;
begin
 -- Explicit platform operator action only. Serialize against existing record edits.
 perform 1 from public.tenants where id=p_tenant_id for update;
 if not found then raise exception 'Company Account not found'; end if;
 perform 1 from public.audits where tenant_id=p_tenant_id for update;
 perform 1 from public.audit_findings where tenant_id=p_tenant_id for update;
 perform 1 from public.approval_tasks t where
  (t.entity_type='audit' and exists(select 1 from public.audits a where a.id=t.entity_id and a.tenant_id=p_tenant_id))
  or (t.entity_type='audit_finding' and exists(select 1 from public.audit_findings f where f.id=t.entity_id and f.tenant_id=p_tenant_id)) for update;
 readiness:=public.qualisphere_audit_activation_readiness(p_tenant_id);
 if coalesce((readiness->>'activated')::boolean,false) then return readiness; end if;
 if not coalesce((readiness->>'ready')::boolean,false) then raise exception 'Audit activation blocked: %',readiness; end if;
 insert into public.audit_permission_activation(tenant_id) values(p_tenant_id) on conflict(tenant_id) do nothing;
 return public.qualisphere_audit_activation_readiness(p_tenant_id);
end $$;
revoke all on function public.qualisphere_activate_existing_audit_permissions(uuid) from public,anon,authenticated;

-- New companies inherit the enforcement architecture immediately, independently
-- of initial module entitlements; customer administrators assign permissions before use.
create or replace function public.qualisphere_activate_audit_permissions_on_tenant_create()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
 insert into public.audit_permission_activation(tenant_id) values(new.id) on conflict(tenant_id) do nothing;
 return new;
end $$;
revoke all on function public.qualisphere_activate_audit_permissions_on_tenant_create() from public,anon,authenticated;
drop trigger if exists trg_activate_audit_permissions_on_tenant_create on public.tenants;
create trigger trg_activate_audit_permissions_on_tenant_create after insert on public.tenants
 for each row execute function public.qualisphere_activate_audit_permissions_on_tenant_create();

-- Retire the unused original administrator preset only if it remains unassigned
-- and has no permissions, preserving customer customizations and assignment history.
update public.security_roles r set is_active=false,is_assignable=false,updated_at=now()
where r.code='audit_administrator' and r.is_system_role
 and not exists(select 1 from public.user_security_roles a where a.role_code=r.code)
 and not exists(select 1 from public.internal_role_functional_permissions p where p.role_code=r.code)
 and not exists(select 1 from public.starter_role_functional_permissions p where p.role_code=r.code);
update public.customer_roles r set is_active=false,updated_at=now()
where r.role_name='Audit Administrator' and r.category='Audit' and r.description='Administer Audit module configuration and access.'
 and not exists(select 1 from public.tenant_user_role_assignments a where a.role_id=r.id)
 and not exists(select 1 from public.customer_role_permissions p where p.role_id=r.id);
-- Keep legacy Audit User view permission and all assigned/customer-customized roles.
commit;
