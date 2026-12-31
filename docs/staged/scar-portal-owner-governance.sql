-- SCAR owner governance: default end-to-end accountability with optional delegation.
-- Install only before pilot activation. Never enable a tenant or alter legacy SCARs.
begin;

do $guard$ begin
 if exists(select 1 from public.scar_permission_activation)
 or exists(select 1 from qualisphere_supplier_portal.scar_cases)
 or exists(select 1 from public.scars where portal_managed) then
  raise exception 'SCAR owner-governance change requires preactivation rollout.';
 end if;
end; $guard$;

-- QualiSphere starter presets and internal roles only. Existing customer role
-- permissions, custom roles, and all employee role assignments are untouched.
insert into public.starter_role_functional_permissions(role_code,permission_code) values
 ('scar_owner','scar.approve'),('scar_coordinator','scar.approve')
on conflict(role_code,permission_code) do nothing;
insert into public.internal_role_functional_permissions(role_code,permission_code) values
 ('scar_owner','scar.approve'),('scar_coordinator','scar.approve')
on conflict(role_code,permission_code) do nothing;
update public.security_roles set description='Initiate and manage assigned SCARs, issue to suppliers, review responses, verify effectiveness, and approve closure.' where code='scar_owner';
update public.security_roles set description='Oversee SCARs, assign and reassign ownership, and perform authorized SCAR owner activities.' where code='scar_coordinator';

-- Default owner tasks do not manufacture due dates. The existing authorized
-- assignment command can still set a deadline or delegate with a deadline and reason.
-- Immutable signed history records any assigned due date, or NULL if none was set.
alter table qualisphere_supplier_portal.effectiveness_verifications alter column assigned_due_date drop not null;
alter table qualisphere_supplier_portal.closure_decisions alter column assigned_due_date drop not null;

-- Automatic stage assignment runs within the same authorized transaction as the
-- stage/owner change. Explicit delegates are retained on ownership handoff.
create or replace function qualisphere_supplier_portal.default_finalization_owner()
returns trigger language plpgsql set search_path='' as $$
begin
 if new.stage='effectiveness_pending' then
  if old.stage is distinct from new.stage or old.effectiveness_cycle is distinct from new.effectiveness_cycle
   or (old.owner_email is distinct from new.owner_email and
    (old.effectiveness_owner_email is null or old.effectiveness_owner_email=old.owner_email)) then
   new.effectiveness_owner_email:=case when public.qualisphere_scar_assignee_eligible(new.tenant_id,new.owner_email,'scar.own')
    and public.qualisphere_scar_assignee_eligible(new.tenant_id,new.owner_email,'scar.verify')
    then new.owner_email else null end;
   -- Unsigned attachments from a former assignee may not be reused by the new owner.
   if old.effectiveness_cycle=new.effectiveness_cycle and new.effectiveness_owner_email is distinct from old.effectiveness_owner_email then
    update qualisphere_supplier_portal.verification_attachments set state='abandoned'
    where scar_id=new.scar_id and tenant_id=new.tenant_id and cycle=new.effectiveness_cycle
     and verification_id is null and uploader_email is distinct from new.effectiveness_owner_email and state in ('pending','ready');
   end if;
  end if;
 elsif new.stage='closure_review' then
  if old.stage is distinct from new.stage or old.closure_cycle is distinct from new.closure_cycle
   or (old.owner_email is distinct from new.owner_email and
    (old.closure_approver_email is null or old.closure_approver_email=old.owner_email)) then
   new.closure_approver_email:=case when public.qualisphere_scar_assignee_eligible(new.tenant_id,new.owner_email,'scar.own')
    and public.qualisphere_scar_assignee_eligible(new.tenant_id,new.owner_email,'scar.approve')
    then new.owner_email else null end;
  end if;
 end if;
 return new;
end $$;
revoke all on function qualisphere_supplier_portal.default_finalization_owner() from public,anon,authenticated,service_role;
create trigger scar_default_finalization_owner before update of stage,owner_email on qualisphere_supplier_portal.scar_cases
for each row execute function qualisphere_supplier_portal.default_finalization_owner();

-- Permission, active company/employee and assignment remain mandatory. The same
-- eligible individual may review, verify, and sign closure. Custom role
-- configurations without approval/verification still require an eligible delegate.
create or replace function qualisphere_supplier_portal.closure_approver_eligible(p_tenant_id uuid,p_scar_id uuid,p_email text)
returns boolean language sql stable set search_path='' as $$
 select exists(select 1 from qualisphere_supplier_portal.scar_cases c
 where c.scar_id=p_scar_id and c.tenant_id=p_tenant_id
 and public.qualisphere_scar_assignee_eligible(c.tenant_id,lower(trim(p_email)),'scar.approve'))
