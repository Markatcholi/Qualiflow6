-- Enhanced SCAR phase 3: supplier effectiveness proposal, versioned signed
-- owner protocol and supplier acceptance. No activation or conversion of cases.
begin;
alter table qualisphere_supplier_portal.scar_cases
 add column effectiveness_proposal_cycle integer not null default 1 check(effectiveness_proposal_cycle>0),
 add column effectiveness_agreement_version integer not null default 1 check(effectiveness_agreement_version>0),
 add column agreed_effectiveness_id uuid,
 drop constraint scar_cases_stage_check,
 add constraint scar_cases_stage_check check(
  (workflow_version=1 and stage in ('draft','plan_pending','plan_review','implementation_pending','implementation_review','effectiveness_pending','closure_review','closed'))
  or (workflow_version=2 and stage in ('draft','v2_initial_pending','v2_initial_review','v2_investigation_pending','v2_investigation_review',
   'v2_effectiveness_proposal_pending','v2_effectiveness_proposal_review','v2_effectiveness_agreement_pending','v2_effectiveness_agreement_review','v2_implementation_pending'))),
 drop constraint scar_v2_stage_deadlines,
 add constraint scar_v2_stage_deadlines check(workflow_version=1 or stage='draft'
  or (initial_response_due_date is not null and issued_at is not null
   and (stage in ('v2_initial_pending','v2_initial_review') or investigation_due_date is not null)
   and (stage in ('v2_initial_pending','v2_initial_review','v2_investigation_pending','v2_investigation_review') or implementation_due_date is not null)
   and (stage<>'v2_implementation_pending' or (agreed_effectiveness_id is not null and effectiveness_due_date is not null))));
alter table qualisphere_supplier_portal.supplier_drafts drop constraint supplier_drafts_phase_check,
 add constraint supplier_drafts_phase_check check(phase in ('plan','implementation','initial_response','investigation','effectiveness_proposal'));
alter table qualisphere_supplier_portal.supplier_submissions drop constraint supplier_submissions_phase_check,
 add constraint supplier_submissions_phase_check check(phase in ('plan','implementation','initial_response','investigation','effectiveness_proposal')),
 add constraint scar_v2_proposal_signer check(phase<>'effectiveness_proposal' or signer_name is not null);
alter table qualisphere_supplier_portal.supplier_attachments drop constraint supplier_attachments_phase_check,
 add constraint supplier_attachments_phase_check check(phase in ('plan','implementation','initial_response','investigation','effectiveness_proposal'));

-- Immutable signed owner versions; tie each one to the actual approved action
-- plan and the supplier proposal. A separate supplier signature never changes
-- the owner's signed contents. Private tables have no browser/API table grants.
create table qualisphere_supplier_portal.v2_effectiveness_agreements(
 id uuid primary key default gen_random_uuid(),
 scar_id uuid not null, tenant_id uuid not null,
 version integer not null check(version>0),
 proposal_submission_id uuid not null, investigation_submission_id uuid not null,
 previous_agreement_id uuid,
 protocol jsonb not null check(jsonb_typeof(protocol)='object'),
 check_due_date date not null check(isfinite(check_due_date)),
 implementation_due_date_snapshot date not null check(isfinite(implementation_due_date_snapshot)),
 owner_summary text check(length(owner_summary)<=6000),
 internal_notes text check(length(internal_notes)<=6000),
 signed_by text not null, signed_by_user_id uuid not null,
 signature_meaning text not null default 'Approve effectiveness verification protocol for supplier agreement',
 signed_at timestamptz not null default now(),
 unique(scar_id,version),unique(id,scar_id,tenant_id),
 foreign key(scar_id,tenant_id) references qualisphere_supplier_portal.scar_cases(scar_id,tenant_id),
 foreign key(proposal_submission_id,scar_id,tenant_id) references qualisphere_supplier_portal.supplier_submissions(id,scar_id,tenant_id),
 foreign key(investigation_submission_id,scar_id,tenant_id) references qualisphere_supplier_portal.supplier_submissions(id,scar_id,tenant_id),
 foreign key(previous_agreement_id,scar_id,tenant_id) references qualisphere_supplier_portal.v2_effectiveness_agreements(id,scar_id,tenant_id),
 check(check_due_date>=implementation_due_date_snapshot),
 check((protocol->>'check_due_date')::date=check_due_date)
);
create table qualisphere_supplier_portal.v2_effectiveness_agreement_decisions(
 agreement_id uuid primary key, scar_id uuid not null, tenant_id uuid not null, grant_id uuid not null,
 decision text not null check(decision in ('accepted','returned')),
 supplier_comments text check(length(supplier_comments)<=6000),
 signed_by text not null, signer_name text not null check(length(trim(signer_name)) between 1 and 200),
 signature_meaning text not null, signed_at timestamptz not null default now(),
 foreign key(agreement_id,scar_id,tenant_id) references qualisphere_supplier_portal.v2_effectiveness_agreements(id,scar_id,tenant_id),
 foreign key(grant_id,scar_id,tenant_id) references qualisphere_supplier_portal.recipient_grants(id,scar_id,tenant_id),
 check(decision<>'returned' or nullif(trim(supplier_comments),'') is not null)
);
alter table qualisphere_supplier_portal.scar_cases add constraint scar_v2_agreed_effectiveness_fk
 foreign key(agreed_effectiveness_id,scar_id,tenant_id) references qualisphere_supplier_portal.v2_effectiveness_agreements(id,scar_id,tenant_id);
