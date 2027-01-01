-- Enhanced SCAR phase 2. New stages and explicit due dates, dormant until final activation.
-- The version is private and defaults to 1. No existing case is upgraded, and
-- no creation/assignment path can set version 2 in this migration. Phase 5 will
-- mark only newly initiated SCARs in explicitly activated tenants.
begin;
alter table qualisphere_supplier_portal.scar_cases
 add column workflow_version smallint not null default 1 check(workflow_version in (1,2)),
 add column initial_response_due_date date,
 add column investigation_due_date date,
 add column initial_response_cycle integer not null default 1 check(initial_response_cycle>0),
 add column investigation_cycle integer not null default 1 check(investigation_cycle>0),
 drop constraint scar_cases_stage_check,
 add constraint scar_cases_stage_check check(
  (workflow_version=1 and stage in ('draft','plan_pending','plan_review','implementation_pending','implementation_review','effectiveness_pending','closure_review','closed'))
  or (workflow_version=2 and stage in ('draft','v2_initial_pending','v2_initial_review','v2_investigation_pending','v2_investigation_review','v2_effectiveness_proposal_pending'))),
 add constraint scar_v2_stage_deadlines check(workflow_version=1 or stage='draft'
  or (initial_response_due_date is not null and issued_at is not null
   and (stage in ('v2_initial_pending','v2_initial_review') or investigation_due_date is not null)
   and (stage <> 'v2_effectiveness_proposal_pending' or implementation_due_date is not null)));
alter table qualisphere_supplier_portal.supplier_drafts drop constraint supplier_drafts_phase_check,
 add constraint supplier_drafts_phase_check check(phase in ('plan','implementation','initial_response','investigation'));
alter table qualisphere_supplier_portal.supplier_submissions drop constraint supplier_submissions_phase_check,
 add constraint supplier_submissions_phase_check check(phase in ('plan','implementation','initial_response','investigation')),
 add column response_due_date date,
 add constraint scar_v2_signed_response_due check(phase not in ('initial_response','investigation') or (response_due_date is not null and signer_name is not null));
alter table qualisphere_supplier_portal.submission_reviews add column next_due_date date,
 add column signature_meaning text;
alter table qualisphere_supplier_portal.supplier_attachments drop constraint supplier_attachments_phase_check,
 add constraint supplier_attachments_phase_check check(phase in ('plan','implementation','initial_response','investigation'));

-- Both workflows use the existing private evidence bucket, reservations,
-- immutable manifest trigger and storage download guard. V2 phases are editable
-- only on the exact current cycle in a V2 case. All callers first verify the grant.
create function qualisphere_supplier_portal.v2_response_editable(p_scar uuid,p_tenant uuid,p_phase text,p_cycle integer)
returns boolean language sql stable set search_path='' as $$
 select exists(select 1 from qualisphere_supplier_portal.scar_cases c
 where c.scar_id=p_scar and c.tenant_id=p_tenant and c.workflow_version=2 and
 ((p_phase='initial_response' and c.stage='v2_initial_pending' and c.initial_response_cycle=p_cycle)
 or (p_phase='investigation' and c.stage='v2_investigation_pending' and c.investigation_cycle=p_cycle)))
$$;
revoke all on function qualisphere_supplier_portal.v2_response_editable(uuid,uuid,text,integer) from public,anon,authenticated,service_role;

-- Version-specific state projections. The supplier sees only their own signed
-- responses and feedback; internal review notes never cross the portal boundary.
create function qualisphere_supplier_portal.v2_response_history(p_scar uuid,p_tenant uuid,p_grant uuid,p_internal boolean)
returns jsonb language sql stable set search_path='' as $$
 select coalesce(jsonb_agg(
 jsonb_build_object('id',s.id,'phase',s.phase,'cycle',s.cycle,'response',s.response_snapshot,
 'due_date',s.response_due_date,'submitted_at',s.submitted_at,'signed_by',s.signed_by,'signer_name',s.signer_name,
 'signature_meaning',s.signature_meaning,'decision',r.decision,'supplier_feedback',r.supplier_feedback,
 'reviewed_at',r.reviewed_at,'next_due_date',r.next_due_date)
 || case when p_internal then jsonb_build_object('internal_notes',r.internal_notes,'reviewed_by',r.reviewed_by,'review_signature_meaning',r.signature_meaning) else '{}'::jsonb end
 order by s.submitted_at desc,s.id),'[]'::jsonb)
 from qualisphere_supplier_portal.supplier_submissions s
 left join qualisphere_supplier_portal.submission_reviews r on r.submission_id=s.id and r.scar_id=s.scar_id and r.tenant_id=s.tenant_id
 where s.scar_id=p_scar and s.tenant_id=p_tenant and s.phase in ('initial_response','investigation')
 and (p_internal or s.grant_id=p_grant)
