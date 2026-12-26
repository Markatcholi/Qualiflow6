-- Reviewed legacy status reconciliation and permanent one-current-revision invariant.
-- Apply as an administrative migration, with no application JWT, after the associated PR is merged.
-- No customer records are automatically reconciled. Unexpected duplicates abort the transaction.
begin;
lock table public.controlled_documents in access exclusive mode;

-- The tenant trigger normally requires an application member JWT. This locked, audited
-- administrative repair is explicitly scoped to the four approved INTERNAL legacy pairs.
-- The trigger is restored in this same transaction; any failure rolls all changes back.
alter table public.controlled_documents disable trigger trg_02_enforce_controlled_document_tenant;
do $repair$
declare
  pair record;
  old_doc public.controlled_documents%rowtype;
  keep_doc public.controlled_documents%rowtype;
  company_id uuid;
  current_count integer;
begin
  begin
    select id into strict company_id from public.tenants
      where tenant_code='QUALISPHERE-INTERNAL' and is_internal is true;
  exception when no_data_found then
    -- Fresh/sandbox projects with no internal company have no approved legacy pairs.
    return;
  end;
  for pair in select * from (values
    ('sop-111','A-1-1','C'),
    ('sop-125','01','01-1'),
    ('spec-0002','A','C'),
    ('test 125','A','A-1')
  ) as approved(document_number, older_revision, retained_revision)
  loop
    select count(*) into current_count from public.controlled_documents
    where tenant_id=company_id and lower(btrim(document_number))=pair.document_number
      and status in ('release','effective');
    if current_count <= 1 then continue; end if;
    if current_count <> 2 then raise exception 'Unexpected duplicate release count: %',pair.document_number; end if;
    select * into strict old_doc from public.controlled_documents
    where tenant_id=company_id and lower(btrim(document_number))=pair.document_number
      and revision=pair.older_revision and status in ('release','effective') and dci_id is null;
    select * into strict keep_doc from public.controlled_documents
    where tenant_id=company_id and lower(btrim(document_number))=pair.document_number
      and revision=pair.retained_revision and status in ('release','effective') and dci_id is null;
    update public.controlled_documents
      set status='superseded', superseded_by_document_id=keep_doc.id, updated_at=now()
      where id=old_doc.id and tenant_id=company_id;
    insert into public.audit_logs(tenant_id,entity_type,entity_id,action,details,user_email)
      values(company_id,'controlled_document',old_doc.id,'legacy_duplicate_release_reconciled',
        jsonb_build_object('document_number',old_doc.document_number,'revision',old_doc.revision,
         'prior_status',old_doc.status,'new_status','superseded','retained_revision',keep_doc.revision,
         'retained_document_id',keep_doc.id,'previous_superseded_by_document_id',old_doc.superseded_by_document_id,
         'reason','Reviewed legacy duplicate-release correction; original files and release approvals preserved')::text,
        'system:controlled-document-revision-migration');
  end loop;
end $repair$;
alter table public.controlled_documents enable trigger trg_02_enforce_controlled_document_tenant;

-- Deferrable exclusion permits release and supersession in one transaction, while
-- enforcing uniqueness even when two different transactions try to release concurrently.
-- An expression avoids adding generated columns that interfere with existing JSON field guards.
create extension if not exists btree_gist with schema extensions;
set local search_path = public, extensions, pg_catalog;
alter table public.controlled_documents add constraint controlled_documents_one_current_revision
  exclude using gist (tenant_id with =, (lower(btrim(document_number))) with =)
  where (status in ('release','effective')) deferrable initially deferred;

create or replace function public.qualisphere_supersede_on_document_release()
returns trigger language plpgsql security invoker set search_path = ''
as $release$
declare
  prior_id uuid;
  prior_revision text;
