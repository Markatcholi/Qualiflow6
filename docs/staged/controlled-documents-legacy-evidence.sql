-- Controlled Documents stage 5: legacy reviewer and task authorization, private evidence.
-- Do not activate until all installed paths have been checked.
begin;
create or replace function public.qualisphere_legacy_document_visible(p_id uuid)
returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.controlled_documents c where c.id=p_id and public.qualisphere_document_can_view_tenant(c.tenant_id));
$$;
revoke all on function public.qualisphere_legacy_document_visible(uuid) from public,anon;
grant execute on function public.qualisphere_legacy_document_visible(uuid) to authenticated;

create policy document_assigned_reviewer_functional_view on public.document_assigned_reviewers as restrictive for select to authenticated using(public.qualisphere_legacy_document_visible(document_id));
create policy document_collab_review_functional_view on public.document_collaboration_reviews as restrictive for select to authenticated using(public.qualisphere_legacy_document_visible(document_id));
create policy document_formal_review_functional_view on public.document_formal_reviews as restrictive for select to authenticated using(public.qualisphere_legacy_document_visible(document_id));
create policy legacy_document_task_functional_view on public.approval_tasks as restrictive for all to authenticated
using(entity_type not in ('document','controlled_document','controlled_documents') or public.qualisphere_legacy_document_visible(entity_id))
with check(entity_type not in ('document','controlled_document','controlled_documents') or public.qualisphere_legacy_document_visible(entity_id));
create policy legacy_document_thread_functional_view on public.collaboration_threads as restrictive for select to authenticated
using(module<>'controlled_document' or public.qualisphere_legacy_document_visible(record_id));
create or replace function public.qualisphere_legacy_document_thread_visible(p_id uuid)
returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.collaboration_threads t where t.id=p_id and (t.module<>'controlled_document' or public.qualisphere_legacy_document_visible(t.record_id)));
$$;
revoke all on function public.qualisphere_legacy_document_thread_visible(uuid) from public,anon;
grant execute on function public.qualisphere_legacy_document_thread_visible(uuid) to authenticated;
create policy legacy_document_participant_view on public.collaboration_participants as restrictive for select to authenticated using(public.qualisphere_legacy_document_thread_visible(thread_id));
create policy legacy_document_comment_view on public.collaboration_comments as restrictive for select to authenticated using(public.qualisphere_legacy_document_thread_visible(thread_id));

