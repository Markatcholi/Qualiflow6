-- SCAR Phase 6B: transactional event outbox, employee notices, supplier deadline
-- reminders, retryable one-time links, and cleanup of unsigned abandoned files.
-- No tenant activation or email is sent by this migration.
begin;
do $guard$ begin
 if exists(select 1 from public.scar_permission_activation) or exists(select 1 from qualisphere_supplier_portal.scar_cases) then
  raise exception 'SCAR notification rollout requires preactivation readiness review.';
 end if;
end; $guard$;

create table qualisphere_supplier_portal.supplier_notifications(
 id uuid primary key default gen_random_uuid(),
 tenant_id uuid not null,scar_id uuid not null,grant_id uuid not null,
 dedupe_key text not null,
 kind text not null check(kind in ('plan_returned','plan_accepted','implementation_returned','implementation_accepted','effectiveness_ineffective','closure_rework','closed','deadline_reminder')),
 expected_stage text not null check(expected_stage in ('plan_pending','implementation_pending','effectiveness_pending','closed')),
 expected_cycle integer not null check(expected_cycle>0),
 due_date date,
 company_name text not null,scar_number text not null,
 state text not null default 'pending' check(state in ('pending','processing','sent','failed','superseded')),
 attempts integer not null default 0 check(attempts between 0 and 3),
 first_attempt_at timestamptz,
 next_attempt_at timestamptz not null default now(),
 lease_id uuid,lease_until timestamptz,
 challenge_id uuid references qualisphere_supplier_portal.access_challenges(id),
 created_at timestamptz not null default now(),
 sent_at timestamptz,finished_at timestamptz,
 unique(grant_id,dedupe_key),
 foreign key(grant_id,scar_id,tenant_id) references qualisphere_supplier_portal.recipient_grants(id,scar_id,tenant_id),
 foreign key(scar_id,tenant_id) references qualisphere_supplier_portal.scar_cases(scar_id,tenant_id)
);
alter table qualisphere_supplier_portal.supplier_notifications enable row level security;
revoke all on qualisphere_supplier_portal.supplier_notifications from public,anon,authenticated,service_role;
create index scar_supplier_notifications_pending_idx on qualisphere_supplier_portal.supplier_notifications(next_attempt_at,created_at) where state in ('pending','processing');
create index scar_supplier_notifications_case_idx on qualisphere_supplier_portal.supplier_notifications(tenant_id,scar_id,created_at desc);
create unique index scar_portal_notifications_dedup_unique on public.notifications(deduplication_key)
 where related_module='scar' and deduplication_key like 'scar-portal:%';

-- The recorded phase/cycle, company/module status and current recipient grant
-- must still be valid. An obsolete queued message cannot authorize a new recipient.
create or replace function qualisphere_supplier_portal.notification_current(n qualisphere_supplier_portal.supplier_notifications)
returns boolean language sql stable set search_path='' as $$
 select exists(select 1 from qualisphere_supplier_portal.scar_cases c
  join qualisphere_supplier_portal.recipient_grants g on g.id=(n).grant_id and g.scar_id=c.scar_id and g.tenant_id=c.tenant_id and g.revoked_at is null
  join public.tenants t on t.id=c.tenant_id and t.status='active'
  where c.scar_id=(n).scar_id and c.tenant_id=(n).tenant_id and c.stage=(n).expected_stage
  and (n).expected_cycle=case c.stage when 'plan_pending' then c.plan_cycle when 'implementation_pending' then c.implementation_cycle
   when 'effectiveness_pending' then c.effectiveness_cycle when 'closed' then c.closure_cycle end
  and ((n).kind<>'deadline_reminder' or (n).due_date=case c.stage when 'plan_pending' then c.plan_due_date when 'implementation_pending' then c.implementation_due_date end)
  and exists(select 1 from public.scar_permission_activation a where a.tenant_id=c.tenant_id)
  and exists(select 1 from public.tenant_module_access m where m.tenant_id=c.tenant_id and m.module_code='scar' and m.is_enabled));
$$;
revoke all on function qualisphere_supplier_portal.notification_current(qualisphere_supplier_portal.supplier_notifications) from public,anon,authenticated,service_role;

-- Portal event and notification rows commit together; no network I/O in a database trigger.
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
  when 'implementation_accepted' then 'Assign effectiveness verifier'
  when 'effectiveness_assigned' then 'Effectiveness verification assigned'
  when 'effectiveness_effective' then 'Assign independent closure approver'
  when 'closure_assigned' then 'SCAR closure approval assigned'
  when 'closure_returned' then case when new.details->>'return_to'='effectiveness' then 'Assign repeat effectiveness verification' else 'SCAR returned for supplier implementation' end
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
create trigger scar_route_portal_event after insert on qualisphere_supplier_portal.portal_events for each row execute function qualisphere_supplier_portal.route_portal_event();