begin
  if new.status not in ('release','effective') or old.status in ('release','effective') then return new; end if;
  -- A staged copy must already exist when a release is committed.
  if new.effective_date is null or coalesce(new.controlled_copy_file_name,'')=''
    or coalesce(new.controlled_copy_file_path,'') not like 'tenant/'||new.tenant_id::text||'/%/controlled-copies/%'
    or not exists(select 1 from storage.objects where bucket_id='controlled-documents' and name=new.controlled_copy_file_path)
  then raise exception 'Prepare a verified controlled copy before releasing the document.'; end if;

  if new.superseded_document_id is not null then
    select id,revision into prior_id,prior_revision from public.controlled_documents
      where id=new.superseded_document_id and tenant_id=new.tenant_id
      and lower(btrim(document_number))=lower(btrim(new.document_number))
      and status in ('release','effective') and id<>new.id for update;
    if not found then
      raise exception 'The source revision is no longer current. Start from the current released revision.';
    end if;
  end if;

  if exists(select 1 from public.controlled_documents
    where tenant_id=new.tenant_id and lower(btrim(document_number))=lower(btrim(new.document_number))
      and status in ('release','effective') and id<>new.id and id is distinct from prior_id)
  then raise exception 'Another revision is already released. Revise the current released document.'; end if;

  if prior_id is not null then
    update public.controlled_documents set status='superseded',superseded_by_document_id=new.id,updated_at=now()
      where id=prior_id and tenant_id=new.tenant_id and status in ('release','effective');
    if not found then raise exception 'The previous revision could not be superseded. Release rolled back.'; end if;
    perform public.qualisphere_add_audit_log('controlled_document',prior_id,'document_revision_superseded',
      'Revision '||prior_revision||' superseded by revision '||new.revision||' ('||new.id::text||') at release.');
  end if;
  return new;
end $release$;
revoke all on function public.qualisphere_supersede_on_document_release() from public, anon, authenticated;
create trigger trg_document_atomic_supersession
after update of status on public.controlled_documents
for each row execute function public.qualisphere_supersede_on_document_release();

-- Retain the existing permission, training, approval, PDF and workflow validation.
-- Legacy release writes may now include the staged copy metadata atomically.
CREATE OR REPLACE FUNCTION public.qualisphere_guard_document_record()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.controlled_documents; d public.document_change_initiations; perms text[];
 actor text:=lower(trim(coalesce(auth.jwt()->>'email',''))); owner_ok boolean; coord boolean; changed text[];