create or replace function public.qualisphere_guard_legacy_document_review()
returns trigger language plpgsql security definer set search_path='' as $$
declare c public.controlled_documents; a jsonb; b jsonb; actor text:=lower(trim(coalesce(auth.jwt()->>'email',''))); perms text[]; manager boolean; kind text; perm text; changed text[]; phase_ok boolean;
begin
 if tg_op<>'INSERT' then a:=to_jsonb(old); end if;
 if tg_op<>'DELETE' then b:=to_jsonb(new); end if;
 select * into c from public.controlled_documents where id=coalesce(a->>'document_id',b->>'document_id')::uuid;
 if auth.uid() is null or not public.qualisphere_document_enforcement_enabled(c.tenant_id) then if tg_op='DELETE' then return old; else return new; end if; end if;
 if c.dci_id is not null then raise exception 'Use the DCI review workflow for DCI documents.'; end if;
 perms:=public.qualisphere_document_permissions(c.tenant_id);
 if not ('document.view'=any(perms)) then raise exception 'Document view permission required.'; end if;
 manager:='document.coordinate'=any(perms) or ('document.own'=any(perms) and actor=lower(trim(c.owner_email)));
 if tg_op='DELETE' then raise exception 'Review history must be retained.'; end if;
 if tg_op='UPDATE' then
  if a->>'document_id' is distinct from b->>'document_id' or a->>'id' is distinct from b->>'id' then raise exception 'Review identity cannot change.'; end if;
  select coalesce(array_agg(key),array[]::text[]) into changed from jsonb_each(b) n where n.value is distinct from a->n.key;
 end if;
 kind:=case when tg_table_name='document_collaboration_reviews' then 'collaboration' when tg_table_name='document_formal_reviews' then 'formal_review' else b->>'reviewer_type' end;
 if kind not in ('collaboration','formal_review','approver') then raise exception 'Invalid document review type.'; end if;
 perm:=case when kind='collaboration' then 'document.collaborate' else 'document.approve' end;
 phase_ok:=case when kind='collaboration' then c.status='collaboration' and not coalesce(c.collaboration_completed,false) else c.status='formal_review' end;
 if tg_table_name='document_assigned_reviewers' then
  if tg_op='INSERT' and manager and c.status in ('draft','rejected','collaboration','formal_review') and b->>'review_status'='pending' and b->>'reviewed_at' is null and coalesce(b->>'decision','pending')='pending' and lower(trim(b->>'assigned_by'))=actor and public.qualisphere_document_assignee_eligible(c.tenant_id,b->>'reviewer_email','document.view') and public.qualisphere_document_assignee_eligible(c.tenant_id,b->>'reviewer_email',perm) then return new; end if;
  if tg_op='UPDATE' then
   if manager and a->>'review_status'='pending' and a->>'reviewed_at' is null and c.status in ('draft','rejected','collaboration') and (case when a->>'reviewer_type'='collaboration' then c.status in ('draft','rejected') else true end) and changed <@ array['reviewer_type','reviewer_email','reviewer_role','required_reviewer'] and public.qualisphere_document_assignee_eligible(c.tenant_id,b->>'reviewer_email','document.view') and public.qualisphere_document_assignee_eligible(c.tenant_id,b->>'reviewer_email',perm) then return new; end if;
   if manager and c.status in ('draft','rejected','collaboration','formal_review') and a->>'review_status'='pending' and b->>'review_status'='cancelled' and changed <@ array['review_status','review_comments','reviewed_at'] then return new; end if;
   if manager and c.status='rejected' and b->>'review_status'='pending' and b->>'reviewed_at' is null and changed <@ array['review_status','review_comments','reviewed_at','reviewed_file_name','reviewed_file_path','reviewed_file_url'] and public.qualisphere_document_assignee_eligible(c.tenant_id,b->>'reviewer_email','document.view') and public.qualisphere_document_assignee_eligible(c.tenant_id,b->>'reviewer_email',perm) then return new; end if;
   if phase_ok and perm=any(perms) and lower(trim(a->>'reviewer_email'))=actor and a->>'review_status'='pending' and b->>'review_status' in ('approved','rejected') and b->>'reviewed_at' is not null and (b->>'review_status'<>'rejected' or nullif(trim(b->>'review_comments'),'') is not null) and changed <@ array['review_status','review_comments','reviewed_at','reviewed_file_name','reviewed_file_path','reviewed_file_url'] then return new; end if;
  end if;
 else
  if phase_ok and perm=any(perms) and lower(trim(b->>'reviewer_email'))=actor and (tg_op='INSERT' or a->>'reviewer_email'=b->>'reviewer_email') and exists(select 1 from public.document_assigned_reviewers r where r.document_id=c.id and lower(trim(r.reviewer_email))=actor and (case when kind='collaboration' then r.reviewer_type='collaboration' else r.reviewer_type in ('formal_review','approver') end) and r.review_status=b->>'review_status' and r.review_status in ('approved','rejected')) then return new; end if;
 end if;
 raise exception 'Document review requires an assigned authorized reviewer or workflow owner.';
end $$;
create trigger trg_zz_document_review_permission before insert or update or delete on public.document_assigned_reviewers for each row execute function public.qualisphere_guard_legacy_document_review();
create trigger trg_zz_document_collab_review_permission before insert or update or delete on public.document_collaboration_reviews for each row execute function public.qualisphere_guard_legacy_document_review();
create trigger trg_zz_document_formal_review_permission before insert or update or delete on public.document_formal_reviews for each row execute function public.qualisphere_guard_legacy_document_review();

