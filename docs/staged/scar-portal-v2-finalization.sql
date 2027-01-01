-- Enhanced SCAR phase 4B: signed customer verification and separate closure.
-- The revised lifecycle stays dormant pending integration/acceptance in phase 5.
begin;
alter table qualisphere_supplier_portal.scar_cases
 add column customer_verification_due_date date,
 drop constraint scar_cases_stage_check,
 add constraint scar_cases_stage_check check(
  (workflow_version=1 and stage in ('draft','plan_pending','plan_review','implementation_pending','implementation_review','effectiveness_pending','closure_review','closed'))
  or (workflow_version=2 and stage in ('draft','v2_initial_pending','v2_initial_review','v2_investigation_pending','v2_investigation_review',
   'v2_effectiveness_proposal_pending','v2_effectiveness_proposal_review','v2_effectiveness_agreement_pending','v2_effectiveness_agreement_review',
   'v2_implementation_pending','v2_implementation_review','v2_supplier_effectiveness_pending','v2_customer_effectiveness_pending','v2_closure_review','closed'))),
 drop constraint scar_v2_stage_deadlines,
 add constraint scar_v2_stage_deadlines check(workflow_version=1 or stage='draft'
  or (initial_response_due_date is not null and issued_at is not null
   and (stage in ('v2_initial_pending','v2_initial_review') or investigation_due_date is not null)
   and (stage in ('v2_initial_pending','v2_initial_review','v2_investigation_pending','v2_investigation_review') or implementation_due_date is not null)
   and (stage not in ('v2_implementation_pending','v2_implementation_review','v2_supplier_effectiveness_pending','v2_customer_effectiveness_pending','v2_closure_review','closed')
    or (agreed_effectiveness_id is not null and effectiveness_due_date is not null))
   and (stage<>'closed' or (closed_at is not null and closed_by is not null))));

-- Reuse the existing immutable verification and closure records and internal-only
-- evidence bucket. Add explicit V2 signed links/fields without rewriting V1 rows.
alter table qualisphere_supplier_portal.effectiveness_verifications
 add column v2_agreement_id uuid,
 add column supplier_effectiveness_submission_id uuid,
 add column v2_signer_user_id uuid,
 add column customer_required boolean,
 add column customer_outcome text check(customer_outcome in ('effective','ineffective','not_applicable')),
 add column customer_na_reason text,
 add column supplier_result_review text,
 add column v2_return_to text check(v2_return_to in ('implementation','investigation')),
 add column v2_next_due_date date,
 add column v2_next_stage text,
 add constraint scar_v2_verification_agreement_fk foreign key(v2_agreement_id,scar_id,tenant_id) references qualisphere_supplier_portal.v2_effectiveness_agreements(id,scar_id,tenant_id),
 add constraint scar_v2_verification_supplier_result_fk foreign key(supplier_effectiveness_submission_id,scar_id,tenant_id) references qualisphere_supplier_portal.supplier_submissions(id,scar_id,tenant_id),
 drop constraint effectiveness_verifications_check1,
 add constraint effectiveness_verifications_check1 check(
  (v2_agreement_id is null and (outcome<>'ineffective' or (nullif(trim(supplier_feedback),'') is not null and revised_implementation_due_date is not null and next_implementation_cycle is not null)))
  or (v2_agreement_id is not null and
    ((outcome='effective' and v2_return_to is null and v2_next_due_date is null and v2_next_stage is null)
     or (outcome='ineffective' and nullif(trim(supplier_feedback),'') is not null and v2_return_to is not null and v2_next_due_date is not null and v2_next_stage is not null and next_implementation_cycle is not null
      and (v2_return_to<>'implementation' or (revised_implementation_due_date is not null and revised_implementation_due_date=v2_next_due_date)))))),
 add constraint scar_v2_verification_binding check(
  (v2_agreement_id is null and supplier_effectiveness_submission_id is null and v2_signer_user_id is null and customer_required is null and customer_outcome is null
   and customer_na_reason is null and supplier_result_review is null and v2_return_to is null and v2_next_due_date is null and v2_next_stage is null)
  or (v2_agreement_id is not null and supplier_effectiveness_submission_id is not null and v2_signer_user_id is not null
   and customer_required is not null and customer_outcome is not null and nullif(trim(supplier_result_review),'') is not null
   and ((customer_required and customer_outcome in ('effective','ineffective') and customer_na_reason is null and jsonb_array_length(evidence_manifest)>0)
    or (not customer_required and customer_outcome='not_applicable' and nullif(trim(customer_na_reason),'') is not null))
   and (outcome<>'effective' or customer_outcome in ('effective','not_applicable'))));
alter table qualisphere_supplier_portal.closure_decisions
 add column v2_agreement_id uuid,
 add column supplier_effectiveness_submission_id uuid,
 add column v2_signer_user_id uuid,
 add column v2_next_due_date date,
 add column v2_next_stage text,
 add constraint scar_v2_closure_agreement_fk foreign key(v2_agreement_id,scar_id,tenant_id) references qualisphere_supplier_portal.v2_effectiveness_agreements(id,scar_id,tenant_id),
 add constraint scar_v2_closure_supplier_result_fk foreign key(supplier_effectiveness_submission_id,scar_id,tenant_id) references qualisphere_supplier_portal.supplier_submissions(id,scar_id,tenant_id),
 drop constraint closure_decisions_return_to_check,
 add constraint closure_decisions_return_to_check check(return_to is null or return_to in ('implementation','effectiveness') or (v2_agreement_id is not null and return_to='investigation')),
 add constraint scar_v2_closure_binding check(
  (v2_agreement_id is null and supplier_effectiveness_submission_id is null and v2_signer_user_id is null and v2_next_due_date is null and v2_next_stage is null)
  or (v2_agreement_id is not null and supplier_effectiveness_submission_id is not null and v2_signer_user_id is not null
   and ((decision='approved' and v2_next_due_date is null and v2_next_stage is not null and v2_next_stage='closed')
    or (decision='returned' and v2_next_stage is not null and
     ((return_to='effectiveness' and v2_next_due_date is null)
      or (return_to in ('implementation','investigation') and nullif(trim(supplier_feedback),'') is not null and v2_next_due_date is not null))))));
