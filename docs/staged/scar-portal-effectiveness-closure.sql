-- SCAR phase 5: internal effectiveness verification, independent approval and closure.
-- No tenant activation. Signed supplier, verification and closure history is immutable.
begin;

alter table qualisphere_supplier_portal.scar_cases
 add column effectiveness_cycle integer not null default 1 check(effectiveness_cycle>0),
 add column closure_cycle integer not null default 1 check(closure_cycle>0),
 add column effectiveness_owner_email text,
 add column effectiveness_due_date date,
 add column closure_approver_email text,
 add column closure_due_date date,
 add column closed_at timestamptz,
 add column closed_by text;

create table qualisphere_supplier_portal.effectiveness_verifications(
 id uuid primary key default gen_random_uuid(),
 scar_id uuid not null, tenant_id uuid not null,
 cycle integer not null check(cycle>0),
 implementation_submission_id uuid not null,
 assigned_due_date date not null,
 verifier_email text not null,
 verified_on date not null,
 method text not null,
 findings text not null,
 evidence_reference text not null,
 evidence_manifest jsonb not null default '[]'::jsonb check(jsonb_typeof(evidence_manifest)='array'),
 outcome text not null check(outcome in ('effective','ineffective')),
 supplier_feedback text,
 revised_implementation_due_date date,
 next_implementation_cycle integer,
 signed_by text not null check(signed_by=verifier_email),
 signature_meaning text not null,
 signed_at timestamptz not null default now(),
 unique(scar_id,cycle),unique(id,scar_id,tenant_id),
 foreign key(scar_id,tenant_id) references qualisphere_supplier_portal.scar_cases(scar_id,tenant_id),
 foreign key(implementation_submission_id,scar_id,tenant_id) references qualisphere_supplier_portal.supplier_submissions(id,scar_id,tenant_id),
 check(outcome<>'ineffective' or (nullif(trim(supplier_feedback),'') is not null and revised_implementation_due_date is not null and next_implementation_cycle is not null))
);

create table qualisphere_supplier_portal.closure_decisions(
 id uuid primary key default gen_random_uuid(),
 scar_id uuid not null, tenant_id uuid not null,
 cycle integer not null check(cycle>0),
 verification_id uuid not null,
 assigned_due_date date not null,
 approver_email text not null,
 decision text not null check(decision in ('approved','returned')),
 comments text,
 return_to text check(return_to in ('implementation','effectiveness')),
 supplier_feedback text,
 revised_implementation_due_date date,
 next_implementation_cycle integer,
 signed_by text not null check(signed_by=approver_email),
 signature_meaning text not null,
 signed_at timestamptz not null default now(),
 unique(scar_id,cycle), unique(id,scar_id,tenant_id),
 foreign key(scar_id,tenant_id) references qualisphere_supplier_portal.scar_cases(scar_id,tenant_id),
 foreign key(verification_id,scar_id,tenant_id) references qualisphere_supplier_portal.effectiveness_verifications(id,scar_id,tenant_id),
 check((decision='approved' and return_to is null) or (decision='returned' and return_to is not null and nullif(trim(comments),'') is not null)),
 check(return_to is distinct from 'implementation' or (nullif(trim(supplier_feedback),'') is not null and revised_implementation_due_date is not null and next_implementation_cycle is not null))
);

create table qualisphere_supplier_portal.verification_attachments(
 id uuid primary key,
 scar_id uuid not null,tenant_id uuid not null,cycle integer not null check(cycle>0),
 uploader_email text not null,
 original_name text not null check(length(original_name) between 1 and 200),
 media_type text not null check(media_type in ('application/pdf','image/png','image/jpeg','application/vnd.openxmlformats-officedocument.wordprocessingml.document','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet')),
 byte_size integer not null check(byte_size between 1 and 3145728),
 sha256 text not null check(sha256 ~ '^[0-9a-f]{64}$'),
 object_key text not null unique,
 state text not null default 'pending' check(state in ('pending','ready','abandoned')),
 verification_id uuid,
 created_at timestamptz not null default now(),uploaded_at timestamptz,
 check(verification_id is null or (state='ready' and uploaded_at is not null)),
 foreign key(scar_id,tenant_id) references qualisphere_supplier_portal.scar_cases(scar_id,tenant_id),
 foreign key(verification_id,scar_id,tenant_id) references qualisphere_supplier_portal.effectiveness_verifications(id,scar_id,tenant_id)
);
create index verification_attachment_case_idx on qualisphere_supplier_portal.verification_attachments(scar_id,tenant_id,cycle,uploader_email);
create index verification_attachment_signed_idx on qualisphere_supplier_portal.verification_attachments(verification_id) where verification_id is not null;
alter table qualisphere_supplier_portal.effectiveness_verifications enable row level security;
alter table qualisphere_supplier_portal.closure_decisions enable row level security;
alter table qualisphere_supplier_portal.verification_attachments enable row level security;
revoke all on qualisphere_supplier_portal.effectiveness_verifications,qualisphere_supplier_portal.closure_decisions,
 qualisphere_supplier_portal.verification_attachments from public,anon,authenticated,service_role;

