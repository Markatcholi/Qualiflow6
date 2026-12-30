-- Phase 2: guarded ownership, issuance, and isolated supplier challenge/session commands.
-- Remains dormant until SCAR permission activation after the complete workflow is ready.
begin;

alter table qualisphere_supplier_portal.access_challenges
 add column delivery_status text not null default 'pending' check(delivery_status in ('pending','sent','failed')),
 add column delivered_at timestamptz;

create table qualisphere_supplier_portal.portal_events(
 id uuid primary key default gen_random_uuid(),
 scar_id uuid not null,
 tenant_id uuid not null,
 actor text not null,
 event_type text not null,
 details jsonb not null default '{}'::jsonb,
 occurred_at timestamptz not null default now(),
 foreign key(scar_id,tenant_id) references qualisphere_supplier_portal.scar_cases(scar_id,tenant_id)
);
alter table qualisphere_supplier_portal.portal_events enable row level security;
revoke all on qualisphere_supplier_portal.portal_events from public,anon,authenticated,service_role;

create or replace function public.qualisphere_scar_portal_internal_state(p_tenant_id uuid,p_scar_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 if auth.uid() is null or not (public.qualisphere_scar_permissions(p_tenant_id) @> array['scar.view']::text[]) then
  raise exception 'SCAR view permission required.' using errcode='42501';
 end if;
 select jsonb_build_object('owner_email',c.owner_email,'stage',c.stage,'plan_due_date',c.plan_due_date,
  'issued_at',c.issued_at,'issued_by',c.issued_by,'recipient_email',g.recipient_email,'recipient_name',g.recipient_name,
  'delivery_status',(select ch.delivery_status from qualisphere_supplier_portal.access_challenges ch where ch.grant_id=g.id order by ch.created_at desc,ch.id desc limit 1))
 into result from public.scars s left join qualisphere_supplier_portal.scar_cases c on c.scar_id=s.id and c.tenant_id=s.tenant_id
 left join qualisphere_supplier_portal.recipient_grants g on g.scar_id=s.id and g.tenant_id=s.tenant_id and g.revoked_at is null
 where s.id=p_scar_id and s.tenant_id=p_tenant_id;
 return result;
end $$;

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
 if not found or lower(coalesce(s.status,''))='closed' or lower(coalesce(s.scar_status,''))='closed' then raise exception 'Open SCAR required.'; end if;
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

-- Only trusted server calls this procedure, with actor email taken from the
-- authenticated employee's validated Supabase bearer token. Never accept an actor
-- email from request body and never return the generated secret to the employee.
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
 if not found or lower(coalesce(s.status,''))='closed' or lower(coalesce(s.scar_status,''))='closed'
 or s.supplier_id is null then raise exception 'Open SCAR with a supplier required.'; end if;
 if not exists(select 1 from public.suppliers sp where sp.id=s.supplier_id and sp.tenant_id=s.tenant_id) then raise exception 'Same-company supplier required.'; end if;
 select * into c from qualisphere_supplier_portal.scar_cases where scar_id=s.id and tenant_id=s.tenant_id for update;
 if not found or c.stage='closed' or (c.owner_email is distinct from actor and not public.qualisphere_scar_assignee_eligible(p_tenant_id,actor,'scar.coordinate')) then
   raise exception 'Assigned SCAR Owner or Coordinator required.' using errcode='42501';
 end if;
 if c.stage='draft' and (p_plan_due_date is null or p_plan_due_date<current_date) then raise exception 'A current or future plan response deadline is required.'; end if;
 if c.stage<>'draft' and p_plan_due_date is distinct from c.plan_due_date then raise exception 'Existing plan deadline cannot be changed during resend or reassignment.'; end if;
 -- Case row serializes first issuance, resend and recipient replacement. Rate
 -- limit per case, including when the recipient changes.
 if exists(select 1 from qualisphere_supplier_portal.access_challenges ch join qualisphere_supplier_portal.recipient_grants rg on rg.id=ch.grant_id where rg.scar_id=c.scar_id and rg.tenant_id=c.tenant_id and ch.created_at>now()-interval '60 seconds') then
   raise exception 'Wait one minute before sending another invitation.';
 end if;
 select * into g from qualisphere_supplier_portal.recipient_grants where scar_id=c.scar_id and tenant_id=c.tenant_id and revoked_at is null for update;
 if found and g.recipient_email is distinct from recipient then
   update qualisphere_supplier_portal.recipient_grants set revoked_at=now(),revoked_by=actor where id=g.id;
   update qualisphere_supplier_portal.sessions set revoked_at=now() where grant_id=g.id and revoked_at is null;
   update qualisphere_supplier_portal.access_challenges set consumed_at=now() where grant_id=g.id and consumed_at is null;
   g.id:=null;
   event_name:='recipient_reassigned';
 end if;
 if g.id is null then
   insert into qualisphere_supplier_portal.recipient_grants(tenant_id,scar_id,recipient_email,recipient_name,granted_by)
   values(c.tenant_id,c.scar_id,recipient,nullif(trim(p_recipient_name),''),actor) returning * into g;
 end if;
 update qualisphere_supplier_portal.access_challenges set consumed_at=now() where grant_id=g.id and consumed_at is null;
 insert into qualisphere_supplier_portal.access_challenges(grant_id,token_digest,expires_at)
 values(g.id,p_token_digest,now()+interval '24 hours') returning id into challenge;
 if c.stage='draft' then
   event_name:='scar_issued';
   update qualisphere_supplier_portal.scar_cases set stage='plan_pending',plan_due_date=p_plan_due_date,issued_at=now(),issued_by=actor where scar_id=c.scar_id and tenant_id=c.tenant_id;
 end if;
 insert into qualisphere_supplier_portal.portal_events(scar_id,tenant_id,actor,event_type,details)
 values(c.scar_id,c.tenant_id,actor,event_name,jsonb_build_object('recipient_email',g.recipient_email,'challenge_id',challenge));
 -- No legacy status writes here; the portal state is authoritative after rollout.
 return jsonb_build_object('challenge_id',challenge,'recipient',g.recipient_email,'scar_number',s.scar_number,
  'company_name',(select t.company_name from public.tenants t where t.id=s.tenant_id),'plan_due_date',p_plan_due_date);
end $$;

create or replace function public.qualisphere_scar_invitation_delivery(p_challenge_id uuid,p_sent boolean)
returns void language sql security definer set search_path='' as $$
 update qualisphere_supplier_portal.access_challenges
 set delivery_status=case when p_sent then 'sent' else 'failed' end,delivered_at=case when p_sent then now() else null end
 where id=p_challenge_id and delivery_status='pending';
$$;

-- Atomically consume a single, unexpired email challenge and create a case-bound session.
-- The grant is locked to serialize consumption with reassignment.
create or replace function public.qualisphere_supplier_exchange(p_token_digest text,p_session_digest text)
returns boolean language plpgsql security definer set search_path='' as $$
declare g qualisphere_supplier_portal.recipient_grants; ch qualisphere_supplier_portal.access_challenges;
begin
 if p_token_digest is null or p_token_digest !~ '^[0-9a-f]{64}$' or p_session_digest is null or p_session_digest !~ '^[0-9a-f]{64}$' then return false; end if;
 select rg.* into g from qualisphere_supplier_portal.recipient_grants rg
 join qualisphere_supplier_portal.access_challenges ac on ac.grant_id=rg.id
 join public.tenants t on t.id=rg.tenant_id and t.status='active'
 where ac.token_digest=p_token_digest and rg.revoked_at is null
 and exists(select 1 from public.scar_permission_activation a where a.tenant_id=rg.tenant_id)
 and exists(select 1 from public.tenant_module_access m where m.tenant_id=rg.tenant_id and m.module_code='scar' and m.is_enabled)
 for update of rg;
 if not found then return false; end if;
 update qualisphere_supplier_portal.access_challenges set consumed_at=now()
 where grant_id=g.id and token_digest=p_token_digest and consumed_at is null and expires_at>now()
 returning * into ch;
 if not found then return false; end if;
 insert into qualisphere_supplier_portal.sessions(grant_id,token_digest,expires_at)
 values(g.id,p_session_digest,now()+interval '8 hours');
 return true;
end $$;

create or replace function public.qualisphere_supplier_session_view(p_session_digest text)
returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('scar_number',s.scar_number,'company_name',t.company_name,'supplier_name',s.supplier_name,
 'title',s.title,'description',s.description,'severity',s.severity,'stage',c.stage,'plan_due_date',c.plan_due_date,
 'implementation_due_date',c.implementation_due_date,'recipient_email',g.recipient_email)
 from qualisphere_supplier_portal.sessions se
 join qualisphere_supplier_portal.recipient_grants g on g.id=se.grant_id and g.revoked_at is null
 join qualisphere_supplier_portal.scar_cases c on c.scar_id=g.scar_id and c.tenant_id=g.tenant_id
 join public.scars s on s.id=c.scar_id and s.tenant_id=c.tenant_id
 join public.tenants t on t.id=c.tenant_id and t.status='active'
 where se.token_digest=p_session_digest and se.revoked_at is null and se.expires_at>now()
 and exists(select 1 from public.scar_permission_activation a where a.tenant_id=c.tenant_id)
 and exists(select 1 from public.tenant_module_access m where m.tenant_id=c.tenant_id and m.module_code='scar' and m.is_enabled)
$$;

create or replace function public.qualisphere_supplier_session_logout(p_session_digest text)
returns void language sql security definer set search_path='' as $$
 update qualisphere_supplier_portal.sessions set revoked_at=now() where token_digest=p_session_digest and revoked_at is null
$$;

revoke all on function public.qualisphere_scar_portal_internal_state(uuid,uuid),public.qualisphere_scar_assign_owner(uuid,uuid,text) from public,anon,authenticated,service_role;
grant execute on function public.qualisphere_scar_portal_internal_state(uuid,uuid),public.qualisphere_scar_assign_owner(uuid,uuid,text) to authenticated;
revoke all on function public.qualisphere_scar_prepare_invitation(uuid,uuid,text,text,text,date,text),public.qualisphere_scar_invitation_delivery(uuid,boolean),
 public.qualisphere_supplier_exchange(text,text),public.qualisphere_supplier_session_view(text),public.qualisphere_supplier_session_logout(text) from public,anon,authenticated,service_role;
grant execute on function public.qualisphere_scar_prepare_invitation(uuid,uuid,text,text,text,date,text),public.qualisphere_scar_invitation_delivery(uuid,boolean),
 public.qualisphere_supplier_exchange(text,text),public.qualisphere_supplier_session_view(text),public.qualisphere_supplier_session_logout(text) to service_role;

commit;