$$;
revoke all on function qualisphere_supplier_portal.v2_response_history(uuid,uuid,uuid,boolean) from public,anon,authenticated,service_role;

create function public.qualisphere_supplier_v2_response_state(p_session_digest text)
returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('stage',c.stage,'initial_response_due_date',c.initial_response_due_date,'investigation_due_date',c.investigation_due_date,
 'implementation_due_date',c.implementation_due_date,
 'initial_response_cycle',c.initial_response_cycle,'investigation_cycle',c.investigation_cycle,
 'draft',(select d.response from qualisphere_supplier_portal.supplier_drafts d
 where d.scar_id=c.scar_id and d.tenant_id=c.tenant_id and d.grant_id=x.grant_id
 and qualisphere_supplier_portal.v2_response_editable(c.scar_id,c.tenant_id,d.phase,d.cycle)),
 'history',qualisphere_supplier_portal.v2_response_history(c.scar_id,c.tenant_id,x.grant_id,false))
 from qualisphere_supplier_portal.plan_session_context(p_session_digest) x
 join qualisphere_supplier_portal.scar_cases c on c.scar_id=x.scar_id and c.tenant_id=x.tenant_id and c.workflow_version=2
$$;

create function public.qualisphere_supplier_write_v2_response(p_session_digest text,p_phase text,p_cycle integer,p_response jsonb,p_submit boolean,p_signer_name text,p_attested boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare x record; c qualisphere_supplier_portal.scar_cases; fields text[]; field text;
 cleaned jsonb:='{}'::jsonb; value text; due date; proposed date; signer text:=nullif(trim(p_signer_name),''); sid uuid; next_stage text;
begin
 select * into x from qualisphere_supplier_portal.lock_response_context(p_session_digest);
 select * into c from qualisphere_supplier_portal.scar_cases where scar_id=x.out_scar and tenant_id=x.out_tenant;
 if not qualisphere_supplier_portal.v2_response_editable(c.scar_id,c.tenant_id,p_phase,p_cycle) then
  raise exception 'Response is no longer editable. Refresh the SCAR.' using errcode='55000'; end if;
 if p_phase='initial_response' then
  fields:=array['containment','immediate_correction','affected_scope']; due:=c.initial_response_due_date; next_stage:='v2_initial_review';
 elsif p_phase='investigation' then
  fields:=array['investigation','root_cause','corrective_actions','proposed_completion_date']; due:=c.investigation_due_date; next_stage:='v2_investigation_review';
 else raise exception 'Unknown response phase.' using errcode='22023'; end if;
 if p_submit is null or p_response is null or jsonb_typeof(p_response)<>'object' or octet_length(p_response::text)>50000
 or exists(select 1 from jsonb_object_keys(p_response) k(key) where not(key=any(fields))) then
  raise exception 'Valid response fields required.' using errcode='22023'; end if;
 foreach field in array fields loop
  if p_response ? field and jsonb_typeof(p_response->field)<>'string' then raise exception 'Response fields must be text.' using errcode='22023'; end if;
  value:=trim(coalesce(p_response->>field,''));
  if length(value)>6000 or (p_submit and value='') then raise exception 'Complete required response fields.' using errcode='22023'; end if;
  cleaned:=cleaned||jsonb_build_object(field,value);
 end loop;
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
 case p_phase when 'initial_response' then 'Submit initial supplier response' else 'Submit investigation and corrective action proposal' end,due) returning id into sid;
 delete from qualisphere_supplier_portal.supplier_drafts where scar_id=c.scar_id and tenant_id=c.tenant_id and grant_id=x.out_grant and phase=p_phase and cycle=p_cycle;
 update qualisphere_supplier_portal.scar_cases set stage=next_stage where scar_id=c.scar_id and tenant_id=c.tenant_id;
 insert into qualisphere_supplier_portal.portal_events(scar_id,tenant_id,actor,event_type,details)
 values(c.scar_id,c.tenant_id,x.out_email,'v2_'||p_phase||'_submitted',jsonb_build_object('submission_id',sid,'cycle',p_cycle,'due_date',due));
 return jsonb_build_object('saved',true,'stage',next_stage,'cycle',p_cycle,'submission_id',sid);