create or replace function qualisphere_supplier_portal.protect_final_history()
returns trigger language plpgsql set search_path='' as $$
begin raise exception 'Signed SCAR history is immutable.' using errcode='55000'; end $$;
create trigger scar_effectiveness_history_immutable before update or delete on qualisphere_supplier_portal.effectiveness_verifications
 for each row execute function qualisphere_supplier_portal.protect_final_history();
create trigger scar_closure_history_immutable before update or delete on qualisphere_supplier_portal.closure_decisions
 for each row execute function qualisphere_supplier_portal.protect_final_history();
create or replace function qualisphere_supplier_portal.protect_verification_attachment()
returns trigger language plpgsql set search_path='' as $$
begin
 if old.verification_id is not null then raise exception 'Signed verification evidence is immutable.' using errcode='55000'; end if;
 if tg_op='DELETE' then return old; end if;
 return new;
end $$;
create trigger scar_verification_attachment_immutable before update or delete on qualisphere_supplier_portal.verification_attachments
 for each row execute function qualisphere_supplier_portal.protect_verification_attachment();
revoke all on function qualisphere_supplier_portal.protect_final_history(),qualisphere_supplier_portal.protect_verification_attachment() from public,anon,authenticated,service_role;

-- Independent approver must not own, verify, or have accepted the current plan
-- or implementation. Eligibility uses stable functional permissions and is
-- checked at assignment and again at the signed decision.
create or replace function qualisphere_supplier_portal.closure_approver_eligible(p_tenant_id uuid,p_scar_id uuid,p_email text)
returns boolean language sql stable set search_path='' as $$
 select exists(select 1 from qualisphere_supplier_portal.scar_cases c
 where c.scar_id=p_scar_id and c.tenant_id=p_tenant_id
 and public.qualisphere_scar_assignee_eligible(c.tenant_id,lower(trim(p_email)),'scar.approve')
 and lower(trim(p_email)) is distinct from c.owner_email
 and lower(trim(p_email)) is distinct from c.effectiveness_owner_email
 and not exists(select 1 from qualisphere_supplier_portal.supplier_submissions s
   join qualisphere_supplier_portal.submission_reviews r on r.submission_id=s.id and r.scar_id=s.scar_id and r.tenant_id=s.tenant_id
   where s.scar_id=c.scar_id and s.tenant_id=c.tenant_id and r.decision='accepted' and r.reviewed_by=lower(trim(p_email))
   and ((s.phase='plan' and s.cycle=c.plan_cycle) or (s.phase='implementation' and s.cycle=c.implementation_cycle))))
$$;
revoke all on function qualisphere_supplier_portal.closure_approver_eligible(uuid,uuid,text) from public,anon,authenticated,service_role;

create or replace function public.qualisphere_scar_assign_finalization(
 p_tenant_id uuid,p_scar_id uuid,p_assignment text,p_cycle integer,p_email text,p_due_date date,p_reason text,p_expected_email text)
