-- Enhanced SCAR phase 5A. Stage integrations and dormant activation controls.
-- No tenant activation, conversion, email dispatch, or case creation occurs here.
begin;

-- Separate privileged activation for new V2 initiations (not owner assignment).
-- Keep this and the immutable creation marker outside the exposed schema.
create table qualisphere_supplier_portal.scar_v2_activation(
 tenant_id uuid primary key references public.scar_permission_activation(tenant_id),
 activated_at timestamptz not null default now()
);
create table qualisphere_supplier_portal.scar_v2_initiated(
 scar_id uuid primary key,
 tenant_id uuid not null,
 created_at timestamptz not null default now(),
 foreign key(scar_id,tenant_id) references public.scars(id,tenant_id)
);
alter table qualisphere_supplier_portal.scar_v2_activation enable row level security;
alter table qualisphere_supplier_portal.scar_v2_initiated enable row level security;
revoke all on table qualisphere_supplier_portal.scar_v2_activation,qualisphere_supplier_portal.scar_v2_initiated from public,anon,authenticated,service_role;
create function qualisphere_supplier_portal.mark_v2_scar_initiation()
returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.portal_managed and exists(select 1 from qualisphere_supplier_portal.scar_v2_activation a where a.tenant_id=new.tenant_id)
 and exists(select 1 from public.tenants t where t.id=new.tenant_id and t.status='active')
 and public.qualisphere_tenant_module_enabled(new.tenant_id,'scar') then
  insert into qualisphere_supplier_portal.scar_v2_initiated(scar_id,tenant_id) values(new.id,new.tenant_id);
 end if;
 return new;
end $$;
revoke all on function qualisphere_supplier_portal.mark_v2_scar_initiation() from public,anon,authenticated,service_role;
create trigger scar_mark_v2_initiation after insert on public.scars for each row execute function qualisphere_supplier_portal.mark_v2_scar_initiation();

-- Single stage resolver. The deadline always belongs to the current action;
-- reviews/proposals without explicit Due By are undated, not overdue.
-- Supplier-facing projections must not expose an internal deadline.
create function qualisphere_supplier_portal.scar_stage_context(c qualisphere_supplier_portal.scar_cases)
returns table(cycle integer,deadline date,responsible text) language sql stable set search_path='' as $$
 select v.cycle,v.deadline,v.responsible
 from (values
 ('draft',1,null::date,'internal'),
 ('plan_pending',(c).plan_cycle,(c).plan_due_date,'supplier'),
 ('plan_review',(c).plan_cycle,null::date,'internal'),
 ('implementation_pending',(c).implementation_cycle,(c).implementation_due_date,'supplier'),
 ('implementation_review',(c).implementation_cycle,null::date,'internal'),
 ('effectiveness_pending',(c).effectiveness_cycle,(c).effectiveness_due_date,'internal'),
 ('closure_review',(c).closure_cycle,(c).closure_due_date,'internal'),
 ('v2_initial_pending',(c).initial_response_cycle,(c).initial_response_due_date,'supplier'),
 ('v2_initial_review',(c).initial_response_cycle,null::date,'internal'),
 ('v2_investigation_pending',(c).investigation_cycle,(c).investigation_due_date,'supplier'),
 ('v2_investigation_review',(c).investigation_cycle,null::date,'internal'),
 ('v2_effectiveness_proposal_pending',(c).effectiveness_proposal_cycle,null::date,'supplier'),
 ('v2_effectiveness_proposal_review',(c).effectiveness_proposal_cycle,null::date,'internal'),
 ('v2_effectiveness_agreement_pending',(c).effectiveness_agreement_version,null::date,'supplier'),
 ('v2_effectiveness_agreement_review',(c).effectiveness_agreement_version,null::date,'internal'),
 ('v2_implementation_pending',(c).implementation_cycle,(c).implementation_due_date,'supplier'),
 ('v2_implementation_review',(c).implementation_cycle,null::date,'internal'),
 ('v2_supplier_effectiveness_pending',(c).supplier_effectiveness_cycle,(c).effectiveness_due_date,'supplier'),
 ('v2_customer_effectiveness_pending',(c).effectiveness_cycle,(c).customer_verification_due_date,'internal'),
 ('v2_closure_review',(c).closure_cycle,(c).closure_due_date,'internal'),
 ('closed',(c).closure_cycle,null::date,'none')
 ) v(stage,cycle,deadline,responsible) where v.stage=(c).stage
$$;
revoke all on function qualisphere_supplier_portal.scar_stage_context(qualisphere_supplier_portal.scar_cases) from public,anon,authenticated,service_role;

