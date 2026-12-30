-- SCAR phase 3: supplier investigation, signed corrective action plan, and owner review.
-- Staged after phase 2. Do not activate any tenant as part of this migration.
begin;

alter table qualisphere_supplier_portal.scar_cases
 add column plan_cycle integer not null default 1 check (plan_cycle > 0);
alter table qualisphere_supplier_portal.supplier_submissions
 add column signer_name text check (signer_name is null or length(trim(signer_name)) between 1 and 200);

-- Internal helper: the only context used by supplier plan commands. A caller
-- cannot choose a case, company, grant, recipient or supplier from the request.
create or replace function qualisphere_supplier_portal.plan_session_context(p_session_digest text)
returns table(scar_id uuid,tenant_id uuid,grant_id uuid,recipient_email text,stage text,cycle integer)
language sql stable set search_path='' as $$
 select c.scar_id,c.tenant_id,g.id,g.recipient_email,c.stage,c.plan_cycle
 from qualisphere_supplier_portal.sessions se
 join qualisphere_supplier_portal.recipient_grants g on g.id=se.grant_id and g.revoked_at is null
 join qualisphere_supplier_portal.scar_cases c on c.scar_id=g.scar_id and c.tenant_id=g.tenant_id
 join public.tenants t on t.id=c.tenant_id and t.status='active'
 where p_session_digest ~ '^[0-9a-f]{64}$' and se.token_digest=p_session_digest
   and se.revoked_at is null and se.expires_at>now()
   and exists(select 1 from public.scar_permission_activation a where a.tenant_id=c.tenant_id)
   and exists(select 1 from public.tenant_module_access m where m.tenant_id=c.tenant_id and m.module_code='scar' and m.is_enabled)
$$;
revoke all on function qualisphere_supplier_portal.plan_session_context(text) from public,anon,authenticated,service_role;

-- Explicit supplier projection. Do not include internal notes or other grants'
-- response snapshots. Drafts from a replaced recipient are not accessible.
create or replace function public.qualisphere_supplier_plan_state(p_session_digest text)
returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('stage',x.stage,'cycle',x.cycle,
  'draft',(select d.response from qualisphere_supplier_portal.supplier_drafts d
   where d.scar_id=x.scar_id and d.tenant_id=x.tenant_id and d.phase='plan' and d.cycle=x.cycle and d.grant_id=x.grant_id and x.stage='plan_pending'),
  'history',coalesce((select jsonb_agg(jsonb_build_object('id',s.id,'cycle',s.cycle,
   'response',s.response_snapshot,'signed_by',s.signed_by,'signer_name',s.signer_name,
   'signature_meaning',s.signature_meaning,'submitted_at',s.submitted_at,'decision',r.decision,
   'supplier_feedback',r.supplier_feedback,'reviewed_at',r.reviewed_at) order by s.cycle desc)
   from qualisphere_supplier_portal.supplier_submissions s
   left join qualisphere_supplier_portal.submission_reviews r on r.submission_id=s.id and r.scar_id=s.scar_id and r.tenant_id=s.tenant_id
   where s.scar_id=x.scar_id and s.tenant_id=x.tenant_id and s.grant_id=x.grant_id and s.phase='plan'),'[]'::jsonb))
 from qualisphere_supplier_portal.plan_session_context(p_session_digest) x
$$;