begin
 if tg_op='INSERT' then c:=new; else c:=old; end if;
 if auth.uid() is null or not public.qualisphere_document_enforcement_enabled(c.tenant_id) then
  if tg_op='DELETE' then return old; else return new; end if;
 end if;
 perms:=public.qualisphere_document_permissions(c.tenant_id);
 if not ('document.view'=any(perms)) then raise exception 'Document view permission is required.'; end if;
 if c.dci_id is not null then
  select * into d from public.document_change_initiations where id=c.dci_id and tenant_id=c.tenant_id;
  if d.id is null then raise exception 'Document DCI does not belong to this company.'; end if;
 end if;
 owner_ok:='document.own'=any(perms) and actor=lower(trim(coalesce(case when d.id is not null then d.owner_email else c.owner_email end,'')));
 coord:='document.coordinate'=any(perms);
 if tg_op='INSERT' then
  if (d.id is null and not ('document.create'=any(perms))) or (d.id is not null and (not owner_ok or d.status<>'draft')) then raise exception 'Document initiation or assigned draft DCI ownership permission is required.'; end if;
  if not public.qualisphere_document_assignee_eligible(c.tenant_id,new.owner_email,'document.own') then raise exception 'Document Owner must be an active employee with document ownership permission in this company.'; end if;
  if lower(trim(coalesce(new.created_by,'')))<>actor or new.status is distinct from 'draft' then raise exception 'New documents must start in draft with the actual initiating employee.'; end if;
  if new.superseded_document_id is not null and not exists(select 1 from public.controlled_documents src where src.id=new.superseded_document_id and src.tenant_id=new.tenant_id and src.document_number=new.document_number) then raise exception 'Source revision must belong to the same company and document number.'; end if;
  return new;
 end if;
 if tg_op='DELETE' then
  if not owner_ok or c.status<>'draft' or (d.id is not null and d.status<>'draft') then raise exception 'Only the assigned owner may remove a draft document.'; end if;
  return old;
 end if;
 if new.id is distinct from old.id or new.tenant_id is distinct from old.tenant_id or new.dci_id is distinct from old.dci_id or new.created_by is distinct from old.created_by or new.created_at is distinct from old.created_at then raise exception 'Document identity cannot be modified.'; end if;
 select coalesce(array_agg(key),array[]::text[]) into changed from jsonb_each(to_jsonb(new)-'updated_at') n
 where n.value is distinct from to_jsonb(old)->n.key;
 if cardinality(changed)=0 then return new; end if;
 if 'owner_email'=any(changed) and not public.qualisphere_document_assignee_eligible(c.tenant_id,new.owner_email,'document.own') then raise exception 'Document Owner must be an active employee with document ownership permission in this company.'; end if;
 if old.dci_id is null and old.status in ('draft','rejected','collaboration') and not coalesce(old.collaboration_completed,false) and 'document.collaborate'=any(perms) and changed <@ array['revision_change_description','change_summary','revision_change_justification','change_rationale'] and exists(select 1 from public.collaboration_threads t join public.collaboration_participants p on p.thread_id=t.id where t.module='controlled_document' and t.record_id=old.id and t.status='open' and p.status='active' and lower(trim(p.user_email))=actor) then return new; end if;
 if changed && array['document_number','title','document_type','revision','department','process_area','file_name','file_path','file_url','change_summary','change_rationale','owner_email','revision_change_description','revision_change_justification','is_initial_release'] then
  if not owner_ok or (d.id is not null and d.status<>'draft') or old.status not in ('draft','rejected','collaboration') or coalesce(old.collaboration_completed,false) then raise exception 'Only the assigned authorized owner may edit document initiation details.'; end if;
  if not (changed <@ array['document_number','title','document_type','revision','department','process_area','file_name','file_path','file_url','change_summary','change_rationale','owner_email','revision_change_description','revision_change_justification','is_initial_release']) then raise exception 'Save document initiation details separately from workflow decisions.'; end if;
  return new;
 end if;
 -- The DCI release RPC is separately authorized and direct release writes blocked.
 if old.dci_id is not null then
  if old.status in ('release','effective','superseded') and changed <@ array['superseded_by_document_id'] and perms @> array['document.create','document.own'] and exists(select 1 from public.controlled_documents z where z.id=new.superseded_by_document_id and z.tenant_id=old.tenant_id and z.superseded_document_id=old.id and z.document_number=old.document_number and z.status='draft' and lower(trim(z.created_by))=actor) then return new; end if;
  if not (owner_ok or coord or 'document.approve'=any(perms)) then raise exception 'Document workflow permission is required.'; end if;
  return new;
 end if;
 if (owner_ok or coord) and old.status in ('draft','rejected','collaboration') then
  if new.status in ('collaboration','formal_review') and changed <@ array['status','collaboration_completed','formal_review_completed','submitted_for_approval_at','submitted_for_approval_by'] and (new.status<>'formal_review' or not old.collaboration_required or old.collaboration_completed or old.status='draft') then return new; end if;
  if old.status='collaboration' and new.status='collaboration' and new.collaboration_completed and changed <@ array['collaboration_completed'] and not exists(select 1 from public.document_assigned_reviewers r where r.document_id=old.id and r.reviewer_type='collaboration' and r.required_reviewer and r.review_status not in ('approved','cancelled')) then return new; end if;
 end if;
 if old.status in ('collaboration','formal_review') and new.status='rejected' and changed <@ array['status','approval_comments','collaboration_completed','formal_review_completed'] and nullif(trim(new.approval_comments),'') is not null and (coord or owner_ok or exists(select 1 from public.document_assigned_reviewers r where r.document_id=old.id and lower(trim(r.reviewer_email))=actor and r.review_status='rejected' and ((old.status='collaboration' and r.reviewer_type='collaboration' and 'document.collaborate'=any(perms)) or (old.status='formal_review' and r.reviewer_type in ('formal_review','approver') and 'document.approve'=any(perms))))) then return new; end if;
 if old.status='formal_review' and new.status='approved' and 'document.approve'=any(perms) and lower(trim(new.approved_by))=actor and new.approved_at is not null and changed <@ array['status','formal_review_completed','approved_at','approved_by','approval_comments'] and exists(select 1 from public.document_assigned_reviewers r where r.document_id=old.id and r.reviewer_type in ('formal_review','approver') and lower(trim(r.reviewer_email))=actor and r.review_status='approved') and not exists(select 1 from public.document_assigned_reviewers r where r.document_id=old.id and r.reviewer_type in ('formal_review','approver') and r.required_reviewer and r.review_status not in ('approved','cancelled')) then return new; end if;
 if coord and old.status='approved' and new.status='approved' and changed <@ array['release_pdf_file_name','release_pdf_file_path','release_pdf_file_url','effective_date'] then return new; end if;
 if coord and old.status='approved' and new.status='release' and changed <@ array['status','effective_date','release_comments','release_approved_by','release_approved_at','controlled_copy_file_name','controlled_copy_file_path','controlled_copy_file_url','controlled_copy_generated_at','controlled_copy_generated_by'] and lower(trim(new.release_approved_by))=actor and lower(trim(new.controlled_copy_generated_by))=actor and new.controlled_copy_generated_at is not null and new.release_approved_at is not null and new.effective_date is not null and coalesce(old.release_pdf_file_path,old.release_pdf_file_url) is not null
 and not exists(select 1 from public.approval_tasks a where a.entity_type='document' and a.entity_id=old.id and a.task_type='document_post_approval' and a.status<>'cancelled' and coalesce(a.required,true) and (a.status<>'completed' or a.implementation_verification_status is distinct from 'verified'))
 and not exists(select 1 from public.document_training_requirements r join public.training_methods m on m.id=r.training_method_id where r.document_id=old.id and m.release_blocking and not exists(select 1 from public.training_assignments a where a.document_id=old.id and a.training_requirement_id=r.id and a.release_blocking))
 and not exists(select 1 from public.training_assignments a where a.document_id=old.id and a.release_blocking and a.status not in ('completed','waived')) then return new; end if;
 if coord and old.status='release' and new.status='release' and changed <@ array['controlled_copy_file_name','controlled_copy_file_path','controlled_copy_file_url','controlled_copy_generated_by','controlled_copy_generated_at'] and lower(trim(new.controlled_copy_generated_by))=actor then return new; end if;
 if coord and old.status in ('release','effective') and new.status='obsolete' and changed <@ array['status','obsolete_at','obsolete_by','obsolete_reason'] and lower(trim(new.obsolete_by))=actor and nullif(trim(new.obsolete_reason),'') is not null then return new; end if;
 if coord and old.status in ('release','effective') and new.status='superseded' and changed <@ array['status','superseded_by_document_id'] and exists(select 1 from public.controlled_documents z where z.id=new.superseded_by_document_id and z.tenant_id=old.tenant_id and z.superseded_document_id=old.id and z.document_number=old.document_number and z.status in ('release','effective')) then return new; end if;
 if old.status in ('release','effective','superseded') and changed <@ array['superseded_by_document_id'] and perms @> array['document.create','document.own'] and exists(select 1 from public.controlled_documents z where z.id=new.superseded_by_document_id and z.tenant_id=old.tenant_id and z.superseded_document_id=old.id and z.document_number=old.document_number and z.status='draft' and lower(trim(z.created_by))=actor) then return new; end if;
 raise exception 'Document workflow action requires authorized assigned actor and correct stage.';
