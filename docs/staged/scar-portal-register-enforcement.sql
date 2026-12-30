-- SCAR Phase 6B: distinguish new portal-managed records from preactivation legacy
-- records, prevent direct legacy bypass, enforce stable permissions across creation paths,
-- and support controlled supplier selection on draft linked from NCMR/Audit.
-- Existing records are not converted to portal cases. No activation.
begin;

-- This rollout is intentionally preactivation. If any case is already live,
-- stop instead of silently reclassifying or rewriting its history.
do $guard$ begin
 if exists(select 1 from public.scar_permission_activation) or exists(select 1 from qualisphere_supplier_portal.scar_cases) then
  raise exception 'SCAR register hardening requires preactivation rollout; review existing portal cases first.';
 end if;
end; $guard$;
alter table public.scars add column portal_managed boolean not null default false;
create table qualisphere_supplier_portal.draft_write_context(
 transaction_id bigint not null,scar_id uuid not null,tenant_id uuid not null,actor_id uuid not null,
 primary key(transaction_id,scar_id,actor_id)
);
alter table qualisphere_supplier_portal.draft_write_context enable row level security;
revoke all on qualisphere_supplier_portal.draft_write_context from public,anon,authenticated,service_role;

-- Existing restrictive company-boundary and active-company policies remain intact.
-- This restrictive policy layer adds module authorization only on activated tenants.
create or replace function public.qualisphere_scar_register_allowed(p_tenant_id uuid,p_action text)
returns boolean language plpgsql stable security definer set search_path='' as $$
declare perms text[];
begin
 if auth.uid() is null or p_tenant_id is null or p_action is null or p_action not in ('view','create','own','delete') then return false; end if;
 if not exists(select 1 from public.scar_permission_activation a where a.tenant_id=p_tenant_id) then return true; end if;
 if p_action='delete' then return false; end if;
 perms:=public.qualisphere_scar_permissions(p_tenant_id);
 return perms @> array['scar.view','scar.'||p_action]::text[];
end $$;
revoke all on function public.qualisphere_scar_register_allowed(uuid,text) from public,anon,authenticated,service_role;
grant execute on function public.qualisphere_scar_register_allowed(uuid,text) to authenticated;
create policy scar_activated_view on public.scars as restrictive for select to authenticated
 using(public.qualisphere_scar_register_allowed(tenant_id,'view'));
create policy scar_activated_insert on public.scars as restrictive for insert to authenticated
 with check(public.qualisphere_scar_register_allowed(tenant_id,'create'));
create policy scar_activated_update on public.scars as restrictive for update to authenticated
 using(public.qualisphere_scar_register_allowed(tenant_id,'own'))
 with check(public.qualisphere_scar_register_allowed(tenant_id,'own'));
create policy scar_activated_delete on public.scars as restrictive for delete to authenticated
 using(public.qualisphere_scar_register_allowed(tenant_id,'delete'));

