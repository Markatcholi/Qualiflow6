-- Enhanced SCAR phase 4A: signed implementation and supplier effectiveness
-- results. No activation. V1 cases and their evidence/history are unchanged.
begin;
alter table qualisphere_supplier_portal.scar_cases
 add column supplier_effectiveness_cycle integer not null default 1 check(supplier_effectiveness_cycle>0),
 drop constraint scar_cases_stage_check,
 add constraint scar_cases_stage_check check(
  (workflow_version=1 and stage in ('draft','plan_pending','plan_review','implementation_pending','implementation_review','effectiveness_pending','closure_review','closed'))
  or (workflow_version=2 and stage in ('draft','v2_initial_pending','v2_initial_review','v2_investigation_pending','v2_investigation_review',
   'v2_effectiveness_proposal_pending','v2_effectiveness_proposal_review','v2_effectiveness_agreement_pending','v2_effectiveness_agreement_review',
   'v2_implementation_pending','v2_implementation_review','v2_supplier_effectiveness_pending','v2_customer_effectiveness_pending'))),
 drop constraint scar_v2_stage_deadlines,
 add constraint scar_v2_stage_deadlines check(workflow_version=1 or stage='draft'
  or (initial_response_due_date is not null and issued_at is not null
   and (stage in ('v2_initial_pending','v2_initial_review') or investigation_due_date is not null)
   and (stage in ('v2_initial_pending','v2_initial_review','v2_investigation_pending','v2_investigation_review') or implementation_due_date is not null)
   and (stage not in ('v2_implementation_pending','v2_implementation_review','v2_supplier_effectiveness_pending','v2_customer_effectiveness_pending')
    or (agreed_effectiveness_id is not null and effectiveness_due_date is not null))));
alter table qualisphere_supplier_portal.supplier_drafts drop constraint supplier_drafts_phase_check,
 add constraint supplier_drafts_phase_check check(phase in ('plan','implementation','initial_response','investigation','effectiveness_proposal','v2_implementation','supplier_effectiveness'));
alter table qualisphere_supplier_portal.supplier_submissions drop constraint supplier_submissions_phase_check,
 add constraint supplier_submissions_phase_check check(phase in ('plan','implementation','initial_response','investigation','effectiveness_proposal','v2_implementation','supplier_effectiveness')),
 add column effectiveness_agreement_id uuid,
 add column v2_implementation_submission_id uuid,
 add constraint scar_v2_delivery_agreement_fk foreign key(effectiveness_agreement_id,scar_id,tenant_id)
  references qualisphere_supplier_portal.v2_effectiveness_agreements(id,scar_id,tenant_id),
 add constraint scar_v2_delivery_implementation_fk foreign key(v2_implementation_submission_id,scar_id,tenant_id)
  references qualisphere_supplier_portal.supplier_submissions(id,scar_id,tenant_id),
 add constraint scar_v2_delivery_binding check(
  (phase not in ('v2_implementation','supplier_effectiveness') and effectiveness_agreement_id is null and v2_implementation_submission_id is null)
  or (phase='v2_implementation' and effectiveness_agreement_id is not null and v2_implementation_submission_id is null and response_due_date is not null and signer_name is not null and jsonb_array_length(evidence_manifest)>0)
  or (phase='supplier_effectiveness' and effectiveness_agreement_id is not null and v2_implementation_submission_id is not null and response_due_date is not null and signer_name is not null and jsonb_array_length(evidence_manifest)>0));
alter table qualisphere_supplier_portal.submission_reviews add column v2_return_to text check(v2_return_to in ('implementation','investigation')),
 add column v2_next_stage text;
alter table qualisphere_supplier_portal.supplier_attachments drop constraint supplier_attachments_phase_check,
 add constraint supplier_attachments_phase_check check(phase in ('plan','implementation','initial_response','investigation','effectiveness_proposal','v2_implementation','supplier_effectiveness'));