alter table qualisphere_supplier_portal.supplier_notifications
 drop constraint supplier_notifications_expected_stage_check,
 add constraint supplier_notifications_expected_stage_check check(expected_stage in
 ('plan_pending','implementation_pending','effectiveness_pending','closed',
 'v2_initial_pending','v2_investigation_pending','v2_effectiveness_proposal_pending','v2_effectiveness_agreement_pending',
 'v2_implementation_pending','v2_supplier_effectiveness_pending')),
 drop constraint supplier_notifications_kind_check,
 add constraint supplier_notifications_kind_check check(kind in
 ('plan_returned','plan_accepted','implementation_returned','implementation_accepted','effectiveness_ineffective','closure_rework','closed','deadline_reminder',
 'v2_initial_returned','v2_initial_accepted','v2_investigation_returned','v2_investigation_accepted','v2_effectiveness_agreement_proposed',
 'v2_effectiveness_agreement_accepted','v2_implementation_returned','v2_implementation_accepted','v2_effectiveness_ineffective','v2_closure_rework'));

-- V2 supplier mail is deliberately generic, grant-scoped and queued atomically
-- with the signed decision. Current stage/cycle/deadline rechecked at send time.
-- Internal in-app notifications target the actual assigned eligible employee;
-- if unavailable, the authorized owner/coordination fallback gets assignment work.
create function qualisphere_supplier_portal.route_v2_scar_event(e qualisphere_supplier_portal.portal_events)
returns void language plpgsql set search_path='' as $$
declare c qualisphere_supplier_portal.scar_cases; g qualisphere_supplier_portal.recipient_grants;
 ctx record; company text; number text; email_kind text; notice text; recipient text; target_permission text; target_email text;
begin
 select * into c from qualisphere_supplier_portal.scar_cases where scar_id=e.scar_id and tenant_id=e.tenant_id and workflow_version=2;
 if not found or not exists(select 1 from public.scar_permission_activation a where a.tenant_id=c.tenant_id)
 or not public.qualisphere_tenant_module_enabled(c.tenant_id,'scar') then return; end if;
 select t.company_name,s.scar_number into company,number from public.tenants t join public.scars s on s.tenant_id=t.id
  where t.id=c.tenant_id and s.id=c.scar_id and t.status='active';
 if not found then return; end if;
 select * into ctx from qualisphere_supplier_portal.scar_stage_context(c);
 email_kind:=case e.event_type
  when 'v2_initial_response_returned' then 'v2_initial_returned'
  when 'v2_initial_response_accepted' then 'v2_initial_accepted'
  when 'v2_investigation_returned' then 'v2_investigation_returned'
  when 'v2_investigation_accepted' then 'v2_investigation_accepted'
  when 'v2_effectiveness_agreement_proposed' then 'v2_effectiveness_agreement_proposed'
  when 'v2_effectiveness_agreement_accepted' then 'v2_effectiveness_agreement_accepted'
  when 'v2_implementation_returned' then 'v2_implementation_returned'
  when 'v2_implementation_accepted' then 'v2_implementation_accepted'
  when 'v2_effectiveness_ineffective' then 'v2_effectiveness_ineffective'
  when 'v2_closure_approved' then 'closed'
  when 'v2_closure_returned' then case when ctx.responsible='supplier' then 'v2_closure_rework' end end;
 if email_kind is not null and (ctx.responsible='supplier' or (email_kind='closed' and c.stage='closed')) then
  select * into g from qualisphere_supplier_portal.recipient_grants where scar_id=c.scar_id and tenant_id=c.tenant_id and revoked_at is null;
  if g.id is not null and ctx.cycle is not null then
   insert into qualisphere_supplier_portal.supplier_notifications(tenant_id,scar_id,grant_id,dedupe_key,kind,expected_stage,expected_cycle,due_date,company_name,scar_number)
   values(c.tenant_id,c.scar_id,g.id,'event:'||e.id::text,email_kind,c.stage,ctx.cycle,ctx.deadline,coalesce(company,'QualiSphere customer'),number)
   on conflict(grant_id,dedupe_key) do nothing;
  end if;
 end if;
 notice:=case e.event_type
  when 'owner_assigned' then 'SCAR ownership assigned'
  when 'v2_initial_response_submitted' then 'Supplier initial response submitted for review'
  when 'v2_investigation_submitted' then 'Supplier investigation and corrective action proposal submitted for review'
  when 'v2_effectiveness_proposal_submitted' then 'Supplier effectiveness proposal submitted for review'
  when 'v2_effectiveness_agreement_returned' then 'Supplier returned effectiveness protocol for revision'
  when 'v2_implementation_submitted' then 'Supplier implementation submitted for review'
  when 'v2_supplier_effectiveness_submitted' then 'Review supplier results and complete customer effectiveness verification'
  when 'v2_effectiveness_assigned' then 'Customer effectiveness verification assigned'
  when 'v2_effectiveness_effective' then 'Approve SCAR closure'
  when 'v2_closure_assigned' then 'SCAR closure approval assigned'
  when 'v2_closure_returned' then case when c.stage='v2_customer_effectiveness_pending' then 'Repeat customer effectiveness verification' else 'SCAR returned for supplier rework' end
  when 'v2_closure_approved' then 'SCAR closure approved' end;
 if notice is null then return; end if;
 target_email:=c.owner_email;target_permission:='scar.own';
 if e.event_type in ('v2_initial_response_submitted','v2_investigation_submitted','v2_effectiveness_proposal_submitted','v2_effectiveness_agreement_returned','v2_implementation_submitted') then
  target_permission:='scar.review';
 elsif e.event_type in ('v2_supplier_effectiveness_submitted','v2_effectiveness_assigned') or (e.event_type='v2_closure_returned' and c.stage='v2_customer_effectiveness_pending') then
  if public.qualisphere_scar_assignee_eligible(c.tenant_id,c.effectiveness_owner_email,'scar.verify') then
   target_email:=c.effectiveness_owner_email;target_permission:='scar.verify';
  else notice:='Assign customer effectiveness verifier'; end if;
 elsif e.event_type in ('v2_effectiveness_effective','v2_closure_assigned') then
  if qualisphere_supplier_portal.closure_approver_eligible(c.tenant_id,c.scar_id,c.closure_approver_email) then
   target_email:=c.closure_approver_email;target_permission:='scar.approve';
  else notice:='Assign SCAR closure approver'; end if;
 end if;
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
   false,false,'scar_portal','scar-portal:'||e.id::text||':'||recipient,'in_app',false)
  on conflict(deduplication_key) where related_module='scar' and deduplication_key like 'scar-portal:%' do nothing;
 end loop;
