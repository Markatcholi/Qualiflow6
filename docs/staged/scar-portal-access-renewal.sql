-- SCAR access enhancement, safe for an existing live pilot.
-- Existing grants/challenges/sessions and all signed histories remain valid with
-- their original expiry. Recovery references are opaque non-credential locators,
-- not login tokens; a new token is delivered only to the current assigned email.
begin;
alter table qualisphere_supplier_portal.recipient_grants
 add column recovery_reference uuid not null default gen_random_uuid(),
 add constraint scar_recovery_reference_unique unique(recovery_reference);
alter table qualisphere_supplier_portal.access_challenges
 add column purpose text not null default 'standard'
 check(purpose in ('standard','initial','manual','notification','recovery'));
create index scar_recovery_challenge_rate on qualisphere_supplier_portal.access_challenges(grant_id,created_at desc)
 where purpose='recovery';

-- Match only the opaque reference and the current authorized recipient, active
-- company/module, issued case, and active grant. Never create a grant, consume a
-- live invitation or revoke a session merely because an access request arrived.
-- Serialize attempts by recipient and grant, including across multiple SCARs.
create or replace function public.qualisphere_supplier_request_access(
 p_reference uuid,p_email text,p_token_digest text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare g qualisphere_supplier_portal.recipient_grants; challenge uuid;
 email_normalized text:=lower(trim(p_email)); company text; number text;
begin
 if p_reference is null or email_normalized is null or length(email_normalized)>254
 or email_normalized !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$'
 or p_token_digest is null or p_token_digest !~ '^[0-9a-f]{64}$' then return null; end if;
 select rg.* into g from qualisphere_supplier_portal.recipient_grants rg
 join qualisphere_supplier_portal.scar_cases c on c.scar_id=rg.scar_id and c.tenant_id=rg.tenant_id
 join public.tenants t on t.id=rg.tenant_id and t.status='active'
 join public.scars s on s.id=c.scar_id and s.tenant_id=c.tenant_id and s.portal_managed
 where rg.recovery_reference=p_reference and rg.recipient_email=email_normalized and rg.revoked_at is null
 and c.issued_at is not null and c.stage<>'draft'
 and exists(select 1 from public.scar_permission_activation a where a.tenant_id=rg.tenant_id)
 and exists(select 1 from public.tenant_module_access m where m.tenant_id=rg.tenant_id and m.module_code='scar' and m.is_enabled)
 for update of rg;
 if not found then return null; end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('scar-recovery:'||g.recipient_email,0));
 -- Rate limits apply equally to delivery failures, no session or prior valid
 -- invitation is disrupted. The reference cannot enumerate arbitrary SCARs.
 if exists(select 1 from qualisphere_supplier_portal.access_challenges ch
  where ch.grant_id=g.id and ch.purpose='recovery' and ch.created_at>now()-interval '5 minutes')
 or (select count(*) from qualisphere_supplier_portal.access_challenges ch
  where ch.grant_id=g.id and ch.purpose='recovery' and ch.created_at>now()-interval '24 hours')>=6
 or (select count(*) from qualisphere_supplier_portal.access_challenges ch
  join qualisphere_supplier_portal.recipient_grants rg on rg.id=ch.grant_id
  where rg.recipient_email=g.recipient_email and ch.purpose='recovery' and ch.created_at>now()-interval '24 hours')>=12
 then return null; end if;
 select t.company_name,s.scar_number into company,number from public.tenants t
 join public.scars s on s.tenant_id=t.id and s.id=g.scar_id where t.id=g.tenant_id;
 if not found then return null; end if;
 insert into qualisphere_supplier_portal.access_challenges(grant_id,token_digest,expires_at,purpose)
 values(g.id,p_token_digest,now()+interval '24 hours','recovery') returning id into challenge;
 return jsonb_build_object('challenge_id',challenge,'recipient',g.recipient_email,
  'company_name',company,'scar_number',number,'recovery_reference',g.recovery_reference);
end $$;
revoke all on function public.qualisphere_supplier_request_access(uuid,text,text) from public,anon,authenticated,service_role;
grant execute on function public.qualisphere_supplier_request_access(uuid,text,text) to service_role;

