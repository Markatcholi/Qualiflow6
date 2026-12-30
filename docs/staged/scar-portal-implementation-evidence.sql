-- SCAR phase 4: supplier implementation, private evidence and internal review.
-- No tenant activation or changes to existing legacy records.
begin;

alter table qualisphere_supplier_portal.scar_cases
 add column implementation_cycle integer not null default 1 check (implementation_cycle > 0);
alter table qualisphere_supplier_portal.supplier_submissions
 add column evidence_manifest jsonb not null default '[]'::jsonb check(jsonb_typeof(evidence_manifest)='array');

-- Dedicated private bucket; no employee or supplier direct Storage API access.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('scar-portal-evidence','scar-portal-evidence',false,3145728,array['application/pdf','image/png','image/jpeg','application/vnd.openxmlformats-officedocument.wordprocessingml.document','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet']);
create policy scar_portal_server_only on storage.objects as restrictive for all to anon,authenticated
 using (bucket_id<>'scar-portal-evidence') with check (bucket_id<>'scar-portal-evidence');

create table qualisphere_supplier_portal.supplier_attachments(
 id uuid primary key,
 scar_id uuid not null, tenant_id uuid not null, grant_id uuid not null,
 phase text not null check(phase in ('plan','implementation')),
 cycle integer not null check(cycle>0),
 original_name text not null check(length(original_name) between 1 and 200),
 media_type text not null check(media_type in ('application/pdf','image/png','image/jpeg','application/vnd.openxmlformats-officedocument.wordprocessingml.document','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet')),
 byte_size integer not null check(byte_size between 1 and 3145728),
 sha256 text not null check(sha256 ~ '^[0-9a-f]{64}$'),
 object_key text not null unique,
 state text not null default 'pending' check(state in ('pending','ready','abandoned')),
 submission_id uuid,
 created_at timestamptz not null default now(),
 uploaded_at timestamptz,
 check(submission_id is null or (state='ready' and uploaded_at is not null)),
 foreign key(grant_id,scar_id,tenant_id) references qualisphere_supplier_portal.recipient_grants(id,scar_id,tenant_id),
 foreign key(submission_id,scar_id,tenant_id) references qualisphere_supplier_portal.supplier_submissions(id,scar_id,tenant_id)
);
create index scar_attachment_response_lookup on qualisphere_supplier_portal.supplier_attachments(scar_id,tenant_id,grant_id,phase,cycle);
create index scar_attachment_submission_lookup on qualisphere_supplier_portal.supplier_attachments(submission_id) where submission_id is not null;
alter table qualisphere_supplier_portal.supplier_attachments enable row level security;
revoke all on qualisphere_supplier_portal.supplier_attachments from public,anon,authenticated,service_role;

-- Lock the case, grant and session in the same order as issuance and response submission.
create or replace function qualisphere_supplier_portal.lock_response_context(p_session_digest text)
returns table(out_scar uuid,out_tenant uuid,out_grant uuid,out_email text,out_stage text,out_plan_cycle integer,out_implementation_cycle integer)
language plpgsql set search_path='' as $$
declare x record; c qualisphere_supplier_portal.scar_cases;
begin
 select * into x from qualisphere_supplier_portal.plan_session_context(p_session_digest);
 if not found then raise exception 'Supplier session unavailable.' using errcode='42501'; end if;
 select * into c from qualisphere_supplier_portal.scar_cases where scar_id=x.scar_id and tenant_id=x.tenant_id for update;
 if not found then raise exception 'Supplier session unavailable.' using errcode='42501'; end if;
 perform 1 from qualisphere_supplier_portal.recipient_grants where id=x.grant_id and scar_id=c.scar_id and tenant_id=c.tenant_id and revoked_at is null for update;
 if not found then raise exception 'Supplier session unavailable.' using errcode='42501'; end if;
 perform 1 from qualisphere_supplier_portal.sessions where token_digest=p_session_digest and grant_id=x.grant_id and revoked_at is null and expires_at>clock_timestamp() for update;
 if not found or not exists(select 1 from qualisphere_supplier_portal.plan_session_context(p_session_digest)) then
  raise exception 'Supplier session unavailable.' using errcode='42501';
 end if;
 return query select c.scar_id,c.tenant_id,x.grant_id,x.recipient_email,c.stage,c.plan_cycle,c.implementation_cycle;
end $$;
revoke all on function qualisphere_supplier_portal.lock_response_context(text) from public,anon,authenticated,service_role;