end $$;

create function public.qualisphere_scar_v2_response_internal_state(p_tenant_id uuid,p_scar_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or not (public.qualisphere_scar_permissions(p_tenant_id) @> array['scar.view']::text[])
 or not exists(select 1 from public.scar_permission_activation a where a.tenant_id=p_tenant_id) then
  raise exception 'SCAR view permission required.' using errcode='42501'; end if;
 return (select jsonb_build_object('stage',c.stage,'initial_response_due_date',c.initial_response_due_date,'investigation_due_date',c.investigation_due_date,
 'implementation_due_date',c.implementation_due_date,'initial_response_cycle',c.initial_response_cycle,'investigation_cycle',c.investigation_cycle,
 'history',qualisphere_supplier_portal.v2_response_history(c.scar_id,c.tenant_id,null,true))
 from qualisphere_supplier_portal.scar_cases c where c.scar_id=p_scar_id and c.tenant_id=p_tenant_id and c.workflow_version=2);
end $$;

create function public.qualisphere_scar_review_v2_response(p_tenant_id uuid,p_scar_id uuid,p_submission_id uuid,p_decision text,p_next_due_date date,p_supplier_feedback text,p_internal_notes text,p_attested boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare c qualisphere_supplier_portal.scar_cases; s qualisphere_supplier_portal.supplier_submissions;
 actor text; perms text[]; response_phase text; response_cycle integer; next_stage text; meaning text;
 feedback text:=nullif(trim(p_supplier_feedback),''); notes text:=nullif(trim(p_internal_notes),'');
begin
 if auth.uid() is null or not exists(select 1 from public.scar_permission_activation a where a.tenant_id=p_tenant_id) then
  raise exception 'SCAR workflow unavailable.' using errcode='42501'; end if;
 select lower(trim(u.email)) into actor from auth.users u where u.id=auth.uid();
 perms:=public.qualisphere_scar_permissions(p_tenant_id);
 if actor is null or not coalesce(perms @> array['scar.view','scar.own','scar.review']::text[],false) then
  raise exception 'SCAR review permission required.' using errcode='42501'; end if;
 if p_decision is null or p_decision not in ('accepted','returned') or p_attested is distinct from true
 or p_next_due_date is null or not isfinite(p_next_due_date) or p_next_due_date<current_date or length(coalesce(feedback,''))>6000
 or length(coalesce(notes,''))>6000 or (p_decision='returned' and feedback is null) then
  raise exception 'Signed decision, current or future Due By, and return feedback when applicable are required.' using errcode='22023'; end if;
 select * into c from qualisphere_supplier_portal.scar_cases where scar_id=p_scar_id and tenant_id=p_tenant_id for update;
 if not found or c.workflow_version<>2 or (c.owner_email is distinct from actor and not (perms @> array['scar.coordinate']::text[])) then
  raise exception 'Assigned V2 SCAR Owner or Coordinator required.' using errcode='42501'; end if;
 if c.stage='v2_initial_review' then response_phase:='initial_response';response_cycle:=c.initial_response_cycle;
 elsif c.stage='v2_investigation_review' then response_phase:='investigation';response_cycle:=c.investigation_cycle;
 else raise exception 'No current response awaiting review.' using errcode='55000'; end if;
 select * into s from qualisphere_supplier_portal.supplier_submissions where id=p_submission_id and scar_id=c.scar_id and tenant_id=c.tenant_id
  and supplier_submissions.phase=response_phase and supplier_submissions.cycle=response_cycle;
 if not found then raise exception 'Current signed submission required.' using errcode='55000'; end if;
 meaning:=case when p_decision='returned' then 'Return supplier response for revision' when response_phase='initial_response' then 'Accept initial supplier response' else 'Approve corrective action proposal' end;
 insert into qualisphere_supplier_portal.submission_reviews(submission_id,scar_id,tenant_id,decision,supplier_feedback,internal_notes,reviewed_by,next_due_date,signature_meaning)
 values(s.id,c.scar_id,c.tenant_id,p_decision,feedback,notes,actor,p_next_due_date,meaning);
 if response_phase='initial_response' then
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
revoke all on function public.qualisphere_supplier_v2_response_state(text),public.qualisphere_supplier_write_v2_response(text,text,integer,jsonb,boolean,text,boolean),
 public.qualisphere_scar_v2_response_internal_state(uuid,uuid),public.qualisphere_scar_review_v2_response(uuid,uuid,uuid,text,date,text,text,boolean) from public,anon,authenticated,service_role;
grant execute on function public.qualisphere_supplier_v2_response_state(text),public.qualisphere_supplier_write_v2_response(text,text,integer,jsonb,boolean,text,boolean) to service_role;
grant execute on function public.qualisphere_scar_v2_response_internal_state(uuid,uuid),public.qualisphere_scar_review_v2_response(uuid,uuid,uuid,text,date,text,text,boolean) to authenticated;


-- Extend only the editable phase predicate in the existing evidence RPCs.
CREATE OR REPLACE FUNCTION public.qualisphere_supplier_reserve_evidence(p_session_digest text, p_phase text, p_cycle integer, p_name text, p_media_type text, p_byte_size integer, p_sha256 text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare x record; aid uuid:=gen_random_uuid(); object_path text;
begin
 select * into x from qualisphere_supplier_portal.lock_response_context(p_session_digest);
 if not ((p_phase='plan' and x.out_stage='plan_pending' and p_cycle=x.out_plan_cycle)
      or (p_phase='implementation' and x.out_stage='implementation_pending' and p_cycle=x.out_implementation_cycle)
      or qualisphere_supplier_portal.v2_response_editable(x.out_scar,x.out_tenant,p_phase,p_cycle)) then
  raise exception 'Response is not editable.' using errcode='55000';
 end if;
 if p_phase is null or p_cycle is null or p_name is null or length(p_name) not between 1 and 200
 or p_name ~ '[[:cntrl:]/]' or position(chr(92) in p_name)>0
 or p_media_type is null or p_media_type not in ('application/pdf','image/png','image/jpeg','application/vnd.openxmlformats-officedocument.wordprocessingml.document','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet')
 or p_byte_size is null or p_byte_size not between 1 and 3145728 or p_sha256 is null or p_sha256 !~ '^[0-9a-f]{64}$' then
  raise exception 'Invalid evidence file.' using errcode='22023';
 end if;
 -- Expired reservations remain inaccessible for future storage cleanup.
 update qualisphere_supplier_portal.supplier_attachments set state='abandoned' where scar_id=x.out_scar and tenant_id=x.out_tenant
  and grant_id=x.out_grant and phase=p_phase and cycle=p_cycle and state='pending' and created_at<clock_timestamp()-interval '15 minutes';
 if (select count(*) from qualisphere_supplier_portal.supplier_attachments where scar_id=x.out_scar and tenant_id=x.out_tenant
  and grant_id=x.out_grant and phase=p_phase and cycle=p_cycle and state in ('pending','ready'))>=10 then
  raise exception 'Maximum ten evidence files per response cycle.' using errcode='22023';
 end if;
 object_path:=x.out_tenant::text||'/'||x.out_scar::text||'/'||x.out_grant::text||'/'||p_phase||'/'||p_cycle::text||'/'||aid::text;
 insert into qualisphere_supplier_portal.supplier_attachments(id,scar_id,tenant_id,grant_id,phase,cycle,original_name,media_type,byte_size,sha256,object_key)
 values(aid,x.out_scar,x.out_tenant,x.out_grant,p_phase,p_cycle,p_name,p_media_type,p_byte_size,p_sha256,object_path);
 return jsonb_build_object('id',aid,'object_key',object_path);
end $function$
;

CREATE OR REPLACE FUNCTION public.qualisphere_supplier_finalize_evidence(p_session_digest text, p_attachment_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare x record; a qualisphere_supplier_portal.supplier_attachments;
begin
 select * into x from qualisphere_supplier_portal.lock_response_context(p_session_digest);
 select * into a from qualisphere_supplier_portal.supplier_attachments where id=p_attachment_id and scar_id=x.out_scar and tenant_id=x.out_tenant and grant_id=x.out_grant for update;
 if not found or a.state<>'pending' or a.submission_id is not null or a.created_at<clock_timestamp()-interval '15 minutes'
 or not ((a.phase='plan' and x.out_stage='plan_pending' and a.cycle=x.out_plan_cycle)
      or (a.phase='implementation' and x.out_stage='implementation_pending' and a.cycle=x.out_implementation_cycle)
      or qualisphere_supplier_portal.v2_response_editable(x.out_scar,x.out_tenant,a.phase,a.cycle)) then
  raise exception 'Evidence reservation is unavailable.' using errcode='55000';
 end if;
 if not exists(select 1 from storage.objects o where o.bucket_id='scar-portal-evidence' and o.name=a.object_key and o.metadata->>'size'=a.byte_size::text) then
  raise exception 'Evidence upload not confirmed.' using errcode='55000';
 end if;
 update qualisphere_supplier_portal.supplier_attachments set state='ready',uploaded_at=now() where id=a.id;
 return true;
end $function$
;

CREATE OR REPLACE FUNCTION public.qualisphere_supplier_discard_evidence(p_session_digest text, p_attachment_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare x record; a qualisphere_supplier_portal.supplier_attachments;
begin
 select * into x from qualisphere_supplier_portal.lock_response_context(p_session_digest);
 select * into a from qualisphere_supplier_portal.supplier_attachments where id=p_attachment_id and scar_id=x.out_scar and tenant_id=x.out_tenant and grant_id=x.out_grant for update;
 if not found or a.submission_id is not null or a.state not in ('pending','ready','abandoned')
 or not ((a.phase='plan' and x.out_stage='plan_pending' and a.cycle=x.out_plan_cycle)
      or (a.phase='implementation' and x.out_stage='implementation_pending' and a.cycle=x.out_implementation_cycle)
      or qualisphere_supplier_portal.v2_response_editable(x.out_scar,x.out_tenant,a.phase,a.cycle)) then
  raise exception 'Evidence cannot be removed.' using errcode='55000';
 end if;
 update qualisphere_supplier_portal.supplier_attachments set state='abandoned' where id=a.id;
 return a.object_key;
end $function$
;

CREATE OR REPLACE FUNCTION public.qualisphere_supplier_evidence_list(p_session_digest text, p_phase text, p_cycle integer)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select coalesce(jsonb_agg(jsonb_build_object('id',a.id,'name',a.original_name,'byte_size',a.byte_size,'state',a.state,'uploaded_at',a.uploaded_at) order by a.created_at)
 filter(where a.id is not null),'[]'::jsonb)
 from qualisphere_supplier_portal.plan_session_context(p_session_digest) x
 join qualisphere_supplier_portal.scar_cases c on c.scar_id=x.scar_id and c.tenant_id=x.tenant_id
 left join qualisphere_supplier_portal.supplier_attachments a on a.scar_id=x.scar_id and a.tenant_id=x.tenant_id and a.grant_id=x.grant_id
 and a.phase=p_phase and a.cycle=p_cycle and a.state in ('ready','pending')
 and (a.submission_id is not null or ((a.phase='plan' and c.stage='plan_pending' and a.cycle=c.plan_cycle)
 or (a.phase='implementation' and c.stage='implementation_pending' and a.cycle=c.implementation_cycle)
      or qualisphere_supplier_portal.v2_response_editable(c.scar_id,c.tenant_id,a.phase,a.cycle)))
 group by x.grant_id
$function$
;

CREATE OR REPLACE FUNCTION public.qualisphere_supplier_evidence_download(p_session_digest text, p_attachment_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select jsonb_build_object('object_key',a.object_key,'name',a.original_name,'media_type',a.media_type,'byte_size',a.byte_size,'sha256',a.sha256)
 from qualisphere_supplier_portal.plan_session_context(p_session_digest) x
 join qualisphere_supplier_portal.scar_cases c on c.scar_id=x.scar_id and c.tenant_id=x.tenant_id
 join qualisphere_supplier_portal.supplier_attachments a on a.scar_id=x.scar_id and a.tenant_id=x.tenant_id and a.grant_id=x.grant_id
 where a.id=p_attachment_id and a.state='ready'
 and (a.submission_id is not null or (a.phase='plan' and c.stage='plan_pending' and a.cycle=c.plan_cycle)
 or (a.phase='implementation' and c.stage='implementation_pending' and a.cycle=c.implementation_cycle)
      or qualisphere_supplier_portal.v2_response_editable(c.scar_id,c.tenant_id,a.phase,a.cycle))
$function$
;

-- Add version and deadline fields to the two existing projections.
CREATE OR REPLACE FUNCTION public.qualisphere_supplier_session_view(p_session_digest text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select jsonb_build_object('scar_number',s.scar_number,'company_name',t.company_name,'supplier_name',s.supplier_name,
 'title',s.title,'description',coalesce(nullif(trim(s.description),''),nullif(trim(s.issue_summary),''),nullif(trim(s.issue_description),'')),
 'severity',s.severity,'stage',c.stage,'workflow_version',c.workflow_version,'initial_response_due_date',c.initial_response_due_date,'investigation_due_date',c.investigation_due_date,'plan_due_date',c.plan_due_date,
 'implementation_due_date',c.implementation_due_date,'closed_at',c.closed_at,'recipient_email',g.recipient_email,'recovery_reference',g.recovery_reference)
 from qualisphere_supplier_portal.sessions se
 join qualisphere_supplier_portal.recipient_grants g on g.id=se.grant_id and g.revoked_at is null
 join qualisphere_supplier_portal.scar_cases c on c.scar_id=g.scar_id and c.tenant_id=g.tenant_id
 join public.scars s on s.id=c.scar_id and s.tenant_id=c.tenant_id
 join public.tenants t on t.id=c.tenant_id and t.status='active'
 where se.token_digest=p_session_digest and se.revoked_at is null and se.expires_at>now()
 and exists(select 1 from public.scar_permission_activation a where a.tenant_id=c.tenant_id)
 and exists(select 1 from public.tenant_module_access m where m.tenant_id=c.tenant_id and m.module_code='scar' and m.is_enabled)
$function$
;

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
 select jsonb_build_object('owner_email',c.owner_email,'stage',c.stage,'workflow_version',coalesce(c.workflow_version,1),'initial_response_due_date',c.initial_response_due_date,'investigation_due_date',c.investigation_due_date,'plan_due_date',c.plan_due_date,
  'issued_at',c.issued_at,'issued_by',c.issued_by,'recipient_email',g.recipient_email,'recipient_name',g.recipient_name,
  'delivery_status',(select ch.delivery_status from qualisphere_supplier_portal.access_challenges ch where ch.grant_id=g.id order by ch.created_at desc,ch.id desc limit 1))
 into result from public.scars s left join qualisphere_supplier_portal.scar_cases c on c.scar_id=s.id and c.tenant_id=s.tenant_id
 left join qualisphere_supplier_portal.recipient_grants g on g.scar_id=s.id and g.tenant_id=s.tenant_id and g.revoked_at is null
 where s.id=p_scar_id and s.tenant_id=p_tenant_id;
 return result;
end $function$
;

-- First issuance routes according to the private, preassigned case version.
-- Version selection is intentionally unavailable until final rollout.
CREATE OR REPLACE FUNCTION public.qualisphere_scar_prepare_invitation(p_tenant_id uuid, p_scar_id uuid, p_actor text, p_recipient_email text, p_recipient_name text, p_plan_due_date date, p_token_digest text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
 if c.stage='draft' and (p_plan_due_date is null or (c.workflow_version=2 and not isfinite(p_plan_due_date)) or p_plan_due_date<current_date) then raise exception 'A current or future response Due By is required.'; end if;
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
   update qualisphere_supplier_portal.scar_cases set stage=case c.workflow_version when 2 then 'v2_initial_pending' else 'plan_pending' end,plan_due_date=p_plan_due_date,
    initial_response_due_date=case when c.workflow_version=2 then p_plan_due_date else null end,issued_at=now(),issued_by=actor where scar_id=c.scar_id and tenant_id=c.tenant_id;
 end if;
 insert into qualisphere_supplier_portal.portal_events(scar_id,tenant_id,actor,event_type,details)
 values(c.scar_id,c.tenant_id,actor,event_name,jsonb_build_object('recipient_email',g.recipient_email,'challenge_id',challenge));
 -- No legacy status writes here; the portal state is authoritative after rollout.
 return jsonb_build_object('challenge_id',challenge,'recipient',g.recipient_email,'scar_number',s.scar_number,
  'valid_days',valid_days,'recovery_reference',g.recovery_reference,'company_name',(select t.company_name from public.tenants t where t.id=s.tenant_id),'plan_due_date',p_plan_due_date,'stage',case when c.stage='draft' then case c.workflow_version when 2 then 'v2_initial_pending' else 'plan_pending' end else c.stage end);
end $function$
;

commit;
