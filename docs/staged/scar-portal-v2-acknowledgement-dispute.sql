-- SCAR acknowledgement and dispute governance. Preserve all historical
-- signed submissions, recipients and current cases. New submissions require
-- supplier acknowledgement and a named accountable supplier owner.
begin;
alter table qualisphere_supplier_portal.scar_cases
 add column withdrawal_submission_id uuid,
 add constraint scar_withdrawal_submission_fk foreign key(withdrawal_submission_id,scar_id,tenant_id)
 references qualisphere_supplier_portal.supplier_submissions(id,scar_id,tenant_id),
 add constraint scar_withdrawal_terminal check(withdrawal_submission_id is null or
  (workflow_version=2 and stage='closed' and closed_at is not null and closed_by is not null)),
 drop constraint scar_v2_stage_deadlines,
 add constraint scar_v2_stage_deadlines check(workflow_version=1 or stage='draft'
  or (withdrawal_submission_id is not null and stage='closed' and initial_response_due_date is not null and issued_at is not null and closed_at is not null and closed_by is not null)
  or (initial_response_due_date is not null and issued_at is not null
   and (stage in ('v2_initial_pending','v2_initial_review') or investigation_due_date is not null)
   and (stage in ('v2_initial_pending','v2_initial_review','v2_investigation_pending','v2_investigation_review') or implementation_due_date is not null)
   and (stage not in ('v2_implementation_pending','v2_implementation_review','v2_supplier_effectiveness_pending','v2_customer_effectiveness_pending','v2_closure_review','closed')
    or (agreed_effectiveness_id is not null and effectiveness_due_date is not null))
   and (stage<>'closed' or (closed_at is not null and closed_by is not null))));
alter table qualisphere_supplier_portal.submission_reviews
 drop constraint submission_reviews_decision_check,
 add constraint submission_reviews_decision_check check(decision in ('accepted','returned','withdrawn')),
 drop constraint submission_reviews_check,
 add constraint submission_reviews_check check(decision='accepted' or nullif(trim(supplier_feedback),'') is not null),
 add constraint scar_withdrawal_review_check check(decision<>'withdrawn' or (next_due_date is null and signature_meaning is not null));
alter table qualisphere_supplier_portal.supplier_notifications
 drop constraint supplier_notifications_kind_check,
 add constraint supplier_notifications_kind_check check(kind in
 ('plan_returned','plan_accepted','implementation_returned','implementation_accepted','effectiveness_ineffective','closure_rework','closed','withdrawn','deadline_reminder',
 'v2_initial_returned','v2_initial_accepted','v2_investigation_returned','v2_investigation_accepted','v2_effectiveness_agreement_proposed',
 'v2_effectiveness_agreement_accepted','v2_implementation_returned','v2_implementation_accepted','v2_effectiveness_ineffective','v2_closure_rework'));