-- Save or submit a complete snapshot. Serialize against issue/resend,
-- reassignment, logout and review by locking the case, grant and session in order.
create or replace function public.qualisphere_supplier_write_plan(
 p_session_digest text,p_cycle integer,p_response jsonb,p_submit boolean,p_signer_name text,p_attested boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
 x record;
 c qualisphere_supplier_portal.scar_cases;
 response jsonb;
 field text;
 completion date;
 signer text:=nullif(trim(p_signer_name),'');
 submission_id uuid;
begin
 select * into x from qualisphere_supplier_portal.plan_session_context(p_session_digest);
 if not found then raise exception 'Supplier session unavailable.' using errcode='42501'; end if;
 select * into c from qualisphere_supplier_portal.scar_cases where scar_id=x.scar_id and tenant_id=x.tenant_id for update;
 if not found then raise exception 'Supplier session unavailable.' using errcode='42501'; end if;
 perform 1 from qualisphere_supplier_portal.recipient_grants
  where id=x.grant_id and scar_id=c.scar_id and tenant_id=c.tenant_id and revoked_at is null for update;
 if not found then raise exception 'Supplier session unavailable.' using errcode='42501'; end if;
 perform 1 from qualisphere_supplier_portal.sessions
  where token_digest=p_session_digest and grant_id=x.grant_id and revoked_at is null and expires_at>clock_timestamp() for update;
 if not found or not exists(select 1 from qualisphere_supplier_portal.plan_session_context(p_session_digest)) then
  raise exception 'Supplier session unavailable.' using errcode='42501';
 end if;
 if c.stage<>'plan_pending' or p_cycle is distinct from c.plan_cycle then
  raise exception 'Plan is no longer editable. Refresh the SCAR.' using errcode='55000';
 end if;
 if p_submit is null or p_response is null or jsonb_typeof(p_response)<>'object' or octet_length(p_response::text)>50000 then
  raise exception 'Valid plan fields required.' using errcode='22023';
 end if;
 if exists(select 1 from jsonb_object_keys(p_response) as k(key)
  where key not in ('containment_correction','root_cause','corrective_actions','planned_completion_date')) then
  raise exception 'Unknown plan field.' using errcode='22023';
 end if;
 foreach field in array array['containment_correction','root_cause','corrective_actions','planned_completion_date'] loop
  if p_response ? field and jsonb_typeof(p_response->field)<>'string' then
   raise exception 'Plan fields must be text.' using errcode='22023';
  end if;
  if length(coalesce(p_response->>field,''))>6000 then
   raise exception 'Plan field exceeds the maximum length.' using errcode='22023';
  end if;
 end loop;
 response:=jsonb_build_object(
  'containment_correction',trim(coalesce(p_response->>'containment_correction','')),
  'root_cause',trim(coalesce(p_response->>'root_cause','')),
  'corrective_actions',trim(coalesce(p_response->>'corrective_actions','')),
  'planned_completion_date',trim(coalesce(p_response->>'planned_completion_date','')));
 if response->>'planned_completion_date'<>'' then
  if (response->>'planned_completion_date') !~ '^\d{4}-\d{2}-\d{2}$' then
   raise exception 'Enter a valid completion date.' using errcode='22023';
  end if;
  completion:=(response->>'planned_completion_date')::date;
 end if;
 if not p_submit then
  insert into qualisphere_supplier_portal.supplier_drafts(scar_id,tenant_id,grant_id,phase,cycle,response,updated_at)
  values(c.scar_id,c.tenant_id,x.grant_id,'plan',c.plan_cycle,response,now())
  on conflict(scar_id,phase,cycle) do update set grant_id=excluded.grant_id,response=excluded.response,updated_at=excluded.updated_at
   where supplier_drafts.tenant_id=excluded.tenant_id;
  return jsonb_build_object('saved',true,'cycle',c.plan_cycle,'stage',c.stage);
 end if;
 if response->>'containment_correction'='' or response->>'root_cause'='' or response->>'corrective_actions'=''
  or completion is null or completion<current_date then
  raise exception 'Containment/correction, root cause, actions and a current or future completion date are required.' using errcode='22023';
 end if;
 if p_attested is distinct from true or signer is null or length(signer)>200 then
  raise exception 'Signer name and explicit electronic signature confirmation required.' using errcode='22023';
 end if;
 -- The signed contents are inserted only; no API can update or delete this row.
 insert into qualisphere_supplier_portal.supplier_submissions(scar_id,tenant_id,grant_id,phase,cycle,response_snapshot,signed_by,signer_name,signature_meaning)
 values(c.scar_id,c.tenant_id,x.grant_id,'plan',c.plan_cycle,response,x.recipient_email,signer,'Submit supplier corrective action plan')
 returning id into submission_id;
 delete from qualisphere_supplier_portal.supplier_drafts
  where scar_id=c.scar_id and tenant_id=c.tenant_id and phase='plan' and cycle=c.plan_cycle;
 update qualisphere_supplier_portal.scar_cases set stage='plan_review' where scar_id=c.scar_id and tenant_id=c.tenant_id;
 insert into qualisphere_supplier_portal.portal_events(scar_id,tenant_id,actor,event_type,details)
 values(c.scar_id,c.tenant_id,x.recipient_email,'plan_submitted',jsonb_build_object('submission_id',submission_id,'cycle',c.plan_cycle));
 return jsonb_build_object('saved',true,'cycle',c.plan_cycle,'stage','plan_review','submission_id',submission_id);
end $$;

-- Internal projection: authenticated SCAR viewers only, in the selected tenant.
-- Includes review notes; never called by or linked to the external supplier session.
create or replace function public.qualisphere_scar_plan_internal_state(p_tenant_id uuid,p_scar_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 if auth.uid() is null or not (public.qualisphere_scar_permissions(p_tenant_id) @> array['scar.view']::text[])
 or not exists(select 1 from public.scar_permission_activation a where a.tenant_id=p_tenant_id) then
  raise exception 'SCAR view permission required.' using errcode='42501';
 end if;
 select jsonb_build_object('stage',c.stage,'cycle',c.plan_cycle,'implementation_due_date',c.implementation_due_date,
  'history',coalesce((select jsonb_agg(jsonb_build_object('id',s.id,'cycle',s.cycle,'response',s.response_snapshot,
   'signed_by',s.signed_by,'signer_name',s.signer_name,'signature_meaning',s.signature_meaning,'submitted_at',s.submitted_at,
   'decision',r.decision,'supplier_feedback',r.supplier_feedback,'internal_notes',r.internal_notes,
   'reviewed_by',r.reviewed_by,'reviewed_at',r.reviewed_at) order by s.cycle desc)
   from qualisphere_supplier_portal.supplier_submissions s
   left join qualisphere_supplier_portal.submission_reviews r on r.submission_id=s.id and r.scar_id=s.scar_id and r.tenant_id=s.tenant_id
   where s.scar_id=c.scar_id and s.tenant_id=c.tenant_id and s.phase='plan'),'[]'::jsonb))
 into result from qualisphere_supplier_portal.scar_cases c where c.scar_id=p_scar_id and c.tenant_id=p_tenant_id;
 return result;
end $$;

create or replace function public.qualisphere_scar_review_plan(
 p_tenant_id uuid,p_scar_id uuid,p_submission_id uuid,p_decision text,p_supplier_feedback text,p_internal_notes text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
 c qualisphere_supplier_portal.scar_cases;
 s qualisphere_supplier_portal.supplier_submissions;
 actor text;
 perms text[];
 feedback text:=nullif(trim(p_supplier_feedback),'');
 notes text:=nullif(trim(p_internal_notes),'');
 next_stage text;
begin
 if auth.uid() is null or not exists(select 1 from public.scar_permission_activation a where a.tenant_id=p_tenant_id) then
  raise exception 'SCAR workflow unavailable.' using errcode='42501';
 end if;
 select lower(trim(u.email)) into actor from auth.users u where u.id=auth.uid();
 perms:=public.qualisphere_scar_permissions(p_tenant_id);
 if actor is null or not (perms @> array['scar.view','scar.own','scar.review']::text[]) then
  raise exception 'SCAR review permission required.' using errcode='42501';
 end if;
 if p_decision is null or p_decision not in ('accepted','returned') or length(coalesce(feedback,''))>6000 or length(coalesce(notes,''))>6000
  or (p_decision='returned' and feedback is null) then
  raise exception 'Provide a valid review decision and supplier feedback when returning.' using errcode='22023';
 end if;
 select * into c from qualisphere_supplier_portal.scar_cases where scar_id=p_scar_id and tenant_id=p_tenant_id for update;
 if not found or (c.owner_email is distinct from actor and not (perms @> array['scar.coordinate']::text[])) then
  raise exception 'Assigned SCAR Owner or Coordinator required.' using errcode='42501';
 end if;
 if c.stage<>'plan_review' then raise exception 'No plan awaiting review. Refresh the SCAR.' using errcode='55000'; end if;
 select * into s from qualisphere_supplier_portal.supplier_submissions
  where id=p_submission_id and scar_id=c.scar_id and tenant_id=c.tenant_id and phase='plan' and cycle=c.plan_cycle;
 if not found then raise exception 'Current submitted plan required.' using errcode='55000'; end if;
 insert into qualisphere_supplier_portal.submission_reviews(submission_id,scar_id,tenant_id,decision,supplier_feedback,internal_notes,reviewed_by)
 values(s.id,c.scar_id,c.tenant_id,p_decision,feedback,notes,actor);
 if p_decision='accepted' then
  next_stage:='implementation_pending';
  update qualisphere_supplier_portal.scar_cases set stage=next_stage,implementation_due_date=(s.response_snapshot->>'planned_completion_date')::date
   where scar_id=c.scar_id and tenant_id=c.tenant_id;
 else
  next_stage:='plan_pending';
  update qualisphere_supplier_portal.scar_cases set stage=next_stage,plan_cycle=plan_cycle+1
   where scar_id=c.scar_id and tenant_id=c.tenant_id;
 end if;
 insert into qualisphere_supplier_portal.portal_events(scar_id,tenant_id,actor,event_type,details)
 values(c.scar_id,c.tenant_id,actor,'plan_'||p_decision,jsonb_build_object('submission_id',s.id,'cycle',c.plan_cycle));
 return jsonb_build_object('stage',next_stage,'decision',p_decision);
end $$;

-- Use the originating SCAR's manually entered issue summary when its legacy
-- description field is empty. Still expose only the explicitly supplier-visible fields.
create or replace function public.qualisphere_supplier_session_view(p_session_digest text)
returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('scar_number',s.scar_number,'company_name',t.company_name,'supplier_name',s.supplier_name,
 'title',s.title,'description',coalesce(nullif(trim(s.description),''),nullif(trim(s.issue_summary),''),nullif(trim(s.issue_description),'')),
 'severity',s.severity,'stage',c.stage,'plan_due_date',c.plan_due_date,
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

revoke all on function public.qualisphere_supplier_plan_state(text),public.qualisphere_supplier_write_plan(text,integer,jsonb,boolean,text,boolean),
 public.qualisphere_scar_plan_internal_state(uuid,uuid),public.qualisphere_scar_review_plan(uuid,uuid,uuid,text,text,text),
 public.qualisphere_supplier_session_view(text) from public,anon,authenticated,service_role;
grant execute on function public.qualisphere_supplier_plan_state(text),public.qualisphere_supplier_write_plan(text,integer,jsonb,boolean,text,boolean),
 public.qualisphere_supplier_session_view(text) to service_role;
grant execute on function public.qualisphere_scar_plan_internal_state(uuid,uuid),public.qualisphere_scar_review_plan(uuid,uuid,uuid,text,text,text) to authenticated;

commit;