create index scar_v2_verification_agreement on qualisphere_supplier_portal.effectiveness_verifications(v2_agreement_id) where v2_agreement_id is not null;
create index scar_v2_verification_supplier_result on qualisphere_supplier_portal.effectiveness_verifications(supplier_effectiveness_submission_id) where supplier_effectiveness_submission_id is not null;
create index scar_v2_closure_agreement on qualisphere_supplier_portal.closure_decisions(v2_agreement_id) where v2_agreement_id is not null;
create index scar_v2_closure_supplier_result on qualisphere_supplier_portal.closure_decisions(supplier_effectiveness_submission_id) where supplier_effectiveness_submission_id is not null;

-- Exact closure prerequisite: accepted agreement, implementation, supplier
-- outcome effective, and the assigned verifier's current effective decision.
-- The customer check must match applicability of that same signed protocol.
create function qualisphere_supplier_portal.v2_current_effective_verification(p_scar uuid,p_tenant uuid)
returns uuid language sql stable set search_path='' as $$
 select v.id from qualisphere_supplier_portal.scar_cases c
 join qualisphere_supplier_portal.v2_effectiveness_agreements a on a.id=qualisphere_supplier_portal.v2_agreed_effectiveness(c.scar_id,c.tenant_id) and a.scar_id=c.scar_id and a.tenant_id=c.tenant_id
 join qualisphere_supplier_portal.supplier_submissions s on s.id=qualisphere_supplier_portal.v2_current_supplier_result(c.scar_id,c.tenant_id) and s.scar_id=c.scar_id and s.tenant_id=c.tenant_id
 join qualisphere_supplier_portal.effectiveness_verifications v on v.scar_id=c.scar_id and v.tenant_id=c.tenant_id and v.cycle=c.effectiveness_cycle and v.outcome='effective'
 where c.scar_id=p_scar and c.tenant_id=p_tenant and c.workflow_version=2 and v.v2_agreement_id=a.id
 and v.implementation_submission_id=qualisphere_supplier_portal.v2_accepted_implementation(c.scar_id,c.tenant_id)
 and v.supplier_effectiveness_submission_id=s.id and s.response_snapshot->>'outcome'='effective'
 and v.customer_required=(a.protocol->>'customer_required')::boolean
 and ((v.customer_required and v.customer_outcome='effective' and jsonb_array_length(v.evidence_manifest)>0)
  or (not v.customer_required and v.customer_outcome='not_applicable' and nullif(trim(v.customer_na_reason),'') is not null))
$$;
revoke all on function qualisphere_supplier_portal.v2_current_effective_verification(uuid,uuid) from public,anon,authenticated,service_role;

-- Shared verification owner/evidence/assignment functions are extended below
-- before the new RPCs are usable. The V1 finalization RPC stays explicitly V1.
CREATE OR REPLACE FUNCTION qualisphere_supplier_portal.default_finalization_owner()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
 if new.stage in ('effectiveness_pending','v2_customer_effectiveness_pending') then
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
 elsif new.stage in ('closure_review','v2_closure_review') then
  if old.stage is distinct from new.stage or old.closure_cycle is distinct from new.closure_cycle
   or (old.owner_email is distinct from new.owner_email and
    (old.closure_approver_email is null or old.closure_approver_email=old.owner_email)) then
   new.closure_approver_email:=case when public.qualisphere_scar_assignee_eligible(new.tenant_id,new.owner_email,'scar.own')
    and public.qualisphere_scar_assignee_eligible(new.tenant_id,new.owner_email,'scar.approve')
    then new.owner_email else null end;
  end if;
 end if;
 return new;
end $function$
;

CREATE OR REPLACE FUNCTION qualisphere_supplier_portal.lock_verification_case(p_tenant_id uuid, p_scar_id uuid, p_cycle integer)
 RETURNS qualisphere_supplier_portal.scar_cases
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare c qualisphere_supplier_portal.scar_cases; actor text;
begin
 if auth.uid() is null or not exists(select 1 from public.scar_permission_activation a where a.tenant_id=p_tenant_id)
 or not coalesce(public.qualisphere_scar_permissions(p_tenant_id) @> array['scar.view','scar.verify']::text[],false) then
  raise exception 'SCAR verification permission required.' using errcode='42501';
 end if;
 select lower(trim(u.email)) into actor from auth.users u where u.id=auth.uid();
 select * into c from qualisphere_supplier_portal.scar_cases where scar_id=p_scar_id and tenant_id=p_tenant_id for update;
 if not found or actor is null or c.effectiveness_owner_email is distinct from actor then
  raise exception 'Assigned Effectiveness Verifier required.' using errcode='42501';
 end if;
 if c.stage not in ('effectiveness_pending','v2_customer_effectiveness_pending') or p_cycle is distinct from c.effectiveness_cycle
 or (c.workflow_version=2 and qualisphere_supplier_portal.v2_current_supplier_result(c.scar_id,c.tenant_id) is null) then
  raise exception 'Verification is not editable; refresh the SCAR.' using errcode='55000';
 end if;
 return c;
end $function$
;