create or replace function public.qualisphere_supplier_write_v2_response(p_session_digest text,p_phase text,p_cycle integer,p_response jsonb,p_submit boolean,p_signer_name text,p_attested boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare x record; c qualisphere_supplier_portal.scar_cases; fields text[]; field text;
 cleaned jsonb:='{}'::jsonb; value text; due date; proposed date; signer text:=nullif(trim(p_signer_name),''); sid uuid; next_stage text;
begin
 select * into x from qualisphere_supplier_portal.lock_response_context(p_session_digest);
 select * into c from qualisphere_supplier_portal.scar_cases where scar_id=x.out_scar and tenant_id=x.out_tenant;
 if not qualisphere_supplier_portal.v2_response_editable(c.scar_id,c.tenant_id,p_phase,p_cycle) then
  raise exception 'Response is no longer editable. Refresh the SCAR.' using errcode='55000'; end if;
 if p_phase='initial_response' then
  fields:=array['supplier_decision','supplier_owner_name','supplier_owner_email','dispute_rationale','containment','immediate_correction','affected_scope']; due:=c.initial_response_due_date; next_stage:='v2_initial_review';
 elsif p_phase='investigation' then
  fields:=array['investigation','root_cause','corrective_actions','proposed_completion_date']; due:=c.investigation_due_date; next_stage:='v2_investigation_review';
 else raise exception 'Unknown response phase.' using errcode='22023'; end if;
 if p_submit is null or p_response is null or jsonb_typeof(p_response)<>'object' or octet_length(p_response::text)>50000
 or exists(select 1 from jsonb_object_keys(p_response) k(key) where not(key=any(fields))) then
  raise exception 'Valid response fields required.' using errcode='22023'; end if;
 foreach field in array fields loop
  if p_response ? field and jsonb_typeof(p_response->field)<>'string' then raise exception 'Response fields must be text.' using errcode='22023'; end if;
  value:=trim(coalesce(p_response->>field,''));
  if length(value)>6000 or (p_submit and p_phase='investigation' and value='') then raise exception 'Complete required response fields.' using errcode='22023'; end if;
  cleaned:=cleaned||jsonb_build_object(field,value);
 end loop;
 if p_phase='initial_response' then
  if cleaned->>'supplier_decision' not in ('','accepted','disputed')
   or length(cleaned->>'supplier_owner_name')>200 or length(cleaned->>'supplier_owner_email')>254
   or (cleaned->>'supplier_owner_email'<>'' and cleaned->>'supplier_owner_email' !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$') then
   raise exception 'Valid supplier decision and owner contact required.' using errcode='22023'; end if;
  cleaned:=jsonb_set(cleaned,'{supplier_owner_email}',to_jsonb(lower(cleaned->>'supplier_owner_email')));
  if cleaned->>'supplier_decision'='accepted' then cleaned:=jsonb_set(cleaned,'{dispute_rationale}','""'::jsonb);end if;
  if p_submit and (cleaned->>'supplier_decision'='' or cleaned->>'supplier_owner_name'='' or cleaned->>'supplier_owner_email'=''
    or (cleaned->>'supplier_decision'='disputed' and cleaned->>'dispute_rationale'='')
    or (cleaned->>'supplier_decision'='accepted' and (cleaned->>'containment'='' or cleaned->>'immediate_correction'='' or cleaned->>'affected_scope'=''))) then
   raise exception 'Acknowledgement, supplier owner and required response or dispute rationale must be completed.' using errcode='22023';end if;
 end if;
 if p_phase='investigation' and cleaned->>'proposed_completion_date'<>'' then
  if (cleaned->>'proposed_completion_date') !~ '^\d{4}-\d{2}-\d{2}$' then raise exception 'Valid proposed completion date required.' using errcode='22023'; end if;
  proposed:=(cleaned->>'proposed_completion_date')::date;
  if p_submit and proposed<current_date then raise exception 'Proposed completion date must be current or future.' using errcode='22023'; end if;
 end if;
 if not p_submit then
  insert into qualisphere_supplier_portal.supplier_drafts(scar_id,tenant_id,grant_id,phase,cycle,response,updated_at)
  values(c.scar_id,c.tenant_id,x.out_grant,p_phase,p_cycle,cleaned,now())
  on conflict(scar_id,phase,cycle) do update set grant_id=excluded.grant_id,response=excluded.response,updated_at=excluded.updated_at
  where supplier_drafts.tenant_id=excluded.tenant_id;
  return jsonb_build_object('saved',true,'stage',c.stage,'cycle',p_cycle);
 end if;
 if p_attested is distinct from true or signer is null or length(signer)>200 then
  raise exception 'Signer name and electronic signature confirmation required.' using errcode='22023'; end if;
 -- Late responses are allowed. Preserve the due date in the signed record.
 -- Existing triggers serialize evidence, reject incomplete uploads and link
 -- ready attachments to the immutable snapshot in this same transaction.
 insert into qualisphere_supplier_portal.supplier_submissions(scar_id,tenant_id,grant_id,phase,cycle,response_snapshot,signed_by,signer_name,signature_meaning,response_due_date)
 values(c.scar_id,c.tenant_id,x.out_grant,p_phase,p_cycle,cleaned,x.out_email,signer,
 case when p_phase='initial_response' and cleaned->>'supplier_decision'='disputed' then 'Electronically dispute SCAR with documented justification' when p_phase='initial_response' then 'Accept SCAR and submit initial supplier response' else 'Submit investigation and corrective action proposal' end,due) returning id into sid;
 delete from qualisphere_supplier_portal.supplier_drafts where scar_id=c.scar_id and tenant_id=c.tenant_id and grant_id=x.out_grant and phase=p_phase and cycle=p_cycle;
 update qualisphere_supplier_portal.scar_cases set stage=next_stage where scar_id=c.scar_id and tenant_id=c.tenant_id;
 insert into qualisphere_supplier_portal.portal_events(scar_id,tenant_id,actor,event_type,details)
 values(c.scar_id,c.tenant_id,x.out_email,'v2_'||p_phase||'_submitted',jsonb_build_object('submission_id',sid,'cycle',p_cycle,'due_date',due));
 return jsonb_build_object('saved',true,'stage',next_stage,'cycle',p_cycle,'submission_id',sid);
end $$;

create or replace function public.qualisphere_scar_review_v2_response(p_tenant_id uuid,p_scar_id uuid,p_submission_id uuid,p_decision text,p_next_due_date date,p_supplier_feedback text,p_internal_notes text,p_attested boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare c qualisphere_supplier_portal.scar_cases; s qualisphere_supplier_portal.supplier_submissions;
 record_row public.scars; stamp timestamptz:=now(); disputed boolean; actor text; perms text[]; response_phase text; response_cycle integer; next_stage text; meaning text;
 feedback text:=nullif(trim(p_supplier_feedback),''); notes text:=nullif(trim(p_internal_notes),'');
begin
 if auth.uid() is null or not exists(select 1 from public.scar_permission_activation a where a.tenant_id=p_tenant_id) then
  raise exception 'SCAR workflow unavailable.' using errcode='42501'; end if;
 select lower(trim(u.email)) into actor from auth.users u where u.id=auth.uid();
 perms:=public.qualisphere_scar_permissions(p_tenant_id);
 if actor is null or not coalesce(perms @> array['scar.view','scar.own','scar.review']::text[],false) then
  raise exception 'SCAR review permission required.' using errcode='42501'; end if;
 if p_decision is null or p_decision not in ('accepted','returned','withdrawn') or p_attested is distinct from true
 or (p_decision<>'withdrawn' and (p_next_due_date is null or not isfinite(p_next_due_date) or p_next_due_date<current_date))
 or (p_decision='withdrawn' and p_next_due_date is not null) or length(coalesce(feedback,''))>6000
 or length(coalesce(notes,''))>6000 or (p_decision in ('returned','withdrawn') and feedback is null) then
  raise exception 'Signed decision, current or future Due By, and return feedback when applicable are required.' using errcode='22023'; end if;
 -- Public register then case lock, consistent with all terminal writes.
 select * into record_row from public.scars where id=p_scar_id and tenant_id=p_tenant_id for update;
 if not found or not record_row.portal_managed or lower(coalesce(record_row.status,''))='closed' or lower(coalesce(record_row.scar_status,''))='closed' then
  raise exception 'Open portal-managed SCAR required.' using errcode='42501';end if;
 select * into c from qualisphere_supplier_portal.scar_cases where scar_id=p_scar_id and tenant_id=p_tenant_id for update;
 if not found or c.workflow_version<>2 or (c.owner_email is distinct from actor and not (perms @> array['scar.coordinate']::text[])) then
  raise exception 'Assigned V2 SCAR Owner or Coordinator required.' using errcode='42501'; end if;
 if c.stage='v2_initial_review' then response_phase:='initial_response';response_cycle:=c.initial_response_cycle;
 elsif c.stage='v2_investigation_review' then response_phase:='investigation';response_cycle:=c.investigation_cycle;
 else raise exception 'No current response awaiting review.' using errcode='55000'; end if;
 select * into s from qualisphere_supplier_portal.supplier_submissions where id=p_submission_id and scar_id=c.scar_id and tenant_id=c.tenant_id
  and supplier_submissions.phase=response_phase and supplier_submissions.cycle=response_cycle;
 if not found then raise exception 'Current signed submission required.' using errcode='55000'; end if;
 disputed:=response_phase='initial_response' and coalesce(s.response_snapshot->>'supplier_decision','')='disputed';
 if disputed and p_decision='accepted' then raise exception 'A disputed SCAR cannot advance to investigation.' using errcode='55000';end if;
 if p_decision='withdrawn' and (not disputed or not (perms @> array['scar.approve']::text[])) then
  raise exception 'Withdrawal requires a signed dispute and SCAR approval permission.' using errcode='42501';end if;
 meaning:=case when p_decision='withdrawn' then 'Accept supplier dispute and withdraw SCAR' when p_decision='returned' and disputed then 'Uphold SCAR and return for initial response' when p_decision='returned' then 'Return supplier response for revision' when response_phase='initial_response' then 'Accept initial supplier response' else 'Approve corrective action proposal' end;
 insert into qualisphere_supplier_portal.submission_reviews(submission_id,scar_id,tenant_id,decision,supplier_feedback,internal_notes,reviewed_by,next_due_date,signature_meaning)
 values(s.id,c.scar_id,c.tenant_id,p_decision,feedback,notes,actor,p_next_due_date,meaning);
 if p_decision='withdrawn' then
  next_stage:='closed';
  -- Terminal marker distinguishes withdrawal from successful effectiveness closure.
  update qualisphere_supplier_portal.scar_cases set stage=next_stage,withdrawal_submission_id=s.id,closed_at=stamp,closed_by=actor
   where scar_id=c.scar_id and tenant_id=c.tenant_id;
  insert into qualisphere_supplier_portal.closure_write_context(transaction_id,scar_id,tenant_id,actor_id) values(txid_current(),c.scar_id,c.tenant_id,auth.uid());
  update public.scars set status='closed',scar_status='closed',closed_by=actor,closed_at=stamp,updated_at=stamp where id=c.scar_id and tenant_id=c.tenant_id;
  if not found then raise exception 'SCAR register withdrawal failed.' using errcode='55000';end if;
  delete from qualisphere_supplier_portal.closure_write_context where transaction_id=txid_current() and scar_id=c.scar_id and actor_id=auth.uid();
 elsif response_phase='initial_response' then
  if p_decision='accepted' then
   next_stage:='v2_investigation_pending';
   update qualisphere_supplier_portal.scar_cases set stage=next_stage,investigation_due_date=p_next_due_date where scar_id=c.scar_id and tenant_id=c.tenant_id;
  else
   next_stage:='v2_initial_pending';
   update qualisphere_supplier_portal.scar_cases set stage=next_stage,initial_response_cycle=initial_response_cycle+1,initial_response_due_date=p_next_due_date where scar_id=c.scar_id and tenant_id=c.tenant_id;
  end if;
 elsif p_decision='accepted' then
  -- Deliberately NOT implementation: the supplier must propose effectiveness
  -- verification and both parties must agree before implementation can begin.
  next_stage:='v2_effectiveness_proposal_pending';
  update qualisphere_supplier_portal.scar_cases set stage=next_stage,implementation_due_date=p_next_due_date where scar_id=c.scar_id and tenant_id=c.tenant_id;
 else
  next_stage:='v2_investigation_pending';
  update qualisphere_supplier_portal.scar_cases set stage=next_stage,investigation_cycle=investigation_cycle+1,investigation_due_date=p_next_due_date where scar_id=c.scar_id and tenant_id=c.tenant_id;
 end if;
 insert into qualisphere_supplier_portal.portal_events(scar_id,tenant_id,actor,event_type,details)
 values(c.scar_id,c.tenant_id,actor,'v2_'||response_phase||'_'||p_decision,jsonb_build_object('submission_id',s.id,'cycle',response_cycle,'next_due_date',p_next_due_date));
 return jsonb_build_object('stage',next_stage,'decision',p_decision);
end $$;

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
 select jsonb_build_object('owner_email',c.owner_email,'stage',c.stage,'withdrawn',c.withdrawal_submission_id is not null,'workflow_version',coalesce(c.workflow_version,case when v.scar_id is not null then 2 else 1 end),'current_deadline',ctx.deadline,'current_responsible',coalesce(ctx.responsible,'internal'),'current_overdue',coalesce(ctx.deadline<current_date,false),'initial_response_due_date',c.initial_response_due_date,'investigation_due_date',c.investigation_due_date,'plan_due_date',c.plan_due_date,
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
 'severity',s.severity,'stage',c.stage,'withdrawn',c.withdrawal_submission_id is not null,'workflow_version',c.workflow_version,'initial_response_due_date',c.initial_response_due_date,'investigation_due_date',c.investigation_due_date,'plan_due_date',c.plan_due_date,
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

create or replace function public.qualisphere_scar_register_state(p_tenant_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 if auth.uid() is null or not exists(select 1 from public.scar_permission_activation a where a.tenant_id=p_tenant_id)
 or not coalesce(public.qualisphere_scar_permissions(p_tenant_id) @> array['scar.view']::text[],false) then return '[]'::jsonb;end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',s.id,'stage',case when c.withdrawal_submission_id is not null then 'withdrawn' else coalesce(c.stage,'draft') end,
 'workflow_version',coalesce(c.workflow_version,case when v.scar_id is not null then 2 else 1 end),
 'responsible',coalesce(ctx.responsible,'internal'),'deadline',ctx.deadline,'overdue',coalesce(ctx.deadline<current_date,false))),'[]'::jsonb) into result
 from public.scars s left join qualisphere_supplier_portal.scar_cases c on c.scar_id=s.id and c.tenant_id=s.tenant_id
 left join qualisphere_supplier_portal.scar_v2_initiated v on v.scar_id=s.id and v.tenant_id=s.tenant_id
 left join lateral qualisphere_supplier_portal.scar_stage_context(c) ctx on true
 where s.tenant_id=p_tenant_id and s.portal_managed;
 return result;
end $$;

create or replace function public.qualisphere_scar_v2_metrics(p_tenant_id uuid)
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
  'closed_count',(select count(*) from cases where stage='closed' and withdrawal_submission_id is null),
  'withdrawn_count',(select count(*) from cases where withdrawal_submission_id is not null),
  'average_closure_days',(select round(avg(extract(epoch from (closed_at-issued_at))/86400)::numeric,1) from cases where stage='closed' and withdrawal_submission_id is null and issued_at is not null and closed_at is not null),
  'supplier_pending_count',(select count(*) from cases where responsible='supplier'),
  'supplier_overdue_count',(select count(*) from cases where responsible='supplier' and deadline<current_date),
  'internal_overdue_count',(select count(*) from cases where responsible='internal' and deadline<current_date),
  'phases',(select jsonb_agg(jsonb_build_object('phase',p.phase,'signed_count',coalesce(sc.signed_count,0),'on_time_count',coalesce(sc.on_time_count,0),'late_count',coalesce(sc.late_count,0),'pending_count',coalesce(pn.pending_count,0),'overdue_count',coalesce(pn.overdue_count,0)) order by case p.phase when 'initial_response' then 1 when 'investigation' then 2 when 'v2_implementation' then 3 else 4 end)
    from phases p left join signed_cycles sc on sc.phase=p.phase left join pending pn on pn.stage=p.stage),
  'supplier_counts',(select coalesce(jsonb_agg(to_jsonb(sp) order by sp.id),'[]'::jsonb) from supplier_counts sp)
 ) into result;
 return result;
end $$;

create or replace function qualisphere_supplier_portal.route_v2_scar_event(e qualisphere_supplier_portal.portal_events)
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
  when 'v2_initial_response_withdrawn' then 'withdrawn'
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
 if email_kind is not null and (ctx.responsible='supplier' or (email_kind in ('closed','withdrawn') and c.stage='closed')) then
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
  when 'v2_initial_response_withdrawn' then 'SCAR withdrawn following review of supplier dispute'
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

create or replace function qualisphere_supplier_portal.notification_current(n qualisphere_supplier_portal.supplier_notifications)
returns boolean language sql stable set search_path='' as $$
 select exists(select 1 from qualisphere_supplier_portal.scar_cases c
  join qualisphere_supplier_portal.recipient_grants g on g.id=(n).grant_id and g.scar_id=c.scar_id and g.tenant_id=c.tenant_id and g.revoked_at is null
  join public.tenants t on t.id=c.tenant_id and t.status='active'
  cross join lateral qualisphere_supplier_portal.scar_stage_context(c) ctx
  where c.scar_id=(n).scar_id and c.tenant_id=(n).tenant_id and c.stage=(n).expected_stage
  and (n).expected_cycle=ctx.cycle
  and (case when c.workflow_version=2 then
    ((ctx.responsible='supplier' and (n).kind not in ('closed','withdrawn') and (n).due_date is not distinct from ctx.deadline
      and ((n).kind<>'deadline_reminder' or ctx.deadline is not null))
    or (c.stage='closed' and (n).due_date is null and (((n).kind='closed' and c.withdrawal_submission_id is null) or ((n).kind='withdrawn' and c.withdrawal_submission_id is not null))))
   else ((n).kind<>'deadline_reminder' or (ctx.responsible='supplier' and (n).due_date=ctx.deadline)) end)
  and exists(select 1 from public.scar_permission_activation a where a.tenant_id=c.tenant_id)
  and exists(select 1 from public.tenant_module_access m where m.tenant_id=c.tenant_id and m.module_code='scar' and m.is_enabled))
$$;


-- Preserve preexisting explicit grants; no private tables become browser-readable.
revoke all on function public.qualisphere_supplier_write_v2_response(text,text,integer,jsonb,boolean,text,boolean) from public,anon,authenticated,service_role;
grant execute on function public.qualisphere_supplier_write_v2_response(text,text,integer,jsonb,boolean,text,boolean) to service_role;
revoke all on function public.qualisphere_scar_review_v2_response(uuid,uuid,uuid,text,date,text,text,boolean) from public,anon,authenticated,service_role;
grant execute on function public.qualisphere_scar_review_v2_response(uuid,uuid,uuid,text,date,text,text,boolean) to authenticated;
commit;