create index scar_v2_delivery_agreement on qualisphere_supplier_portal.supplier_submissions(effectiveness_agreement_id) where effectiveness_agreement_id is not null;
create index scar_v2_delivery_implementation on qualisphere_supplier_portal.supplier_submissions(v2_implementation_submission_id) where v2_implementation_submission_id is not null;

-- Preserve one exact accepted implementation and one separate supplier result
-- for the current cycles and accepted agreement. Phase 4B uses these gates.
create function qualisphere_supplier_portal.v2_accepted_implementation(p_scar uuid,p_tenant uuid)
returns uuid language sql stable set search_path='' as $$
 select s.id from qualisphere_supplier_portal.scar_cases c
 join qualisphere_supplier_portal.supplier_submissions s on s.scar_id=c.scar_id and s.tenant_id=c.tenant_id and s.phase='v2_implementation' and s.cycle=c.implementation_cycle
 join qualisphere_supplier_portal.submission_reviews r on r.submission_id=s.id and r.scar_id=s.scar_id and r.tenant_id=s.tenant_id and r.decision='accepted'
 where c.scar_id=p_scar and c.tenant_id=p_tenant and c.workflow_version=2
 and s.effectiveness_agreement_id=qualisphere_supplier_portal.v2_agreed_effectiveness(c.scar_id,c.tenant_id)
 and s.response_due_date=c.implementation_due_date and jsonb_array_length(s.evidence_manifest)>0
$$;
create function qualisphere_supplier_portal.v2_current_supplier_result(p_scar uuid,p_tenant uuid)
returns uuid language sql stable set search_path='' as $$
 select s.id from qualisphere_supplier_portal.scar_cases c
 join qualisphere_supplier_portal.supplier_submissions s on s.scar_id=c.scar_id and s.tenant_id=c.tenant_id and s.phase='supplier_effectiveness' and s.cycle=c.supplier_effectiveness_cycle
 where c.scar_id=p_scar and c.tenant_id=p_tenant and c.workflow_version=2
 and s.effectiveness_agreement_id=qualisphere_supplier_portal.v2_agreed_effectiveness(c.scar_id,c.tenant_id)
 and s.v2_implementation_submission_id=qualisphere_supplier_portal.v2_accepted_implementation(c.scar_id,c.tenant_id)
 and s.response_due_date=c.effectiveness_due_date and jsonb_array_length(s.evidence_manifest)>0
$$;
revoke all on function qualisphere_supplier_portal.v2_accepted_implementation(uuid,uuid),qualisphere_supplier_portal.v2_current_supplier_result(uuid,uuid)
 from public,anon,authenticated,service_role;

-- Existing service-only evidence endpoints use this common private editable
-- phase predicate. The new stages require a current accepted agreement; the
-- supplier results additionally require accepted implementation evidence.
create or replace function qualisphere_supplier_portal.v2_response_editable(p_scar uuid,p_tenant uuid,p_phase text,p_cycle integer)
returns boolean language sql stable set search_path='' as $$
 select exists(select 1 from qualisphere_supplier_portal.scar_cases c
 where c.scar_id=p_scar and c.tenant_id=p_tenant and c.workflow_version=2 and
 ((p_phase='initial_response' and c.stage='v2_initial_pending' and c.initial_response_cycle=p_cycle)
 or (p_phase='investigation' and c.stage='v2_investigation_pending' and c.investigation_cycle=p_cycle)
 or (p_phase='effectiveness_proposal' and c.stage='v2_effectiveness_proposal_pending' and c.effectiveness_proposal_cycle=p_cycle)
 or (p_phase='v2_implementation' and c.stage='v2_implementation_pending' and c.implementation_cycle=p_cycle
  and qualisphere_supplier_portal.v2_agreed_effectiveness(c.scar_id,c.tenant_id) is not null)
 or (p_phase='supplier_effectiveness' and c.stage='v2_supplier_effectiveness_pending' and c.supplier_effectiveness_cycle=p_cycle
  and qualisphere_supplier_portal.v2_accepted_implementation(c.scar_id,c.tenant_id) is not null)))