create or replace function public.qualisphere_guard_legacy_document_collaboration()
returns trigger language plpgsql security definer set search_path='' as $$
declare t public.collaboration_threads; c public.controlled_documents; actor text:=lower(trim(coalesce(auth.jwt()->>'email',''))); perms text[]; owner_ok boolean; assigned boolean; changed text[]; a jsonb; b jsonb;
begin
 if auth.uid() is null then if tg_op='DELETE' then return old; else return new; end if; end if;
 if tg_op<>'INSERT' then a:=to_jsonb(old); end if;
 if tg_op<>'DELETE' then b:=to_jsonb(new); end if;
 if tg_table_name='collaboration_threads' then
  if tg_op='UPDATE' and (a->>'module' is distinct from b->>'module' or a->>'record_id' is distinct from b->>'record_id') and 'controlled_document' in (a->>'module',b->>'module') then raise exception 'Document collaboration identity cannot change.'; end if;
  if tg_op='INSERT' then t:=new; else t:=old; end if;
 else
  if tg_op='UPDATE' and a->>'thread_id' is distinct from b->>'thread_id' and exists(select 1 from public.collaboration_threads x where x.id in ((a->>'thread_id')::uuid,(b->>'thread_id')::uuid) and x.module='controlled_document') then raise exception 'Document collaboration thread cannot change.'; end if;
  select * into t from public.collaboration_threads where id=coalesce(a->>'thread_id',b->>'thread_id')::uuid;
 end if;
 if t.module is distinct from 'controlled_document' then if tg_op='DELETE' then return old; else return new; end if; end if;
 select * into c from public.controlled_documents where id=t.record_id;
 if not public.qualisphere_document_can_view_tenant(c.tenant_id) then raise exception 'Document company membership and view permission required.'; end if;
 if not public.qualisphere_document_enforcement_enabled(c.tenant_id) then if tg_op='DELETE' then return old; else return new; end if; end if;
 if c.dci_id is not null or c.status not in ('draft','rejected','collaboration') or coalesce(c.collaboration_completed,false) then raise exception 'Document collaboration is read-only.'; end if;
 perms:=public.qualisphere_document_permissions(c.tenant_id);
 owner_ok:='document.own'=any(perms) and actor=lower(trim(c.owner_email));
 assigned:='document.collaborate'=any(perms) and exists(select 1 from public.collaboration_participants p where p.thread_id=t.id and lower(trim(p.user_email))=actor and p.status='active');
 if tg_op='UPDATE' then select coalesce(array_agg(key),array[]::text[]) into changed from jsonb_each(b) n where n.value is distinct from a->n.key; end if;
 if tg_table_name='collaboration_threads' then
  if owner_ok and tg_op='INSERT' and new.status='open' and lower(trim(new.created_by))=actor then return new; end if;
  if owner_ok and tg_op='UPDATE' and old.status='open' and changed <@ array['status','due_date','updated_at','resolved_by','resolved_at','resolution_summary'] then
   if new.status='open' and changed <@ array['due_date','updated_at'] then return new; end if;
   if new.status='resolved' and lower(trim(new.resolved_by))=actor and new.resolved_at is not null and nullif(trim(new.resolution_summary),'') is not null then return new; end if;
  end if;
 elsif tg_table_name='collaboration_participants' then
  if t.status='open' and tg_op='INSERT' and owner_ok and new.status='active' and lower(trim(new.assigned_by))=actor and public.qualisphere_document_assignee_eligible(c.tenant_id,new.user_email,'document.view') and public.qualisphere_document_assignee_eligible(c.tenant_id,new.user_email,'document.collaborate') then return new; end if;
  if t.status='open' and tg_op='UPDATE' and assigned and old.status='active' and lower(trim(old.user_email))=actor and new.status='completed' and new.completed_at is not null and changed <@ array['status','completed_at'] then return new; end if;
 elsif tg_table_name='collaboration_comments' and t.status='open' and tg_op='INSERT' and (owner_ok or assigned) and lower(trim(new.created_by))=actor then return new;
 end if;
 raise exception 'Document collaboration requires assigned authorized owner or collaborator.';
end $$;
create trigger trg_zz_legacy_document_thread before insert or update or delete on public.collaboration_threads for each row execute function public.qualisphere_guard_legacy_document_collaboration();
create trigger trg_zz_legacy_document_participant before insert or update or delete on public.collaboration_participants for each row execute function public.qualisphere_guard_legacy_document_collaboration();
create trigger trg_zz_legacy_document_comment before insert or update or delete on public.collaboration_comments for each row execute function public.qualisphere_guard_legacy_document_collaboration();