alter table qualisphere_supplier_portal.v2_effectiveness_agreements enable row level security;
alter table qualisphere_supplier_portal.v2_effectiveness_agreement_decisions enable row level security;
revoke all on qualisphere_supplier_portal.v2_effectiveness_agreements,qualisphere_supplier_portal.v2_effectiveness_agreement_decisions from public,anon,authenticated,service_role;
create index scar_v2_agreement_proposal on qualisphere_supplier_portal.v2_effectiveness_agreements(proposal_submission_id);
create index scar_v2_agreement_investigation on qualisphere_supplier_portal.v2_effectiveness_agreements(investigation_submission_id);
create index scar_v2_agreement_decision_grant on qualisphere_supplier_portal.v2_effectiveness_agreement_decisions(grant_id);

create or replace function qualisphere_supplier_portal.v2_response_editable(p_scar uuid,p_tenant uuid,p_phase text,p_cycle integer)
returns boolean language sql stable set search_path='' as $$
 select exists(select 1 from qualisphere_supplier_portal.scar_cases c
 where c.scar_id=p_scar and c.tenant_id=p_tenant and c.workflow_version=2 and
 ((p_phase='initial_response' and c.stage='v2_initial_pending' and c.initial_response_cycle=p_cycle)
 or (p_phase='investigation' and c.stage='v2_investigation_pending' and c.investigation_cycle=p_cycle)
 or (p_phase='effectiveness_proposal' and c.stage='v2_effectiveness_proposal_pending' and c.effectiveness_proposal_cycle=p_cycle)))
$$;
revoke all on function qualisphere_supplier_portal.v2_response_editable(uuid,uuid,text,integer) from public,anon,authenticated,service_role;

create function qualisphere_supplier_portal.v2_approved_investigation(p_scar uuid,p_tenant uuid)
returns uuid language sql stable set search_path='' as $$
 select s.id from qualisphere_supplier_portal.scar_cases c
 join qualisphere_supplier_portal.supplier_submissions s on s.scar_id=c.scar_id and s.tenant_id=c.tenant_id
  and s.phase='investigation' and s.cycle=c.investigation_cycle
 join qualisphere_supplier_portal.submission_reviews r on r.submission_id=s.id and r.scar_id=s.scar_id and r.tenant_id=s.tenant_id and r.decision='accepted'
 where c.scar_id=p_scar and c.tenant_id=p_tenant and c.workflow_version=2
$$;
revoke all on function qualisphere_supplier_portal.v2_approved_investigation(uuid,uuid) from public,anon,authenticated,service_role;

-- Supplier proposes measurable method/scope/evidence and date. The owner
-- may amend all supplier terms, and adds a customer-side check or rationale.
-- Neither the browser nor a supplier can bypass canonical field validation.
create function qualisphere_supplier_portal.v2_clean_effectiveness_protocol(p_protocol jsonb,p_owner boolean,p_submit boolean,p_implementation_due date)
returns jsonb language plpgsql stable set search_path='' as $$
declare fields text[]:=array['supplier_method','supplier_criteria','supplier_scope','supplier_evidence','check_due_date'];
 field text; value text; cleaned jsonb:='{}'::jsonb; date_value date; customer_required boolean;