end $$;
revoke all on function qualisphere_supplier_portal.route_v2_scar_event(qualisphere_supplier_portal.portal_events) from public,anon,authenticated,service_role;

-- Existing current-stage gate expanded without altering V1 notification semantics.
create or replace function qualisphere_supplier_portal.notification_current(n qualisphere_supplier_portal.supplier_notifications)
returns boolean language sql stable set search_path='' as $$
 select exists(select 1 from qualisphere_supplier_portal.scar_cases c
  join qualisphere_supplier_portal.recipient_grants g on g.id=(n).grant_id and g.scar_id=c.scar_id and g.tenant_id=c.tenant_id and g.revoked_at is null
  join public.tenants t on t.id=c.tenant_id and t.status='active'
  cross join lateral qualisphere_supplier_portal.scar_stage_context(c) ctx
  where c.scar_id=(n).scar_id and c.tenant_id=(n).tenant_id and c.stage=(n).expected_stage
  and (n).expected_cycle=ctx.cycle
  and (case when c.workflow_version=2 then
    ((ctx.responsible='supplier' and (n).kind<>'closed' and (n).due_date is not distinct from ctx.deadline
      and ((n).kind<>'deadline_reminder' or ctx.deadline is not null))
    or (c.stage='closed' and (n).kind='closed' and (n).due_date is null))
   else ((n).kind<>'deadline_reminder' or (ctx.responsible='supplier' and (n).due_date=ctx.deadline)) end)
  and exists(select 1 from public.scar_permission_activation a where a.tenant_id=c.tenant_id)
  and exists(select 1 from public.tenant_module_access m where m.tenant_id=c.tenant_id and m.module_code='scar' and m.is_enabled))
$$;