-- Only newly granted supplier recipients get 30-day initial single-use links.
-- Manual same-recipient resends and notification/renewal links stay at 24 hours.
create or replace function public.qualisphere_scar_prepare_invitation(
 p_tenant_id uuid,p_scar_id uuid,p_actor text,p_recipient_email text,p_recipient_name text,
 p_plan_due_date date,p_token_digest text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
 s public.scars;
 c qualisphere_supplier_portal.scar_cases;
 g qualisphere_supplier_portal.recipient_grants;
 actor text:=lower(trim(p_actor));
 recipient text:=lower(trim(p_recipient_email));
 challenge uuid;
 new_grant boolean:=false;
 valid_days integer:=1;
 event_name text:='invitation_resent';
begin
 if not exists(select 1 from public.scar_permission_activation where tenant_id=p_tenant_id)
 or not public.qualisphere_scar_assignee_eligible(p_tenant_id,actor,'scar.issue')
 or not public.qualisphere_scar_assignee_eligible(p_tenant_id,actor,'scar.own') then
   raise exception 'SCAR issuance permission required.' using errcode='42501';
 end if;
 if recipient is null or length(recipient)>254 or recipient !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$'
 or length(coalesce(p_recipient_name,''))>200 or p_token_digest is null or p_token_digest !~ '^[0-9a-f]{64}$' then raise exception 'Valid recipient and invitation required.'; end if;
 select * into s from public.scars where id=p_scar_id and tenant_id=p_tenant_id for update;
 if not found or s.supplier_id is null then raise exception 'SCAR with a supplier required.'; end if;
 if not exists(select 1 from public.suppliers sp where sp.id=s.supplier_id and sp.tenant_id=s.tenant_id) then raise exception 'Same-company supplier required.'; end if;
 select * into c from qualisphere_supplier_portal.scar_cases where scar_id=s.id and tenant_id=s.tenant_id for update;
 if not found or (c.owner_email is distinct from actor and not public.qualisphere_scar_assignee_eligible(p_tenant_id,actor,'scar.coordinate')) then
   raise exception 'Assigned SCAR Owner or Coordinator required.' using errcode='42501';
 end if;
 -- The terminal record remains immutable. Only its existing authorized recipient
 -- may obtain a new read-only session; the grant cannot be replaced.
 if c.stage='closed' then
   if s.status is distinct from 'closed' or s.scar_status is distinct from 'closed' then raise exception 'SCAR closure state mismatch.'; end if;
 elsif lower(coalesce(s.status,''))='closed' or lower(coalesce(s.scar_status,''))='closed' then
   raise exception 'SCAR closure state mismatch.';
 end if;
 if c.stage='draft' and (p_plan_due_date is null or p_plan_due_date<current_date) then raise exception 'A current or future plan response deadline is required.'; end if;
 if c.stage<>'draft' and p_plan_due_date is distinct from c.plan_due_date then raise exception 'Existing plan deadline cannot be changed during resend or reassignment.'; end if;
 -- Case row serializes first issuance, resend and recipient replacement. Rate
 -- limit per case, including when the recipient changes.
 if exists(select 1 from qualisphere_supplier_portal.access_challenges ch join qualisphere_supplier_portal.recipient_grants rg on rg.id=ch.grant_id where rg.scar_id=c.scar_id and rg.tenant_id=c.tenant_id and ch.created_at>now()-interval '60 seconds') then
   raise exception 'Wait one minute before sending another invitation.';
 end if;
 select * into g from qualisphere_supplier_portal.recipient_grants where scar_id=c.scar_id and tenant_id=c.tenant_id and revoked_at is null for update;
 if c.stage='closed' then
   if g.id is null or g.recipient_email is distinct from recipient then
     raise exception 'Closed SCAR access is restricted to its existing authorized supplier recipient.' using errcode='42501';
   end if;
   event_name:='closed_invitation_resent';
 elsif found and g.recipient_email is distinct from recipient then
   update qualisphere_supplier_portal.recipient_grants set revoked_at=now(),revoked_by=actor where id=g.id;
   update qualisphere_supplier_portal.sessions set revoked_at=now() where grant_id=g.id and revoked_at is null;
   update qualisphere_supplier_portal.access_challenges set consumed_at=now() where grant_id=g.id and consumed_at is null;
   g.id:=null;
   event_name:='recipient_reassigned';
 end if;
 if g.id is null then
   new_grant:=true;valid_days:=30;
   insert into qualisphere_supplier_portal.recipient_grants(tenant_id,scar_id,recipient_email,recipient_name,granted_by)
   values(c.tenant_id,c.scar_id,recipient,nullif(trim(p_recipient_name),''),actor) returning * into g;
 end if;
 update qualisphere_supplier_portal.access_challenges set consumed_at=now() where grant_id=g.id and consumed_at is null;
 insert into qualisphere_supplier_portal.access_challenges(grant_id,token_digest,expires_at,purpose)
 values(g.id,p_token_digest,now()+make_interval(days=>valid_days),case when new_grant then 'initial' else 'manual' end) returning id into challenge;
 if c.stage='draft' then
   event_name:='scar_issued';
   update qualisphere_supplier_portal.scar_cases set stage='plan_pending',plan_due_date=p_plan_due_date,issued_at=now(),issued_by=actor where scar_id=c.scar_id and tenant_id=c.tenant_id;
 end if;
 insert into qualisphere_supplier_portal.portal_events(scar_id,tenant_id,actor,event_type,details)
 values(c.scar_id,c.tenant_id,actor,event_name,jsonb_build_object('recipient_email',g.recipient_email,'challenge_id',challenge));
 -- No legacy status writes here; the portal state is authoritative after rollout.
 return jsonb_build_object('challenge_id',challenge,'recipient',g.recipient_email,'scar_number',s.scar_number,
  'valid_days',valid_days,'recovery_reference',g.recovery_reference,'company_name',(select t.company_name from public.tenants t where t.id=s.tenant_id),'plan_due_date',p_plan_due_date,'stage',case when c.stage='draft' then 'plan_pending' else c.stage end);
end $$;
revoke all on function public.qualisphere_scar_prepare_invitation(uuid,uuid,text,text,text,date,text) from public,anon,authenticated,service_role;
grant execute on function public.qualisphere_scar_prepare_invitation(uuid,uuid,text,text,text,date,text) to service_role;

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
  insert into qualisphere_supplier_portal.access_challenges(grant_id,token_digest,expires_at,purpose)
  values(g.id,p_token_digest,now()+interval '24 hours','notification') returning * into ch;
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
  'kind',n.kind,'due_date',n.due_date,'challenge_id',ch.id,
  'recovery_reference',case when ch.purpose='notification' then g.recovery_reference else null end);