begin
 if p_owner then fields:=fields||array['customer_method','customer_criteria','customer_scope','customer_evidence','customer_na_reason']; end if;
 if p_protocol is null or jsonb_typeof(p_protocol)<>'object' or octet_length(p_protocol::text)>90000 then
  raise exception 'Valid effectiveness protocol required.' using errcode='22023'; end if;
 if exists(select 1 from jsonb_object_keys(p_protocol) k(key) where not(key=any(fields)) and not(p_owner and key='customer_required')) then
  raise exception 'Unknown protocol field.' using errcode='22023'; end if;
 if p_owner then
  if p_protocol->'customer_required' is null or jsonb_typeof(p_protocol->'customer_required')<>'boolean' then
   raise exception 'Select whether customer-side verification is applicable.' using errcode='22023'; end if;
  customer_required:=(p_protocol->>'customer_required')::boolean;
  cleaned:=jsonb_build_object('customer_required',customer_required);
 end if;
 foreach field in array fields loop
  if p_protocol ? field and jsonb_typeof(p_protocol->field)<>'string' then raise exception 'Protocol fields must be text.' using errcode='22023'; end if;
  value:=trim(coalesce(p_protocol->>field,''));
  if length(value)>6000 then raise exception 'Protocol field exceeds maximum length.' using errcode='22023'; end if;
  if field like 'customer_%' then
   if (field='customer_na_reason' and customer_required) or (field<>'customer_na_reason' and not customer_required) then
    value:='';
   elsif value='' then raise exception 'Complete customer verification details or the N/A rationale.' using errcode='22023'; end if;
  elsif p_submit and value='' then raise exception 'Complete required supplier effectiveness terms.' using errcode='22023'; end if;
  cleaned:=cleaned||jsonb_build_object(field,value);
 end loop;
 if cleaned->>'check_due_date'<>'' then
  if (cleaned->>'check_due_date') !~ '^\d{4}-\d{2}-\d{2}$' then raise exception 'Valid effectiveness Due By required.' using errcode='22023'; end if;
  date_value:=(cleaned->>'check_due_date')::date;
  if p_submit and (not isfinite(date_value) or date_value<current_date or p_implementation_due is null or date_value<p_implementation_due) then
   raise exception 'Effectiveness Due By must be current or future and on or after Implementation Due By.' using errcode='22023'; end if;
 end if;
 return cleaned;
end $$;
revoke all on function qualisphere_supplier_portal.v2_clean_effectiveness_protocol(jsonb,boolean,boolean,date) from public,anon,authenticated,service_role;