$$;
revoke all on function qualisphere_supplier_portal.closure_approver_eligible(uuid,uuid,text) from public,anon,authenticated,service_role;

create or replace function public.qualisphere_scar_assign_finalization(
 p_tenant_id uuid,p_scar_id uuid,p_assignment text,p_cycle integer,p_email text,p_due_date date,p_reason text,p_expected_email text)
returns void language plpgsql security definer set search_path='' as $$
declare c qualisphere_supplier_portal.scar_cases; actor text; target text:=lower(trim(p_email)); perms text[]; reason text:=nullif(trim(p_reason),''); previous text;
begin
 if auth.uid() is null or not exists(select 1 from public.scar_permission_activation a where a.tenant_id=p_tenant_id) then
  raise exception 'SCAR workflow unavailable.' using errcode='42501';
 end if;
 select lower(trim(u.email)) into actor from auth.users u where u.id=auth.uid();
 perms:=public.qualisphere_scar_permissions(p_tenant_id);
 if actor is null or not (perms @> array['scar.view','scar.own']::text[]) then raise exception 'SCAR management permission required.' using errcode='42501'; end if;
 if target is null or length(target)>254 or target !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$'
 or p_due_date is null or p_due_date<current_date or reason is null or length(reason)>1000 then
  raise exception 'A valid email, current or future due date, and assignment reason are required.' using errcode='22023';
 end if;
 select * into c from qualisphere_supplier_portal.scar_cases where scar_id=p_scar_id and tenant_id=p_tenant_id for update;
 if not found or (c.owner_email is distinct from actor and not (perms @> array['scar.coordinate']::text[])) then
  raise exception 'Assigned SCAR Owner or Coordinator required.' using errcode='42501';
 end if;
 if p_assignment='effectiveness' then
  previous:=c.effectiveness_owner_email;
  if c.stage<>'effectiveness_pending' or p_cycle is distinct from c.effectiveness_cycle or p_expected_email is distinct from previous then
   raise exception 'Verification assignment has changed; refresh the SCAR.' using errcode='55000';
  end if;
  if not public.qualisphere_scar_assignee_eligible(c.tenant_id,target,'scar.verify') then raise exception 'Assign an active employee with SCAR verification permission.' using errcode='42501'; end if;
  -- Old verifier's unfinished uploads become inaccessible; signed evidence is retained.
  if target is distinct from previous then
   update qualisphere_supplier_portal.verification_attachments set state='abandoned' where scar_id=c.scar_id and tenant_id=c.tenant_id and cycle=c.effectiveness_cycle
    and verification_id is null and uploader_email is distinct from target and state in ('pending','ready');
  end if;
  update qualisphere_supplier_portal.scar_cases set effectiveness_owner_email=target,effectiveness_due_date=p_due_date
   where scar_id=c.scar_id and tenant_id=c.tenant_id;
 elsif p_assignment='closure' then
  previous:=c.closure_approver_email;
  if c.stage<>'closure_review' or p_cycle is distinct from c.closure_cycle or p_expected_email is distinct from previous then
   raise exception 'Closure assignment has changed; refresh the SCAR.' using errcode='55000';
  end if;
  if not qualisphere_supplier_portal.closure_approver_eligible(c.tenant_id,c.scar_id,target) then
   raise exception 'Assign an active employee with SCAR closure approval permission.' using errcode='42501';
  end if;
  update qualisphere_supplier_portal.scar_cases set closure_approver_email=target,closure_due_date=p_due_date
   where scar_id=c.scar_id and tenant_id=c.tenant_id;
 else raise exception 'Invalid assignment.' using errcode='22023';
 end if;
 insert into qualisphere_supplier_portal.portal_events(scar_id,tenant_id,actor,event_type,details)
 values(c.scar_id,c.tenant_id,actor,p_assignment||'_assigned',jsonb_build_object('previous_assignee',previous,'assignee',target,'due_date',p_due_date,'cycle',p_cycle,'reason',reason));
end $$;
revoke all on function public.qualisphere_scar_assign_finalization(uuid,uuid,text,integer,text,date,text,text) from public,anon,authenticated,service_role;
grant execute on function public.qualisphere_scar_assign_finalization(uuid,uuid,text,integer,text,date,text,text) to authenticated;