-- Existing reminder cadence is unchanged, but only the current dated supplier
-- action is eligible, never an internal review or undated proposal/agreement.
create or replace function public.qualisphere_scar_enqueue_due_reminders()
returns integer language plpgsql security definer set search_path='' as $$
declare total integer;
begin
 with due as (
  select c.tenant_id,c.scar_id,c.stage,g.id grant_id,t.company_name,s.scar_number,ctx.deadline,ctx.cycle
  from qualisphere_supplier_portal.scar_cases c
  cross join lateral qualisphere_supplier_portal.scar_stage_context(c) ctx
  join qualisphere_supplier_portal.recipient_grants g on g.scar_id=c.scar_id and g.tenant_id=c.tenant_id and g.revoked_at is null
  join public.tenants t on t.id=c.tenant_id and t.status='active'
  join public.scars s on s.id=c.scar_id and s.tenant_id=c.tenant_id
  where ctx.responsible='supplier' and ctx.deadline is not null
   and exists(select 1 from public.scar_permission_activation a where a.tenant_id=c.tenant_id)
   and exists(select 1 from public.tenant_module_access m where m.tenant_id=c.tenant_id and m.module_code='scar' and m.is_enabled)
 )
 insert into qualisphere_supplier_portal.supplier_notifications(tenant_id,scar_id,grant_id,dedupe_key,kind,expected_stage,expected_cycle,due_date,company_name,scar_number)
 select d.tenant_id,d.scar_id,d.grant_id,'due:'||d.stage||':'||d.cycle::text||':'||d.deadline::text||':'||(d.deadline-current_date)::text,
  'deadline_reminder',d.stage,d.cycle,d.deadline,coalesce(d.company_name,'QualiSphere customer'),d.scar_number
 from due d where (d.deadline-current_date) in (7,3,1,0,-1,-3,-7) on conflict(grant_id,dedupe_key) do nothing;
 get diagnostics total=row_count;return total;
end $$;

CREATE OR REPLACE FUNCTION qualisphere_supplier_portal.route_portal_event()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c qualisphere_supplier_portal.scar_cases; g qualisphere_supplier_portal.recipient_grants;
 company text; number text; email_kind text; cycle integer; due date; notice text; recipient text; target_permission text; target_email text;
begin
 select * into c from qualisphere_supplier_portal.scar_cases where scar_id=new.scar_id and tenant_id=new.tenant_id;
 if not found or not exists(select 1 from public.scar_permission_activation a where a.tenant_id=c.tenant_id) then return new; end if;
 if c.workflow_version=2 then perform qualisphere_supplier_portal.route_v2_scar_event(new);return new; end if;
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
end $function$;