end $function$;

-- Both independent single-document and coordinated DCI release use the trigger.
CREATE OR REPLACE FUNCTION public.qualisphere_release_dci_coordinated(p_dci_id uuid, p_effective_date date, p_manifest jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare v_dci record; v_doc record; v_item jsonb; v_count integer; v_email text;
begin
 v_email:=lower(coalesce(auth.jwt()->>'email',''));
 if auth.uid() is null or v_email='' then raise exception 'Authentication required'; end if;
 if p_effective_date is null or p_effective_date<current_date then raise exception 'Choose a current or future effective date'; end if;
 select * into v_dci from public.document_change_initiations where id=p_dci_id for update;
 if not found or v_dci.status<>'release_ready' or v_dci.release_strategy not in ('coordinated','independent') then raise exception 'DCI not eligible for release'; end if;
 if not public.qualisphere_is_active_tenant_member(v_dci.tenant_id) or not public.qualisphere_tenant_module_enabled(v_dci.tenant_id,'controlled_documents') then raise exception 'Company Account access denied'; end if;
 if public.qualisphere_document_enforcement_enabled(v_dci.tenant_id) and not public.qualisphere_can_coordinate_module(v_dci.tenant_id,'controlled_documents') then raise exception 'Document coordination permission required'; end if;
 if not public.qualisphere_can_coordinate_module(v_dci.tenant_id,'controlled_documents')
 and not exists(select 1 from public.tenant_user_role_assignments a join public.customer_roles r on r.id=a.role_id where a.tenant_id=v_dci.tenant_id and lower(a.user_email)=v_email and a.is_active and r.is_active and lower(r.role_name)='document control coordinator')
 and not exists(select 1 from public.user_security_roles where lower(user_email)=v_email and role_code='document_control_coordinator') then raise exception 'Document Control Coordinator role required'; end if;
 if jsonb_typeof(p_manifest) is distinct from 'array' then raise exception 'Controlled-copy manifest required'; end if;
 if not exists(select 1 from public.approval_tasks where entity_type='document_change_initiation' and entity_id=p_dci_id and task_type='dci_formal_approval' and public.qualisphere_document_current_approval_round(entity_id,created_at) and status='approved')
 or exists(select 1 from public.approval_tasks where entity_type='document_change_initiation' and entity_id=p_dci_id and task_type='dci_formal_approval' and public.qualisphere_document_current_approval_round(entity_id,created_at) and status not in ('approved','cancelled')) then raise exception 'Formal approvals incomplete'; end if;
 if not exists(select 1 from public.approval_tasks where entity_type='document_change_initiation' and entity_id=p_dci_id and task_type='dci_post_approval_coordination' and status='completed')
 or exists(select 1 from public.approval_tasks where entity_type='document_change_initiation' and entity_id=p_dci_id and task_type='dci_post_approval_action' and status not in ('cancelled') and (status<>'completed' or implementation_verification_status is distinct from 'verified')) then raise exception 'Post-approval tasks incomplete'; end if;
 select count(*) into v_count from public.document_change_initiation_documents where dci_id=p_dci_id and tenant_id=v_dci.tenant_id;
 -- Independent release of one linked document uses the same atomic validation and stamping.
 if v_dci.release_strategy='independent' and v_count<>1 then raise exception 'Independent release of multiple documents requires individual document release'; end if;
 if v_count=0 or jsonb_array_length(p_manifest)<>v_count then raise exception 'Manifest must include every linked document exactly once'; end if;
 perform 1 from public.controlled_documents cd join public.document_change_initiation_documents l on l.document_id=cd.id where l.dci_id=p_dci_id order by cd.id for update of cd;
 for v_doc in select cd.* from public.controlled_documents cd join public.document_change_initiation_documents l on l.document_id=cd.id where l.dci_id=p_dci_id and l.tenant_id=v_dci.tenant_id order by cd.id loop
  if v_doc.tenant_id is distinct from v_dci.tenant_id or coalesce(v_doc.file_path,v_doc.file_url) is null or v_doc.release_pdf_file_path is null then raise exception 'Document master or final PDF missing: %',v_doc.document_number; end if;
  if not exists(select 1 from public.dci_pdf_verifications where dci_id=p_dci_id and document_id=v_doc.id and tenant_id=v_dci.tenant_id and pdf_storage_path=v_doc.release_pdf_file_path) then raise exception 'PDF verification missing: %',v_doc.document_number; end if;
  if exists(select 1 from public.document_training_requirements r join public.training_methods m on m.id=r.training_method_id where r.document_id=v_doc.id and m.release_blocking and not exists(select 1 from public.training_assignments a where a.training_requirement_id=r.id and a.document_id=v_doc.id and a.tenant_id=v_dci.tenant_id and a.release_blocking))
  or exists(select 1 from public.training_assignments a where a.document_id=v_doc.id and a.tenant_id=v_dci.tenant_id and a.release_blocking and a.status not in ('completed','waived')) then raise exception 'Blocking training incomplete: %',v_doc.document_number; end if;
  select value into v_item from jsonb_array_elements(p_manifest) where value->>'document_id'=v_doc.id::text;
  if v_item is null or (select count(*) from jsonb_array_elements(p_manifest) where value->>'document_id'=v_doc.id::text)<>1 then raise exception 'Controlled-copy manifest mismatch: %',v_doc.document_number; end if;
  if v_item->>'source_path' is distinct from v_doc.release_pdf_file_path or v_item->>'document_number' is distinct from v_doc.document_number or v_item->>'revision' is distinct from v_doc.revision then raise exception 'Controlled-copy identity mismatch: %',v_doc.document_number; end if;
  if coalesce(v_item->>'path','') not like 'tenant/'||v_dci.tenant_id::text||'/%/controlled-copies/%' then raise exception 'Invalid controlled-copy path: %',v_doc.document_number; end if;
  if not exists(select 1 from storage.objects where bucket_id='controlled-documents' and name=v_item->>'path') then raise exception 'Controlled-copy object missing: %',v_doc.document_number; end if;
  if v_doc.superseded_document_id is not null and not exists(select 1 from public.controlled_documents where id=v_doc.superseded_document_id and tenant_id=v_dci.tenant_id and document_number=v_doc.document_number) then raise exception 'Previous revision mismatch: %',v_doc.document_number; end if;
 end loop;
 for v_doc in select cd.* from public.controlled_documents cd join public.document_change_initiation_documents l on l.document_id=cd.id where l.dci_id=p_dci_id and l.tenant_id=v_dci.tenant_id order by cd.id loop
  select value into v_item from jsonb_array_elements(p_manifest) where value->>'document_id'=v_doc.id::text;
  update public.controlled_documents set status='release',effective_date=p_effective_date,controlled_copy_file_name=v_item->>'file_name',controlled_copy_file_path=v_item->>'path',controlled_copy_file_url=null,controlled_copy_generated_at=now(),controlled_copy_generated_by=v_email,release_approved_by=v_email,release_approved_at=now(),updated_at=now() where id=v_doc.id and tenant_id=v_dci.tenant_id;
  -- The release trigger atomically validates and supersedes the current predecessor.
  perform public.qualisphere_add_audit_log('controlled_document',v_doc.id,case when v_dci.release_strategy='independent' then 'dci_independent_release' else 'dci_coordinated_release' end,'Released by '||v_email||' effective '||p_effective_date::text);
 end loop;
 update public.document_change_initiations set status='released',updated_at=now() where id=p_dci_id and tenant_id=v_dci.tenant_id;
 perform public.qualisphere_add_audit_log('document_change_initiation',p_dci_id,case when v_dci.release_strategy='independent' then 'dci_independent_release' else 'dci_coordinated_release' end,initcap(v_dci.release_strategy)||' release of '||v_count||' documents by '||v_email);
end $function$;

commit;