create or replace function public.qualisphere_guard_legacy_document_task()
returns trigger language plpgsql security definer set search_path='' as $$
declare t public.approval_tasks; c public.controlled_documents; actor text:=lower(trim(coalesce(auth.jwt()->>'email',''))); perms text[]; owner_ok boolean; coord boolean; changed text[];
begin
 if auth.uid() is null then if tg_op='DELETE' then return old; else return new; end if; end if;
 if tg_op='UPDATE' and (old.entity_type in ('document','controlled_document','controlled_documents') or new.entity_type in ('document','controlled_document','controlled_documents')) and (old.entity_type is distinct from new.entity_type or old.entity_id is distinct from new.entity_id or old.task_type is distinct from new.task_type) then raise exception 'Document task identity cannot change.'; end if;
 if tg_op='INSERT' then t:=new; else t:=old; end if;
 if t.entity_type not in ('document','controlled_document','controlled_documents') then if tg_op='DELETE' then return old; else return new; end if; end if;
 select * into c from public.controlled_documents where id=t.entity_id;
 if not public.qualisphere_document_enforcement_enabled(c.tenant_id) then if tg_op='DELETE' then return old; else return new; end if; end if;
 perms:=public.qualisphere_document_permissions(c.tenant_id);
 if c.dci_id is not null or not ('document.view'=any(perms)) then raise exception 'Use the DCI workflow or obtain document view permission.'; end if;
 owner_ok:='document.own'=any(perms) and actor=lower(trim(c.owner_email)); coord:='document.coordinate'=any(perms);
 if tg_op='DELETE' then raise exception 'Document task history cannot be deleted.'; end if;
 if tg_op='INSERT' then
  if new.status<>'pending' or new.completed_at is not null or new.signed_at is not null or new.signed_by is not null or new.implementation_verification_status='verified' or lower(trim(coalesce(new.assigned_by_email,'')))<>actor then raise exception 'New document task must be pending and assigned by current user.'; end if;
  if t.task_type='collaboration_task' and owner_ok and public.qualisphere_document_assignee_eligible(c.tenant_id,new.assigned_to_email,'document.view') and public.qualisphere_document_assignee_eligible(c.tenant_id,new.assigned_to_email,'document.collaborate') and exists(select 1 from public.collaboration_threads x join public.collaboration_participants p on p.thread_id=x.id where x.module='controlled_document' and x.record_id=c.id and x.status='open' and p.status='active' and lower(trim(p.user_email))=lower(trim(new.assigned_to_email))) then return new; end if;
  if t.task_type='document_post_approval' and coord and c.status='approved' and public.qualisphere_document_assignee_eligible(c.tenant_id,new.assigned_to_email,'document.view') and public.qualisphere_document_assignee_eligible(c.tenant_id,new.assigned_to_email,'document.task.complete') and exists(select 1 from public.document_impact_assessments i where i.id=new.document_impact_assessment_id and i.document_id=c.id and i.tenant_id=c.tenant_id and i.disposition_required) then return new; end if;
 else
  select coalesce(array_agg(key),array[]::text[]) into changed from jsonb_each(to_jsonb(new)) n where n.value is distinct from to_jsonb(old)->n.key;
  if t.task_type='collaboration_task' then
   if old.status='pending' and new.status='completed' and 'document.collaborate'=any(perms) and lower(trim(old.assigned_to_email))=actor and lower(trim(new.completed_by_email))=actor and new.completed_at is not null and changed <@ array['status','completed_at','completed_by_email'] and exists(select 1 from public.collaboration_threads x join public.collaboration_participants p on p.thread_id=x.id where x.module='controlled_document' and x.record_id=c.id and x.status='open' and p.status='completed' and lower(trim(p.user_email))=actor) then return new; end if;
   if owner_ok and old.status='pending' and new.status='cancelled' and changed <@ array['status','completed_at','completed_by_email'] and lower(trim(new.completed_by_email))=actor and exists(select 1 from public.collaboration_threads x where x.module='controlled_document' and x.record_id=c.id and x.status='resolved') then return new; end if;
  elsif t.task_type='document_post_approval' and c.status='approved' then
   if 'document.task.complete'=any(perms) and old.status='pending' and lower(trim(old.assigned_to_email))=actor and new.status='completed' and lower(trim(new.completed_by_email))=actor and lower(trim(new.signed_by))=actor and new.completed_at is not null and new.signed_at is not null and nullif(trim(new.completion_comment),'') is not null and changed <@ array['status','completion_comment','completed_by','completed_by_email','completed_at','signed_by','signed_at','signature_meaning','task_attachments'] then return new; end if;
   if coord and old.status='completed' and old.implementation_verification_status is distinct from 'verified' and new.implementation_verification_status='verified' and lower(trim(new.implementation_verified_by))=actor and new.implementation_verified_at is not null and nullif(trim(new.implementation_verification_comment),'') is not null and jsonb_array_length(coalesce(old.task_attachments,'[]'::jsonb))>0 and changed <@ array['implementation_verification_status','implementation_verification_comment','implementation_verified_by','implementation_verified_at'] then return new; end if;
  end if;
 end if;
 raise exception 'Document task requires an assigned authorized actor.';
end $$;
create trigger trg_zz_legacy_document_task before insert or update or delete on public.approval_tasks for each row execute function public.qualisphere_guard_legacy_document_task();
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
 if coord and old.status='approved' and new.status='release' and changed <@ array['status','effective_date','release_comments','release_approved_by','release_approved_at'] and lower(trim(new.release_approved_by))=actor and new.release_approved_at is not null and new.effective_date is not null and coalesce(old.release_pdf_file_path,old.release_pdf_file_url) is not null
 and not exists(select 1 from public.approval_tasks a where a.entity_type='document' and a.entity_id=old.id and a.task_type='document_post_approval' and a.status<>'cancelled' and coalesce(a.required,true) and (a.status<>'completed' or a.implementation_verification_status is distinct from 'verified'))
 and not exists(select 1 from public.document_training_requirements r join public.training_methods m on m.id=r.training_method_id where r.document_id=old.id and m.release_blocking and not exists(select 1 from public.training_assignments a where a.document_id=old.id and a.training_requirement_id=r.id and a.release_blocking))
 and not exists(select 1 from public.training_assignments a where a.document_id=old.id and a.release_blocking and a.status not in ('completed','waived')) then return new; end if;
 if coord and old.status='release' and new.status='release' and changed <@ array['controlled_copy_file_name','controlled_copy_file_path','controlled_copy_file_url','controlled_copy_generated_by','controlled_copy_generated_at'] and lower(trim(new.controlled_copy_generated_by))=actor then return new; end if;
 if coord and old.status in ('release','effective') and new.status='obsolete' and changed <@ array['status','obsolete_at','obsolete_by','obsolete_reason'] and lower(trim(new.obsolete_by))=actor and nullif(trim(new.obsolete_reason),'') is not null then return new; end if;
 if coord and old.status in ('release','effective') and new.status='superseded' and changed <@ array['status','superseded_by_document_id'] and exists(select 1 from public.controlled_documents z where z.id=new.superseded_by_document_id and z.tenant_id=old.tenant_id and z.superseded_document_id=old.id and z.document_number=old.document_number and z.status in ('release','effective')) then return new; end if;
 if old.status in ('release','effective','superseded') and changed <@ array['superseded_by_document_id'] and perms @> array['document.create','document.own'] and exists(select 1 from public.controlled_documents z where z.id=new.superseded_by_document_id and z.tenant_id=old.tenant_id and z.superseded_document_id=old.id and z.document_number=old.document_number and z.status='draft' and lower(trim(z.created_by))=actor) then return new; end if;
 raise exception 'Document workflow action requires authorized assigned actor and correct stage.';