create or replace function qualisphere_supplier_portal.lock_verification_case(p_tenant_id uuid,p_scar_id uuid,p_cycle integer)
returns qualisphere_supplier_portal.scar_cases language plpgsql set search_path='' as $$
declare c qualisphere_supplier_portal.scar_cases; actor text;
begin
 if auth.uid() is null or not exists(select 1 from public.scar_permission_activation a where a.tenant_id=p_tenant_id)
 or not (public.qualisphere_scar_permissions(p_tenant_id) @> array['scar.view','scar.verify']::text[]) then
  raise exception 'SCAR verification permission required.' using errcode='42501';
 end if;
 select lower(trim(u.email)) into actor from auth.users u where u.id=auth.uid();
 select * into c from qualisphere_supplier_portal.scar_cases where scar_id=p_scar_id and tenant_id=p_tenant_id for update;
 if not found or actor is null or c.effectiveness_owner_email is distinct from actor then
  raise exception 'Assigned Effectiveness Verifier required.' using errcode='42501';
 end if;
 if c.stage<>'effectiveness_pending' or p_cycle is distinct from c.effectiveness_cycle then
  raise exception 'Verification is not editable; refresh the SCAR.' using errcode='55000';
 end if;
 return c;
end $$;
revoke all on function qualisphere_supplier_portal.lock_verification_case(uuid,uuid,integer) from public,anon,authenticated,service_role;