$$;
revoke all on function qualisphere_supplier_portal.v2_response_editable(uuid,uuid,text,integer) from public,anon,authenticated,service_role;

-- The existing evidence trigger captures the immutable SHA-256 manifest before
-- insert, blocks pending uploads, and links files via its existing AFTER trigger.
create or replace function qualisphere_supplier_portal.capture_evidence_manifest()
returns trigger language plpgsql set search_path='' as $$
begin
 perform 1 from qualisphere_supplier_portal.scar_cases c where c.scar_id=new.scar_id and c.tenant_id=new.tenant_id for update;
 if exists(select 1 from qualisphere_supplier_portal.supplier_attachments a where a.scar_id=new.scar_id and a.tenant_id=new.tenant_id and a.grant_id=new.grant_id
   and a.phase=new.phase and a.cycle=new.cycle and a.state='pending' and a.created_at>=clock_timestamp()-interval '15 minutes') then
  raise exception 'Finish or remove pending evidence before signing.' using errcode='55000';
 end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',a.id,'name',a.original_name,'media_type',a.media_type,'byte_size',a.byte_size,'sha256',a.sha256) order by a.created_at),'[]'::jsonb)
 into new.evidence_manifest from qualisphere_supplier_portal.supplier_attachments a
 where a.scar_id=new.scar_id and a.tenant_id=new.tenant_id and a.grant_id=new.grant_id
 and a.phase=new.phase and a.cycle=new.cycle and a.state='ready' and a.submission_id is null;
 if new.phase='implementation' and jsonb_array_length(new.evidence_manifest)=0 then
  raise exception 'At least one implementation evidence file is required.' using errcode='22023';
 elsif new.phase in ('v2_implementation','supplier_effectiveness') and jsonb_array_length(new.evidence_manifest)=0 then
  raise exception 'At least one objective evidence file is required.' using errcode='22023';
 end if;
 return new;
end $$;
revoke all on function qualisphere_supplier_portal.capture_evidence_manifest() from public,anon,authenticated,service_role;

-- Rework helpers run only inside already-authorized signed review/verification
-- transactions. Lock the case and increment downstream cycles without erasing
-- any signed history. A changed implementation deadline invalidates the exact
-- agreement, so it must go through a fresh proposal and both signatures.
create function qualisphere_supplier_portal.v2_restart_implementation(p_scar uuid,p_tenant uuid,p_due date)
returns text language plpgsql set search_path='' as $$
declare c qualisphere_supplier_portal.scar_cases; next_stage text;
begin
 select * into c from qualisphere_supplier_portal.scar_cases where scar_id=p_scar and tenant_id=p_tenant and workflow_version=2 for update;
 if not found or qualisphere_supplier_portal.v2_agreed_effectiveness(p_scar,p_tenant) is null
 or p_due is null or not isfinite(p_due) or p_due<current_date then
  raise exception 'Current agreement and revised implementation Due By required.' using errcode='55000'; end if;
 if p_due is distinct from c.implementation_due_date then
  next_stage:='v2_effectiveness_proposal_pending';
  update qualisphere_supplier_portal.scar_cases set stage=next_stage,implementation_due_date=p_due,
   effectiveness_proposal_cycle=effectiveness_proposal_cycle+1,effectiveness_agreement_version=effectiveness_agreement_version+1,
   agreed_effectiveness_id=null,effectiveness_due_date=null,
   implementation_cycle=implementation_cycle+1,supplier_effectiveness_cycle=supplier_effectiveness_cycle+1,
   effectiveness_cycle=effectiveness_cycle+1,closure_cycle=closure_cycle+1,effectiveness_owner_email=null,closure_approver_email=null,closure_due_date=null
  where scar_id=p_scar and tenant_id=p_tenant;
 else
  next_stage:='v2_implementation_pending';
  update qualisphere_supplier_portal.scar_cases set stage=next_stage,
   implementation_cycle=implementation_cycle+1,supplier_effectiveness_cycle=supplier_effectiveness_cycle+1,
   effectiveness_cycle=effectiveness_cycle+1,closure_cycle=closure_cycle+1,effectiveness_owner_email=null,closure_approver_email=null,closure_due_date=null
  where scar_id=p_scar and tenant_id=p_tenant;
 end if;
 return next_stage;