returns void language plpgsql security definer set search_path='' as $$
declare c qualisphere_supplier_portal.scar_cases; actor text; target text:=lower(trim(p_email)); perms text[]; reason text:=nullif(trim(p_reason),''); previous text;
begin
 if auth.uid() is null or not exists(select 1 from public.scar_permission_activation a where a.tenant_id=p_tenant_id) then
  raise exception 'SCAR workflow unavailable.' using errcode='42501';
 end if;
 select lower(trim(u.email)) into actor from auth.users u where u.id=auth.uid();
 perms:=public.qualisphere_scar_permissions(p_tenant_id);
 if actor is null or not (perms @> array['scar.view','scar.own']::text[]) then raise exception 'SCAR management permission required.' using errcode='42501'; end if;
 if target is null or length(target)>254 or target !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$'
 or p_due_date is null or p_due_date<current_date or reason is null or length(reason)>1000 then
  raise exception 'A valid email, current or future due date, and assignment reason are required.' using errcode='22023';
 end if;
 select * into c from qualisphere_supplier_portal.scar_cases where scar_id=p_scar_id and tenant_id=p_tenant_id for update;
 if not found or (c.owner_email is distinct from actor and not (perms @> array['scar.coordinate']::text[])) then
  raise exception 'Assigned SCAR Owner or Coordinator required.' using errcode='42501';
 end if;
 if p_assignment='effectiveness' then
  previous:=c.effectiveness_owner_email;
  if c.stage<>'effectiveness_pending' or p_cycle is distinct from c.effectiveness_cycle or p_expected_email is distinct from previous then
   raise exception 'Verification assignment has changed; refresh the SCAR.' using errcode='55000';
  end if;
  if not public.qualisphere_scar_assignee_eligible(c.tenant_id,target,'scar.verify') then raise exception 'Assign an active employee with SCAR verification permission.' using errcode='42501'; end if;
  -- Old verifier's unfinished uploads become inaccessible; signed evidence is retained.
  if target is distinct from previous then
   update qualisphere_supplier_portal.verification_attachments set state='abandoned' where scar_id=c.scar_id and tenant_id=c.tenant_id and cycle=c.effectiveness_cycle
    and verification_id is null and uploader_email is distinct from target and state in ('pending','ready');
  end if;
  update qualisphere_supplier_portal.scar_cases set effectiveness_owner_email=target,effectiveness_due_date=p_due_date
   where scar_id=c.scar_id and tenant_id=c.tenant_id;
 elsif p_assignment='closure' then
  previous:=c.closure_approver_email;
  if c.stage<>'closure_review' or p_cycle is distinct from c.closure_cycle or p_expected_email is distinct from previous then
   raise exception 'Closure assignment has changed; refresh the SCAR.' using errcode='55000';
  end if;
  if not qualisphere_supplier_portal.closure_approver_eligible(c.tenant_id,c.scar_id,target) then
   raise exception 'Assign an eligible independent SCAR Approver (not the owner, verifier or current accepted-response reviewer).' using errcode='42501';
  end if;
  update qualisphere_supplier_portal.scar_cases set closure_approver_email=target,closure_due_date=p_due_date
   where scar_id=c.scar_id and tenant_id=c.tenant_id;
 else raise exception 'Invalid assignment.' using errcode='22023';
 end if;
 insert into qualisphere_supplier_portal.portal_events(scar_id,tenant_id,actor,event_type,details)
 values(c.scar_id,c.tenant_id,actor,p_assignment||'_assigned',jsonb_build_object('previous_assignee',previous,'assignee',target,'due_date',p_due_date,'cycle',p_cycle,'reason',reason));
end $$;

-- Use the actual logged-in employee and lock the current assigned cycle.
create or replace function qualisphere_supplier_portal.lock_verification_case(p_tenant_id uuid,p_scar_id uuid,p_cycle integer)
returns qualisphere_supplier_portal.scar_cases language plpgsql set search_path='' as $$
declare c qualisphere_supplier_portal.scar_cases; actor text;
begin
 if auth.uid() is null or not exists(select 1 from public.scar_permission_activation a where a.tenant_id=p_tenant_id)
 or not (public.qualisphere_scar_permissions(p_tenant_id) @> array['scar.view','scar.verify']::text[]) then
  raise exception 'SCAR verification permission required.' using errcode='42501';
 end if;
 select lower(trim(u.email)) into actor from auth.users u where u.id=auth.uid();
 select * into c from qualisphere_supplier_portal.scar_cases where scar_id=p_scar_id and tenant_id=p_tenant_id for update;
 if not found or actor is null or c.effectiveness_owner_email is distinct from actor then
  raise exception 'Assigned Effectiveness Verifier required.' using errcode='42501';
 end if;
 if c.stage<>'effectiveness_pending' or p_cycle is distinct from c.effectiveness_cycle or c.effectiveness_due_date is null then
  raise exception 'Verification is not editable; refresh the SCAR.' using errcode='55000';
 end if;
 return c;
end $$;
revoke all on function qualisphere_supplier_portal.lock_verification_case(uuid,uuid,integer) from public,anon,authenticated,service_role;