end $function$;

create or replace function public.qualisphere_guard_legacy_document_impact()
returns trigger language plpgsql security definer set search_path='' as $$
declare c public.controlled_documents; a uuid; v_tenant uuid; perms text[]; actor text:=lower(trim(coalesce(auth.jwt()->>'email','')));
begin
 if tg_op='INSERT' then a:=new.document_id; v_tenant:=new.tenant_id; else a:=old.document_id; v_tenant:=old.tenant_id; end if;
 select * into c from public.controlled_documents where id=a;
 if auth.uid() is null or c.dci_id is not null or not public.qualisphere_document_enforcement_enabled(c.tenant_id) then if tg_op='DELETE' then return old; else return new; end if; end if;
 perms:=public.qualisphere_document_permissions(c.tenant_id);
 if v_tenant is distinct from c.tenant_id or not ('document.view'=any(perms)) then raise exception 'Document assessment company mismatch or no view permission.'; end if;
 if tg_op='UPDATE' and (new.document_id is distinct from old.document_id or new.tenant_id is distinct from old.tenant_id) then raise exception 'Document assessment identity cannot change.'; end if;
 if c.status in ('draft','rejected','collaboration') and not coalesce(c.collaboration_completed,false) and ('document.coordinate'=any(perms) or ('document.own'=any(perms) and lower(trim(c.owner_email))=actor) or ('document.collaborate'=any(perms) and exists(select 1 from public.collaboration_threads t join public.collaboration_participants p on p.thread_id=t.id where t.module='controlled_document' and t.record_id=c.id and t.status='open' and p.status='active' and lower(trim(p.user_email))=actor))) then if tg_op='DELETE' then return old; else return new; end if; end if;
 raise exception 'Document impact assessment is read-only for this actor or stage.';
end $$;
create trigger trg_zz_legacy_document_impact before insert or update or delete on public.document_impact_assessments for each row execute function public.qualisphere_guard_legacy_document_impact();
-- Training requirements are package decisions, not unrestricted edits after approval.
create or replace function public.qualisphere_guard_document_training_requirement()
returns trigger language plpgsql security definer set search_path='' as $$
declare c public.controlled_documents; d public.document_change_initiations; a uuid; v_tenant uuid; perms text[]; actor text:=lower(trim(coalesce(auth.jwt()->>'email','')));
begin
 if tg_op='INSERT' then a:=new.document_id; v_tenant:=new.tenant_id; else a:=old.document_id; v_tenant:=old.tenant_id; end if;
 select * into c from public.controlled_documents where id=a;
 if auth.uid() is null or not public.qualisphere_document_enforcement_enabled(c.tenant_id) then if tg_op='DELETE' then return old; else return new; end if; end if;
 if tg_op='UPDATE' and (new.document_id is distinct from old.document_id or new.tenant_id is distinct from old.tenant_id) then raise exception 'Training requirement identity cannot change.'; end if;
 perms:=public.qualisphere_document_permissions(c.tenant_id);
 if v_tenant is distinct from c.tenant_id or not ('document.view'=any(perms)) then raise exception 'Document training requirement company mismatch.'; end if;
 if c.dci_id is not null then
  select * into d from public.document_change_initiations where id=c.dci_id;
  if d.status in ('draft','collaboration') and (('document.own'=any(perms) and lower(trim(d.owner_email))=actor) or ('document.collaborate'=any(perms) and exists(select 1 from public.collaboration_threads t join public.collaboration_participants p on p.thread_id=t.id where t.module='document_change_initiation' and t.record_id=d.id and t.status='open' and p.status='active' and lower(trim(p.user_email))=actor))) then if tg_op='DELETE' then return old; else return new; end if; end if;
 else
  if c.status in ('draft','rejected','collaboration') and not coalesce(c.collaboration_completed,false) and ('document.coordinate'=any(perms) or ('document.own'=any(perms) and lower(trim(c.owner_email))=actor) or ('document.collaborate'=any(perms) and exists(select 1 from public.collaboration_threads t join public.collaboration_participants p on p.thread_id=t.id where t.module='controlled_document' and t.record_id=c.id and t.status='open' and p.status='active' and lower(trim(p.user_email))=actor))) then if tg_op='DELETE' then return old; else return new; end if; end if;
 end if;
 raise exception 'Approved training requirements are read-only.';