-- Alphabetically before the existing number and tenant triggers: resolve explicit
-- source/company linkage before numbering. No supplier invitation is sent here.
create or replace function qualisphere_supplier_portal.prepare_scar_register_insert()
returns trigger language plpgsql security definer set search_path='' as $$
declare resolved uuid; actor text; supplier_ref uuid; supplier_row public.suppliers; perms text[];
begin
 supplier_ref:=coalesce(new.supplier_id,new.linked_supplier_id);
 if new.tenant_id is null and supplier_ref is not null then
  select s.tenant_id into resolved from public.suppliers s where s.id=supplier_ref;
 end if;
 if new.tenant_id is null and resolved is null and coalesce(new.source_ncmr_id,new.linked_ncmr_id) is not null then
  select n.tenant_id into resolved from public.ncmrs n where n.id=coalesce(new.source_ncmr_id,new.linked_ncmr_id);
 end if;
 if new.tenant_id is null and resolved is null and new.linked_audit_id is not null then
  select a.tenant_id into resolved from public.audits a where a.id=new.linked_audit_id;
 end if;
 new.tenant_id:=coalesce(new.tenant_id,resolved,public.qualisphere_resolve_supplier_quality_tenant());
 if new.tenant_id is null then raise exception 'Company Account required before SCAR creation.' using errcode='42501'; end if;
 -- Client cannot mark a legacy record as portal-managed or opt out of new governance.
 new.portal_managed:=exists(select 1 from public.scar_permission_activation a where a.tenant_id=new.tenant_id);
 if not new.portal_managed then return new; end if;
 perms:=public.qualisphere_scar_permissions(new.tenant_id);
 select lower(trim(u.email)) into actor from auth.users u where u.id=auth.uid();
 if actor is null or not (perms @> array['scar.view','scar.create']::text[]) then
  raise exception 'SCAR initiation permission required.' using errcode='42501';
 end if;
 if nullif(trim(coalesce(new.title,new.scar_title,'')),'') is null then raise exception 'SCAR title required.' using errcode='22023'; end if;
 if (new.supplier_id is not null and new.linked_supplier_id is not null and new.supplier_id<>new.linked_supplier_id)
  or (new.source_ncmr_id is not null and new.linked_ncmr_id is not null and new.source_ncmr_id<>new.linked_ncmr_id) then
  raise exception 'Conflicting SCAR source links.' using errcode='42501';
 end if;
 if supplier_ref is not null then
  select * into supplier_row from public.suppliers where id=supplier_ref and tenant_id=new.tenant_id;
  if not found then raise exception 'Same-company supplier required.' using errcode='42501'; end if;
  new.supplier_id:=supplier_ref;new.linked_supplier_id:=supplier_ref;new.supplier_name:=supplier_row.supplier_name;
 else new.supplier_name:=null;
 end if;
 if coalesce(new.source_ncmr_id,new.linked_ncmr_id) is not null and not exists(
  select 1 from public.ncmrs n where n.id=coalesce(new.source_ncmr_id,new.linked_ncmr_id) and n.tenant_id=new.tenant_id) then
  raise exception 'Same-company NCMR required.' using errcode='42501';
 end if;
 if new.linked_audit_id is not null and not exists(select 1 from public.audits a where a.id=new.linked_audit_id and a.tenant_id=new.tenant_id) then
  raise exception 'Same-company Audit required.' using errcode='42501';
 end if;
 if new.source_audit_finding_id is not null and not exists(select 1 from public.audit_findings f where f.id=new.source_audit_finding_id and f.tenant_id=new.tenant_id and f.audit_id=new.linked_audit_id) then
  raise exception 'Same-company linked Audit finding required.' using errcode='42501';
 end if;
 if lower(coalesce(new.status,'open')) not in ('draft','open','supplier_response_pending')
  or lower(coalesce(new.scar_status,'open')) not in ('draft','open','supplier_response_pending')
  or new.closed_at is not null or new.closed_by is not null
  or new.supplier_response is not null or new.supplier_response_date is not null or new.supplier_response_received_at is not null
  or new.effectiveness_verification is not null or new.effectiveness_completed_at is not null or new.effectiveness_result is not null
  or new.effectiveness_evidence is not null or new.effectiveness_notes is not null or new.effectiveness_owner is not null or new.effectiveness_due_date is not null then
  raise exception 'Create a draft SCAR; supplier responses, verification and closure require signed workflow.' using errcode='42501';
 end if;
 if new.assigned_supplier_contact is not null and (length(trim(new.assigned_supplier_contact))>254 or trim(new.assigned_supplier_contact) !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$') then
  raise exception 'Enter a valid supplier contact email.' using errcode='22023';
 end if;
 -- Linked NCMR internal investigation remains in the linked NCMR, not copied
 -- as an unsigned supplier root-cause or corrective-action response.
 new.root_cause:=null;new.corrective_action:=null;
 new.scar_number:=null;new.status:='draft';new.scar_status:='draft';new.supplier_response_status:='pending';
 new.initiated_by:=actor;new.created_by:=actor;new.initiated_at:=now();new.created_at:=now();new.updated_at:=now();
 return new;
end $$;
revoke all on function qualisphere_supplier_portal.prepare_scar_register_insert() from public,anon,authenticated,service_role;
create trigger scar_00_prepare_insert before insert on public.scars for each row execute function qualisphere_supplier_portal.prepare_scar_register_insert();
-- Trigger execution still invokes its function; deny direct API execution.
revoke execute on function public.generate_scar_number() from public,anon,authenticated;

-- All portal-managed register edits are prohibited except exact closure mirror
-- or authorized draft supplier binding. Protection also persists on deactivation.
create or replace function qualisphere_supplier_portal.guard_portal_scar_register()
returns trigger language plpgsql security definer set search_path='' as $$
declare c qualisphere_supplier_portal.scar_cases; actor text; perms text[];
begin
 select * into c from qualisphere_supplier_portal.scar_cases sc where sc.scar_id=old.id and sc.tenant_id=old.tenant_id;
 if old.portal_managed or c.scar_id is not null then
  if tg_op='DELETE' then raise exception 'Portal-managed SCAR history cannot be deleted.' using errcode='42501'; end if;
  if c.stage='closed' and exists(select 1 from qualisphere_supplier_portal.closure_write_context w
   where w.transaction_id=txid_current() and w.scar_id=old.id and w.tenant_id=old.tenant_id and w.actor_id=auth.uid())
   and new.status='closed' and new.scar_status='closed' and new.closed_by=c.closed_by and new.closed_at=c.closed_at
   and (to_jsonb(new)-array['status','scar_status','closed_at','closed_by','updated_at'])=(to_jsonb(old)-array['status','scar_status','closed_at','closed_by','updated_at']) then return new; end if;
  if (c.scar_id is null or c.stage='draft') and old.status='draft' and exists(
   select 1 from qualisphere_supplier_portal.draft_write_context w where w.transaction_id=txid_current() and w.scar_id=old.id and w.tenant_id=old.tenant_id and w.actor_id=auth.uid())
   and new.assigned_supplier_contact is null
   and (to_jsonb(new)-array['supplier_id','linked_supplier_id','supplier_name','assigned_supplier_contact','updated_at'])=(to_jsonb(old)-array['supplier_id','linked_supplier_id','supplier_name','assigned_supplier_contact','updated_at']) then return new; end if;
  raise exception 'Use the assigned SCAR workflow. Direct portal record edits are prohibited.' using errcode='42501';
 end if;
 if tg_op='UPDATE' and (new.portal_managed is distinct from old.portal_managed or new.id is distinct from old.id or new.tenant_id is distinct from old.tenant_id) then
  raise exception 'SCAR governance classification and company identity cannot be changed.' using errcode='42501';
 end if;
 if exists(select 1 from public.scar_permission_activation a where a.tenant_id=old.tenant_id) then
  -- Preactivation records retain their legacy workflow; authorized legacy owners
  -- or coordinators can finish open records, not delete or rewrite closed history.
  if tg_op='DELETE' then raise exception 'SCAR history cannot be deleted.' using errcode='42501'; end if;
  select lower(trim(u.email)) into actor from auth.users u where u.id=auth.uid();
  perms:=public.qualisphere_scar_permissions(old.tenant_id);
  if actor is null or not (perms @> array['scar.view','scar.own']::text[])
   or (not (perms @> array['scar.coordinate']::text[]) and actor is distinct from lower(trim(coalesce(old.initiated_by,old.created_by,'')))) then
    raise exception 'Authorized legacy SCAR owner or coordinator required.' using errcode='42501';
  end if;
  if lower(coalesce(old.status,''))='closed' or lower(coalesce(old.scar_status,''))='closed'
   or new.id is distinct from old.id or new.tenant_id is distinct from old.tenant_id or new.scar_number is distinct from old.scar_number
   or new.initiated_by is distinct from old.initiated_by or new.created_by is distinct from old.created_by then
    raise exception 'Legacy SCAR identity and closed history are read-only.' using errcode='42501';
  end if;
 end if;
 if tg_op='DELETE' then return old; end if;
 return new;
end $$;
revoke all on function qualisphere_supplier_portal.guard_portal_scar_register() from public,anon,authenticated,service_role;

create or replace function public.qualisphere_scar_assign_owner(p_tenant_id uuid,p_scar_id uuid,p_owner_email text)
returns void language plpgsql security definer set search_path='' as $$
declare
 s public.scars;
 c qualisphere_supplier_portal.scar_cases;
 actor text:=lower(trim(auth.jwt()->>'email'));
 target text:=lower(trim(p_owner_email));
 perms text[];
begin
 if auth.uid() is null or not exists(select 1 from public.scar_permission_activation where tenant_id=p_tenant_id) then
  raise exception 'SCAR portal workflow is not active.' using errcode='42501';
 end if;
 perms:=public.qualisphere_scar_permissions(p_tenant_id);
 if not (perms @> array['scar.view','scar.own']::text[]) then raise exception 'SCAR management permission required.' using errcode='42501'; end if;
 if not public.qualisphere_scar_assignee_eligible(p_tenant_id,target,'scar.own') then raise exception 'Select an eligible employee with SCAR management permission.'; end if;
 select * into s from public.scars where id=p_scar_id and tenant_id=p_tenant_id for update;
 if not found or not s.portal_managed or lower(coalesce(s.status,''))='closed' or lower(coalesce(s.scar_status,''))='closed' then raise exception 'Open portal-managed SCAR required.'; end if;
 select * into c from qualisphere_supplier_portal.scar_cases where scar_id=s.id and tenant_id=s.tenant_id for update;
 if not (perms @> array['scar.coordinate']::text[]) then
   if c.scar_id is not null or actor is distinct from lower(trim(coalesce(s.initiated_by,s.created_by,''))) or target is distinct from actor then
     raise exception 'Only a SCAR coordinator can assign another owner or reassign ownership.' using errcode='42501';
   end if;
 end if;
 if c.stage='closed' then raise exception 'Closed SCAR is read-only.'; end if;
 insert into qualisphere_supplier_portal.scar_cases(scar_id,tenant_id,owner_email) values(s.id,s.tenant_id,target)
 on conflict(scar_id) do update set owner_email=excluded.owner_email where scar_cases.tenant_id=excluded.tenant_id;
 insert into qualisphere_supplier_portal.portal_events(scar_id,tenant_id,actor,event_type,details)
 values(s.id,s.tenant_id,actor,'owner_assigned',jsonb_build_object('previous_owner',c.owner_email,'owner',target));
end $$;


revoke all on function public.qualisphere_scar_assign_owner(uuid,uuid,text) from public,anon,authenticated,service_role;
grant execute on function public.qualisphere_scar_assign_owner(uuid,uuid,text) to authenticated;

create or replace function public.qualisphere_scar_set_draft_supplier(p_tenant_id uuid,p_scar_id uuid,p_supplier_id uuid,p_expected_supplier_id uuid)
returns void language plpgsql security definer set search_path='' as $$
declare s public.scars; c qualisphere_supplier_portal.scar_cases; sp public.suppliers; actor text; perms text[];
begin
 if auth.uid() is null or not exists(select 1 from public.scar_permission_activation a where a.tenant_id=p_tenant_id) then raise exception 'SCAR workflow unavailable.' using errcode='42501'; end if;
 perms:=public.qualisphere_scar_permissions(p_tenant_id);
 select lower(trim(u.email)) into actor from auth.users u where u.id=auth.uid();
 if actor is null or not (perms @> array['scar.view','scar.own']::text[]) then raise exception 'SCAR management permission required.' using errcode='42501'; end if;
 select * into s from public.scars where id=p_scar_id and tenant_id=p_tenant_id for update;
 if not found or not s.portal_managed or s.status<>'draft' or s.supplier_id is distinct from p_expected_supplier_id then raise exception 'Draft SCAR changed; refresh the record.' using errcode='55000'; end if;
 select * into c from qualisphere_supplier_portal.scar_cases where scar_id=s.id and tenant_id=s.tenant_id for update;
 if c.scar_id is not null and c.stage<>'draft' then raise exception 'Issued SCAR supplier cannot be changed.' using errcode='55000'; end if;
 if not (perms @> array['scar.coordinate']::text[]) and actor is distinct from coalesce(c.owner_email,lower(trim(coalesce(s.initiated_by,s.created_by,'')))) then
  raise exception 'Assigned SCAR Owner or Coordinator required.' using errcode='42501';
 end if;
 select * into sp from public.suppliers where id=p_supplier_id and tenant_id=p_tenant_id;
 if not found then raise exception 'Same-company supplier required.' using errcode='42501'; end if;
 insert into qualisphere_supplier_portal.draft_write_context values(txid_current(),s.id,s.tenant_id,auth.uid());
 update public.scars set supplier_id=sp.id,linked_supplier_id=sp.id,supplier_name=sp.supplier_name,assigned_supplier_contact=null,updated_at=now() where id=s.id and tenant_id=s.tenant_id;
 delete from qualisphere_supplier_portal.draft_write_context where transaction_id=txid_current() and scar_id=s.id and actor_id=auth.uid();
 perform public.qualisphere_add_audit_log('scar',s.id,'scar_draft_supplier_selected','Supplier selected before SCAR issuance.');
end $$;
revoke all on function public.qualisphere_scar_set_draft_supplier(uuid,uuid,uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function public.qualisphere_scar_set_draft_supplier(uuid,uuid,uuid,uuid) to authenticated;

-- Register displays current authoritative workflow stage and relevant deadline,
-- not the legacy status mirror (which changes to closed only).
create or replace function public.qualisphere_scar_register_state(p_tenant_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 if auth.uid() is null or not exists(select 1 from public.scar_permission_activation a where a.tenant_id=p_tenant_id)
 or not (public.qualisphere_scar_permissions(p_tenant_id) @> array['scar.view']::text[]) then return '[]'::jsonb; end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',s.id,'stage',coalesce(c.stage,'draft'),
 'deadline',case when c.stage='plan_pending' then c.plan_due_date when c.stage='implementation_pending' then c.implementation_due_date
 when c.stage='effectiveness_pending' then c.effectiveness_due_date when c.stage='closure_review' then c.closure_due_date end)),'[]'::jsonb) into result
 from public.scars s left join qualisphere_supplier_portal.scar_cases c on c.scar_id=s.id and c.tenant_id=s.tenant_id
 where s.tenant_id=p_tenant_id and s.portal_managed;
 return result;