create or replace function public.qualisphere_supplier_reserve_evidence(
 p_session_digest text,p_phase text,p_cycle integer,p_name text,p_media_type text,p_byte_size integer,p_sha256 text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare x record; aid uuid:=gen_random_uuid(); object_path text;
begin
 select * into x from qualisphere_supplier_portal.lock_response_context(p_session_digest);
 if not ((p_phase='plan' and x.out_stage='plan_pending' and p_cycle=x.out_plan_cycle)
      or (p_phase='implementation' and x.out_stage='implementation_pending' and p_cycle=x.out_implementation_cycle)) then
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
end $$;

create or replace function public.qualisphere_supplier_finalize_evidence(p_session_digest text,p_attachment_id uuid)
returns boolean language plpgsql security definer set search_path='' as $$
declare x record; a qualisphere_supplier_portal.supplier_attachments;
begin
 select * into x from qualisphere_supplier_portal.lock_response_context(p_session_digest);
 select * into a from qualisphere_supplier_portal.supplier_attachments where id=p_attachment_id and scar_id=x.out_scar and tenant_id=x.out_tenant and grant_id=x.out_grant for update;
 if not found or a.state<>'pending' or a.submission_id is not null or a.created_at<clock_timestamp()-interval '15 minutes'
 or not ((a.phase='plan' and x.out_stage='plan_pending' and a.cycle=x.out_plan_cycle)
      or (a.phase='implementation' and x.out_stage='implementation_pending' and a.cycle=x.out_implementation_cycle)) then
  raise exception 'Evidence reservation is unavailable.' using errcode='55000';
 end if;
 if not exists(select 1 from storage.objects o where o.bucket_id='scar-portal-evidence' and o.name=a.object_key and o.metadata->>'size'=a.byte_size::text) then
  raise exception 'Evidence upload not confirmed.' using errcode='55000';
 end if;
 update qualisphere_supplier_portal.supplier_attachments set state='ready',uploaded_at=now() where id=a.id;
 return true;
end $$;

-- Only unsubmitted attachments may be discarded. Storage cleanup is done by server
-- once the metadata is marked abandoned; failure cannot expose the orphaned object.
create or replace function public.qualisphere_supplier_discard_evidence(p_session_digest text,p_attachment_id uuid)
returns text language plpgsql security definer set search_path='' as $$
declare x record; a qualisphere_supplier_portal.supplier_attachments;
begin
 select * into x from qualisphere_supplier_portal.lock_response_context(p_session_digest);
 select * into a from qualisphere_supplier_portal.supplier_attachments where id=p_attachment_id and scar_id=x.out_scar and tenant_id=x.out_tenant and grant_id=x.out_grant for update;
 if not found or a.submission_id is not null or a.state not in ('pending','ready','abandoned')
 or not ((a.phase='plan' and x.out_stage='plan_pending' and a.cycle=x.out_plan_cycle)
      or (a.phase='implementation' and x.out_stage='implementation_pending' and a.cycle=x.out_implementation_cycle)) then
  raise exception 'Evidence cannot be removed.' using errcode='55000';
 end if;
 update qualisphere_supplier_portal.supplier_attachments set state='abandoned' where id=a.id;
 return a.object_key;
end $$;

-- Read only evidence for the authenticated recipient's editable cycle or their
-- own immutable submissions. No storage paths in the list projection.
create or replace function public.qualisphere_supplier_evidence_list(p_session_digest text,p_phase text,p_cycle integer)
returns jsonb language sql stable security definer set search_path='' as $$
 select coalesce(jsonb_agg(jsonb_build_object('id',a.id,'name',a.original_name,'byte_size',a.byte_size,'state',a.state,'uploaded_at',a.uploaded_at) order by a.created_at)
 filter(where a.id is not null),'[]'::jsonb)
 from qualisphere_supplier_portal.plan_session_context(p_session_digest) x
 join qualisphere_supplier_portal.scar_cases c on c.scar_id=x.scar_id and c.tenant_id=x.tenant_id
 left join qualisphere_supplier_portal.supplier_attachments a on a.scar_id=x.scar_id and a.tenant_id=x.tenant_id and a.grant_id=x.grant_id
 and a.phase=p_phase and a.cycle=p_cycle and a.state in ('ready','pending')
 and (a.submission_id is not null or ((a.phase='plan' and c.stage='plan_pending' and a.cycle=c.plan_cycle)
 or (a.phase='implementation' and c.stage='implementation_pending' and a.cycle=c.implementation_cycle)))
 group by x.grant_id
$$;

create or replace function public.qualisphere_supplier_evidence_download(p_session_digest text,p_attachment_id uuid)
returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('object_key',a.object_key,'name',a.original_name,'media_type',a.media_type,'byte_size',a.byte_size,'sha256',a.sha256)
 from qualisphere_supplier_portal.plan_session_context(p_session_digest) x
 join qualisphere_supplier_portal.scar_cases c on c.scar_id=x.scar_id and c.tenant_id=x.tenant_id
 join qualisphere_supplier_portal.supplier_attachments a on a.scar_id=x.scar_id and a.tenant_id=x.tenant_id and a.grant_id=x.grant_id
 where a.id=p_attachment_id and a.state='ready'
 and (a.submission_id is not null or (a.phase='plan' and c.stage='plan_pending' and a.cycle=c.plan_cycle)
 or (a.phase='implementation' and c.stage='implementation_pending' and a.cycle=c.implementation_cycle))
$$;

-- Internal viewers can only read evidence attached to a signed submission for
-- their own active tenant/SCAR. Drafts and pending uploads are never exposed.
create or replace function public.qualisphere_scar_submission_evidence(p_tenant_id uuid,p_scar_id uuid,p_submission_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or not (public.qualisphere_scar_permissions(p_tenant_id) @> array['scar.view']::text[])
 or not exists(select 1 from public.scar_permission_activation where tenant_id=p_tenant_id) then
  raise exception 'SCAR view permission required.' using errcode='42501';
 end if;
 return (select coalesce(jsonb_agg(jsonb_build_object('id',a.id,'name',a.original_name,'byte_size',a.byte_size,'state',a.state,'uploaded_at',a.uploaded_at) order by a.created_at),'[]'::jsonb)
 from qualisphere_supplier_portal.supplier_attachments a where a.scar_id=p_scar_id and a.tenant_id=p_tenant_id and a.submission_id=p_submission_id and a.state='ready');
end $$;

create or replace function public.qualisphere_scar_evidence_download(p_tenant_id uuid,p_scar_id uuid,p_attachment_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or not (public.qualisphere_scar_permissions(p_tenant_id) @> array['scar.view']::text[])
 or not exists(select 1 from public.scar_permission_activation where tenant_id=p_tenant_id) then
  raise exception 'SCAR view permission required.' using errcode='42501';
 end if;
 return (select jsonb_build_object('object_key',a.object_key,'name',a.original_name,'media_type',a.media_type,'byte_size',a.byte_size,'sha256',a.sha256)
 from qualisphere_supplier_portal.supplier_attachments a where a.id=p_attachment_id and a.scar_id=p_scar_id and a.tenant_id=p_tenant_id and a.submission_id is not null and a.state='ready');
end $$;

-- Attach ready evidence and its cryptographic manifest to the signed submission
-- in the same transaction. Implementation requires at least one ready file.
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
 end if;
 return new;
end $$;
create or replace function qualisphere_supplier_portal.link_submitted_evidence()
returns trigger language plpgsql set search_path='' as $$
begin
 update qualisphere_supplier_portal.supplier_attachments a set submission_id=new.id
 where a.scar_id=new.scar_id and a.tenant_id=new.tenant_id and a.grant_id=new.grant_id
 and a.phase=new.phase and a.cycle=new.cycle and a.state='ready' and a.submission_id is null;
 return new;
end $$;
create or replace function qualisphere_supplier_portal.protect_signed_attachment()
returns trigger language plpgsql set search_path='' as $$
begin
 if old.submission_id is not null then raise exception 'Submitted evidence is immutable.' using errcode='55000'; end if;
 if tg_op='DELETE' then return old; end if;
 return new;
end $$;
create trigger scar_supplier_manifest before insert on qualisphere_supplier_portal.supplier_submissions for each row execute function qualisphere_supplier_portal.capture_evidence_manifest();
create trigger scar_supplier_link_evidence after insert on qualisphere_supplier_portal.supplier_submissions for each row execute function qualisphere_supplier_portal.link_submitted_evidence();
create trigger scar_supplier_attachment_immutable before update or delete on qualisphere_supplier_portal.supplier_attachments for each row execute function qualisphere_supplier_portal.protect_signed_attachment();
revoke all on function qualisphere_supplier_portal.capture_evidence_manifest(),qualisphere_supplier_portal.link_submitted_evidence(),qualisphere_supplier_portal.protect_signed_attachment() from public,anon,authenticated,service_role;

-- Supplier implementation projection. Only operative accepted actions and due date
-- are shared with the current case recipient, not prior contacts' signatures, drafts,
-- histories or attachments. Review notes remain confidential.
create or replace function public.qualisphere_supplier_implementation_state(p_session_digest text)
returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('stage',c.stage,'cycle',c.implementation_cycle,
 'implementation_due_date',c.implementation_due_date,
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

create or replace function public.qualisphere_supplier_write_implementation(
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
 if c.stage<>'implementation_pending' or p_cycle is distinct from c.implementation_cycle then
  raise exception 'Implementation response is no longer editable. Refresh the SCAR.' using errcode='55000';
 end if;
 if p_submit is null or p_response is null or jsonb_typeof(p_response)<>'object' or octet_length(p_response::text)>50000 then
  raise exception 'Valid implementation fields required.' using errcode='22023';
 end if;
 if exists(select 1 from jsonb_object_keys(p_response) as k(key)
  where key not in ('completed_actions','actual_completion_date')) then
  raise exception 'Unknown implementation field.' using errcode='22023';
 end if;
 foreach field in array array['completed_actions','actual_completion_date'] loop
  if p_response ? field and jsonb_typeof(p_response->field)<>'string' then
   raise exception 'Implementation fields must be text.' using errcode='22023';
  end if;
  if length(coalesce(p_response->>field,''))>6000 then
   raise exception 'Implementation field exceeds the maximum length.' using errcode='22023';
  end if;
 end loop;
 response:=jsonb_build_object(
  'completed_actions',trim(coalesce(p_response->>'completed_actions','')),
  'actual_completion_date',trim(coalesce(p_response->>'actual_completion_date','')));
 if response->>'actual_completion_date'<>'' then
  if (response->>'actual_completion_date') !~ '^\d{4}-\d{2}-\d{2}$' then
   raise exception 'Enter a valid completion date.' using errcode='22023';
  end if;
  completion:=(response->>'actual_completion_date')::date;
 end if;
 if not p_submit then
  insert into qualisphere_supplier_portal.supplier_drafts(scar_id,tenant_id,grant_id,phase,cycle,response,updated_at)
  values(c.scar_id,c.tenant_id,x.grant_id,'implementation',c.implementation_cycle,response,now())
  on conflict(scar_id,phase,cycle) do update set grant_id=excluded.grant_id,response=excluded.response,updated_at=excluded.updated_at
   where supplier_drafts.tenant_id=excluded.tenant_id;
  return jsonb_build_object('saved',true,'cycle',c.implementation_cycle,'stage',c.stage);
 end if;
 if response->>'completed_actions'='' or completion is null or completion>current_date then
  raise exception 'Completed actions and an actual completion date not in the future are required.' using errcode='22023';
 end if;
 if p_attested is distinct from true or signer is null or length(signer)>200 then
  raise exception 'Signer name and explicit electronic signature confirmation required.' using errcode='22023';
 end if;
 -- The signed contents are inserted only; no API can update or delete this row.
 insert into qualisphere_supplier_portal.supplier_submissions(scar_id,tenant_id,grant_id,phase,cycle,response_snapshot,signed_by,signer_name,signature_meaning)
 values(c.scar_id,c.tenant_id,x.grant_id,'implementation',c.implementation_cycle,response,x.recipient_email,signer,'Submit supplier corrective action implementation')
 returning id into submission_id;
 delete from qualisphere_supplier_portal.supplier_drafts
  where scar_id=c.scar_id and tenant_id=c.tenant_id and phase='implementation' and cycle=c.implementation_cycle;
 update qualisphere_supplier_portal.scar_cases set stage='implementation_review' where scar_id=c.scar_id and tenant_id=c.tenant_id;
 insert into qualisphere_supplier_portal.portal_events(scar_id,tenant_id,actor,event_type,details)
 values(c.scar_id,c.tenant_id,x.recipient_email,'implementation_submitted',jsonb_build_object('submission_id',submission_id,'cycle',c.implementation_cycle));
 return jsonb_build_object('saved',true,'cycle',c.implementation_cycle,'stage','implementation_review','submission_id',submission_id);
end $$;


create or replace function public.qualisphere_scar_implementation_internal_state(p_tenant_id uuid,p_scar_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 if auth.uid() is null or not (public.qualisphere_scar_permissions(p_tenant_id) @> array['scar.view']::text[])
 or not exists(select 1 from public.scar_permission_activation a where a.tenant_id=p_tenant_id) then
  raise exception 'SCAR view permission required.' using errcode='42501';
 end if;
 select jsonb_build_object('stage',c.stage,'cycle',c.implementation_cycle,'implementation_due_date',c.implementation_due_date,
 'history',coalesce((select jsonb_agg(jsonb_build_object('id',s.id,'cycle',s.cycle,'response',s.response_snapshot,'signed_by',s.signed_by,'signer_name',s.signer_name,
 'signature_meaning',s.signature_meaning,'submitted_at',s.submitted_at,'decision',r.decision,'supplier_feedback',r.supplier_feedback,
 'internal_notes',r.internal_notes,'reviewed_by',r.reviewed_by,'reviewed_at',r.reviewed_at) order by s.cycle desc)
 from qualisphere_supplier_portal.supplier_submissions s left join qualisphere_supplier_portal.submission_reviews r on r.submission_id=s.id and r.scar_id=s.scar_id and r.tenant_id=s.tenant_id
 where s.scar_id=c.scar_id and s.tenant_id=c.tenant_id and s.phase='implementation'),'[]'::jsonb))
 into result from qualisphere_supplier_portal.scar_cases c where c.scar_id=p_scar_id and c.tenant_id=p_tenant_id;
 return result;
end $$;

create or replace function public.qualisphere_scar_review_implementation(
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
 if c.stage<>'implementation_review' then raise exception 'No implementation response awaiting review. Refresh the SCAR.' using errcode='55000'; end if;
 select * into s from qualisphere_supplier_portal.supplier_submissions
  where id=p_submission_id and scar_id=c.scar_id and tenant_id=c.tenant_id and phase='implementation' and cycle=c.implementation_cycle;
 if not found then raise exception 'Current submitted implementation response required.' using errcode='55000'; end if;
 insert into qualisphere_supplier_portal.submission_reviews(submission_id,scar_id,tenant_id,decision,supplier_feedback,internal_notes,reviewed_by)
 values(s.id,c.scar_id,c.tenant_id,p_decision,feedback,notes,actor);
 if p_decision='accepted' then
  next_stage:='effectiveness_pending';
  update qualisphere_supplier_portal.scar_cases set stage=next_stage
   where scar_id=c.scar_id and tenant_id=c.tenant_id;
 else
  next_stage:='implementation_pending';
  update qualisphere_supplier_portal.scar_cases set stage=next_stage,implementation_cycle=implementation_cycle+1
   where scar_id=c.scar_id and tenant_id=c.tenant_id;
 end if;
 insert into qualisphere_supplier_portal.portal_events(scar_id,tenant_id,actor,event_type,details)
 values(c.scar_id,c.tenant_id,actor,'implementation_'||p_decision,jsonb_build_object('submission_id',s.id,'cycle',c.implementation_cycle));
 return jsonb_build_object('stage',next_stage,'decision',p_decision);
end $$;


revoke all on function public.qualisphere_supplier_reserve_evidence(text,text,integer,text,text,integer,text),
 public.qualisphere_supplier_finalize_evidence(text,uuid),public.qualisphere_supplier_discard_evidence(text,uuid),
 public.qualisphere_supplier_evidence_list(text,text,integer),public.qualisphere_supplier_evidence_download(text,uuid),
 public.qualisphere_supplier_implementation_state(text),public.qualisphere_supplier_write_implementation(text,integer,jsonb,boolean,text,boolean),
 public.qualisphere_scar_submission_evidence(uuid,uuid,uuid),public.qualisphere_scar_evidence_download(uuid,uuid,uuid),
 public.qualisphere_scar_implementation_internal_state(uuid,uuid),public.qualisphere_scar_review_implementation(uuid,uuid,uuid,text,text,text)
 from public,anon,authenticated,service_role;
grant execute on function public.qualisphere_supplier_reserve_evidence(text,text,integer,text,text,integer,text),
 public.qualisphere_supplier_finalize_evidence(text,uuid),public.qualisphere_supplier_discard_evidence(text,uuid),
 public.qualisphere_supplier_evidence_list(text,text,integer),public.qualisphere_supplier_evidence_download(text,uuid),
 public.qualisphere_supplier_implementation_state(text),public.qualisphere_supplier_write_implementation(text,integer,jsonb,boolean,text,boolean) to service_role;
grant execute on function public.qualisphere_scar_submission_evidence(uuid,uuid,uuid),public.qualisphere_scar_evidence_download(uuid,uuid,uuid),
 public.qualisphere_scar_implementation_internal_state(uuid,uuid),public.qualisphere_scar_review_implementation(uuid,uuid,uuid,text,text,text) to authenticated;

commit;