end $$;
create trigger trg_zz_document_training_requirement before insert or update or delete on public.document_training_requirements for each row execute function public.qualisphere_guard_document_training_requirement();

-- A private bucket for new collaboration and standalone implementation evidence.
insert into storage.buckets(id,name,public,file_size_limit) values('document-workflow-evidence','document-workflow-evidence',false,26214400) on conflict(id) do nothing;
create or replace function public.qualisphere_document_evidence_access(p_name text,p_write boolean)
returns boolean language plpgsql stable security definer set search_path='' as $$
declare t public.collaboration_threads; d public.document_change_initiations; c public.controlled_documents; a public.approval_tasks; tenant uuid; actor text:=lower(trim(coalesce(auth.jwt()->>'email',''))); perms text[]; owner_email text; phase text;
begin
 if auth.uid() is null then return false; end if;
 if split_part(p_name,'/',1)='collaboration' then
  select * into t from public.collaboration_threads where id::text=split_part(p_name,'/',4) and module=split_part(p_name,'/',2) and record_id::text=split_part(p_name,'/',3);
  if t.module='document_change_initiation' then select * into d from public.document_change_initiations where id=t.record_id; tenant:=d.tenant_id; owner_email:=d.owner_email; phase:=d.status;
  elsif t.module='controlled_document' then select * into c from public.controlled_documents where id=t.record_id; tenant:=c.tenant_id; owner_email:=c.owner_email; phase:=c.status;
  else return false; end if;
  if not public.qualisphere_document_can_view_tenant(tenant) then return false; end if;
  if not p_write then return true; end if;
  perms:=public.qualisphere_document_permissions(tenant);
  return t.status='open' and phase in ('draft','rejected','collaboration') and (('document.own'=any(perms) and actor=lower(trim(owner_email))) or ('document.collaborate'=any(perms) and exists(select 1 from public.collaboration_participants p where p.thread_id=t.id and p.status='active' and lower(trim(p.user_email))=actor)));
 elsif split_part(p_name,'/',1)='documents' and split_part(p_name,'/',3)='implementation-tasks' then
  select * into a from public.approval_tasks where id::text=split_part(p_name,'/',4) and entity_id::text=split_part(p_name,'/',2) and entity_type='document' and task_type='document_post_approval';
  select * into c from public.controlled_documents where id=a.entity_id;
  if not public.qualisphere_document_can_view_tenant(c.tenant_id) then return false; end if;
  if not p_write then return true; end if;
  return a.status='pending' and c.status='approved' and lower(trim(a.assigned_to_email))=actor and 'document.task.complete'=any(public.qualisphere_document_permissions(c.tenant_id));
 end if;
 return false;
end $$;
revoke all on function public.qualisphere_document_evidence_access(text,boolean) from public,anon;
grant execute on function public.qualisphere_document_evidence_access(text,boolean) to authenticated;
create policy document_workflow_evidence_read on storage.objects for select to authenticated using(bucket_id='document-workflow-evidence' and public.qualisphere_document_evidence_access(name,false));
create policy document_workflow_evidence_upload on storage.objects for insert to authenticated with check(bucket_id='document-workflow-evidence' and public.qualisphere_document_evidence_access(name,true));
create policy document_workflow_evidence_immutable on storage.objects as restrictive for update to authenticated using(bucket_id<>'document-workflow-evidence') with check(bucket_id<>'document-workflow-evidence');
create policy document_workflow_evidence_keep on storage.objects as restrictive for delete to authenticated using(bucket_id<>'document-workflow-evidence');

-- Existing public evidence is retained for historical compatibility. New
-- active document workflow files must use the private bucket.
create or replace function public.qualisphere_document_legacy_evidence_upload(p_name text)
returns boolean language plpgsql stable security definer set search_path='' as $$
declare tenant uuid;
begin
 if split_part(p_name,'/',1)='collaboration' and split_part(p_name,'/',2)='document_change_initiation' then
  select tenant_id into tenant from public.document_change_initiations where id::text=split_part(p_name,'/',3);
 elsif split_part(p_name,'/',1)='collaboration' and split_part(p_name,'/',2)='controlled_document' then
  select tenant_id into tenant from public.controlled_documents where id::text=split_part(p_name,'/',3);
 elsif split_part(p_name,'/',1)='documents' and split_part(p_name,'/',3)='implementation-tasks' then
  select tenant_id into tenant from public.controlled_documents where id::text=split_part(p_name,'/',2);
 else return true; end if;
 return tenant is not null and not public.qualisphere_document_enforcement_enabled(tenant);
end $$;
revoke all on function public.qualisphere_document_legacy_evidence_upload(text) from public,anon;
grant execute on function public.qualisphere_document_legacy_evidence_upload(text) to authenticated;
create policy document_workflow_public_evidence_upload_boundary on storage.objects as restrictive for insert to authenticated with check(bucket_id<>'evidence' or public.qualisphere_document_legacy_evidence_upload(name));