CREATE OR REPLACE FUNCTION public.qualisphere_scar_assign_owner(p_tenant_id uuid, p_scar_id uuid, p_owner_email text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
 insert into qualisphere_supplier_portal.scar_cases(scar_id,tenant_id,owner_email,workflow_version)
 values(s.id,s.tenant_id,target,case when exists(select 1 from qualisphere_supplier_portal.scar_v2_initiated v where v.scar_id=s.id and v.tenant_id=s.tenant_id) then 2 else 1 end)
 on conflict(scar_id) do update set owner_email=excluded.owner_email where scar_cases.tenant_id=excluded.tenant_id;
 insert into qualisphere_supplier_portal.portal_events(scar_id,tenant_id,actor,event_type,details)
 values(s.id,s.tenant_id,actor,'owner_assigned',jsonb_build_object('previous_owner',c.owner_email,'owner',target));
end $function$;

CREATE OR REPLACE FUNCTION public.qualisphere_scar_portal_internal_state(p_tenant_id uuid, p_scar_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare result jsonb;
begin
 if auth.uid() is null or not (public.qualisphere_scar_permissions(p_tenant_id) @> array['scar.view']::text[]) then
  raise exception 'SCAR view permission required.' using errcode='42501';
 end if;
 select jsonb_build_object('owner_email',c.owner_email,'stage',c.stage,'workflow_version',coalesce(c.workflow_version,case when v.scar_id is not null then 2 else 1 end),'current_deadline',ctx.deadline,'current_responsible',coalesce(ctx.responsible,'internal'),'current_overdue',coalesce(ctx.deadline<current_date,false),'initial_response_due_date',c.initial_response_due_date,'investigation_due_date',c.investigation_due_date,'plan_due_date',c.plan_due_date,
  'issued_at',c.issued_at,'issued_by',c.issued_by,'recipient_email',g.recipient_email,'recipient_name',g.recipient_name,
  'delivery_status',(select ch.delivery_status from qualisphere_supplier_portal.access_challenges ch where ch.grant_id=g.id order by ch.created_at desc,ch.id desc limit 1))
 into result from public.scars s left join qualisphere_supplier_portal.scar_cases c on c.scar_id=s.id and c.tenant_id=s.tenant_id
 left join qualisphere_supplier_portal.scar_v2_initiated v on v.scar_id=s.id and v.tenant_id=s.tenant_id
 left join lateral qualisphere_supplier_portal.scar_stage_context(c) ctx on true
 left join qualisphere_supplier_portal.recipient_grants g on g.scar_id=s.id and g.tenant_id=s.tenant_id and g.revoked_at is null
 where s.id=p_scar_id and s.tenant_id=p_tenant_id;
 return result;
end $function$;

CREATE OR REPLACE FUNCTION public.qualisphere_supplier_session_view(p_session_digest text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select jsonb_build_object('scar_number',s.scar_number,'company_name',t.company_name,'supplier_name',s.supplier_name,
 'title',s.title,'description',coalesce(nullif(trim(s.description),''),nullif(trim(s.issue_summary),''),nullif(trim(s.issue_description),'')),
 'severity',s.severity,'stage',c.stage,'workflow_version',c.workflow_version,'initial_response_due_date',c.initial_response_due_date,'investigation_due_date',c.investigation_due_date,'plan_due_date',c.plan_due_date,
 'implementation_due_date',c.implementation_due_date,'effectiveness_due_date',case when c.workflow_version=2 then c.effectiveness_due_date end,'current_supplier_deadline',case when ctx.responsible='supplier' then ctx.deadline end,'supplier_action_pending',ctx.responsible='supplier','supplier_overdue',coalesce(ctx.responsible='supplier' and ctx.deadline<current_date,false),'closed_at',c.closed_at,'recipient_email',g.recipient_email,'recovery_reference',g.recovery_reference)
 from qualisphere_supplier_portal.sessions se
 join qualisphere_supplier_portal.recipient_grants g on g.id=se.grant_id and g.revoked_at is null
 join qualisphere_supplier_portal.scar_cases c on c.scar_id=g.scar_id and c.tenant_id=g.tenant_id
 join public.scars s on s.id=c.scar_id and s.tenant_id=c.tenant_id
 join public.tenants t on t.id=c.tenant_id and t.status='active'
 cross join lateral qualisphere_supplier_portal.scar_stage_context(c) ctx
 where se.token_digest=p_session_digest and se.revoked_at is null and se.expires_at>now()
 and exists(select 1 from public.scar_permission_activation a where a.tenant_id=c.tenant_id)
 and exists(select 1 from public.tenant_module_access m where m.tenant_id=c.tenant_id and m.module_code='scar' and m.is_enabled)
$function$;

CREATE OR REPLACE FUNCTION public.qualisphere_scar_workspace(p_tenant_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
 select c.*,ctx.cycle stage_cycle,ctx.deadline stage_deadline,s.scar_number,s.title,s.severity,
  public.qualisphere_scar_assignee_eligible(c.tenant_id,c.owner_email,'scar.own') as owner_eligible,
  public.qualisphere_scar_assignee_eligible(c.tenant_id,c.owner_email,'scar.issue') as owner_can_issue,
  public.qualisphere_scar_assignee_eligible(c.tenant_id,c.owner_email,'scar.review') as owner_can_review,
  (c.effectiveness_owner_email is not null and
   public.qualisphere_scar_assignee_eligible(c.tenant_id,c.effectiveness_owner_email,'scar.verify')) as verifier_eligible,
  (c.closure_approver_email is not null and
   qualisphere_supplier_portal.closure_approver_eligible(c.tenant_id,c.scar_id,c.closure_approver_email)) as approver_eligible
 from qualisphere_supplier_portal.scar_cases c join public.scars s on s.id=c.scar_id and s.tenant_id=c.tenant_id
 cross join lateral qualisphere_supplier_portal.scar_stage_context(c) ctx
 where c.tenant_id=p_tenant_id and ctx.responsible='internal'
 ), routed as (
 select c.*,
  case
   when c.stage='draft' then 'scar_portal_issue'
   when c.stage='plan_review' then 'scar_portal_plan_review'
   when c.stage='implementation_review' then 'scar_portal_implementation_review'
   when c.stage='v2_initial_review' then 'scar_v2_initial_review'
   when c.stage='v2_investigation_review' then 'scar_v2_investigation_review'
   when c.stage='v2_effectiveness_proposal_review' then 'scar_v2_effectiveness_proposal_review'
   when c.stage='v2_effectiveness_agreement_review' then 'scar_v2_effectiveness_agreement_review'
   when c.stage='v2_implementation_review' then 'scar_v2_implementation_review'
   when c.stage in ('effectiveness_pending','v2_customer_effectiveness_pending') and c.verifier_eligible then 'scar_portal_effectiveness'
   when c.stage in ('effectiveness_pending','v2_customer_effectiveness_pending') then 'scar_portal_assign_verifier'
   when c.stage in ('closure_review','v2_closure_review') and c.approver_eligible then 'scar_portal_closure_approval'
   when c.stage in ('closure_review','v2_closure_review') then 'scar_portal_assign_approver'
  end as task_type,
  case when c.stage='draft' then 'Issue SCAR to Supplier'
   when c.stage='plan_review' then 'Review Supplier Action Plan'
   when c.stage='implementation_review' then 'Review Supplier Implementation'
   when c.stage='v2_initial_review' then 'Review Supplier Initial Response'
   when c.stage='v2_investigation_review' then 'Review Investigation and Corrective Action Proposal'
   when c.stage='v2_effectiveness_proposal_review' then 'Review Supplier Effectiveness Proposal'
   when c.stage='v2_effectiveness_agreement_review' then 'Revise Effectiveness Agreement'
   when c.stage='v2_implementation_review' then 'Review Supplier Implementation'
   when c.stage in ('effectiveness_pending','v2_customer_effectiveness_pending') and c.verifier_eligible then 'Complete Effectiveness Verification'
   when c.stage in ('effectiveness_pending','v2_customer_effectiveness_pending') then 'Assign Effectiveness Verifier'
   when c.stage in ('closure_review','v2_closure_review') and c.approver_eligible then 'Approve SCAR Closure'
   when c.stage in ('closure_review','v2_closure_review') then 'Assign Closure Approver' end as task_title,
  c.stage_cycle as task_cycle,
  case
   when c.stage in ('effectiveness_pending','v2_customer_effectiveness_pending') and c.verifier_eligible then c.stage_deadline
   when c.stage in ('closure_review','v2_closure_review') and c.approver_eligible then c.stage_deadline
  end as task_due_date,
  case
   when c.stage='draft' then perms @> array['scar.own','scar.issue']::text[] and
    ((c.owner_email=actor and c.owner_eligible and c.owner_can_issue) or
     (perms @> array['scar.coordinate']::text[] and not (c.owner_eligible and c.owner_can_issue)))
   when c.stage in ('plan_review','implementation_review','v2_initial_review','v2_investigation_review','v2_effectiveness_proposal_review','v2_effectiveness_agreement_review','v2_implementation_review') then perms @> array['scar.own','scar.review']::text[] and
    ((c.owner_email=actor and c.owner_eligible and c.owner_can_review) or
     (perms @> array['scar.coordinate']::text[] and not (c.owner_eligible and c.owner_can_review)))
   when c.stage in ('effectiveness_pending','v2_customer_effectiveness_pending') and c.verifier_eligible then c.effectiveness_owner_email=actor and perms @> array['scar.verify']::text[]
   when c.stage in ('closure_review','v2_closure_review') and c.approver_eligible then c.closure_approver_email=actor and perms @> array['scar.approve']::text[]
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
end $function$;

create or replace function public.qualisphere_scar_register_state(p_tenant_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 if auth.uid() is null or not exists(select 1 from public.scar_permission_activation a where a.tenant_id=p_tenant_id)
 or not coalesce(public.qualisphere_scar_permissions(p_tenant_id) @> array['scar.view']::text[],false) then return '[]'::jsonb;end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',s.id,'stage',coalesce(c.stage,'draft'),
 'workflow_version',coalesce(c.workflow_version,case when v.scar_id is not null then 2 else 1 end),
 'responsible',coalesce(ctx.responsible,'internal'),'deadline',ctx.deadline,'overdue',coalesce(ctx.deadline<current_date,false))),'[]'::jsonb) into result
 from public.scars s left join qualisphere_supplier_portal.scar_cases c on c.scar_id=s.id and c.tenant_id=s.tenant_id
 left join qualisphere_supplier_portal.scar_v2_initiated v on v.scar_id=s.id and v.tenant_id=s.tenant_id
 left join lateral qualisphere_supplier_portal.scar_stage_context(c) ctx on true
 where s.tenant_id=p_tenant_id and s.portal_managed;
 return result;
end $$;

-- Authoritative exposure signals shared by the dashboard and existing risk
-- recalculation formula. V1 portal cases use their actual stage; legacy rows
-- retain the previous open/overdue/ineffective criteria.
create function qualisphere_supplier_portal.scar_supplier_counts(p_tenant_id uuid,p_supplier_id uuid default null)
returns table(id uuid,open_scars bigint,overdue_scars bigint,not_effective_scars bigint)
language sql stable set search_path='' as $$
  select sp.id,
   count(s.id) filter(where coalesce(c.stage,s.status,s.scar_status,'open')<>'closed') as open_scars,
   count(s.id) filter(where (s.portal_managed and ctx.responsible='supplier' and ctx.deadline<current_date)
    or (not s.portal_managed and coalesce(s.status,s.scar_status,'open')<>'closed' and s.supplier_response_due_date<current_date and s.supplier_response_received_at is null)) as overdue_scars,
   count(s.id) filter(where (s.portal_managed and latest.outcome='ineffective') or (not s.portal_managed and s.effectiveness_result='not_effective')) as not_effective_scars
  from public.suppliers sp left join public.scars s on s.tenant_id=sp.tenant_id and (s.supplier_id=sp.id or s.linked_supplier_id=sp.id)
  left join qualisphere_supplier_portal.scar_cases c on c.tenant_id=s.tenant_id and c.scar_id=s.id
  left join lateral qualisphere_supplier_portal.scar_stage_context(c) ctx on true
  left join lateral (select v.outcome from qualisphere_supplier_portal.effectiveness_verifications v where v.scar_id=s.id and v.tenant_id=s.tenant_id order by v.cycle desc limit 1) latest on true
  where sp.tenant_id=p_tenant_id and (p_supplier_id is null or sp.id=p_supplier_id) group by sp.id
$$;
revoke all on function qualisphere_supplier_portal.scar_supplier_counts(uuid,uuid) from public,anon,authenticated,service_role;

-- Timeliness of every signed cycle is measured against its own immutable due
-- snapshot, not the latest case deadline. Undated proposal/agreement steps have
-- no fictional SLA. Closure duration is elapsed time since issuance, not a target.
create function public.qualisphere_scar_v2_metrics(p_tenant_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 if auth.uid() is null or not exists(select 1 from public.scar_permission_activation a where a.tenant_id=p_tenant_id)
 or not coalesce(public.qualisphere_scar_permissions(p_tenant_id) @> array['scar.view']::text[],false) then return null;end if;
 with cases as (
  select c.*,ctx.deadline,ctx.responsible from qualisphere_supplier_portal.scar_cases c
  cross join lateral qualisphere_supplier_portal.scar_stage_context(c) ctx
  where c.tenant_id=p_tenant_id and c.workflow_version=2
 ), phases as (
  select * from (values ('initial_response','v2_initial_pending'),('investigation','v2_investigation_pending'),
  ('v2_implementation','v2_implementation_pending'),('supplier_effectiveness','v2_supplier_effectiveness_pending')) p(phase,stage)
 ), signed_cycles as (
  select s.phase,count(*) signed_count,count(*) filter(where s.submitted_at::date<=s.response_due_date) on_time_count,
   count(*) filter(where s.submitted_at::date>s.response_due_date) late_count
  from qualisphere_supplier_portal.supplier_submissions s join cases c on c.scar_id=s.scar_id and c.tenant_id=s.tenant_id
  where s.response_due_date is not null and s.phase in ('initial_response','investigation','v2_implementation','supplier_effectiveness')
  group by s.phase
 ), pending as (
  select c.stage,count(*) pending_count,count(*) filter(where c.deadline<current_date) overdue_count from cases c where c.responsible='supplier' group by c.stage
 ), supplier_counts as (
  select * from qualisphere_supplier_portal.scar_supplier_counts(p_tenant_id,null)

 )
 select jsonb_build_object(
  'case_count',(select count(*) from cases),
  'closed_count',(select count(*) from cases where stage='closed'),
  'average_closure_days',(select round(avg(extract(epoch from (closed_at-issued_at))/86400)::numeric,1) from cases where stage='closed' and issued_at is not null and closed_at is not null),
  'supplier_pending_count',(select count(*) from cases where responsible='supplier'),
  'supplier_overdue_count',(select count(*) from cases where responsible='supplier' and deadline<current_date),
  'internal_overdue_count',(select count(*) from cases where responsible='internal' and deadline<current_date),
  'phases',(select jsonb_agg(jsonb_build_object('phase',p.phase,'signed_count',coalesce(sc.signed_count,0),'on_time_count',coalesce(sc.on_time_count,0),'late_count',coalesce(sc.late_count,0),'pending_count',coalesce(pn.pending_count,0),'overdue_count',coalesce(pn.overdue_count,0)) order by case p.phase when 'initial_response' then 1 when 'investigation' then 2 when 'v2_implementation' then 3 else 4 end)
    from phases p left join signed_cycles sc on sc.phase=p.phase left join pending pn on pn.stage=p.stage),
  'supplier_counts',(select coalesce(jsonb_agg(to_jsonb(sp) order by sp.id),'[]'::jsonb) from supplier_counts sp)
 ) into result;
 return result;
end $$;
revoke all on function public.qualisphere_scar_v2_metrics(uuid) from public,anon,authenticated,service_role;
grant execute on function public.qualisphere_scar_v2_metrics(uuid) to authenticated;
revoke all on function qualisphere_supplier_portal.notification_current(qualisphere_supplier_portal.supplier_notifications),qualisphere_supplier_portal.route_portal_event() from public,anon,authenticated,service_role;
-- Preserve the existing supplier risk weights and thresholds; use stage-correct
-- SCAR inputs only for portal-enabled tenants when risk is recalculated.
CREATE OR REPLACE FUNCTION public.recalculate_supplier_risk(p_supplier_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v_tenant uuid; v_score integer:=0; v_open_scars integer:=0; v_overdue_scars integer:=0;
 v_not_effective_scars integer:=0; v_supplier_ncmrs integer:=0; v_recurring_ncmrs integer:=0;
 v_supplier_capas integer:=0; v_risk_level text:='Low'; v_escalation_level integer:=1; v_governance_status text:='routine';
begin
 select tenant_id into v_tenant from public.suppliers where id=p_supplier_id;
 if v_tenant is null then raise exception 'Supplier not found'; end if;
 if auth.uid() is not null and v_tenant is distinct from public.qualisphere_resolve_supplier_quality_tenant() then
   raise exception 'Cross-company supplier risk recalculation is not allowed';
 end if;
 if exists(select 1 from public.scar_permission_activation a where a.tenant_id=v_tenant) then
  select cs.open_scars,cs.overdue_scars,cs.not_effective_scars into v_open_scars,v_overdue_scars,v_not_effective_scars
  from qualisphere_supplier_portal.scar_supplier_counts(v_tenant,p_supplier_id) cs;
 else
 select count(*) into v_open_scars from public.scars where tenant_id=v_tenant and (supplier_id=p_supplier_id or linked_supplier_id=p_supplier_id) and coalesce(status,scar_status,'open')<>'closed';
 select count(*) into v_overdue_scars from public.scars where tenant_id=v_tenant and (supplier_id=p_supplier_id or linked_supplier_id=p_supplier_id) and coalesce(status,scar_status,'open')<>'closed' and supplier_response_due_date is not null and supplier_response_due_date<current_date and supplier_response_received_at is null;
 select count(*) into v_not_effective_scars from public.scars where tenant_id=v_tenant and (supplier_id=p_supplier_id or linked_supplier_id=p_supplier_id) and effectiveness_result='not_effective';
 end if;
 select count(*) into v_supplier_ncmrs from public.ncmrs where tenant_id=v_tenant and (supplier_id=p_supplier_id or linked_supplier_id=p_supplier_id);
 select count(*) into v_recurring_ncmrs from public.ncmrs where tenant_id=v_tenant and (supplier_id=p_supplier_id or linked_supplier_id=p_supplier_id) and recurring_issue=true;
 -- CAPA currently has no supplier_id link. Do not use a tenant-wide/global CAPA count as a supplier-specific signal.
 v_supplier_capas:=0;
 v_score:=(v_open_scars*10)+(v_overdue_scars*15)+(v_not_effective_scars*20)+(v_supplier_ncmrs*8)+(v_recurring_ncmrs*12)+(v_supplier_capas*10);
 if v_score>=70 then v_risk_level:='Critical';v_escalation_level:=4;v_governance_status:='disqualification_risk';
 elsif v_score>=40 then v_risk_level:='High';v_escalation_level:=3;v_governance_status:='executive_review';
 elsif v_score>=20 then v_risk_level:='Medium';v_escalation_level:=2;v_governance_status:='increased_monitoring';
 end if;
 update public.suppliers set supplier_risk_score=v_score,supplier_risk_level=v_risk_level,supplier_escalation_level=v_escalation_level,
 supplier_governance_status=v_governance_status,last_risk_reviewed_at=now(),
 risk_rationale='Open SCARs: '||v_open_scars||'; Overdue SCARs: '||v_overdue_scars||'; Not Effective SCARs: '||v_not_effective_scars||
 '; Supplier NCMRs: '||v_supplier_ncmrs||'; Recurring NCMRs: '||v_recurring_ncmrs||'; Supplier CAPAs: '||v_supplier_capas
 where id=p_supplier_id and tenant_id=v_tenant;
end; $function$;
commit;