create function public.qualisphere_supplier_write_v2_effectiveness_proposal(p_session_digest text,p_cycle integer,p_protocol jsonb,p_submit boolean,p_signer_name text,p_attested boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare x record; c qualisphere_supplier_portal.scar_cases; cleaned jsonb; signer text:=nullif(trim(p_signer_name),''); sid uuid; investigation uuid;
begin
 select * into x from qualisphere_supplier_portal.lock_response_context(p_session_digest);
 select * into c from qualisphere_supplier_portal.scar_cases where scar_id=x.out_scar and tenant_id=x.out_tenant;
 if not qualisphere_supplier_portal.v2_response_editable(c.scar_id,c.tenant_id,'effectiveness_proposal',p_cycle) then
  raise exception 'Effectiveness proposal no longer editable.' using errcode='55000'; end if;
 investigation:=qualisphere_supplier_portal.v2_approved_investigation(c.scar_id,c.tenant_id);
 if investigation is null or c.implementation_due_date is null or p_submit is null then
  raise exception 'Approved corrective action proposal required.' using errcode='55000'; end if;
 cleaned:=qualisphere_supplier_portal.v2_clean_effectiveness_protocol(p_protocol,false,p_submit,c.implementation_due_date);
 if not p_submit then
  insert into qualisphere_supplier_portal.supplier_drafts(scar_id,tenant_id,grant_id,phase,cycle,response,updated_at)
  values(c.scar_id,c.tenant_id,x.out_grant,'effectiveness_proposal',p_cycle,cleaned,now())
  on conflict(scar_id,phase,cycle) do update set grant_id=excluded.grant_id,response=excluded.response,updated_at=excluded.updated_at
  where supplier_drafts.tenant_id=excluded.tenant_id;
  return jsonb_build_object('saved',true,'stage',c.stage);
 end if;
 if p_attested is distinct from true or signer is null or length(signer)>200 then raise exception 'Signer and electronic signature required.' using errcode='22023'; end if;
 -- The proposed check deadline is a signed protocol field, not a submission SLA.
 insert into qualisphere_supplier_portal.supplier_submissions(scar_id,tenant_id,grant_id,phase,cycle,response_snapshot,signed_by,signer_name,signature_meaning)
 values(c.scar_id,c.tenant_id,x.out_grant,'effectiveness_proposal',p_cycle,cleaned,x.out_email,signer,'Submit proposed supplier effectiveness verification') returning id into sid;
 delete from qualisphere_supplier_portal.supplier_drafts where scar_id=c.scar_id and tenant_id=c.tenant_id and grant_id=x.out_grant and phase='effectiveness_proposal' and cycle=p_cycle;
 update qualisphere_supplier_portal.scar_cases set stage='v2_effectiveness_proposal_review' where scar_id=c.scar_id and tenant_id=c.tenant_id;
 insert into qualisphere_supplier_portal.portal_events(scar_id,tenant_id,actor,event_type,details)
 values(c.scar_id,c.tenant_id,x.out_email,'v2_effectiveness_proposal_submitted',jsonb_build_object('submission_id',sid,'cycle',p_cycle,'investigation_submission_id',investigation));
 return jsonb_build_object('saved',true,'stage','v2_effectiveness_proposal_review','submission_id',sid);
end $$;

-- Explicit supplier and employee projections. Owner-signed protocol versions
-- are supplier-facing; another grant's drafts, signature identity/comments and
-- confidential owner notes are not.
create function qualisphere_supplier_portal.v2_effectiveness_state(p_scar uuid,p_tenant uuid,p_grant uuid,p_internal boolean)
returns jsonb language sql stable set search_path='' as $$
 select jsonb_build_object('stage',c.stage,'proposal_cycle',c.effectiveness_proposal_cycle,'agreement_version',c.effectiveness_agreement_version,
 'implementation_due_date',c.implementation_due_date,'effectiveness_due_date',c.effectiveness_due_date,'agreed_effectiveness_id',c.agreed_effectiveness_id,
 'draft',case when not p_internal and c.stage='v2_effectiveness_proposal_pending' then
  (select d.response from qualisphere_supplier_portal.supplier_drafts d where d.scar_id=c.scar_id and d.tenant_id=c.tenant_id and d.grant_id=p_grant and d.phase='effectiveness_proposal' and d.cycle=c.effectiveness_proposal_cycle)
  else null end,
 'proposals',coalesce((select jsonb_agg(jsonb_build_object('id',s.id,'cycle',s.cycle,'protocol',s.response_snapshot,'submitted_at',s.submitted_at,'signed_by',s.signed_by,'signer_name',s.signer_name,'signature_meaning',s.signature_meaning)
  order by s.cycle desc) from qualisphere_supplier_portal.supplier_submissions s
  where s.scar_id=c.scar_id and s.tenant_id=c.tenant_id and s.phase='effectiveness_proposal' and (p_internal or s.grant_id=p_grant)),'[]'::jsonb),
 'agreements',coalesce((select jsonb_agg(jsonb_build_object('id',a.id,'version',a.version,'proposal_submission_id',a.proposal_submission_id,
 'previous_agreement_id',a.previous_agreement_id,'protocol',a.protocol,'check_due_date',a.check_due_date,'implementation_due_date_snapshot',a.implementation_due_date_snapshot,
 'owner_summary',a.owner_summary,'owner_signed_by',a.signed_by,'owner_signed_at',a.signed_at,'owner_signature_meaning',a.signature_meaning,
 'decision',d.decision,'supplier_signed_at',d.signed_at)
 || case when p_internal or d.grant_id=p_grant then jsonb_build_object('supplier_signed_by',d.signed_by,'supplier_signer_name',d.signer_name,'supplier_comments',d.supplier_comments,'supplier_signature_meaning',d.signature_meaning) else '{}'::jsonb end
 || case when p_internal then jsonb_build_object('internal_notes',a.internal_notes,'investigation_submission_id',a.investigation_submission_id) else '{}'::jsonb end
 order by a.version desc)
 from qualisphere_supplier_portal.v2_effectiveness_agreements a
 left join qualisphere_supplier_portal.v2_effectiveness_agreement_decisions d on d.agreement_id=a.id and d.scar_id=a.scar_id and d.tenant_id=a.tenant_id
 where a.scar_id=c.scar_id and a.tenant_id=c.tenant_id),'[]'::jsonb))
 from qualisphere_supplier_portal.scar_cases c where c.scar_id=p_scar and c.tenant_id=p_tenant and c.workflow_version=2
$$;
revoke all on function qualisphere_supplier_portal.v2_effectiveness_state(uuid,uuid,uuid,boolean) from public,anon,authenticated,service_role;

create function public.qualisphere_supplier_v2_effectiveness_state(p_session_digest text)
returns jsonb language sql stable security definer set search_path='' as $$
 select qualisphere_supplier_portal.v2_effectiveness_state(x.scar_id,x.tenant_id,x.grant_id,false)
 from qualisphere_supplier_portal.plan_session_context(p_session_digest) x
$$;
create function public.qualisphere_scar_v2_effectiveness_internal_state(p_tenant_id uuid,p_scar_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or not coalesce(public.qualisphere_scar_permissions(p_tenant_id) @> array['scar.view']::text[],false)
 or not exists(select 1 from public.scar_permission_activation a where a.tenant_id=p_tenant_id) then
  raise exception 'SCAR view permission required.' using errcode='42501'; end if;
 return qualisphere_supplier_portal.v2_effectiveness_state(p_scar_id,p_tenant_id,null,true);
end $$;

create function public.qualisphere_scar_sign_v2_effectiveness_agreement(p_tenant_id uuid,p_scar_id uuid,p_proposal_id uuid,p_version integer,p_previous_agreement_id uuid,p_protocol jsonb,p_owner_summary text,p_internal_notes text,p_attested boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare c qualisphere_supplier_portal.scar_cases; s qualisphere_supplier_portal.supplier_submissions; previous qualisphere_supplier_portal.v2_effectiveness_agreements;
 actor text; perms text[]; investigation uuid; cleaned jsonb; aid uuid;
 summary text:=nullif(trim(p_owner_summary),''); notes text:=nullif(trim(p_internal_notes),'');
begin
 if auth.uid() is null or not exists(select 1 from public.scar_permission_activation a where a.tenant_id=p_tenant_id) then raise exception 'SCAR workflow unavailable.' using errcode='42501'; end if;
 select lower(trim(u.email)) into actor from auth.users u where u.id=auth.uid();
 perms:=public.qualisphere_scar_permissions(p_tenant_id);
 if actor is null or not coalesce(perms @> array['scar.view','scar.own','scar.review']::text[],false) then raise exception 'SCAR review permission required.' using errcode='42501'; end if;
 select * into c from qualisphere_supplier_portal.scar_cases where scar_id=p_scar_id and tenant_id=p_tenant_id for update;
 if not found or c.workflow_version<>2 or (c.owner_email is distinct from actor and not (perms @> array['scar.coordinate']::text[])) then
  raise exception 'Assigned SCAR Owner or Coordinator required.' using errcode='42501'; end if;
 if c.stage not in ('v2_effectiveness_proposal_review','v2_effectiveness_agreement_review') or p_version is distinct from c.effectiveness_agreement_version then
  raise exception 'Current effectiveness review/version required.' using errcode='55000'; end if;
 if p_attested is distinct from true or length(coalesce(summary,''))>6000 or length(coalesce(notes,''))>6000 then
  raise exception 'Signed protocol and valid notes required.' using errcode='22023'; end if;
 investigation:=qualisphere_supplier_portal.v2_approved_investigation(c.scar_id,c.tenant_id);
 if investigation is null then raise exception 'Approved corrective action proposal required.' using errcode='55000'; end if;
 select * into s from qualisphere_supplier_portal.supplier_submissions where id=p_proposal_id and scar_id=c.scar_id and tenant_id=c.tenant_id and phase='effectiveness_proposal' and cycle=c.effectiveness_proposal_cycle;
 if not found then raise exception 'Current signed supplier proposal required.' using errcode='55000'; end if;
 if c.stage='v2_effectiveness_agreement_review' then
  select a.* into previous from qualisphere_supplier_portal.v2_effectiveness_agreements a
  join qualisphere_supplier_portal.v2_effectiveness_agreement_decisions d on d.agreement_id=a.id and d.scar_id=a.scar_id and d.tenant_id=a.tenant_id and d.decision='returned'
  where a.id=p_previous_agreement_id and a.scar_id=c.scar_id and a.tenant_id=c.tenant_id and a.version=c.effectiveness_agreement_version-1
  and a.proposal_submission_id=s.id and a.investigation_submission_id=investigation;
  if not found then raise exception 'Current returned agreement required.' using errcode='55000'; end if;
  if summary is null then raise exception 'Explain the revised protocol to the supplier.' using errcode='22023'; end if;
 elsif p_previous_agreement_id is not null then
  raise exception 'Unexpected previous agreement.' using errcode='55000';
 end if;
 cleaned:=qualisphere_supplier_portal.v2_clean_effectiveness_protocol(p_protocol,true,true,c.implementation_due_date);
 insert into qualisphere_supplier_portal.v2_effectiveness_agreements(scar_id,tenant_id,version,proposal_submission_id,investigation_submission_id,previous_agreement_id,protocol,check_due_date,implementation_due_date_snapshot,owner_summary,internal_notes,signed_by,signed_by_user_id)
 values(c.scar_id,c.tenant_id,p_version,s.id,investigation,p_previous_agreement_id,cleaned,(cleaned->>'check_due_date')::date,c.implementation_due_date,summary,notes,actor,auth.uid()) returning id into aid;
 update qualisphere_supplier_portal.scar_cases set stage='v2_effectiveness_agreement_pending',agreed_effectiveness_id=null,effectiveness_due_date=null where scar_id=c.scar_id and tenant_id=c.tenant_id;
 insert into qualisphere_supplier_portal.portal_events(scar_id,tenant_id,actor,event_type,details)
 values(c.scar_id,c.tenant_id,actor,'v2_effectiveness_agreement_proposed',jsonb_build_object('agreement_id',aid,'version',p_version,'check_due_date',cleaned->>'check_due_date'));
 return jsonb_build_object('stage','v2_effectiveness_agreement_pending','agreement_id',aid,'version',p_version);
end $$;

create function public.qualisphere_supplier_sign_v2_effectiveness_agreement(p_session_digest text,p_agreement_id uuid,p_version integer,p_decision text,p_comments text,p_signer_name text,p_attested boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare x record; c qualisphere_supplier_portal.scar_cases; a qualisphere_supplier_portal.v2_effectiveness_agreements;
 comments text:=nullif(trim(p_comments),''); signer text:=nullif(trim(p_signer_name),''); next_stage text; meaning text;
begin
 select * into x from qualisphere_supplier_portal.lock_response_context(p_session_digest);
 select * into c from qualisphere_supplier_portal.scar_cases where scar_id=x.out_scar and tenant_id=x.out_tenant;
 if c.workflow_version<>2 or c.stage<>'v2_effectiveness_agreement_pending' or p_version is distinct from c.effectiveness_agreement_version then
  raise exception 'Current agreement version required.' using errcode='55000'; end if;
 if p_decision is null or p_decision not in ('accepted','returned') or p_attested is distinct from true or signer is null or length(signer)>200
 or length(coalesce(comments,''))>6000 or (p_decision='returned' and comments is null) then
  raise exception 'Signed decision and comments when returned required.' using errcode='22023'; end if;
 select * into a from qualisphere_supplier_portal.v2_effectiveness_agreements
 where id=p_agreement_id and scar_id=c.scar_id and tenant_id=c.tenant_id and version=p_version
 and investigation_submission_id=qualisphere_supplier_portal.v2_approved_investigation(c.scar_id,c.tenant_id)
 and implementation_due_date_snapshot=c.implementation_due_date;
 if not found then raise exception 'Agreement or approved corrective action changed. Refresh.' using errcode='55000'; end if;
 -- Do not invalidate an agreed past deadline merely because a supplier is late;
 -- an overdue case remains actionable, unless terms are explicitly revised.
 meaning:=case p_decision when 'accepted' then 'Accept exact owner-signed effectiveness verification protocol' else 'Return effectiveness verification protocol for revision' end;
 insert into qualisphere_supplier_portal.v2_effectiveness_agreement_decisions(agreement_id,scar_id,tenant_id,grant_id,decision,supplier_comments,signed_by,signer_name,signature_meaning)
 values(a.id,c.scar_id,c.tenant_id,x.out_grant,p_decision,comments,x.out_email,signer,meaning);
 if p_decision='accepted' then
  next_stage:='v2_implementation_pending';
  update qualisphere_supplier_portal.scar_cases set stage=next_stage,agreed_effectiveness_id=a.id,effectiveness_due_date=a.check_due_date where scar_id=c.scar_id and tenant_id=c.tenant_id;
 else
  next_stage:='v2_effectiveness_agreement_review';
  update qualisphere_supplier_portal.scar_cases set stage=next_stage,effectiveness_agreement_version=effectiveness_agreement_version+1,agreed_effectiveness_id=null,effectiveness_due_date=null where scar_id=c.scar_id and tenant_id=c.tenant_id;
 end if;
 insert into qualisphere_supplier_portal.portal_events(scar_id,tenant_id,actor,event_type,details)
 values(c.scar_id,c.tenant_id,x.out_email,'v2_effectiveness_agreement_'||p_decision,jsonb_build_object('agreement_id',a.id,'version',p_version,'check_due_date',a.check_due_date));
 return jsonb_build_object('stage',next_stage,'decision',p_decision);
end $$;

-- The implementation path in phase 4 must resolve this exact accepted version,
-- not merely trust a stage or a non-null check date.
create function qualisphere_supplier_portal.v2_agreed_effectiveness(p_scar uuid,p_tenant uuid)
returns uuid language sql stable set search_path='' as $$
 select a.id from qualisphere_supplier_portal.scar_cases c
 join qualisphere_supplier_portal.v2_effectiveness_agreements a on a.id=c.agreed_effectiveness_id and a.scar_id=c.scar_id and a.tenant_id=c.tenant_id and a.version=c.effectiveness_agreement_version
 join qualisphere_supplier_portal.v2_effectiveness_agreement_decisions d on d.agreement_id=a.id and d.scar_id=a.scar_id and d.tenant_id=a.tenant_id and d.decision='accepted'
 where c.scar_id=p_scar and c.tenant_id=p_tenant and c.workflow_version=2
 and a.investigation_submission_id=qualisphere_supplier_portal.v2_approved_investigation(c.scar_id,c.tenant_id)
 and a.implementation_due_date_snapshot=c.implementation_due_date and a.check_due_date=c.effectiveness_due_date
$$;
revoke all on function qualisphere_supplier_portal.v2_agreed_effectiveness(uuid,uuid) from public,anon,authenticated,service_role;

revoke all on function public.qualisphere_supplier_write_v2_effectiveness_proposal(text,integer,jsonb,boolean,text,boolean),
 public.qualisphere_supplier_v2_effectiveness_state(text),public.qualisphere_supplier_sign_v2_effectiveness_agreement(text,uuid,integer,text,text,text,boolean),
 public.qualisphere_scar_v2_effectiveness_internal_state(uuid,uuid),public.qualisphere_scar_sign_v2_effectiveness_agreement(uuid,uuid,uuid,integer,uuid,jsonb,text,text,boolean)
 from public,anon,authenticated,service_role;
grant execute on function public.qualisphere_supplier_write_v2_effectiveness_proposal(text,integer,jsonb,boolean,text,boolean),
 public.qualisphere_supplier_v2_effectiveness_state(text),public.qualisphere_supplier_sign_v2_effectiveness_agreement(text,uuid,integer,text,text,text,boolean) to service_role;
grant execute on function public.qualisphere_scar_v2_effectiveness_internal_state(uuid,uuid),public.qualisphere_scar_sign_v2_effectiveness_agreement(uuid,uuid,uuid,integer,uuid,jsonb,text,text,boolean) to authenticated;

-- Keep phase 2 draft projection limited to its original two forms.
CREATE OR REPLACE FUNCTION public.qualisphere_supplier_v2_response_state(p_session_digest text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select jsonb_build_object('stage',c.stage,'initial_response_due_date',c.initial_response_due_date,'investigation_due_date',c.investigation_due_date,
 'implementation_due_date',c.implementation_due_date,
 'initial_response_cycle',c.initial_response_cycle,'investigation_cycle',c.investigation_cycle,
 'draft',(select d.response from qualisphere_supplier_portal.supplier_drafts d
 where d.scar_id=c.scar_id and d.tenant_id=c.tenant_id and d.grant_id=x.grant_id
 and d.phase in ('initial_response','investigation')
 and qualisphere_supplier_portal.v2_response_editable(c.scar_id,c.tenant_id,d.phase,d.cycle)),
 'history',qualisphere_supplier_portal.v2_response_history(c.scar_id,c.tenant_id,x.grant_id,false))
 from qualisphere_supplier_portal.plan_session_context(p_session_digest) x
 join qualisphere_supplier_portal.scar_cases c on c.scar_id=x.scar_id and c.tenant_id=x.tenant_id and c.workflow_version=2
$function$
;
commit;