-- Validate new attachment references against the private bucket and the actual
-- record/task/thread path, so arbitrary public URLs cannot masquerade as evidence.
create or replace function public.qualisphere_guard_document_attachment_refs()
returns trigger language plpgsql security definer set search_path='' as $$
declare tenant uuid; t public.collaboration_threads; entry jsonb; entries jsonb; previous jsonb; prefix text; actor text:=lower(trim(coalesce(auth.jwt()->>'email','')));
begin
 if auth.uid() is null then return new; end if;
 if tg_table_name='collaboration_comments' then
  select * into t from public.collaboration_threads where id=new.thread_id;
  if t.module='document_change_initiation' then select tenant_id into tenant from public.document_change_initiations where id=t.record_id;
  elsif t.module='controlled_document' then select tenant_id into tenant from public.controlled_documents where id=t.record_id;
  else return new; end if;
  entries:=new.attachments; previous:='[]'::jsonb; prefix:='collaboration/'||t.module||'/'||t.record_id::text||'/'||t.id::text||'/';
 else
  if new.entity_type<>'document' or new.task_type<>'document_post_approval' then return new; end if;
  select tenant_id into tenant from public.controlled_documents where id=new.entity_id;
  entries:=new.task_attachments; if tg_op='UPDATE' then previous:=old.task_attachments; else previous:='[]'::jsonb; end if;
  prefix:='documents/'||new.entity_id::text||'/implementation-tasks/'||new.id::text||'/';
 end if;
 if not public.qualisphere_document_enforcement_enabled(tenant) then return new; end if;
 if entries is null then return new; end if;
 if jsonb_typeof(entries)<>'array' then raise exception 'Attachment references must be an array.'; end if;
 for entry in select value from jsonb_array_elements(entries) loop
  if coalesce(previous,'[]'::jsonb) @> jsonb_build_array(entry) then continue; end if;
  if entry->>'bucket' is distinct from 'document-workflow-evidence' or lower(trim(coalesce(entry->>'uploaded_by','')))<>actor or coalesce(entry->>'storage_path','') not like prefix||'%' or not exists(select 1 from storage.objects o where o.bucket_id='document-workflow-evidence' and o.name=entry->>'storage_path') then raise exception 'New document evidence must be uploaded to the assigned private evidence path.'; end if;
 end loop;
 return new;
end $$;
create trigger trg_zz_document_comment_attachment_refs before insert on public.collaboration_comments for each row execute function public.qualisphere_guard_document_attachment_refs();
create trigger trg_zz_document_task_attachment_refs before insert or update on public.approval_tasks for each row execute function public.qualisphere_guard_document_attachment_refs();

create or replace function public.qualisphere_document_storage_functional(p_name text,p_operation text)
returns boolean language plpgsql stable security definer set search_path='' as $$
declare t uuid; perms text[]; area text:=split_part(p_name,'/',5); actor text:=lower(trim(coalesce(auth.jwt()->>'email','')));
begin
 if not public.qualisphere_can_access_controlled_document_storage_object(p_name) then return false; end if;
 t:=public.qualisphere_current_controlled_documents_tenant();
 if not public.qualisphere_document_enforcement_enabled(t) then return true; end if;
 perms:=public.qualisphere_document_permissions(t);
 if p_operation='read' then
  return 'document.view'=any(perms) or exists(select 1 from public.controlled_documents c where c.tenant_id=t and c.status in ('release','effective','superseded','obsolete') and p_name in (c.file_path,c.release_pdf_file_path,c.controlled_copy_file_path));
 elsif p_operation='insert' then
  if not ('document.view'=any(perms)) then return false; end if;
  if area in ('release-pdfs','controlled-copies') then return 'document.coordinate'=any(perms); end if;
  if area='reviewed' then return perms && array['document.approve','document.collaborate']; end if;
  return perms && array['document.create','document.own'];
 elsif p_operation='delete' then
  return ('document.view'=any(perms) and perms && array['document.coordinate','document.own','document.create']) and not exists(select 1 from public.controlled_documents c where c.tenant_id=t and p_name in (c.file_path,c.release_pdf_file_path,c.controlled_copy_file_path)) and not exists(select 1 from public.document_change_document_files f where f.tenant_id=t and f.file_path=p_name) and not exists(select 1 from public.document_assigned_reviewers r join public.controlled_documents c on c.id=r.document_id where c.tenant_id=t and r.reviewed_file_path=p_name);
 elsif p_operation='update' then return false;
 end if;
 return false;