end $$;
create function qualisphere_supplier_portal.v2_restart_investigation(p_scar uuid,p_tenant uuid,p_due date)
returns text language plpgsql set search_path='' as $$
begin
 if p_due is null or not isfinite(p_due) or p_due<current_date then raise exception 'Revised investigation Due By required.' using errcode='22023'; end if;
 update qualisphere_supplier_portal.scar_cases set stage='v2_investigation_pending',investigation_due_date=p_due,
  investigation_cycle=investigation_cycle+1,effectiveness_proposal_cycle=effectiveness_proposal_cycle+1,
  effectiveness_agreement_version=effectiveness_agreement_version+1,implementation_cycle=implementation_cycle+1,
  supplier_effectiveness_cycle=supplier_effectiveness_cycle+1,effectiveness_cycle=effectiveness_cycle+1,closure_cycle=closure_cycle+1,
  implementation_due_date=null,agreed_effectiveness_id=null,effectiveness_due_date=null,
  effectiveness_owner_email=null,closure_approver_email=null,closure_due_date=null
 where scar_id=p_scar and tenant_id=p_tenant and workflow_version=2;
 if not found then raise exception 'V2 SCAR required.' using errcode='55000'; end if;
 return 'v2_investigation_pending';
end $$;
revoke all on function qualisphere_supplier_portal.v2_restart_implementation(uuid,uuid,date),qualisphere_supplier_portal.v2_restart_investigation(uuid,uuid,date)
 from public,anon,authenticated,service_role;

