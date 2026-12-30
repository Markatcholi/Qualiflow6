-- SCAR Phase 6A: stage-derived employee workspace tasks and existing-recipient
-- read-only closed-case invitation retry. Apply only after Phase 5 is installed.
-- No activation, supplier outreach, task writes or existing record changes.
begin;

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
 from public.scars s where s.tenant_id=p_tenant_id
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
 return jsonb_build_object('enforced',true,'can_view',true,'legacy_ids',legacy_ids,'tasks',tasks);
end $$;
revoke all on function public.qualisphere_scar_workspace(uuid) from public,anon,authenticated,service_role;
grant execute on function public.qualisphere_scar_workspace(uuid) to authenticated;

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
  'company_name',(select t.company_name from public.tenants t where t.id=s.tenant_id),'plan_due_date',p_plan_due_date,'stage',case when c.stage='draft' then 'plan_pending' else c.stage end);
end $$;


revoke all on function public.qualisphere_scar_prepare_invitation(uuid,uuid,text,text,text,date,text) from public,anon,authenticated,service_role;
grant execute on function public.qualisphere_scar_prepare_invitation(uuid,uuid,text,text,text,date,text) to service_role;
commit;