create or replace function public.qualisphere_scar_reserve_verification_evidence(
 p_tenant_id uuid,p_scar_id uuid,p_cycle integer,p_name text,p_media_type text,p_byte_size integer,p_sha256 text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare c qualisphere_supplier_portal.scar_cases; aid uuid:=gen_random_uuid(); object_path text;
begin
 c:=qualisphere_supplier_portal.lock_verification_case(p_tenant_id,p_scar_id,p_cycle);
 if p_name is null or length(p_name) not between 1 and 200 or p_name ~ '[[:cntrl:]/]' or position(chr(92) in p_name)>0
 or p_media_type is null or p_media_type not in ('application/pdf','image/png','image/jpeg','application/vnd.openxmlformats-officedocument.wordprocessingml.document','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet')
 or p_byte_size is null or p_byte_size not between 1 and 3145728 or p_sha256 is null or p_sha256 !~ '^[0-9a-f]{64}$' then
  raise exception 'Invalid evidence file.' using errcode='22023';
 end if;
 update qualisphere_supplier_portal.verification_attachments set state='abandoned' where scar_id=c.scar_id and tenant_id=c.tenant_id and cycle=c.effectiveness_cycle
  and uploader_email=c.effectiveness_owner_email and state='pending' and created_at<clock_timestamp()-interval '15 minutes';
 if (select count(*) from qualisphere_supplier_portal.verification_attachments where scar_id=c.scar_id and tenant_id=c.tenant_id and cycle=c.effectiveness_cycle
  and uploader_email=c.effectiveness_owner_email and state in ('pending','ready'))>=10 then
   raise exception 'Maximum ten verification evidence files per cycle.' using errcode='22023';
 end if;
 object_path:=c.tenant_id::text||'/'||c.scar_id::text||'/internal/effectiveness/'||c.effectiveness_cycle::text||'/'||aid::text;
 insert into qualisphere_supplier_portal.verification_attachments(id,scar_id,tenant_id,cycle,uploader_email,original_name,media_type,byte_size,sha256,object_key)
 values(aid,c.scar_id,c.tenant_id,c.effectiveness_cycle,c.effectiveness_owner_email,p_name,p_media_type,p_byte_size,p_sha256,object_path);
 return jsonb_build_object('id',aid,'object_key',object_path);
end $$;

create or replace function public.qualisphere_scar_finalize_verification_evidence(p_tenant_id uuid,p_scar_id uuid,p_cycle integer,p_attachment_id uuid)
returns boolean language plpgsql security definer set search_path='' as $$
declare c qualisphere_supplier_portal.scar_cases; a qualisphere_supplier_portal.verification_attachments;
begin
 c:=qualisphere_supplier_portal.lock_verification_case(p_tenant_id,p_scar_id,p_cycle);
 select * into a from qualisphere_supplier_portal.verification_attachments where id=p_attachment_id and scar_id=c.scar_id and tenant_id=c.tenant_id and cycle=c.effectiveness_cycle and uploader_email=c.effectiveness_owner_email for update;
 if not found or a.state<>'pending' or a.verification_id is not null or a.created_at<clock_timestamp()-interval '15 minutes' then
  raise exception 'Evidence reservation unavailable.' using errcode='55000';
 end if;
 if not exists(select 1 from storage.objects o where o.bucket_id='scar-portal-evidence' and o.name=a.object_key and o.metadata->>'size'=a.byte_size::text) then
  raise exception 'Evidence upload not confirmed.' using errcode='55000';
 end if;
 update qualisphere_supplier_portal.verification_attachments set state='ready',uploaded_at=now() where id=a.id;
 return true;
end $$;

create or replace function public.qualisphere_scar_discard_verification_evidence(p_tenant_id uuid,p_scar_id uuid,p_cycle integer,p_attachment_id uuid)
returns text language plpgsql security definer set search_path='' as $$
declare c qualisphere_supplier_portal.scar_cases; a qualisphere_supplier_portal.verification_attachments;
begin
 c:=qualisphere_supplier_portal.lock_verification_case(p_tenant_id,p_scar_id,p_cycle);
 select * into a from qualisphere_supplier_portal.verification_attachments where id=p_attachment_id and scar_id=c.scar_id and tenant_id=c.tenant_id and cycle=c.effectiveness_cycle and uploader_email=c.effectiveness_owner_email for update;
 if not found or a.verification_id is not null or a.state not in ('pending','ready','abandoned') then
  raise exception 'Signed verification evidence cannot be removed.' using errcode='55000';
 end if;
 update qualisphere_supplier_portal.verification_attachments set state='abandoned' where id=a.id;
 return a.object_key;
end $$;

create or replace function public.qualisphere_scar_verification_evidence_list(p_tenant_id uuid,p_scar_id uuid,p_cycle integer)
returns jsonb language plpgsql stable security definer set search_path='' as $$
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
 and (a.verification_id is not null or (c.stage='effectiveness_pending' and c.effectiveness_cycle=a.cycle and actor=c.effectiveness_owner_email and actor=a.uploader_email
 and public.qualisphere_scar_permissions(p_tenant_id) @> array['scar.view','scar.verify']::text[])));
end $$;