create function public.qualisphere_supplier_write_v2_delivery(p_session_digest text,p_phase text,p_cycle integer,p_response jsonb,p_submit boolean,p_signer_name text,p_attested boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare x record; c qualisphere_supplier_portal.scar_cases; current_agreement_id uuid; implementation_id uuid; sid uuid; fields text[];
 field text; value text; cleaned jsonb:='{}'::jsonb; date_key text; actual date; earliest date; due date; next_stage text; meaning text;
 signer text:=nullif(trim(p_signer_name),'');
begin
 select * into x from qualisphere_supplier_portal.lock_response_context(p_session_digest);
 select * into c from qualisphere_supplier_portal.scar_cases where scar_id=x.out_scar and tenant_id=x.out_tenant;
 if p_phase is null or p_phase not in ('v2_implementation','supplier_effectiveness') or not qualisphere_supplier_portal.v2_response_editable(c.scar_id,c.tenant_id,p_phase,p_cycle) then
  raise exception 'Response not editable. Refresh the SCAR.' using errcode='55000'; end if;
 current_agreement_id:=qualisphere_supplier_portal.v2_agreed_effectiveness(c.scar_id,c.tenant_id);
 if current_agreement_id is null then raise exception 'Current signed effectiveness agreement required.' using errcode='55000'; end if;
 if p_phase='v2_implementation' then
  fields:=array['implemented_actions','actual_completion_date','evidence_summary']; date_key:='actual_completion_date';
  select d.signed_at::date into earliest from qualisphere_supplier_portal.v2_effectiveness_agreement_decisions d where d.agreement_id=current_agreement_id and d.scar_id=c.scar_id and d.tenant_id=c.tenant_id and d.decision='accepted';
  due:=c.implementation_due_date;next_stage:='v2_implementation_review';meaning:='Submit completed corrective actions and objective implementation evidence';
 else
  fields:=array['actual_check_date','measured_results','outcome','evidence_summary'];date_key:='actual_check_date';
  implementation_id:=qualisphere_supplier_portal.v2_accepted_implementation(c.scar_id,c.tenant_id);
  select (s.response_snapshot->>'actual_completion_date')::date into earliest from qualisphere_supplier_portal.supplier_submissions s where s.id=implementation_id and s.scar_id=c.scar_id and s.tenant_id=c.tenant_id;
  due:=c.effectiveness_due_date;next_stage:='v2_customer_effectiveness_pending';meaning:='Submit supplier effectiveness results against the agreed protocol';
 end if;
 if earliest is null or due is null then raise exception 'Current prerequisite signature required.' using errcode='55000'; end if;
 if p_submit is null or p_response is null or jsonb_typeof(p_response)<>'object' or octet_length(p_response::text)>50000 then
  raise exception 'Valid response required.' using errcode='22023'; end if;
 if exists(select 1 from jsonb_object_keys(p_response) k(key) where not(key=any(fields))) then raise exception 'Unknown response field.' using errcode='22023'; end if;
 foreach field in array fields loop
  if p_response ? field and jsonb_typeof(p_response->field)<>'string' then raise exception 'Response fields must be text.' using errcode='22023'; end if;
  value:=trim(coalesce(p_response->>field,''));
  if length(value)>6000 or (p_submit and value='') then raise exception 'Complete required response fields.' using errcode='22023'; end if;
  cleaned:=cleaned||jsonb_build_object(field,value);
 end loop;
 if p_phase='supplier_effectiveness' and cleaned->>'outcome' not in ('','effective','ineffective') then raise exception 'Select the supplier effectiveness outcome.' using errcode='22023'; end if;
 if cleaned->>date_key<>'' then
  if (cleaned->>date_key) !~ '^\d{4}-\d{2}-\d{2}$' then raise exception 'Valid actual date required.' using errcode='22023'; end if;
  actual:=(cleaned->>date_key)::date;
  if p_submit and (not isfinite(actual) or actual<earliest or actual>current_date) then raise exception 'Actual date must be on or after the required prior completion/agreement and no later than today.' using errcode='22023'; end if;
 end if;
 if not p_submit then
  insert into qualisphere_supplier_portal.supplier_drafts(scar_id,tenant_id,grant_id,phase,cycle,response,updated_at)
  values(c.scar_id,c.tenant_id,x.out_grant,p_phase,p_cycle,cleaned,now())
  on conflict(scar_id,phase,cycle) do update set grant_id=excluded.grant_id,response=excluded.response,updated_at=excluded.updated_at
  where supplier_drafts.tenant_id=excluded.tenant_id;
  return jsonb_build_object('saved',true,'stage',c.stage,'cycle',p_cycle);
 end if;
 if p_attested is distinct from true or signer is null or length(signer)>200 then raise exception 'Signer and electronic signature required.' using errcode='22023'; end if;
 insert into qualisphere_supplier_portal.supplier_submissions(scar_id,tenant_id,grant_id,phase,cycle,response_snapshot,signed_by,signer_name,signature_meaning,response_due_date,effectiveness_agreement_id,v2_implementation_submission_id)
 values(c.scar_id,c.tenant_id,x.out_grant,p_phase,p_cycle,cleaned,x.out_email,signer,meaning,due,current_agreement_id,implementation_id) returning id into sid;
 delete from qualisphere_supplier_portal.supplier_drafts where scar_id=c.scar_id and tenant_id=c.tenant_id and grant_id=x.out_grant and phase=p_phase and cycle=p_cycle;
 update qualisphere_supplier_portal.scar_cases set stage=next_stage,
  effectiveness_owner_email=case when p_phase='supplier_effectiveness' then
   case when public.qualisphere_scar_assignee_eligible(c.tenant_id,c.owner_email,'scar.own') and public.qualisphere_scar_assignee_eligible(c.tenant_id,c.owner_email,'scar.verify') then c.owner_email else null end
   else effectiveness_owner_email end
 where scar_id=c.scar_id and tenant_id=c.tenant_id;
 insert into qualisphere_supplier_portal.portal_events(scar_id,tenant_id,actor,event_type,details)
 values(c.scar_id,c.tenant_id,x.out_email,case p_phase when 'v2_implementation' then 'v2_implementation_submitted' else 'v2_supplier_effectiveness_submitted' end,
 jsonb_build_object('submission_id',sid,'cycle',p_cycle,'due_date',due,'agreement_id',current_agreement_id,'implementation_submission_id',implementation_id));
 return jsonb_build_object('saved',true,'stage',next_stage,'submission_id',sid);
end $$;

create function public.qualisphere_scar_review_v2_implementation(p_tenant_id uuid,p_scar_id uuid,p_submission_id uuid,p_decision text,p_return_to text,p_next_due_date date,p_supplier_feedback text,p_internal_notes text,p_attested boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare c qualisphere_supplier_portal.scar_cases; s qualisphere_supplier_portal.supplier_submissions;
 actor text; perms text[]; next_stage text; meaning text; next_due date;
 feedback text:=nullif(trim(p_supplier_feedback),''); notes text:=nullif(trim(p_internal_notes),'');
begin
 if auth.uid() is null or not exists(select 1 from public.scar_permission_activation a where a.tenant_id=p_tenant_id) then raise exception 'SCAR workflow unavailable.' using errcode='42501'; end if;
 select lower(trim(u.email)) into actor from auth.users u where u.id=auth.uid();
 perms:=public.qualisphere_scar_permissions(p_tenant_id);
 if actor is null or not coalesce(perms @> array['scar.view','scar.own','scar.review']::text[],false) then raise exception 'SCAR review permission required.' using errcode='42501'; end if;
 select * into c from qualisphere_supplier_portal.scar_cases where scar_id=p_scar_id and tenant_id=p_tenant_id for update;
 if not found or c.workflow_version<>2 or (c.owner_email is distinct from actor and not (perms @> array['scar.coordinate']::text[])) then
  raise exception 'Assigned SCAR Owner or Coordinator required.' using errcode='42501'; end if;
 if c.stage<>'v2_implementation_review' then raise exception 'Current implementation review required.' using errcode='55000'; end if;
 if p_decision is null or p_decision not in ('accepted','returned') or p_attested is distinct from true or length(coalesce(feedback,''))>6000 or length(coalesce(notes,''))>6000
 or (p_decision='accepted' and (p_return_to is not null or p_next_due_date is not null))
 or (p_decision='returned' and (p_return_to is null or p_return_to not in ('implementation','investigation') or p_next_due_date is null or not isfinite(p_next_due_date) or p_next_due_date<current_date or feedback is null)) then
  raise exception 'Signed review, and on return a destination, revised Due By and supplier feedback, are required.' using errcode='22023'; end if;
 select * into s from qualisphere_supplier_portal.supplier_submissions where id=p_submission_id and scar_id=c.scar_id and tenant_id=c.tenant_id
 and phase='v2_implementation' and cycle=c.implementation_cycle
 and effectiveness_agreement_id=qualisphere_supplier_portal.v2_agreed_effectiveness(c.scar_id,c.tenant_id)
 and response_due_date=c.implementation_due_date and jsonb_array_length(evidence_manifest)>0;
 if not found then raise exception 'Current signed implementation and agreed protocol required.' using errcode='55000'; end if;
 if p_decision='accepted' then
  next_stage:='v2_supplier_effectiveness_pending';next_due:=c.effectiveness_due_date;meaning:='Accept corrective action implementation evidence';
 else
  next_due:=p_next_due_date;meaning:='Return corrective action implementation for rework';
  if p_return_to='investigation' then next_stage:=qualisphere_supplier_portal.v2_restart_investigation(c.scar_id,c.tenant_id,p_next_due_date);
  else next_stage:=qualisphere_supplier_portal.v2_restart_implementation(c.scar_id,c.tenant_id,p_next_due_date); end if;
 end if;
 insert into qualisphere_supplier_portal.submission_reviews(submission_id,scar_id,tenant_id,decision,supplier_feedback,internal_notes,reviewed_by,next_due_date,signature_meaning,v2_return_to,v2_next_stage)
 values(s.id,c.scar_id,c.tenant_id,p_decision,feedback,notes,actor,next_due,meaning,p_return_to,next_stage);
 if p_decision='accepted' then
  update qualisphere_supplier_portal.scar_cases set stage=next_stage where scar_id=c.scar_id and tenant_id=c.tenant_id;
 end if;
 insert into qualisphere_supplier_portal.portal_events(scar_id,tenant_id,actor,event_type,details)
 values(c.scar_id,c.tenant_id,actor,'v2_implementation_'||p_decision,jsonb_build_object('submission_id',s.id,'cycle',c.implementation_cycle,'return_to',p_return_to,'next_stage',next_stage,'next_due_date',next_due));
 return jsonb_build_object('stage',next_stage,'decision',p_decision);
end $$;

-- Explicit state for either viewer. Current required action text/protocol is
-- safe for the currently authorized recipient even after a contact reassignment.
-- Signed past submissions, their evidence and identities remain grant-scoped.
create function qualisphere_supplier_portal.v2_delivery_state(p_scar uuid,p_tenant uuid,p_grant uuid,p_internal boolean)
returns jsonb language sql stable set search_path='' as $$
 select jsonb_build_object('stage',c.stage,'implementation_cycle',c.implementation_cycle,'supplier_effectiveness_cycle',c.supplier_effectiveness_cycle,
 'implementation_due_date',c.implementation_due_date,'effectiveness_due_date',c.effectiveness_due_date,
 'agreement_id',a.id,'agreement_version',a.version,
 'approved_corrective_actions',i.response_snapshot->>'corrective_actions',
 'supplier_protocol',case when a.id is not null then jsonb_build_object('supplier_method',a.protocol->>'supplier_method','supplier_criteria',a.protocol->>'supplier_criteria','supplier_scope',a.protocol->>'supplier_scope','supplier_evidence',a.protocol->>'supplier_evidence','check_due_date',a.protocol->>'check_due_date') else null end,
 'agreement_accepted_on',d.signed_at::date,'implementation_completed_on',impl.response_snapshot->>'actual_completion_date',
 'current_review_feedback',(select r.supplier_feedback from qualisphere_supplier_portal.submission_reviews r
  join qualisphere_supplier_portal.supplier_submissions s on s.id=r.submission_id and s.scar_id=r.scar_id and s.tenant_id=r.tenant_id
  where r.scar_id=c.scar_id and r.tenant_id=c.tenant_id and s.phase='v2_implementation' and r.decision='returned' and r.v2_next_stage=c.stage
  and s.cycle=c.implementation_cycle-1 order by r.reviewed_at desc limit 1),
 'draft',case when not p_internal then (select sd.response from qualisphere_supplier_portal.supplier_drafts sd
  where sd.scar_id=c.scar_id and sd.tenant_id=c.tenant_id and sd.grant_id=p_grant and sd.phase in ('v2_implementation','supplier_effectiveness')
  and qualisphere_supplier_portal.v2_response_editable(c.scar_id,c.tenant_id,sd.phase,sd.cycle)) else null end,
 'history',coalesce((select jsonb_agg(jsonb_build_object('id',s.id,'phase',s.phase,'cycle',s.cycle,'response',s.response_snapshot,'due_date',s.response_due_date,
   'agreement_id',s.effectiveness_agreement_id,'implementation_submission_id',s.v2_implementation_submission_id,'signed_by',s.signed_by,'signer_name',s.signer_name,
   'signature_meaning',s.signature_meaning,'submitted_at',s.submitted_at,'decision',r.decision,'supplier_feedback',r.supplier_feedback,'reviewed_at',r.reviewed_at,
   'next_due_date',r.next_due_date,'return_to',r.v2_return_to,'next_stage',r.v2_next_stage)
  || case when p_internal then jsonb_build_object('internal_notes',r.internal_notes,'reviewed_by',r.reviewed_by,'review_signature_meaning',r.signature_meaning) else '{}'::jsonb end
  order by s.submitted_at desc,s.id)
  from qualisphere_supplier_portal.supplier_submissions s left join qualisphere_supplier_portal.submission_reviews r on r.submission_id=s.id and r.scar_id=s.scar_id and r.tenant_id=s.tenant_id
  where s.scar_id=c.scar_id and s.tenant_id=c.tenant_id and s.phase in ('v2_implementation','supplier_effectiveness') and (p_internal or s.grant_id=p_grant)),'[]'::jsonb))
 from qualisphere_supplier_portal.scar_cases c
 left join qualisphere_supplier_portal.v2_effectiveness_agreements a on a.id=qualisphere_supplier_portal.v2_agreed_effectiveness(c.scar_id,c.tenant_id) and a.scar_id=c.scar_id and a.tenant_id=c.tenant_id
 left join qualisphere_supplier_portal.v2_effectiveness_agreement_decisions d on d.agreement_id=a.id and d.scar_id=c.scar_id and d.tenant_id=c.tenant_id and d.decision='accepted'
 left join qualisphere_supplier_portal.supplier_submissions i on i.id=qualisphere_supplier_portal.v2_approved_investigation(c.scar_id,c.tenant_id) and i.scar_id=c.scar_id and i.tenant_id=c.tenant_id
 left join qualisphere_supplier_portal.supplier_submissions impl on impl.id=qualisphere_supplier_portal.v2_accepted_implementation(c.scar_id,c.tenant_id) and impl.scar_id=c.scar_id and impl.tenant_id=c.tenant_id
 where c.scar_id=p_scar and c.tenant_id=p_tenant and c.workflow_version=2
$$;
revoke all on function qualisphere_supplier_portal.v2_delivery_state(uuid,uuid,uuid,boolean) from public,anon,authenticated,service_role;
create function public.qualisphere_supplier_v2_delivery_state(p_session_digest text)
returns jsonb language sql stable security definer set search_path='' as $$
 select qualisphere_supplier_portal.v2_delivery_state(x.scar_id,x.tenant_id,x.grant_id,false)
 from qualisphere_supplier_portal.plan_session_context(p_session_digest) x
$$;
create function public.qualisphere_scar_v2_delivery_internal_state(p_tenant_id uuid,p_scar_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or not coalesce(public.qualisphere_scar_permissions(p_tenant_id) @> array['scar.view']::text[],false)
 or not exists(select 1 from public.scar_permission_activation a where a.tenant_id=p_tenant_id) then raise exception 'SCAR view permission required.' using errcode='42501'; end if;
 return qualisphere_supplier_portal.v2_delivery_state(p_scar_id,p_tenant_id,null,true);
end $$;
revoke all on function public.qualisphere_supplier_write_v2_delivery(text,text,integer,jsonb,boolean,text,boolean),public.qualisphere_supplier_v2_delivery_state(text),
 public.qualisphere_scar_review_v2_implementation(uuid,uuid,uuid,text,text,date,text,text,boolean),public.qualisphere_scar_v2_delivery_internal_state(uuid,uuid)
 from public,anon,authenticated,service_role;
grant execute on function public.qualisphere_supplier_write_v2_delivery(text,text,integer,jsonb,boolean,text,boolean),public.qualisphere_supplier_v2_delivery_state(text) to service_role;
grant execute on function public.qualisphere_scar_review_v2_implementation(uuid,uuid,uuid,text,text,date,text,text,boolean),public.qualisphere_scar_v2_delivery_internal_state(uuid,uuid) to authenticated;
commit;