-- Conservative initial reminder schedule: 7/3/1 days before, due date,
-- and 1/3/7 days overdue. Each recipient, stage, cycle and offset is unique.
create or replace function public.qualisphere_scar_enqueue_due_reminders()
returns integer language plpgsql security definer set search_path='' as $$
declare total integer;
begin
 with due as (
  select c.*,g.id grant_id,t.company_name,s.scar_number,
   case c.stage when 'plan_pending' then c.plan_due_date else c.implementation_due_date end deadline,
   case c.stage when 'plan_pending' then c.plan_cycle else c.implementation_cycle end cycle
  from qualisphere_supplier_portal.scar_cases c
  join qualisphere_supplier_portal.recipient_grants g on g.scar_id=c.scar_id and g.tenant_id=c.tenant_id and g.revoked_at is null
  join public.tenants t on t.id=c.tenant_id and t.status='active'
  join public.scars s on s.id=c.scar_id and s.tenant_id=c.tenant_id
  where c.stage in ('plan_pending','implementation_pending')
   and exists(select 1 from public.scar_permission_activation a where a.tenant_id=c.tenant_id)
   and exists(select 1 from public.tenant_module_access m where m.tenant_id=c.tenant_id and m.module_code='scar' and m.is_enabled)
 )
 insert into qualisphere_supplier_portal.supplier_notifications(tenant_id,scar_id,grant_id,dedupe_key,kind,expected_stage,expected_cycle,due_date,company_name,scar_number)
 select d.tenant_id,d.scar_id,d.grant_id,'due:'||d.stage||':'||d.cycle::text||':'||d.deadline::text||':'||(d.deadline-current_date)::text,
  'deadline_reminder',d.stage,d.cycle,d.deadline,coalesce(d.company_name,'QualiSphere customer'),d.scar_number
 from due d where (d.deadline-current_date) in (7,3,1,0,-1,-3,-7) on conflict(grant_id,dedupe_key) do nothing;
 get diagnostics total=row_count; return total;
end $$;

-- Claim with lease and a three-attempt/23-hour retry limit. The browser kick
-- is scoped to a validated actor and specific case; cron is server-only.
create or replace function public.qualisphere_scar_claim_notifications(p_tenant_id uuid,p_scar_id uuid,p_actor text,p_limit integer)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb;
begin
 if p_limit is null or p_limit not between 1 and 20 then raise exception 'Invalid batch size.' using errcode='22023'; end if;
 if p_actor is not null then
  if p_tenant_id is null or p_scar_id is null or not public.qualisphere_scar_assignee_eligible(p_tenant_id,p_actor,'scar.view')
  or not (public.qualisphere_scar_assignee_eligible(p_tenant_id,p_actor,'scar.own') or public.qualisphere_scar_assignee_eligible(p_tenant_id,p_actor,'scar.review')
   or public.qualisphere_scar_assignee_eligible(p_tenant_id,p_actor,'scar.verify') or public.qualisphere_scar_assignee_eligible(p_tenant_id,p_actor,'scar.approve')) then
   raise exception 'SCAR notification dispatch unavailable.' using errcode='42501';
  end if;
 elsif p_tenant_id is not null or p_scar_id is not null then raise exception 'Invalid scheduler scope.' using errcode='22023'; end if;
 update qualisphere_supplier_portal.supplier_notifications n set state='superseded',finished_at=now(),lease_id=null,lease_until=null
 where (n.state='pending' or (n.state='processing' and n.lease_until<=now()))
 and (p_tenant_id is null or (n.tenant_id=p_tenant_id and n.scar_id=p_scar_id))
 and not qualisphere_supplier_portal.notification_current(n);
 update qualisphere_supplier_portal.supplier_notifications n set state='failed',finished_at=now(),lease_id=null,lease_until=null
 where (n.state='pending' or (n.state='processing' and n.lease_until<=now()))
 and (p_tenant_id is null or (n.tenant_id=p_tenant_id and n.scar_id=p_scar_id))
 and (n.attempts>=3 or n.first_attempt_at<now()-interval '23 hours');
 with selected as (
  select n.id from qualisphere_supplier_portal.supplier_notifications n
  where (n.state='pending' or (n.state='processing' and n.lease_until<=now()))
   and n.next_attempt_at<=now() and n.attempts<3
   and (n.first_attempt_at is null or n.first_attempt_at>=now()-interval '23 hours')
   and (p_tenant_id is null or (n.tenant_id=p_tenant_id and n.scar_id=p_scar_id))
   and qualisphere_supplier_portal.notification_current(n)
  order by n.created_at,n.id limit p_limit for update skip locked
 ), claimed as (
  update qualisphere_supplier_portal.supplier_notifications n set state='processing',attempts=n.attempts+1,
   first_attempt_at=coalesce(n.first_attempt_at,now()),lease_id=gen_random_uuid(),lease_until=now()+interval '5 minutes'
  from selected s where n.id=s.id returning n.id,n.lease_id
 )
 select coalesce(jsonb_agg(jsonb_build_object('id',id,'lease_id',lease_id)),'[]'::jsonb) into result from claimed;
 return result;