create or replace function public.qualisphere_scar_decide_closure(
 p_tenant_id uuid,p_scar_id uuid,p_cycle integer,p_verification_id uuid,p_decision text,p_comments text,
 p_return_to text,p_supplier_feedback text,p_revised_due_date date,p_signature_email text,p_attested boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare c qualisphere_supplier_portal.scar_cases; v qualisphere_supplier_portal.effectiveness_verifications;
 s public.scars; actor text; comment_text text:=nullif(trim(p_comments),''); feedback text:=nullif(trim(p_supplier_feedback),'');
 next_stage text; did uuid; stamp timestamptz:=now();
begin
 if auth.uid() is null or not exists(select 1 from public.scar_permission_activation a where a.tenant_id=p_tenant_id)
 or not (public.qualisphere_scar_permissions(p_tenant_id) @> array['scar.view','scar.approve']::text[]) then
  raise exception 'SCAR approval permission required.' using errcode='42501';
 end if;
 select lower(trim(u.email)) into actor from auth.users u where u.id=auth.uid();
 if actor is null or lower(trim(p_signature_email)) is distinct from actor or p_attested is distinct from true then
  raise exception 'Confirm the signed-in employee email and signature meaning.' using errcode='42501';
 end if;
 if p_decision is null or p_decision not in ('approved','returned') or length(coalesce(comment_text,''))>6000 or length(coalesce(feedback,''))>6000
 or (p_decision='returned' and (comment_text is null or p_return_to is null or p_return_to not in ('implementation','effectiveness')))
 or (p_decision='returned' and p_return_to='implementation' and (feedback is null or p_revised_due_date is null or p_revised_due_date<current_date)) then
  raise exception 'Valid decision, return instructions and supplier deadline when applicable are required.' using errcode='22023';
 end if;
 -- Match the lock order used by issuance: public record before private case.
 select * into s from public.scars where id=p_scar_id and tenant_id=p_tenant_id for update;
 if not found then raise exception 'SCAR unavailable.' using errcode='42501'; end if;
 select * into c from qualisphere_supplier_portal.scar_cases where scar_id=p_scar_id and tenant_id=p_tenant_id for update;
 if not found or c.closure_approver_email is distinct from actor or not qualisphere_supplier_portal.closure_approver_eligible(c.tenant_id,c.scar_id,actor) then
  raise exception 'Only the assigned employee with SCAR closure approval permission may decide.' using errcode='42501';
 end if;
 if c.stage<>'closure_review' or p_cycle is distinct from c.closure_cycle then
  raise exception 'Closure review is no longer pending.' using errcode='55000';
 end if;
 select * into v from qualisphere_supplier_portal.effectiveness_verifications
 where id=p_verification_id and scar_id=c.scar_id and tenant_id=c.tenant_id and cycle=c.effectiveness_cycle and outcome='effective';
 if not found or not exists(select 1 from qualisphere_supplier_portal.supplier_submissions i
  join qualisphere_supplier_portal.submission_reviews r on r.submission_id=i.id and r.scar_id=i.scar_id and r.tenant_id=i.tenant_id and r.decision='accepted'
  where i.id=v.implementation_submission_id and i.scar_id=c.scar_id and i.tenant_id=c.tenant_id and i.phase='implementation' and i.cycle=c.implementation_cycle) then
  raise exception 'Current effective verification of accepted implementation required.' using errcode='55000';
 end if;
 insert into qualisphere_supplier_portal.closure_decisions(scar_id,tenant_id,cycle,verification_id,assigned_due_date,approver_email,decision,comments,return_to,
 supplier_feedback,revised_implementation_due_date,next_implementation_cycle,signed_by,signature_meaning,signed_at)
 values(c.scar_id,c.tenant_id,c.closure_cycle,v.id,c.closure_due_date,actor,p_decision,comment_text,
 case when p_decision='returned' then p_return_to end,
 case when p_decision='returned' and p_return_to='implementation' then feedback end,
 case when p_decision='returned' and p_return_to='implementation' then p_revised_due_date end,
 case when p_decision='returned' and p_return_to='implementation' then c.implementation_cycle+1 end,
 actor,case when p_decision='approved' then 'Approve SCAR closure' else 'Return SCAR for additional action' end,stamp) returning id into did;
 if p_decision='approved' then
  next_stage:='closed';
  update qualisphere_supplier_portal.scar_cases set stage=next_stage,closed_at=stamp,closed_by=actor where scar_id=c.scar_id and tenant_id=c.tenant_id;
  -- Mirror terminal closure to the existing SCAR register, without editing its
  -- original supplier response or prior signature history. Phase 6 guards legacy writes.
  insert into qualisphere_supplier_portal.closure_write_context(transaction_id,scar_id,tenant_id,actor_id) values(txid_current(),c.scar_id,c.tenant_id,auth.uid());
  update public.scars set status='closed',scar_status='closed',closed_by=actor,closed_at=stamp,updated_at=stamp
   where id=c.scar_id and tenant_id=c.tenant_id;
  if not found then raise exception 'SCAR register closure failed.' using errcode='55000'; end if;
  delete from qualisphere_supplier_portal.closure_write_context where transaction_id=txid_current() and scar_id=c.scar_id and actor_id=auth.uid();
 elsif p_return_to='implementation' then
  next_stage:='implementation_pending';
  update qualisphere_supplier_portal.scar_cases set stage=next_stage,implementation_cycle=implementation_cycle+1,implementation_due_date=p_revised_due_date,
   effectiveness_cycle=effectiveness_cycle+1,closure_cycle=closure_cycle+1,
   effectiveness_owner_email=null,effectiveness_due_date=null,closure_approver_email=null,closure_due_date=null
   where scar_id=c.scar_id and tenant_id=c.tenant_id;
 else
  next_stage:='effectiveness_pending';
  update qualisphere_supplier_portal.scar_cases set stage=next_stage,effectiveness_cycle=effectiveness_cycle+1,closure_cycle=closure_cycle+1,
   effectiveness_owner_email=null,effectiveness_due_date=null,closure_approver_email=null,closure_due_date=null
   where scar_id=c.scar_id and tenant_id=c.tenant_id;
 end if;
 insert into qualisphere_supplier_portal.portal_events(scar_id,tenant_id,actor,event_type,details)
 values(c.scar_id,c.tenant_id,actor,'closure_'||p_decision,jsonb_build_object('decision_id',did,'cycle',c.closure_cycle,'verification_id',v.id,'return_to',case when p_decision='returned' then p_return_to end));
 return jsonb_build_object('stage',next_stage,'decision_id',did);
end $$;
revoke all on function public.qualisphere_scar_decide_closure(uuid,uuid,integer,uuid,text,text,text,text,date,text,boolean) from public,anon,authenticated,service_role;
grant execute on function public.qualisphere_scar_decide_closure(uuid,uuid,integer,uuid,text,text,text,text,date,text,boolean) to authenticated;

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
  (c.effectiveness_owner_email is not null and
   public.qualisphere_scar_assignee_eligible(c.tenant_id,c.effectiveness_owner_email,'scar.verify')) as verifier_eligible,
  (c.closure_approver_email is not null and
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

create or replace function qualisphere_supplier_portal.route_portal_event()
returns trigger language plpgsql security definer set search_path='' as $$
declare c qualisphere_supplier_portal.scar_cases; g qualisphere_supplier_portal.recipient_grants;
 company text; number text; email_kind text; cycle integer; due date; notice text; recipient text; target_permission text; target_email text;
begin
 select * into c from qualisphere_supplier_portal.scar_cases where scar_id=new.scar_id and tenant_id=new.tenant_id;
 if not found or not exists(select 1 from public.scar_permission_activation a where a.tenant_id=c.tenant_id) then return new; end if;
 select t.company_name,s.scar_number into company,number from public.tenants t join public.scars s on s.tenant_id=t.id
  where t.id=c.tenant_id and s.id=c.scar_id and t.status='active';
 if not found then return new; end if;
 email_kind:=case new.event_type
  when 'plan_returned' then 'plan_returned' when 'plan_accepted' then 'plan_accepted'
  when 'implementation_returned' then 'implementation_returned' when 'implementation_accepted' then 'implementation_accepted'
  when 'effectiveness_ineffective' then 'effectiveness_ineffective'
  when 'closure_approved' then 'closed'
  when 'closure_returned' then case when new.details->>'return_to'='implementation' then 'closure_rework' end end;
 if email_kind is not null then
  select * into g from qualisphere_supplier_portal.recipient_grants where scar_id=c.scar_id and tenant_id=c.tenant_id and revoked_at is null;
  cycle:=case c.stage when 'plan_pending' then c.plan_cycle when 'implementation_pending' then c.implementation_cycle
   when 'effectiveness_pending' then c.effectiveness_cycle when 'closed' then c.closure_cycle end;
  due:=case c.stage when 'plan_pending' then c.plan_due_date when 'implementation_pending' then c.implementation_due_date end;
  if g.id is not null and cycle is not null then
   insert into qualisphere_supplier_portal.supplier_notifications(tenant_id,scar_id,grant_id,dedupe_key,kind,expected_stage,expected_cycle,due_date,company_name,scar_number)
   values(c.tenant_id,c.scar_id,g.id,'event:'||new.id::text,email_kind,c.stage,cycle,due,coalesce(company,'QualiSphere customer'),number)
   on conflict(grant_id,dedupe_key) do nothing;
  end if;
 end if;
 -- Internal notifications use only current authorized employees, not supplier grants.
 notice:=case new.event_type
  when 'owner_assigned' then 'SCAR ownership assigned'
  when 'plan_submitted' then 'Supplier action plan submitted for review'
  when 'implementation_submitted' then 'Supplier implementation submitted for review'
  when 'implementation_accepted' then case when c.effectiveness_owner_email is not null then 'Complete effectiveness verification' else 'Assign effectiveness verifier' end
  when 'effectiveness_assigned' then 'Effectiveness verification assigned'
  when 'effectiveness_effective' then case when c.closure_approver_email is not null then 'Approve SCAR closure' else 'Assign closure approver' end
  when 'closure_assigned' then 'SCAR closure approval assigned'
  when 'closure_returned' then case when new.details->>'return_to'='effectiveness' then case when c.effectiveness_owner_email is not null then 'Repeat effectiveness verification' else 'Assign repeat effectiveness verification' end else 'SCAR returned for supplier implementation' end
  when 'closure_approved' then 'SCAR closure approved' end;
 if notice is null then return new; end if;
 target_permission:=case when new.event_type in ('plan_submitted','implementation_submitted') then 'scar.review'
  when new.event_type='effectiveness_assigned' then 'scar.verify' when new.event_type='closure_assigned' then 'scar.approve' else 'scar.own' end;
 target_email:=case new.event_type when 'effectiveness_assigned' then c.effectiveness_owner_email
  when 'closure_assigned' then c.closure_approver_email else c.owner_email end;
 for recipient in select distinct lower(trim(m.user_email)) from public.tenant_memberships m
  where m.tenant_id=c.tenant_id and m.membership_status='active'
   and public.qualisphere_scar_assignee_eligible(c.tenant_id,m.user_email,target_permission)
   and (target_permission not in ('scar.own','scar.review') or public.qualisphere_scar_assignee_eligible(c.tenant_id,m.user_email,'scar.own'))
   and (lower(trim(m.user_email))=target_email
    or (target_permission in ('scar.own','scar.review') and
      not (public.qualisphere_scar_assignee_eligible(c.tenant_id,target_email,target_permission) and public.qualisphere_scar_assignee_eligible(c.tenant_id,target_email,'scar.own'))
      and public.qualisphere_scar_assignee_eligible(c.tenant_id,m.user_email,'scar.coordinate')))
 loop
  insert into public.notifications(user_email,title,message,notification_type,severity,related_record_id,related_module,related_url,
   is_read,read_status,created_by,deduplication_key,delivery_status,workspace_visible)
  values(recipient,notice,number||' — '||notice,'assignment','info',c.scar_id,'scar','/supplier-quality/scars/'||c.scar_id::text,
   false,false,'scar_portal','scar-portal:'||new.id::text||':'||recipient,'in_app',false)
  on conflict(deduplication_key) where related_module='scar' and deduplication_key like 'scar-portal:%' do nothing;
 end loop;
 return new;
end $$;
revoke all on function qualisphere_supplier_portal.route_portal_event() from public,anon,authenticated,service_role;

commit;