end $$;
revoke all on function public.qualisphere_scar_prepare_notification(uuid,uuid,text) from public,anon,authenticated,service_role;
grant execute on function public.qualisphere_scar_prepare_notification(uuid,uuid,text) to service_role;

create or replace function public.qualisphere_supplier_session_view(p_session_digest text)
returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('scar_number',s.scar_number,'company_name',t.company_name,'supplier_name',s.supplier_name,
 'title',s.title,'description',coalesce(nullif(trim(s.description),''),nullif(trim(s.issue_summary),''),nullif(trim(s.issue_description),'')),
 'severity',s.severity,'stage',c.stage,'plan_due_date',c.plan_due_date,
 'implementation_due_date',c.implementation_due_date,'closed_at',c.closed_at,'recipient_email',g.recipient_email,'recovery_reference',g.recovery_reference)
 from qualisphere_supplier_portal.sessions se
 join qualisphere_supplier_portal.recipient_grants g on g.id=se.grant_id and g.revoked_at is null
 join qualisphere_supplier_portal.scar_cases c on c.scar_id=g.scar_id and c.tenant_id=g.tenant_id
 join public.scars s on s.id=c.scar_id and s.tenant_id=c.tenant_id
 join public.tenants t on t.id=c.tenant_id and t.status='active'
 where se.token_digest=p_session_digest and se.revoked_at is null and se.expires_at>now()
 and exists(select 1 from public.scar_permission_activation a where a.tenant_id=c.tenant_id)
 and exists(select 1 from public.tenant_module_access m where m.tenant_id=c.tenant_id and m.module_code='scar' and m.is_enabled)
$$;
revoke all on function public.qualisphere_supplier_session_view(text) from public,anon,authenticated,service_role;
grant execute on function public.qualisphere_supplier_session_view(text) to service_role;

commit;