end $$;

-- Lock case, grant, then outbox row. Revalidate current recipient/stage immediately
-- before minting/reusing a challenge. No raw credential is persisted.
create or replace function public.qualisphere_scar_prepare_notification(p_id uuid,p_lease_id uuid,p_token_digest text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare n qualisphere_supplier_portal.supplier_notifications; c qualisphere_supplier_portal.scar_cases;
 g qualisphere_supplier_portal.recipient_grants; ch qualisphere_supplier_portal.access_challenges;
begin
 if p_token_digest is null or p_token_digest !~ '^[0-9a-f]{64}$' then raise exception 'Invalid challenge.' using errcode='22023'; end if;
 select * into n from qualisphere_supplier_portal.supplier_notifications where id=p_id;
 if not found then return null; end if;
 select * into c from qualisphere_supplier_portal.scar_cases where scar_id=n.scar_id and tenant_id=n.tenant_id for update;
 select * into g from qualisphere_supplier_portal.recipient_grants where id=n.grant_id and scar_id=n.scar_id and tenant_id=n.tenant_id for update;
 select * into n from qualisphere_supplier_portal.supplier_notifications where id=p_id for update;
 if not found or n.state<>'processing' or n.lease_id is distinct from p_lease_id or n.lease_until<=now() then return null; end if;
 if not qualisphere_supplier_portal.notification_current(n) then
  update qualisphere_supplier_portal.supplier_notifications set state='superseded',finished_at=now(),lease_id=null,lease_until=null where id=n.id;
  return null;
 end if;
 if n.challenge_id is null then
  insert into qualisphere_supplier_portal.access_challenges(grant_id,token_digest,expires_at)
  values(g.id,p_token_digest,now()+interval '24 hours') returning * into ch;
  update qualisphere_supplier_portal.supplier_notifications set challenge_id=ch.id where id=n.id;
 else
  select * into ch from qualisphere_supplier_portal.access_challenges where id=n.challenge_id and grant_id=g.id for update;
  if not found or ch.token_digest is distinct from p_token_digest or ch.expires_at<=now() then
   update qualisphere_supplier_portal.supplier_notifications set state='failed',finished_at=now(),lease_id=null,lease_until=null where id=n.id;
   return null;
  end if;
  if ch.consumed_at is not null then
   update qualisphere_supplier_portal.supplier_notifications set state='superseded',finished_at=now(),lease_id=null,lease_until=null where id=n.id;
   return null;
  end if;
 end if;
 return jsonb_build_object('recipient',g.recipient_email,'company_name',n.company_name,'scar_number',n.scar_number,
  'kind',n.kind,'due_date',n.due_date,'challenge_id',ch.id);
end $$;

create or replace function public.qualisphere_scar_finish_notification(p_id uuid,p_lease_id uuid,p_sent boolean)
returns boolean language plpgsql security definer set search_path='' as $$
declare n qualisphere_supplier_portal.supplier_notifications;
begin
 if p_sent is null then return false; end if;
 select * into n from qualisphere_supplier_portal.supplier_notifications
 where id=p_id and state='processing' and lease_id=p_lease_id for update;
 if not found then return false; end if;
 if n.challenge_id is not null then
  update qualisphere_supplier_portal.access_challenges set delivery_status=case when p_sent then 'sent' else 'failed' end,
   delivered_at=case when p_sent then now() else null end where id=n.challenge_id and grant_id=n.grant_id and delivery_status<>'sent';
 end if;
 update qualisphere_supplier_portal.supplier_notifications set state=case when p_sent then 'sent'
  when attempts>=3 or first_attempt_at<now()-interval '23 hours' then 'failed' else 'pending' end,
  sent_at=case when p_sent then now() end,
  finished_at=case when p_sent or attempts>=3 or first_attempt_at<now()-interval '23 hours' then now() end,
  next_attempt_at=now()+interval '10 minutes',lease_id=null,lease_until=null where id=n.id;
 return true;
end $$;

-- Employee-only status projection, no token, recipient or internal secret.
create or replace function public.qualisphere_scar_notification_state(p_tenant_id uuid,p_scar_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 if auth.uid() is null or not exists(select 1 from public.scar_permission_activation a where a.tenant_id=p_tenant_id)
 or not (public.qualisphere_scar_permissions(p_tenant_id) @> array['scar.view']::text[]) then return null; end if;
 select coalesce(jsonb_agg(jsonb_build_object('kind',x.kind,'state',x.state,'created_at',x.created_at,'sent_at',x.sent_at,'attempts',x.attempts) order by x.created_at desc),'[]'::jsonb) into result
 from (select n.kind,n.state,n.created_at,n.sent_at,n.attempts from qualisphere_supplier_portal.supplier_notifications n
  where n.tenant_id=p_tenant_id and n.scar_id=p_scar_id order by n.created_at desc,n.id desc limit 20) x;
 return result;
end $$;

-- Retain metadata, remove only long-abandoned unsigned Storage objects.
alter table qualisphere_supplier_portal.supplier_attachments add column storage_deleted_at timestamptz;
alter table qualisphere_supplier_portal.verification_attachments add column storage_deleted_at timestamptz;
create or replace function public.qualisphere_scar_cleanup_candidates(p_limit integer)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb;
begin
 if p_limit is null or p_limit not between 1 and 100 then raise exception 'Invalid cleanup batch.' using errcode='22023'; end if;
 -- Never abandon a ready file still eligible for signing; expire interrupted
 -- reservations and draft files from revoked recipients or superseded cycles.
 update qualisphere_supplier_portal.supplier_attachments a set state='abandoned'
 where a.submission_id is null and a.state in ('pending','ready') and a.created_at<now()-interval '1 hour'
 and (a.state='pending' or not exists(select 1 from qualisphere_supplier_portal.scar_cases c
  join qualisphere_supplier_portal.recipient_grants g on g.id=a.grant_id and g.scar_id=c.scar_id and g.tenant_id=c.tenant_id and g.revoked_at is null
  where c.scar_id=a.scar_id and c.tenant_id=a.tenant_id
   and ((a.phase='plan' and c.stage='plan_pending' and a.cycle=c.plan_cycle) or (a.phase='implementation' and c.stage='implementation_pending' and a.cycle=c.implementation_cycle))));
 update qualisphere_supplier_portal.verification_attachments a set state='abandoned'
 where a.verification_id is null and a.state in ('pending','ready') and a.created_at<now()-interval '1 hour'
 and (a.state='pending' or not exists(select 1 from qualisphere_supplier_portal.scar_cases c
  where c.scar_id=a.scar_id and c.tenant_id=a.tenant_id and c.stage='effectiveness_pending' and a.cycle=c.effectiveness_cycle and a.uploader_email=c.effectiveness_owner_email));
 select coalesce(jsonb_agg(jsonb_build_object('id',x.id,'object_key',x.object_key,'kind',x.kind)),'[]'::jsonb) into result
 from (select * from (
  select a.id,a.object_key,'supplier'::text kind,a.created_at from qualisphere_supplier_portal.supplier_attachments a
   where a.state='abandoned' and a.submission_id is null and a.storage_deleted_at is null and a.created_at<now()-interval '1 hour'
  union all
  select a.id,a.object_key,'verification'::text kind,a.created_at from qualisphere_supplier_portal.verification_attachments a
   where a.state='abandoned' and a.verification_id is null and a.storage_deleted_at is null and a.created_at<now()-interval '1 hour'
 ) q order by created_at,id limit p_limit) x;
 return result;
end $$;
create or replace function public.qualisphere_scar_cleanup_record(p_kind text,p_id uuid,p_object_key text)
returns boolean language plpgsql security definer set search_path='' as $$
begin
 if p_kind='supplier' then update qualisphere_supplier_portal.supplier_attachments set storage_deleted_at=now()
  where id=p_id and object_key=p_object_key and state='abandoned' and submission_id is null and storage_deleted_at is null;
 elsif p_kind='verification' then update qualisphere_supplier_portal.verification_attachments set storage_deleted_at=now()
  where id=p_id and object_key=p_object_key and state='abandoned' and verification_id is null and storage_deleted_at is null;
 else return false;
 end if;
 return found;
end $$;

revoke all on function public.qualisphere_scar_enqueue_due_reminders(),public.qualisphere_scar_claim_notifications(uuid,uuid,text,integer),
 public.qualisphere_scar_prepare_notification(uuid,uuid,text),public.qualisphere_scar_finish_notification(uuid,uuid,boolean),
 public.qualisphere_scar_cleanup_candidates(integer),public.qualisphere_scar_cleanup_record(text,uuid,text),
 public.qualisphere_scar_notification_state(uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function public.qualisphere_scar_enqueue_due_reminders(),public.qualisphere_scar_claim_notifications(uuid,uuid,text,integer),
 public.qualisphere_scar_prepare_notification(uuid,uuid,text),public.qualisphere_scar_finish_notification(uuid,uuid,boolean),
 public.qualisphere_scar_cleanup_candidates(integer),public.qualisphere_scar_cleanup_record(text,uuid,text) to service_role;
grant execute on function public.qualisphere_scar_notification_state(uuid,uuid) to authenticated;
commit;