CREATE OR REPLACE FUNCTION public.qualisphere_scar_verification_evidence_list(p_tenant_id uuid, p_scar_id uuid, p_cycle integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare actor text;
begin
 if auth.uid() is null or not (public.qualisphere_scar_permissions(p_tenant_id) @> array['scar.view']::text[])
 or not exists(select 1 from public.scar_permission_activation where tenant_id=p_tenant_id) then
  raise exception 'SCAR view permission required.' using errcode='42501';
 end if;
 select lower(trim(u.email)) into actor from auth.users u where u.id=auth.uid();
 return (select coalesce(jsonb_agg(jsonb_build_object('id',a.id,'name',a.original_name,'byte_size',a.byte_size,'state',a.state,'uploaded_at',a.uploaded_at) order by a.created_at),'[]'::jsonb)
 from qualisphere_supplier_portal.verification_attachments a join qualisphere_supplier_portal.scar_cases c on c.scar_id=a.scar_id and c.tenant_id=a.tenant_id
 where a.scar_id=p_scar_id and a.tenant_id=p_tenant_id and a.cycle=p_cycle and a.state in ('ready','pending')
 and (a.verification_id is not null or (c.stage in ('effectiveness_pending','v2_customer_effectiveness_pending') and c.effectiveness_cycle=a.cycle
 and (c.workflow_version=1 or qualisphere_supplier_portal.v2_current_supplier_result(c.scar_id,c.tenant_id) is not null) and actor=c.effectiveness_owner_email and actor=a.uploader_email
 and public.qualisphere_scar_permissions(p_tenant_id) @> array['scar.view','scar.verify']::text[])));
end $function$
;

CREATE OR REPLACE FUNCTION public.qualisphere_scar_verification_evidence_download(p_tenant_id uuid, p_scar_id uuid, p_attachment_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare actor text;
begin
 if auth.uid() is null or not (public.qualisphere_scar_permissions(p_tenant_id) @> array['scar.view']::text[])
 or not exists(select 1 from public.scar_permission_activation where tenant_id=p_tenant_id) then
  raise exception 'SCAR view permission required.' using errcode='42501';
 end if;
 select lower(trim(u.email)) into actor from auth.users u where u.id=auth.uid();
 return (select jsonb_build_object('object_key',a.object_key,'name',a.original_name,'media_type',a.media_type,'byte_size',a.byte_size,'sha256',a.sha256)
 from qualisphere_supplier_portal.verification_attachments a join qualisphere_supplier_portal.scar_cases c on c.scar_id=a.scar_id and c.tenant_id=a.tenant_id
 where a.id=p_attachment_id and a.scar_id=p_scar_id and a.tenant_id=p_tenant_id and a.state='ready'
 and (a.verification_id is not null or (c.stage in ('effectiveness_pending','v2_customer_effectiveness_pending') and c.effectiveness_cycle=a.cycle
 and (c.workflow_version=1 or qualisphere_supplier_portal.v2_current_supplier_result(c.scar_id,c.tenant_id) is not null) and actor=c.effectiveness_owner_email and actor=a.uploader_email
 and public.qualisphere_scar_permissions(p_tenant_id) @> array['scar.view','scar.verify']::text[])));
end $function$
;

CREATE OR REPLACE FUNCTION public.qualisphere_scar_assign_finalization(p_tenant_id uuid, p_scar_id uuid, p_assignment text, p_cycle integer, p_email text, p_due_date date, p_reason text, p_expected_email text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c qualisphere_supplier_portal.scar_cases; actor text; target text:=lower(trim(p_email)); perms text[]; reason text:=nullif(trim(p_reason),''); previous text;
begin
 if auth.uid() is null or not exists(select 1 from public.scar_permission_activation a where a.tenant_id=p_tenant_id) then
  raise exception 'SCAR workflow unavailable.' using errcode='42501';
 end if;
 select lower(trim(u.email)) into actor from auth.users u where u.id=auth.uid();
 perms:=public.qualisphere_scar_permissions(p_tenant_id);
 if actor is null or not coalesce(perms @> array['scar.view','scar.own']::text[],false) then raise exception 'SCAR management permission required.' using errcode='42501'; end if;
 if target is null or length(target)>254 or target !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$'
 or p_due_date is null or not isfinite(p_due_date) or p_due_date<current_date or reason is null or length(reason)>1000 then
  raise exception 'A valid email, current or future due date, and assignment reason are required.' using errcode='22023';
 end if;
 select * into c from qualisphere_supplier_portal.scar_cases where scar_id=p_scar_id and tenant_id=p_tenant_id for update;
 if not found or (c.owner_email is distinct from actor and not (perms @> array['scar.coordinate']::text[])) then
  raise exception 'Assigned SCAR Owner or Coordinator required.' using errcode='42501';
 end if;
 if p_assignment='effectiveness' then
  previous:=c.effectiveness_owner_email;
  if c.stage not in ('effectiveness_pending','v2_customer_effectiveness_pending') or p_cycle is distinct from c.effectiveness_cycle or p_expected_email is distinct from previous then
   raise exception 'Verification assignment has changed; refresh the SCAR.' using errcode='55000';
  end if;
  if not public.qualisphere_scar_assignee_eligible(c.tenant_id,target,'scar.verify') then raise exception 'Assign an active employee with SCAR verification permission.' using errcode='42501'; end if;
  -- Old verifier's unfinished uploads become inaccessible; signed evidence is retained.
  if target is distinct from previous then
   update qualisphere_supplier_portal.verification_attachments set state='abandoned' where scar_id=c.scar_id and tenant_id=c.tenant_id and cycle=c.effectiveness_cycle
    and verification_id is null and uploader_email is distinct from target and state in ('pending','ready');
  end if;
  update qualisphere_supplier_portal.scar_cases set effectiveness_owner_email=target,
    effectiveness_due_date=case when c.workflow_version=1 then p_due_date else c.effectiveness_due_date end,
    customer_verification_due_date=case when c.workflow_version=2 then p_due_date else c.customer_verification_due_date end
   where scar_id=c.scar_id and tenant_id=c.tenant_id;
 elsif p_assignment='closure' then
  previous:=c.closure_approver_email;
  if c.stage not in ('closure_review','v2_closure_review') or p_cycle is distinct from c.closure_cycle or p_expected_email is distinct from previous then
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
 values(c.scar_id,c.tenant_id,actor,(case when c.workflow_version=2 then 'v2_' else '' end)||p_assignment||'_assigned',jsonb_build_object('previous_assignee',previous,'assignee',target,'due_date',p_due_date,'cycle',p_cycle,'reason',reason));
end $function$
;

CREATE OR REPLACE FUNCTION public.qualisphere_scar_complete_effectiveness(p_tenant_id uuid, p_scar_id uuid, p_cycle integer, p_verified_on date, p_method text, p_findings text, p_evidence_reference text, p_outcome text, p_supplier_feedback text, p_revised_due_date date, p_signature_email text, p_attested boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c qualisphere_supplier_portal.scar_cases; s qualisphere_supplier_portal.supplier_submissions;
 actor text; method_text text:=nullif(trim(p_method),''); findings_text text:=nullif(trim(p_findings),''); evidence_text text:=nullif(trim(p_evidence_reference),'');
 feedback text:=nullif(trim(p_supplier_feedback),''); manifest jsonb; vid uuid; next_stage text;
begin
 c:=qualisphere_supplier_portal.lock_verification_case(p_tenant_id,p_scar_id,p_cycle);
 if c.workflow_version<>1 then raise exception 'Use the versioned customer verification workflow.' using errcode='55000'; end if;
 actor:=c.effectiveness_owner_email;
 if lower(trim(p_signature_email)) is distinct from actor or p_attested is distinct from true then
  raise exception 'Confirm the signed-in employee email and signature meaning.' using errcode='42501';
 end if;
 if p_verified_on is null or p_verified_on>current_date or method_text is null or length(method_text)>6000
 or findings_text is null or length(findings_text)>6000 or evidence_text is null or length(evidence_text)>6000
 or p_outcome is null or p_outcome not in ('effective','ineffective') or length(coalesce(feedback,''))>6000 then
  raise exception 'Verification date, method, result, findings and objective evidence reference are required.' using errcode='22023';
 end if;
 if p_outcome='ineffective' and (feedback is null or p_revised_due_date is null or p_revised_due_date<current_date) then
  raise exception 'Ineffective result requires supplier feedback and a revised implementation deadline.' using errcode='22023';
 end if;
 select s0.* into s from qualisphere_supplier_portal.supplier_submissions s0
 join qualisphere_supplier_portal.submission_reviews r on r.submission_id=s0.id and r.scar_id=s0.scar_id and r.tenant_id=s0.tenant_id and r.decision='accepted'
 where s0.scar_id=c.scar_id and s0.tenant_id=c.tenant_id and s0.phase='implementation' and s0.cycle=c.implementation_cycle;
 if not found then raise exception 'An accepted current implementation is required.' using errcode='55000'; end if;
 if p_verified_on<(s.response_snapshot->>'actual_completion_date')::date then
  raise exception 'Verification date cannot precede actual implementation completion.' using errcode='22023';
 end if;
 if exists(select 1 from qualisphere_supplier_portal.verification_attachments a where a.scar_id=c.scar_id and a.tenant_id=c.tenant_id and a.cycle=c.effectiveness_cycle
 and a.uploader_email=actor and a.state='pending' and a.created_at>=clock_timestamp()-interval '15 minutes') then
  raise exception 'Finish or remove pending verification evidence before signing.' using errcode='55000';
 end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',a.id,'name',a.original_name,'media_type',a.media_type,'byte_size',a.byte_size,'sha256',a.sha256) order by a.created_at),'[]'::jsonb)
 into manifest from qualisphere_supplier_portal.verification_attachments a where a.scar_id=c.scar_id and a.tenant_id=c.tenant_id and a.cycle=c.effectiveness_cycle
 and a.uploader_email=actor and a.state='ready' and a.verification_id is null;
 insert into qualisphere_supplier_portal.effectiveness_verifications(scar_id,tenant_id,cycle,implementation_submission_id,assigned_due_date,verifier_email,verified_on,method,findings,evidence_reference,evidence_manifest,
 outcome,supplier_feedback,revised_implementation_due_date,next_implementation_cycle,signed_by,signature_meaning)
 values(c.scar_id,c.tenant_id,c.effectiveness_cycle,s.id,c.effectiveness_due_date,actor,p_verified_on,method_text,findings_text,evidence_text,manifest,p_outcome,
 case when p_outcome='ineffective' then feedback end,case when p_outcome='ineffective' then p_revised_due_date end,
 case when p_outcome='ineffective' then c.implementation_cycle+1 end,actor,
 case when p_outcome='effective' then 'Verify corrective action effectiveness' else 'Verify corrective action ineffective; request additional action' end) returning id into vid;
 update qualisphere_supplier_portal.verification_attachments a set verification_id=vid
 where a.scar_id=c.scar_id and a.tenant_id=c.tenant_id and a.cycle=c.effectiveness_cycle and a.uploader_email=actor and a.state='ready' and a.verification_id is null;
 if p_outcome='effective' then
  next_stage:='closure_review';
  update qualisphere_supplier_portal.scar_cases set stage=next_stage,closure_approver_email=null,closure_due_date=null where scar_id=c.scar_id and tenant_id=c.tenant_id;
 else
  next_stage:='implementation_pending';
  update qualisphere_supplier_portal.scar_cases set stage=next_stage,implementation_cycle=implementation_cycle+1,implementation_due_date=p_revised_due_date,
   effectiveness_cycle=effectiveness_cycle+1,effectiveness_owner_email=null,effectiveness_due_date=null,closure_approver_email=null,closure_due_date=null
   where scar_id=c.scar_id and tenant_id=c.tenant_id;
 end if;
 insert into qualisphere_supplier_portal.portal_events(scar_id,tenant_id,actor,event_type,details)
 values(c.scar_id,c.tenant_id,actor,'effectiveness_'||p_outcome,jsonb_build_object('verification_id',vid,'cycle',c.effectiveness_cycle,'implementation_submission_id',s.id));
 return jsonb_build_object('stage',next_stage,'verification_id',vid);
end $function$
;

CREATE OR REPLACE FUNCTION qualisphere_supplier_portal.v2_restart_implementation(p_scar uuid, p_tenant uuid, p_due date)
 RETURNS text
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare c qualisphere_supplier_portal.scar_cases; next_stage text;
begin
 select * into c from qualisphere_supplier_portal.scar_cases where scar_id=p_scar and tenant_id=p_tenant and workflow_version=2 for update;
 if not found or qualisphere_supplier_portal.v2_agreed_effectiveness(p_scar,p_tenant) is null
 or p_due is null or not isfinite(p_due) or p_due<current_date then
  raise exception 'Current agreement and revised implementation Due By required.' using errcode='55000'; end if;
 update qualisphere_supplier_portal.verification_attachments set state='abandoned' where scar_id=p_scar and tenant_id=p_tenant and verification_id is null and state in ('pending','ready');
 if p_due is distinct from c.implementation_due_date then
  next_stage:='v2_effectiveness_proposal_pending';
  update qualisphere_supplier_portal.scar_cases set stage=next_stage,implementation_due_date=p_due,
   effectiveness_proposal_cycle=effectiveness_proposal_cycle+1,effectiveness_agreement_version=effectiveness_agreement_version+1,
   agreed_effectiveness_id=null,effectiveness_due_date=null,
   implementation_cycle=implementation_cycle+1,supplier_effectiveness_cycle=supplier_effectiveness_cycle+1,
   effectiveness_cycle=effectiveness_cycle+1,closure_cycle=closure_cycle+1,effectiveness_owner_email=null,customer_verification_due_date=null,closure_approver_email=null,closure_due_date=null
  where scar_id=p_scar and tenant_id=p_tenant;
 else
  next_stage:='v2_implementation_pending';
  update qualisphere_supplier_portal.scar_cases set stage=next_stage,
   implementation_cycle=implementation_cycle+1,supplier_effectiveness_cycle=supplier_effectiveness_cycle+1,
   effectiveness_cycle=effectiveness_cycle+1,closure_cycle=closure_cycle+1,effectiveness_owner_email=null,customer_verification_due_date=null,closure_approver_email=null,closure_due_date=null
  where scar_id=p_scar and tenant_id=p_tenant;
 end if;
 return next_stage;
end $function$
;

CREATE OR REPLACE FUNCTION qualisphere_supplier_portal.v2_restart_investigation(p_scar uuid, p_tenant uuid, p_due date)
 RETURNS text
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
 if p_due is null or not isfinite(p_due) or p_due<current_date then raise exception 'Revised investigation Due By required.' using errcode='22023'; end if;
 perform 1 from qualisphere_supplier_portal.scar_cases where scar_id=p_scar and tenant_id=p_tenant and workflow_version=2 for update;
 if not found then raise exception 'V2 SCAR required.' using errcode='55000'; end if;
 update qualisphere_supplier_portal.verification_attachments set state='abandoned' where scar_id=p_scar and tenant_id=p_tenant and verification_id is null and state in ('pending','ready');
 update qualisphere_supplier_portal.scar_cases set stage='v2_investigation_pending',investigation_due_date=p_due,
  investigation_cycle=investigation_cycle+1,effectiveness_proposal_cycle=effectiveness_proposal_cycle+1,
  effectiveness_agreement_version=effectiveness_agreement_version+1,implementation_cycle=implementation_cycle+1,
  supplier_effectiveness_cycle=supplier_effectiveness_cycle+1,effectiveness_cycle=effectiveness_cycle+1,closure_cycle=closure_cycle+1,
  implementation_due_date=null,agreed_effectiveness_id=null,effectiveness_due_date=null,
  effectiveness_owner_email=null,customer_verification_due_date=null,closure_approver_email=null,closure_due_date=null
 where scar_id=p_scar and tenant_id=p_tenant and workflow_version=2;
 if not found then raise exception 'V2 SCAR required.' using errcode='55000'; end if;
 return 'v2_investigation_pending';
end $function$
;

revoke all on function qualisphere_supplier_portal.default_finalization_owner(),qualisphere_supplier_portal.lock_verification_case(uuid,uuid,integer),qualisphere_supplier_portal.v2_restart_implementation(uuid,uuid,date),qualisphere_supplier_portal.v2_restart_investigation(uuid,uuid,date) from public,anon,authenticated,service_role;

-- Final internal verification: review the actual signed supplier result,
-- perform the agreed customer-side check or document N/A, and electronically
-- sign a separate overall determination. "Effective" is impossible when
-- either applicable check failed.
create function public.qualisphere_scar_complete_v2_effectiveness(
 p_tenant_id uuid,p_scar_id uuid,p_cycle integer,p_agreement_id uuid,p_supplier_result_id uuid,p_verified_on date,
 p_supplier_result_review text,p_customer_outcome text,p_customer_findings text,p_customer_evidence_reference text,p_customer_na_reason text,
 p_outcome text,p_return_to text,p_revised_due_date date,p_supplier_feedback text,p_signature_email text,p_attested boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare c qualisphere_supplier_portal.scar_cases; a qualisphere_supplier_portal.v2_effectiveness_agreements;
 i qualisphere_supplier_portal.supplier_submissions; s qualisphere_supplier_portal.supplier_submissions;
 actor text; protocol_id uuid; result_id uuid; implementation_id uuid; needs_customer boolean;
 review_text text:=nullif(trim(p_supplier_result_review),''); findings_text text:=nullif(trim(p_customer_findings),'');
 evidence_text text:=nullif(trim(p_customer_evidence_reference),''); na_text text:=nullif(trim(p_customer_na_reason),'');
 feedback text:=nullif(trim(p_supplier_feedback),''); method_text text; manifest jsonb; vid uuid; next_stage text; actual_next text; earliest date;
begin
 c:=qualisphere_supplier_portal.lock_verification_case(p_tenant_id,p_scar_id,p_cycle);
 actor:=c.effectiveness_owner_email;
 if c.workflow_version<>2 or c.stage<>'v2_customer_effectiveness_pending' then
  raise exception 'Current versioned customer verification required.' using errcode='55000'; end if;
 if lower(trim(p_signature_email)) is distinct from actor or p_attested is distinct from true then
  raise exception 'Confirm the signed-in employee email and signature meaning.' using errcode='42501'; end if;
 protocol_id:=qualisphere_supplier_portal.v2_agreed_effectiveness(c.scar_id,c.tenant_id);
 result_id:=qualisphere_supplier_portal.v2_current_supplier_result(c.scar_id,c.tenant_id);
 implementation_id:=qualisphere_supplier_portal.v2_accepted_implementation(c.scar_id,c.tenant_id);
 if protocol_id is null or result_id is null or implementation_id is null
 or p_agreement_id is distinct from protocol_id or p_supplier_result_id is distinct from result_id then
  raise exception 'Current signed agreement, accepted implementation and supplier effectiveness results required.' using errcode='55000'; end if;
 select * into a from qualisphere_supplier_portal.v2_effectiveness_agreements where id=protocol_id and scar_id=c.scar_id and tenant_id=c.tenant_id;
 select * into i from qualisphere_supplier_portal.supplier_submissions where id=implementation_id and scar_id=c.scar_id and tenant_id=c.tenant_id;
 select * into s from qualisphere_supplier_portal.supplier_submissions where id=result_id and scar_id=c.scar_id and tenant_id=c.tenant_id;
 needs_customer:=(a.protocol->>'customer_required')::boolean;
 if needs_customer is null or p_verified_on is null or not isfinite(p_verified_on) or p_verified_on>current_date or review_text is null or length(review_text)>6000
 or length(coalesce(findings_text,''))>6000 or length(coalesce(evidence_text,''))>6000 or length(coalesce(na_text,''))>6000
 or p_outcome is null or p_outcome not in ('effective','ineffective') or length(coalesce(feedback,''))>6000 then
  raise exception 'Verification date, supplier result review and valid outcome required.' using errcode='22023'; end if;
 if needs_customer then
  if p_customer_outcome is null or p_customer_outcome not in ('effective','ineffective') or findings_text is null or evidence_text is null or na_text is not null then
   raise exception 'Record customer results against the agreed criteria, outcome and objective evidence.' using errcode='22023'; end if;
  method_text:=nullif(trim(a.protocol->>'customer_method'),'');
  earliest:=(i.response_snapshot->>'actual_completion_date')::date;
 else
  if p_customer_outcome is distinct from 'not_applicable' or na_text is null or findings_text is not null or evidence_text is not null then
   raise exception 'Document why the agreed customer-side check is not applicable.' using errcode='22023'; end if;
  -- No customer measurement invented; this is an internal review of linked
  -- signed supplier results, not a customer inspection report.
  method_text:='Customer-side verification not applicable under agreed protocol';
  findings_text:=na_text;
  evidence_text:='Review of linked signed supplier effectiveness results and evidence';
  earliest:=s.submitted_at::date;
 end if;
 if method_text is null or earliest is null or p_verified_on<earliest then raise exception 'Actual check/review date cannot precede its prerequisite.' using errcode='22023'; end if;
 if p_outcome='effective' and (s.response_snapshot->>'outcome' is distinct from 'effective' or p_customer_outcome not in ('effective','not_applicable')) then
  raise exception 'An ineffective supplier or customer check cannot be approved as effective.' using errcode='22023'; end if;
 if p_outcome='ineffective' then
  if p_return_to is null or p_return_to not in ('implementation','investigation') or p_revised_due_date is null or not isfinite(p_revised_due_date) or p_revised_due_date<current_date or feedback is null then
   raise exception 'Ineffective result requires return destination, supplier feedback and revised Due By.' using errcode='22023'; end if;
  next_stage:=case when p_return_to='investigation' then 'v2_investigation_pending'
   when p_revised_due_date is distinct from c.implementation_due_date then 'v2_effectiveness_proposal_pending' else 'v2_implementation_pending' end;
 elsif p_return_to is not null or p_revised_due_date is not null or feedback is not null then
  raise exception 'Effective determination cannot include a supplier rework instruction.' using errcode='22023';
 else next_stage:='v2_closure_review';
 end if;
 if exists(select 1 from qualisphere_supplier_portal.verification_attachments va where va.scar_id=c.scar_id and va.tenant_id=c.tenant_id and va.cycle=c.effectiveness_cycle
 and va.uploader_email=actor and va.verification_id is null and va.state='pending' and va.created_at>=clock_timestamp()-interval '15 minutes') then
  raise exception 'Finish or remove pending verification evidence before signing.' using errcode='55000'; end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',va.id,'name',va.original_name,'media_type',va.media_type,'byte_size',va.byte_size,'sha256',va.sha256) order by va.created_at),'[]'::jsonb)
 into manifest from qualisphere_supplier_portal.verification_attachments va
 where va.scar_id=c.scar_id and va.tenant_id=c.tenant_id and va.cycle=c.effectiveness_cycle and va.uploader_email=actor and va.state='ready' and va.verification_id is null;
 if needs_customer and jsonb_array_length(manifest)=0 then raise exception 'Attach objective customer verification evidence.' using errcode='22023'; end if;
 insert into qualisphere_supplier_portal.effectiveness_verifications(
  scar_id,tenant_id,cycle,implementation_submission_id,assigned_due_date,verifier_email,verified_on,method,findings,evidence_reference,evidence_manifest,
  outcome,supplier_feedback,revised_implementation_due_date,next_implementation_cycle,signed_by,signature_meaning,
  v2_agreement_id,supplier_effectiveness_submission_id,v2_signer_user_id,customer_required,customer_outcome,customer_na_reason,supplier_result_review,v2_return_to,v2_next_due_date,v2_next_stage)
 values(c.scar_id,c.tenant_id,c.effectiveness_cycle,i.id,c.customer_verification_due_date,actor,p_verified_on,method_text,findings_text,evidence_text,manifest,
  p_outcome,feedback,case when p_return_to='implementation' then p_revised_due_date end,
  case when p_outcome='ineffective' then c.implementation_cycle+1 end,actor,
  case when p_outcome='effective' then 'Verify supplier corrective action effectiveness' else 'Verify ineffective corrective action; return for rework' end,
  a.id,s.id,auth.uid(),needs_customer,p_customer_outcome,na_text,review_text,p_return_to,p_revised_due_date,case when p_outcome='ineffective' then next_stage end)
 returning id into vid;
 update qualisphere_supplier_portal.verification_attachments va set verification_id=vid
 where va.scar_id=c.scar_id and va.tenant_id=c.tenant_id and va.cycle=c.effectiveness_cycle and va.uploader_email=actor and va.state='ready' and va.verification_id is null;
 if p_outcome='effective' then
  update qualisphere_supplier_portal.scar_cases set stage=next_stage,closure_approver_email=null,closure_due_date=null where scar_id=c.scar_id and tenant_id=c.tenant_id;
 else
  if p_return_to='investigation' then actual_next:=qualisphere_supplier_portal.v2_restart_investigation(c.scar_id,c.tenant_id,p_revised_due_date);
  else actual_next:=qualisphere_supplier_portal.v2_restart_implementation(c.scar_id,c.tenant_id,p_revised_due_date); end if;
  if actual_next is distinct from next_stage then raise exception 'Rework route changed.' using errcode='55000'; end if;
 end if;
 insert into qualisphere_supplier_portal.portal_events(scar_id,tenant_id,actor,event_type,details)
 values(c.scar_id,c.tenant_id,actor,'v2_effectiveness_'||p_outcome,jsonb_build_object('verification_id',vid,'cycle',c.effectiveness_cycle,
 'agreement_id',a.id,'supplier_result_id',s.id,'implementation_submission_id',i.id,'return_to',p_return_to,'next_stage',next_stage,'next_due_date',p_revised_due_date));
 return jsonb_build_object('stage',next_stage,'verification_id',vid);
end $$;

-- Separate signature. Public register is mirrored atomically using the existing
-- transaction-scoped closure guard, only after the exact effective verification.
create function public.qualisphere_scar_decide_v2_closure(
 p_tenant_id uuid,p_scar_id uuid,p_cycle integer,p_verification_id uuid,p_decision text,p_comments text,
 p_return_to text,p_supplier_feedback text,p_revised_due_date date,p_signature_email text,p_attested boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare c qualisphere_supplier_portal.scar_cases; v qualisphere_supplier_portal.effectiveness_verifications; record_row public.scars;
 actor text; comment_text text:=nullif(trim(p_comments),''); feedback text:=nullif(trim(p_supplier_feedback),'');
 expected_verification uuid; next_stage text; actual_next text; did uuid; stamp timestamptz:=now();
begin
 if auth.uid() is null or not exists(select 1 from public.scar_permission_activation a where a.tenant_id=p_tenant_id)
 or not coalesce(public.qualisphere_scar_permissions(p_tenant_id) @> array['scar.view','scar.approve']::text[],false) then
  raise exception 'SCAR approval permission required.' using errcode='42501'; end if;
 select lower(trim(u.email)) into actor from auth.users u where u.id=auth.uid();
 if actor is null or lower(trim(p_signature_email)) is distinct from actor or p_attested is distinct from true then
  raise exception 'Confirm the signed-in employee email and signature meaning.' using errcode='42501'; end if;
 if p_decision is null or p_decision not in ('approved','returned') or length(coalesce(comment_text,''))>6000 or length(coalesce(feedback,''))>6000
 or (p_decision='approved' and (p_return_to is not null or p_revised_due_date is not null or feedback is not null))
 or (p_decision='returned' and (comment_text is null or p_return_to is null or p_return_to not in ('implementation','investigation','effectiveness')))
 or (p_decision='returned' and p_return_to='effectiveness' and (p_revised_due_date is not null or feedback is not null))
 or (p_decision='returned' and p_return_to in ('implementation','investigation') and (feedback is null or p_revised_due_date is null or not isfinite(p_revised_due_date) or p_revised_due_date<current_date)) then
  raise exception 'Valid signed decision, return instructions and supplier Due By when applicable required.' using errcode='22023'; end if;
 -- Respect issuance lock order: public register then private case.
 select * into record_row from public.scars where id=p_scar_id and tenant_id=p_tenant_id for update;
 if not found or not record_row.portal_managed or lower(coalesce(record_row.status,''))='closed' or lower(coalesce(record_row.scar_status,''))='closed' then
  raise exception 'Open portal-managed SCAR required.' using errcode='42501'; end if;
 select * into c from qualisphere_supplier_portal.scar_cases where scar_id=p_scar_id and tenant_id=p_tenant_id for update;
 if not found or c.workflow_version<>2 or c.closure_approver_email is distinct from actor
 or not qualisphere_supplier_portal.closure_approver_eligible(c.tenant_id,c.scar_id,actor) then
  raise exception 'Only the assigned employee with SCAR closure approval permission may decide.' using errcode='42501'; end if;
 if c.stage<>'v2_closure_review' or p_cycle is distinct from c.closure_cycle then raise exception 'Closure review is no longer pending.' using errcode='55000'; end if;
 expected_verification:=qualisphere_supplier_portal.v2_current_effective_verification(c.scar_id,c.tenant_id);
 if expected_verification is null or p_verification_id is distinct from expected_verification then
  raise exception 'Current effective verification of accepted supplier and customer results required.' using errcode='55000'; end if;
 select * into v from qualisphere_supplier_portal.effectiveness_verifications where id=expected_verification and scar_id=c.scar_id and tenant_id=c.tenant_id;
 next_stage:=case when p_decision='approved' then 'closed' when p_return_to='effectiveness' then 'v2_customer_effectiveness_pending'
  when p_return_to='investigation' then 'v2_investigation_pending'
  when p_revised_due_date is distinct from c.implementation_due_date then 'v2_effectiveness_proposal_pending' else 'v2_implementation_pending' end;
 insert into qualisphere_supplier_portal.closure_decisions(scar_id,tenant_id,cycle,verification_id,assigned_due_date,approver_email,decision,comments,return_to,
  supplier_feedback,revised_implementation_due_date,next_implementation_cycle,signed_by,signature_meaning,signed_at,
  v2_agreement_id,supplier_effectiveness_submission_id,v2_signer_user_id,v2_next_due_date,v2_next_stage)
 values(c.scar_id,c.tenant_id,c.closure_cycle,v.id,c.closure_due_date,actor,p_decision,comment_text,p_return_to,
  feedback,case when p_return_to='implementation' then p_revised_due_date end,
  case when p_return_to in ('implementation','investigation') then c.implementation_cycle+1 end,
  actor,case when p_decision='approved' then 'Approve SCAR closure after effective supplier and customer verification' else 'Return SCAR for additional action' end,stamp,
  v.v2_agreement_id,v.supplier_effectiveness_submission_id,auth.uid(),p_revised_due_date,next_stage) returning id into did;
 if p_decision='approved' then
  update qualisphere_supplier_portal.scar_cases set stage='closed',closed_at=stamp,closed_by=actor where scar_id=c.scar_id and tenant_id=c.tenant_id;
  insert into qualisphere_supplier_portal.closure_write_context(transaction_id,scar_id,tenant_id,actor_id) values(txid_current(),c.scar_id,c.tenant_id,auth.uid());
  update public.scars set status='closed',scar_status='closed',closed_by=actor,closed_at=stamp,updated_at=stamp where id=c.scar_id and tenant_id=c.tenant_id;
  if not found then raise exception 'SCAR register closure failed.' using errcode='55000'; end if;
  delete from qualisphere_supplier_portal.closure_write_context where transaction_id=txid_current() and scar_id=c.scar_id and actor_id=auth.uid();
 elsif p_return_to='effectiveness' then
  -- Only repeat the internal check; keep immutable accepted supplier evidence
  -- and agreed criteria unchanged. No supplier deadline is fabricated.
  update qualisphere_supplier_portal.verification_attachments set state='abandoned'
   where scar_id=c.scar_id and tenant_id=c.tenant_id and verification_id is null and state in ('pending','ready');
  update qualisphere_supplier_portal.scar_cases set stage=next_stage,effectiveness_cycle=effectiveness_cycle+1,closure_cycle=closure_cycle+1,
   effectiveness_owner_email=null,customer_verification_due_date=null,closure_approver_email=null,closure_due_date=null
   where scar_id=c.scar_id and tenant_id=c.tenant_id;
 else
  if p_return_to='investigation' then actual_next:=qualisphere_supplier_portal.v2_restart_investigation(c.scar_id,c.tenant_id,p_revised_due_date);
  else actual_next:=qualisphere_supplier_portal.v2_restart_implementation(c.scar_id,c.tenant_id,p_revised_due_date); end if;
  if actual_next is distinct from next_stage then raise exception 'Rework route changed.' using errcode='55000'; end if;
 end if;
 insert into qualisphere_supplier_portal.portal_events(scar_id,tenant_id,actor,event_type,details)
 values(c.scar_id,c.tenant_id,actor,'v2_closure_'||p_decision,jsonb_build_object('decision_id',did,'cycle',c.closure_cycle,'verification_id',v.id,
 'return_to',p_return_to,'next_stage',next_stage,'next_due_date',p_revised_due_date));
 return jsonb_build_object('stage',next_stage,'decision_id',did);
end $$;

-- Employees can review current protocol, supplier results, objective evidence,
-- and immutable internal decision records. Never expose this projection to an
-- external supplier session.
create function public.qualisphere_scar_v2_finalization_internal_state(p_tenant_id uuid,p_scar_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or not coalesce(public.qualisphere_scar_permissions(p_tenant_id) @> array['scar.view']::text[],false)
 or not exists(select 1 from public.scar_permission_activation a where a.tenant_id=p_tenant_id) then
  raise exception 'SCAR view permission required.' using errcode='42501'; end if;
 return (select jsonb_build_object('stage',c.stage,'effectiveness_cycle',c.effectiveness_cycle,'closure_cycle',c.closure_cycle,
  'effectiveness_owner_email',c.effectiveness_owner_email,'customer_verification_due_date',c.customer_verification_due_date,
  'effectiveness_due_date',c.effectiveness_due_date,'implementation_due_date',c.implementation_due_date,
  'closure_approver_email',c.closure_approver_email,'closure_due_date',c.closure_due_date,'closed_at',c.closed_at,'closed_by',c.closed_by,
  'agreement_id',a.id,'agreement_version',a.version,'protocol',a.protocol,
  'supplier_result_id',s.id,'supplier_result_outcome',s.response_snapshot->>'outcome','supplier_result_response',s.response_snapshot,'supplier_result_submitted_on',s.submitted_at::date,
  'implementation_completed_on',i.response_snapshot->>'actual_completion_date',
  'current_verification_id',qualisphere_supplier_portal.v2_current_effective_verification(c.scar_id,c.tenant_id),
  'verifications',coalesce((select jsonb_agg(to_jsonb(v) order by v.cycle desc) from qualisphere_supplier_portal.effectiveness_verifications v where v.scar_id=c.scar_id and v.tenant_id=c.tenant_id and v.v2_agreement_id is not null),'[]'::jsonb),
  'closure_decisions',coalesce((select jsonb_agg(to_jsonb(cd) order by cd.cycle desc) from qualisphere_supplier_portal.closure_decisions cd where cd.scar_id=c.scar_id and cd.tenant_id=c.tenant_id and cd.v2_agreement_id is not null),'[]'::jsonb))
 from qualisphere_supplier_portal.scar_cases c
 left join qualisphere_supplier_portal.v2_effectiveness_agreements a on a.id=qualisphere_supplier_portal.v2_agreed_effectiveness(c.scar_id,c.tenant_id) and a.scar_id=c.scar_id and a.tenant_id=c.tenant_id
 left join qualisphere_supplier_portal.supplier_submissions s on s.id=qualisphere_supplier_portal.v2_current_supplier_result(c.scar_id,c.tenant_id) and s.scar_id=c.scar_id and s.tenant_id=c.tenant_id
 left join qualisphere_supplier_portal.supplier_submissions i on i.id=qualisphere_supplier_portal.v2_accepted_implementation(c.scar_id,c.tenant_id) and i.scar_id=c.scar_id and i.tenant_id=c.tenant_id
 where c.scar_id=p_scar_id and c.tenant_id=p_tenant_id and c.workflow_version=2);
end $$;

-- The current authorized recipient sees final decisions, dates and explicitly
-- supplier-visible rework instructions. Confidential customer findings, evidence
-- manifests, employee identities, notes and closure comments are never included.
create function public.qualisphere_supplier_v2_finalization_state(p_session_digest text)
returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('stage',c.stage,'closed_at',c.closed_at,
 'verifications',coalesce((select jsonb_agg(jsonb_build_object('id',v.id,'cycle',v.cycle,'outcome',v.outcome,'signed_at',v.signed_at,
  'supplier_feedback',v.supplier_feedback,'return_to',v.v2_return_to,'next_due_date',v.v2_next_due_date,'next_stage',v.v2_next_stage) order by v.cycle desc)
  from qualisphere_supplier_portal.effectiveness_verifications v join qualisphere_supplier_portal.supplier_submissions sr
   on sr.id=v.supplier_effectiveness_submission_id and sr.scar_id=v.scar_id and sr.tenant_id=v.tenant_id and sr.grant_id=x.grant_id
  where v.scar_id=c.scar_id and v.tenant_id=c.tenant_id and v.v2_agreement_id is not null),'[]'::jsonb),
 'closure_decisions',coalesce((select jsonb_agg(jsonb_build_object('id',cd.id,'cycle',cd.cycle,'decision',cd.decision,'signed_at',cd.signed_at,
  'supplier_feedback',cd.supplier_feedback,'return_to',cd.return_to,'next_due_date',cd.v2_next_due_date,'next_stage',cd.v2_next_stage) order by cd.cycle desc)
  from qualisphere_supplier_portal.closure_decisions cd join qualisphere_supplier_portal.supplier_submissions sr
   on sr.id=cd.supplier_effectiveness_submission_id and sr.scar_id=cd.scar_id and sr.tenant_id=cd.tenant_id and sr.grant_id=x.grant_id
  where cd.scar_id=c.scar_id and cd.tenant_id=c.tenant_id and cd.v2_agreement_id is not null),'[]'::jsonb))
 from qualisphere_supplier_portal.plan_session_context(p_session_digest) x
 join qualisphere_supplier_portal.scar_cases c on c.scar_id=x.scar_id and c.tenant_id=x.tenant_id and c.workflow_version=2
$$;
revoke all on function public.qualisphere_scar_complete_v2_effectiveness(uuid,uuid,integer,uuid,uuid,date,text,text,text,text,text,text,text,date,text,text,boolean),
 public.qualisphere_scar_decide_v2_closure(uuid,uuid,integer,uuid,text,text,text,text,date,text,boolean),
 public.qualisphere_scar_v2_finalization_internal_state(uuid,uuid),public.qualisphere_supplier_v2_finalization_state(text)
 from public,anon,authenticated,service_role;
grant execute on function public.qualisphere_scar_complete_v2_effectiveness(uuid,uuid,integer,uuid,uuid,date,text,text,text,text,text,text,text,date,text,text,boolean),
 public.qualisphere_scar_decide_v2_closure(uuid,uuid,integer,uuid,text,text,text,text,date,text,boolean),
 public.qualisphere_scar_v2_finalization_internal_state(uuid,uuid) to authenticated;
grant execute on function public.qualisphere_supplier_v2_finalization_state(text) to service_role;
commit;