end $$;
revoke all on function public.qualisphere_document_storage_functional(text,text) from public,anon;
grant execute on function public.qualisphere_document_storage_functional(text,text) to authenticated;
create policy document_storage_functional_read on storage.objects as restrictive for select to authenticated using(bucket_id<>'controlled-documents' or public.qualisphere_document_storage_functional(name,'read'));
create policy document_storage_functional_insert on storage.objects as restrictive for insert to authenticated with check(bucket_id<>'controlled-documents' or public.qualisphere_document_storage_functional(name,'insert'));
create policy document_storage_functional_delete on storage.objects as restrictive for delete to authenticated using(bucket_id<>'controlled-documents' or public.qualisphere_document_storage_functional(name,'delete'));
create policy document_storage_functional_update on storage.objects as restrictive for update to authenticated using(bucket_id<>'controlled-documents' or public.qualisphere_document_storage_functional(name,'update')) with check(bucket_id<>'controlled-documents' or public.qualisphere_document_storage_functional(name,'update'));
create or replace function public.qualisphere_guard_dci_direct_release()
returns trigger language plpgsql security invoker set search_path='' as $$
declare changed text[]; d_status text;
begin
 if current_user not in ('authenticated','anon') or not public.qualisphere_document_enforcement_enabled(old.tenant_id) then return new; end if;
 if tg_table_name='document_change_initiations' then
  if new.status='released' and old.status is distinct from new.status then raise exception 'Use the coordinated release action.'; end if;
 else
  select coalesce(array_agg(key),array[]::text[]) into changed from jsonb_each(to_jsonb(new)-'updated_at') n where n.value is distinct from to_jsonb(old)->n.key;
  if old.dci_id is not null then
   -- Controlled obsolescence remains a coordinator action after release.
   if old.status in ('release','effective') and new.status='obsolete' and changed <@ array['status','obsolete_at','obsolete_by','obsolete_reason'] and public.qualisphere_can_coordinate_module(old.tenant_id,'controlled_documents') and lower(trim(new.obsolete_by))=lower(trim(auth.jwt()->>'email')) and nullif(trim(new.obsolete_reason),'') is not null then return new; end if;
   -- Draft revision creation may link the new revision without superseding the source.
   if changed <@ array['superseded_by_document_id'] and old.status in ('release','effective','superseded') and public.qualisphere_document_permissions(old.tenant_id) @> array['document.view','document.create','document.own'] and exists(select 1 from public.controlled_documents z where z.id=new.superseded_by_document_id and z.tenant_id=old.tenant_id and z.superseded_document_id=old.id and z.document_number=old.document_number and z.status='draft' and lower(trim(z.created_by))=lower(trim(auth.jwt()->>'email'))) then return new; end if;
   select status into d_status from public.document_change_initiations where id=old.dci_id;
   if changed && array['status','effective_date','controlled_copy_file_name','controlled_copy_file_path','controlled_copy_file_url','controlled_copy_generated_at','controlled_copy_generated_by','release_approved_at','release_approved_by','superseded_by_document_id'] then raise exception 'Use the coordinated release action for DCI documents.'; end if;
   if changed && array['release_pdf_file_name','release_pdf_file_path','release_pdf_file_url'] then
    if d_status is distinct from 'release_ready' or not public.qualisphere_can_coordinate_module(old.tenant_id,'controlled_documents') or not (changed <@ array['release_pdf_file_name','release_pdf_file_path','release_pdf_file_url']) then raise exception 'Only authorized Document Control may prepare the final PDF at release readiness.'; end if;
   end if;
  end if;
 end if;
 return new;
end $$;
create or replace function public.qualisphere_guard_document_relationship()
returns trigger language plpgsql security definer set search_path='' as $$
declare c public.controlled_documents; v_id uuid; v_related uuid; actor text:=lower(trim(coalesce(auth.jwt()->>'email',''))); perms text[];
begin
 if tg_op='INSERT' then v_id:=new.parent_document_id; v_related:=new.related_document_id; else v_id:=old.parent_document_id; v_related:=old.related_document_id; end if;
 select * into c from public.controlled_documents where id=v_id;
 if auth.uid() is null or not public.qualisphere_document_enforcement_enabled(c.tenant_id) then if tg_op='DELETE' then return old; else return new; end if; end if;
 perms:=public.qualisphere_document_permissions(c.tenant_id);
 if tg_op='UPDATE' and (new.parent_document_id is distinct from old.parent_document_id or new.related_document_id is distinct from old.related_document_id) then raise exception 'Document relationship identity cannot change.'; end if;
 if not ('document.view'=any(perms)) or not exists(select 1 from public.controlled_documents z where z.id=v_related and z.tenant_id=c.tenant_id) or not ('document.coordinate'=any(perms) or ('document.own'=any(perms) and lower(trim(c.owner_email))=actor and c.status in ('draft','rejected','collaboration'))) then raise exception 'Only authorized document owner or coordinator may manage related documents.'; end if;
 if tg_op='DELETE' then return old; else return new; end if;
end $$;
create trigger trg_zz_document_relationship_permission before insert or update or delete on public.document_relationships for each row execute function public.qualisphere_guard_document_relationship();
commit;