create or replace function public.qualisphere_scar_verification_evidence_download(p_tenant_id uuid,p_scar_id uuid,p_attachment_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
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
 and (a.verification_id is not null or (c.stage='effectiveness_pending' and c.effectiveness_cycle=a.cycle and actor=c.effectiveness_owner_email and actor=a.uploader_email
 and public.qualisphere_scar_permissions(p_tenant_id) @> array['scar.view','scar.verify']::text[])));
end $$;

-- Verification is performed only after the current implementation was accepted.
-- Effective => distinct closure review; ineffective => supplier rework in a new cycle.
create or replace function public.qualisphere_scar_complete_effectiveness(
 p_tenant_id uuid,p_scar_id uuid,p_cycle integer,p_verified_on date,p_method text,p_findings text,p_evidence_reference text,
 p_outcome text,p_supplier_feedback text,p_revised_due_date date,p_signature_email text,p_attested boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare c qualisphere_supplier_portal.scar_cases; s qualisphere_supplier_portal.supplier_submissions;
 actor text; method_text text:=nullif(trim(p_method),''); findings_text text:=nullif(trim(p_findings),''); evidence_text text:=nullif(trim(p_evidence_reference),'');
 feedback text:=nullif(trim(p_supplier_feedback),''); manifest jsonb; vid uuid; next_stage text;
begin
 c:=qualisphere_supplier_portal.lock_verification_case(p_tenant_id,p_scar_id,p_cycle);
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
end $$;

-- The legacy register cannot be closed or have identity/status/closure fields
-- altered directly once an activated portal case exists. The validated closure
-- command uses a private transaction-scoped write marker. Broader legacy
-- create/update/task governance remains part of Phase 6.
create table qualisphere_supplier_portal.closure_write_context(
 transaction_id bigint not null,scar_id uuid not null,tenant_id uuid not null,actor_id uuid not null,
 primary key(transaction_id,scar_id,actor_id)
);
alter table qualisphere_supplier_portal.closure_write_context enable row level security;
revoke all on qualisphere_supplier_portal.closure_write_context from public,anon,authenticated,service_role;

create or replace function qualisphere_supplier_portal.guard_portal_scar_register()
returns trigger language plpgsql security definer set search_path='' as $$
declare c qualisphere_supplier_portal.scar_cases;
begin
 select * into c from qualisphere_supplier_portal.scar_cases sc where sc.scar_id=old.id and sc.tenant_id=old.tenant_id
 and exists(select 1 from public.scar_permission_activation a where a.tenant_id=sc.tenant_id);
 if not found then if tg_op='DELETE' then return old; else return new; end if; end if;
 if tg_op='DELETE' then raise exception 'Portal-managed SCAR history cannot be deleted.' using errcode='42501'; end if;
 if exists(select 1 from qualisphere_supplier_portal.closure_write_context w where w.transaction_id=txid_current()
  and w.scar_id=old.id and w.tenant_id=old.tenant_id and w.actor_id=auth.uid())
  and c.stage='closed' and new.id=old.id and new.tenant_id=old.tenant_id and new.status='closed' and new.scar_status='closed' then return new; end if;
 if c.stage='closed' or new.id is distinct from old.id or new.tenant_id is distinct from old.tenant_id
  or new.status is distinct from old.status or new.scar_status is distinct from old.scar_status
  or new.closed_at is distinct from old.closed_at or new.closed_by is distinct from old.closed_by then
   raise exception 'Use the assigned SCAR workflow. Direct status or closure changes are prohibited.' using errcode='42501';
 end if;
 return new;
end $$;
revoke all on function qualisphere_supplier_portal.guard_portal_scar_register() from public,anon,authenticated,service_role;
create trigger scar_portal_register_guard before update or delete on public.scars for each row execute function qualisphere_supplier_portal.guard_portal_scar_register();

-- Closure requires the current effective verification and an eligible independent
-- approver. Return can require supplier rework or another internal verification.
create or replace function public.qualisphere_scar_decide_closure(
 p_tenant_id uuid,p_scar_id uuid,p_cycle integer,p_verification_id uuid,p_decision text,p_comments text,
 p_return_to text,p_supplier_feedback text,p_revised_due_date date,p_signature_email text,p_attested boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare c qualisphere_supplier_portal.scar_cases; v qualisphere_supplier_portal.effectiveness_verifications;
 s public.scars; actor text; comment_text text:=nullif(trim(p_comments),''); feedback text:=nullif(trim(p_supplier_feedback),'');
 next_stage text; did uuid; stamp timestamptz:=now();
begin
 if auth.uid() is null or not exists(select 1 from public.scar_permission_activation a where a.tenant_id=p_tenant_id)
 or not (public.qualisphere_scar_permissions(p_tenant_id) @> array['scar.view','scar.approve']::text[]) then
  raise exception 'SCAR approval permission required.' using errcode='42501';
 end if;
 select lower(trim(u.email)) into actor from auth.users u where u.id=auth.uid();
 if actor is null or lower(trim(p_signature_email)) is distinct from actor or p_attested is distinct from true then
  raise exception 'Confirm the signed-in employee email and signature meaning.' using errcode='42501';
 end if;
 if p_decision is null or p_decision not in ('approved','returned') or length(coalesce(comment_text,''))>6000 or length(coalesce(feedback,''))>6000
 or (p_decision='returned' and (comment_text is null or p_return_to is null or p_return_to not in ('implementation','effectiveness')))
 or (p_decision='returned' and p_return_to='implementation' and (feedback is null or p_revised_due_date is null or p_revised_due_date<current_date)) then
  raise exception 'Valid decision, return instructions and supplier deadline when applicable are required.' using errcode='22023';
 end if;
 -- Match the lock order used by issuance: public record before private case.
 select * into s from public.scars where id=p_scar_id and tenant_id=p_tenant_id for update;
 if not found then raise exception 'SCAR unavailable.' using errcode='42501'; end if;
 select * into c from qualisphere_supplier_portal.scar_cases where scar_id=p_scar_id and tenant_id=p_tenant_id for update;
 if not found or c.closure_approver_email is distinct from actor or not qualisphere_supplier_portal.closure_approver_eligible(c.tenant_id,c.scar_id,actor) then
  raise exception 'Only the assigned independent SCAR Approver may decide.' using errcode='42501';
 end if;
 if c.stage<>'closure_review' or p_cycle is distinct from c.closure_cycle or c.closure_due_date is null then
  raise exception 'Closure review is no longer pending.' using errcode='55000';
 end if;
 select * into v from qualisphere_supplier_portal.effectiveness_verifications
 where id=p_verification_id and scar_id=c.scar_id and tenant_id=c.tenant_id and cycle=c.effectiveness_cycle and outcome='effective';
 if not found or v.verifier_email=actor or not exists(select 1 from qualisphere_supplier_portal.supplier_submissions i
  join qualisphere_supplier_portal.submission_reviews r on r.submission_id=i.id and r.scar_id=i.scar_id and r.tenant_id=i.tenant_id and r.decision='accepted'
  where i.id=v.implementation_submission_id and i.scar_id=c.scar_id and i.tenant_id=c.tenant_id and i.phase='implementation' and i.cycle=c.implementation_cycle) then
  raise exception 'Current effective verification of accepted implementation required.' using errcode='55000';
 end if;
 insert into qualisphere_supplier_portal.closure_decisions(scar_id,tenant_id,cycle,verification_id,assigned_due_date,approver_email,decision,comments,return_to,
 supplier_feedback,revised_implementation_due_date,next_implementation_cycle,signed_by,signature_meaning,signed_at)
 values(c.scar_id,c.tenant_id,c.closure_cycle,v.id,c.closure_due_date,actor,p_decision,comment_text,
 case when p_decision='returned' then p_return_to end,
 case when p_decision='returned' and p_return_to='implementation' then feedback end,
 case when p_decision='returned' and p_return_to='implementation' then p_revised_due_date end,
 case when p_decision='returned' and p_return_to='implementation' then c.implementation_cycle+1 end,
 actor,case when p_decision='approved' then 'Approve SCAR closure' else 'Return SCAR for additional action' end,stamp) returning id into did;
 if p_decision='approved' then
  next_stage:='closed';
  update qualisphere_supplier_portal.scar_cases set stage=next_stage,closed_at=stamp,closed_by=actor where scar_id=c.scar_id and tenant_id=c.tenant_id;
  -- Mirror terminal closure to the existing SCAR register, without editing its
  -- original supplier response or prior signature history. Phase 6 guards legacy writes.
  insert into qualisphere_supplier_portal.closure_write_context(transaction_id,scar_id,tenant_id,actor_id) values(txid_current(),c.scar_id,c.tenant_id,auth.uid());
  update public.scars set status='closed',scar_status='closed',closed_by=actor,closed_at=stamp,updated_at=stamp
   where id=c.scar_id and tenant_id=c.tenant_id;
  if not found then raise exception 'SCAR register closure failed.' using errcode='55000'; end if;
  delete from qualisphere_supplier_portal.closure_write_context where transaction_id=txid_current() and scar_id=c.scar_id and actor_id=auth.uid();
 elsif p_return_to='implementation' then
  next_stage:='implementation_pending';
  update qualisphere_supplier_portal.scar_cases set stage=next_stage,implementation_cycle=implementation_cycle+1,implementation_due_date=p_revised_due_date,
   effectiveness_cycle=effectiveness_cycle+1,closure_cycle=closure_cycle+1,
   effectiveness_owner_email=null,effectiveness_due_date=null,closure_approver_email=null,closure_due_date=null
   where scar_id=c.scar_id and tenant_id=c.tenant_id;
 else
  next_stage:='effectiveness_pending';
  update qualisphere_supplier_portal.scar_cases set stage=next_stage,effectiveness_cycle=effectiveness_cycle+1,closure_cycle=closure_cycle+1,
   effectiveness_owner_email=null,effectiveness_due_date=null,closure_approver_email=null,closure_due_date=null
   where scar_id=c.scar_id and tenant_id=c.tenant_id;
 end if;
 insert into qualisphere_supplier_portal.portal_events(scar_id,tenant_id,actor,event_type,details)
 values(c.scar_id,c.tenant_id,actor,'closure_'||p_decision,jsonb_build_object('decision_id',did,'cycle',c.closure_cycle,'verification_id',v.id,'return_to',case when p_decision='returned' then p_return_to end));
 return jsonb_build_object('stage',next_stage,'decision_id',did);
end $$;

create or replace function public.qualisphere_scar_finalization_state(p_tenant_id uuid,p_scar_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 if auth.uid() is null or not (public.qualisphere_scar_permissions(p_tenant_id) @> array['scar.view']::text[])
 or not exists(select 1 from public.scar_permission_activation a where a.tenant_id=p_tenant_id) then
  raise exception 'SCAR view permission required.' using errcode='42501';
 end if;
 select jsonb_build_object('stage',c.stage,'effectiveness_cycle',c.effectiveness_cycle,'closure_cycle',c.closure_cycle,
 'effectiveness_owner_email',c.effectiveness_owner_email,'effectiveness_due_date',c.effectiveness_due_date,
 'closure_approver_email',c.closure_approver_email,'closure_due_date',c.closure_due_date,'closed_at',c.closed_at,'closed_by',c.closed_by,
 'verifications',coalesce((select jsonb_agg(to_jsonb(v) - 'tenant_id' - 'scar_id' order by v.cycle desc)
   from qualisphere_supplier_portal.effectiveness_verifications v where v.scar_id=c.scar_id and v.tenant_id=c.tenant_id),'[]'::jsonb),
 'closure_decisions',coalesce((select jsonb_agg(to_jsonb(d) - 'tenant_id' - 'scar_id' order by d.cycle desc)
   from qualisphere_supplier_portal.closure_decisions d where d.scar_id=c.scar_id and d.tenant_id=c.tenant_id),'[]'::jsonb))
 into result from qualisphere_supplier_portal.scar_cases c where c.scar_id=p_scar_id and c.tenant_id=p_tenant_id;
 return result;
end $$;

-- Only explicitly supplier-visible feedback is added; internal verification,
-- files, findings and closure comments never enter the supplier projection.
create or replace function public.qualisphere_supplier_implementation_state(p_session_digest text)
returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('stage',c.stage,'cycle',c.implementation_cycle,
 'implementation_due_date',c.implementation_due_date,
 'rework_feedback',(select q.feedback from (
   select v.supplier_feedback feedback,v.signed_at stamp from qualisphere_supplier_portal.effectiveness_verifications v
   where v.scar_id=c.scar_id and v.tenant_id=c.tenant_id and v.next_implementation_cycle=c.implementation_cycle
   union all
   select d.supplier_feedback feedback,d.signed_at stamp from qualisphere_supplier_portal.closure_decisions d
   where d.scar_id=c.scar_id and d.tenant_id=c.tenant_id and d.next_implementation_cycle=c.implementation_cycle
  ) q where q.feedback is not null order by q.stamp desc limit 1),
 'accepted_actions',(select s.response_snapshot->>'corrective_actions' from qualisphere_supplier_portal.supplier_submissions s
   join qualisphere_supplier_portal.submission_reviews r on r.submission_id=s.id and r.scar_id=s.scar_id and r.tenant_id=s.tenant_id and r.decision='accepted'
   where s.scar_id=c.scar_id and s.tenant_id=c.tenant_id and s.phase='plan' order by s.cycle desc limit 1),
 'draft',(select d.response from qualisphere_supplier_portal.supplier_drafts d
   where d.scar_id=x.scar_id and d.tenant_id=x.tenant_id and d.grant_id=x.grant_id and d.phase='implementation' and d.cycle=c.implementation_cycle and c.stage='implementation_pending'),
 'history',coalesce((select jsonb_agg(jsonb_build_object('id',s.id,'cycle',s.cycle,'response',s.response_snapshot,
   'signed_by',s.signed_by,'signer_name',s.signer_name,'signature_meaning',s.signature_meaning,'submitted_at',s.submitted_at,
   'decision',r.decision,'supplier_feedback',r.supplier_feedback,'reviewed_at',r.reviewed_at) order by s.cycle desc)
   from qualisphere_supplier_portal.supplier_submissions s left join qualisphere_supplier_portal.submission_reviews r on r.submission_id=s.id and r.scar_id=s.scar_id and r.tenant_id=s.tenant_id
   where s.scar_id=x.scar_id and s.tenant_id=x.tenant_id and s.grant_id=x.grant_id and s.phase='implementation'),'[]'::jsonb))
 from qualisphere_supplier_portal.plan_session_context(p_session_digest) x join qualisphere_supplier_portal.scar_cases c on c.scar_id=x.scar_id and c.tenant_id=x.tenant_id
$$;


create or replace function public.qualisphere_supplier_session_view(p_session_digest text)
returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('scar_number',s.scar_number,'company_name',t.company_name,'supplier_name',s.supplier_name,
 'title',s.title,'description',coalesce(nullif(trim(s.description),''),nullif(trim(s.issue_summary),''),nullif(trim(s.issue_description),'')),
 'severity',s.severity,'stage',c.stage,'plan_due_date',c.plan_due_date,
 'implementation_due_date',c.implementation_due_date,'closed_at',c.closed_at,'recipient_email',g.recipient_email)
 from qualisphere_supplier_portal.sessions se
 join qualisphere_supplier_portal.recipient_grants g on g.id=se.grant_id and g.revoked_at is null
 join qualisphere_supplier_portal.scar_cases c on c.scar_id=g.scar_id and c.tenant_id=g.tenant_id
 join public.scars s on s.id=c.scar_id and s.tenant_id=c.tenant_id
 join public.tenants t on t.id=c.tenant_id and t.status='active'
 where se.token_digest=p_session_digest and se.revoked_at is null and se.expires_at>now()
 and exists(select 1 from public.scar_permission_activation a where a.tenant_id=c.tenant_id)
 and exists(select 1 from public.tenant_module_access m where m.tenant_id=c.tenant_id and m.module_code='scar' and m.is_enabled)
$$;


revoke all on function public.qualisphere_scar_assign_finalization(uuid,uuid,text,integer,text,date,text,text),
 public.qualisphere_scar_reserve_verification_evidence(uuid,uuid,integer,text,text,integer,text),
 public.qualisphere_scar_finalize_verification_evidence(uuid,uuid,integer,uuid),public.qualisphere_scar_discard_verification_evidence(uuid,uuid,integer,uuid),
 public.qualisphere_scar_verification_evidence_list(uuid,uuid,integer),public.qualisphere_scar_verification_evidence_download(uuid,uuid,uuid),
 public.qualisphere_scar_complete_effectiveness(uuid,uuid,integer,date,text,text,text,text,text,date,text,boolean),
 public.qualisphere_scar_decide_closure(uuid,uuid,integer,uuid,text,text,text,text,date,text,boolean),
 public.qualisphere_scar_finalization_state(uuid,uuid),public.qualisphere_supplier_implementation_state(text),public.qualisphere_supplier_session_view(text) from public,anon,authenticated,service_role;
grant execute on function public.qualisphere_scar_assign_finalization(uuid,uuid,text,integer,text,date,text,text),
 public.qualisphere_scar_reserve_verification_evidence(uuid,uuid,integer,text,text,integer,text),
 public.qualisphere_scar_finalize_verification_evidence(uuid,uuid,integer,uuid),public.qualisphere_scar_discard_verification_evidence(uuid,uuid,integer,uuid),
 public.qualisphere_scar_verification_evidence_list(uuid,uuid,integer),public.qualisphere_scar_verification_evidence_download(uuid,uuid,uuid),
 public.qualisphere_scar_complete_effectiveness(uuid,uuid,integer,date,text,text,text,text,text,date,text,boolean),
 public.qualisphere_scar_decide_closure(uuid,uuid,integer,uuid,text,text,text,text,date,text,boolean),
 public.qualisphere_scar_finalization_state(uuid,uuid) to authenticated;
grant execute on function public.qualisphere_supplier_implementation_state(text),public.qualisphere_supplier_session_view(text) to service_role;

commit;