end $$;
revoke all on function public.qualisphere_scar_register_state(uuid) from public,anon,authenticated,service_role;
grant execute on function public.qualisphere_scar_register_state(uuid) to authenticated;

create or replace function public.qualisphere_scar_workspace(p_tenant_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare actor text; perms text[]; tasks jsonb; legacy_ids jsonb;
begin
 if auth.uid() is null or p_tenant_id is null
 or not public.qualisphere_is_active_tenant_member(p_tenant_id)
 or not public.qualisphere_tenant_module_enabled(p_tenant_id,'scar') then
  return jsonb_build_object('enforced',true,'can_view',false,'legacy_ids','[]'::jsonb,'tasks','[]'::jsonb);
 end if;
 if not exists(select 1 from public.scar_permission_activation a where a.tenant_id=p_tenant_id) then
  return jsonb_build_object('enforced',false,'can_view',false,'legacy_ids','[]'::jsonb,'tasks','[]'::jsonb);
 end if;
 perms:=public.qualisphere_scar_permissions(p_tenant_id);
 select lower(trim(u.email)) into actor from auth.users u where u.id=auth.uid();
 if actor is null or not (perms @> array['scar.view']::text[]) then
  return jsonb_build_object('enforced',true,'can_view',false,'legacy_ids','[]'::jsonb,'tasks','[]'::jsonb);
 end if;
 -- Allow legacy workspace entries only for this tenant's non-portal records.
 -- A portal record never has a second legacy "owned record" or approval task.
 select coalesce(jsonb_agg(s.id),'[]'::jsonb) into legacy_ids
 from public.scars s where s.tenant_id=p_tenant_id and not s.portal_managed
 and not exists(select 1 from qualisphere_supplier_portal.scar_cases c where c.scar_id=s.id and c.tenant_id=s.tenant_id);

 with candidates as (
 select c.*,s.scar_number,s.title,s.severity,
  public.qualisphere_scar_assignee_eligible(c.tenant_id,c.owner_email,'scar.own') as owner_eligible,
  public.qualisphere_scar_assignee_eligible(c.tenant_id,c.owner_email,'scar.issue') as owner_can_issue,
  public.qualisphere_scar_assignee_eligible(c.tenant_id,c.owner_email,'scar.review') as owner_can_review,
  (c.effectiveness_owner_email is not null and c.effectiveness_due_date is not null and
   public.qualisphere_scar_assignee_eligible(c.tenant_id,c.effectiveness_owner_email,'scar.verify')) as verifier_eligible,
  (c.closure_approver_email is not null and c.closure_due_date is not null and
   qualisphere_supplier_portal.closure_approver_eligible(c.tenant_id,c.scar_id,c.closure_approver_email)) as approver_eligible
 from qualisphere_supplier_portal.scar_cases c join public.scars s on s.id=c.scar_id and s.tenant_id=c.tenant_id
 where c.tenant_id=p_tenant_id and c.stage in ('draft','plan_review','implementation_review','effectiveness_pending','closure_review')
 ), routed as (
 select c.*,
  case
   when c.stage='draft' then 'scar_portal_issue'
   when c.stage='plan_review' then 'scar_portal_plan_review'
   when c.stage='implementation_review' then 'scar_portal_implementation_review'
   when c.stage='effectiveness_pending' and c.verifier_eligible then 'scar_portal_effectiveness'
   when c.stage='effectiveness_pending' then 'scar_portal_assign_verifier'
   when c.stage='closure_review' and c.approver_eligible then 'scar_portal_closure_approval'
   when c.stage='closure_review' then 'scar_portal_assign_approver'
  end as task_type,
  case when c.stage='draft' then 'Issue SCAR to Supplier'
   when c.stage='plan_review' then 'Review Supplier Action Plan'
   when c.stage='implementation_review' then 'Review Supplier Implementation'
   when c.stage='effectiveness_pending' and c.verifier_eligible then 'Complete Effectiveness Verification'
   when c.stage='effectiveness_pending' then 'Assign Effectiveness Verifier'
   when c.stage='closure_review' and c.approver_eligible then 'Approve SCAR Closure'
   when c.stage='closure_review' then 'Assign Closure Approver' end as task_title,
  case when c.stage='draft' then 1
   when c.stage='plan_review' then c.plan_cycle
   when c.stage='implementation_review' then c.implementation_cycle
   when c.stage='effectiveness_pending' then c.effectiveness_cycle
   when c.stage='closure_review' then c.closure_cycle end as task_cycle,
  case
   when c.stage='effectiveness_pending' and c.verifier_eligible then c.effectiveness_due_date
   when c.stage='closure_review' and c.approver_eligible then c.closure_due_date
  end as task_due_date,
  case
   when c.stage='draft' then perms @> array['scar.own','scar.issue']::text[] and
    ((c.owner_email=actor and c.owner_eligible and c.owner_can_issue) or
     (perms @> array['scar.coordinate']::text[] and not (c.owner_eligible and c.owner_can_issue)))
   when c.stage in ('plan_review','implementation_review') then perms @> array['scar.own','scar.review']::text[] and
    ((c.owner_email=actor and c.owner_eligible and c.owner_can_review) or
     (perms @> array['scar.coordinate']::text[] and not (c.owner_eligible and c.owner_can_review)))
   when c.stage='effectiveness_pending' and c.verifier_eligible then c.effectiveness_owner_email=actor and perms @> array['scar.verify']::text[]
   when c.stage='closure_review' and c.approver_eligible then c.closure_approver_email=actor and perms @> array['scar.approve']::text[]
   else perms @> array['scar.own']::text[] and
    ((c.owner_email=actor and c.owner_eligible) or (perms @> array['scar.coordinate']::text[] and not c.owner_eligible))
  end as actionable
 from candidates c
 )
 select coalesce(jsonb_agg(jsonb_build_object(
  'id',r.scar_id::text||':'||r.task_type||':'||r.task_cycle::text,
  'entity_id',r.scar_id,'entity_type','scar','tenant_id',r.tenant_id,
  'scar_number',coalesce(nullif(r.scar_number,''),r.title),'title',r.title,'severity',r.severity,
  'task_type',r.task_type,'task_title',r.task_title,'assigned_to_email',actor,
  'status','pending','due_date',r.task_due_date,'created_at',coalesce((
    select max(e.occurred_at) from qualisphere_supplier_portal.portal_events e
     where e.scar_id=r.scar_id and e.tenant_id=r.tenant_id
      and e.event_type not in ('invitation_resent','closed_invitation_resent')
  ),r.created_at),
  'scar_portal_task',true
 ) order by r.scar_id),'[]'::jsonb)
 into tasks from routed r where r.actionable;
 -- New portal drafts have no case row until an authorized owner is assigned.
 -- The creator may self-assign; coordinator can assign on behalf of an ineligible creator.
 select tasks || coalesce(jsonb_agg(jsonb_build_object(
  'id',s.id::text||':scar_portal_assign_owner:1','entity_id',s.id,'entity_type','scar','tenant_id',s.tenant_id,
  'scar_number',s.scar_number,'title',s.title,'severity',s.severity,'task_type','scar_portal_assign_owner',
  'task_title','Assign SCAR Owner','assigned_to_email',actor,'status','pending','created_at',s.created_at,'scar_portal_task',true
 ) order by s.id),'[]'::jsonb) into tasks
 from public.scars s where s.tenant_id=p_tenant_id and s.portal_managed and s.status='draft'
 and not exists(select 1 from qualisphere_supplier_portal.scar_cases c where c.scar_id=s.id and c.tenant_id=s.tenant_id)
 and perms @> array['scar.own']::text[]
 and (lower(trim(coalesce(s.initiated_by,s.created_by,'')))=actor
  or (perms @> array['scar.coordinate']::text[] and not public.qualisphere_scar_assignee_eligible(p_tenant_id,coalesce(s.initiated_by,s.created_by),'scar.own')));
 return jsonb_build_object('enforced',true,'can_view',true,'legacy_ids',legacy_ids,'tasks',tasks);
end $$;
revoke all on function public.qualisphere_scar_workspace(uuid) from public,anon,authenticated,service_role;
grant execute on function public.qualisphere_scar_workspace(uuid) to authenticated;


-- Audit finding creation is also governed by the destination's stable initiation permission.
CREATE OR REPLACE FUNCTION public.qualisphere_audit_escalation_options(p_tenant_id uuid, p_audit_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 capa_allowed boolean:=false;
 scar_allowed boolean:=false;
 owners jsonb:='[]'::jsonb;
begin
 if auth.uid() is null or not exists(select 1 from public.audit_findings f where f.tenant_id=p_tenant_id and f.audit_id=p_audit_id and public.qualisphere_audit_can_respond(p_tenant_id,f.id)) then
   return jsonb_build_object('capa_allowed',false,'scar_allowed',false,'capa_owners',owners);
 end if;
 capa_allowed:=public.qualisphere_tenant_module_enabled(p_tenant_id,'capa') and
   (not public.qualisphere_capa_enforcement_enabled(p_tenant_id) or
    public.qualisphere_capa_permissions(p_tenant_id) @> array['capa.view','capa.create']::text[]);
 scar_allowed:=public.qualisphere_tenant_module_enabled(p_tenant_id,'scar') and
   (not exists(select 1 from public.scar_permission_activation x where x.tenant_id=p_tenant_id)
    or public.qualisphere_scar_permissions(p_tenant_id) @> array['scar.view','scar.create']::text[]);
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
end $function$;
commit;
