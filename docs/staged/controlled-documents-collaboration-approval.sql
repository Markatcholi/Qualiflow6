-- Stage 3: DCI collaboration and formal approval. Do not activate yet.
begin;
create or replace function public.qualisphere_document_assignment_allowed(p_tenant_id uuid,p_email text,p_permission text)
returns boolean language sql stable security definer set search_path='' as $$
 select public.qualisphere_document_can_view_tenant(p_tenant_id)
 and (not public.qualisphere_document_enforcement_enabled(p_tenant_id) or (
 public.qualisphere_document_permissions(p_tenant_id) && array['document.own','document.coordinate']
 and p_permission in ('document.collaborate','document.approve','document.task.complete')
 and public.qualisphere_document_assignee_eligible(p_tenant_id,p_email,'document.view')
 and public.qualisphere_document_assignee_eligible(p_tenant_id,p_email,p_permission)));
$$;
revoke all on function public.qualisphere_document_assignment_allowed(uuid,text,text) from public,anon;
grant execute on function public.qualisphere_document_assignment_allowed(uuid,text,text) to authenticated;

create or replace function public.qualisphere_document_eligible_directory(p_tenant_id uuid,p_permission text)
returns table(user_email text,job_title text,department text,account_status text) language sql stable security definer set search_path='' as $$
 select distinct lower(trim(m.user_email)),case when t.is_internal then r.job_title else p.job_title end,case when t.is_internal then r.department else p.department end,'active'::text
 from public.tenant_memberships m join public.tenants t on t.id=m.tenant_id
 left join public.user_roles r on t.is_internal and lower(trim(r.user_email))=lower(trim(m.user_email))
 left join public.tenant_user_profiles p on not t.is_internal and p.tenant_id=t.id and lower(trim(p.user_email))=lower(trim(m.user_email))
 where m.tenant_id=p_tenant_id and m.membership_status='active'
 and public.qualisphere_document_assignment_allowed(p_tenant_id,m.user_email,p_permission)
 order by 1;
$$;
revoke all on function public.qualisphere_document_eligible_directory(uuid,text) from public,anon;
grant execute on function public.qualisphere_document_eligible_directory(uuid,text) to authenticated;

create or replace function public.qualisphere_dci_visible(p_id uuid)
returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.document_change_initiations d where d.id=p_id and public.qualisphere_document_can_view_tenant(d.tenant_id));
$$;
create or replace function public.qualisphere_dci_thread_visible(p_id uuid)
returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.collaboration_threads t where t.id=p_id and (t.module<>'document_change_initiation' or public.qualisphere_dci_visible(t.record_id)));
$$;
revoke all on function public.qualisphere_dci_visible(uuid), public.qualisphere_dci_thread_visible(uuid) from public,anon;
grant execute on function public.qualisphere_dci_visible(uuid), public.qualisphere_dci_thread_visible(uuid) to authenticated;
create policy dci_task_company_view on public.approval_tasks as restrictive for all to authenticated
using (entity_type<>'document_change_initiation' or public.qualisphere_dci_visible(entity_id))
with check (entity_type<>'document_change_initiation' or public.qualisphere_dci_visible(entity_id));
create policy dci_thread_company_view on public.collaboration_threads as restrictive for select to authenticated
using (module<>'document_change_initiation' or public.qualisphere_dci_visible(record_id));
create policy dci_participant_company_view on public.collaboration_participants as restrictive for select to authenticated
using (public.qualisphere_dci_thread_visible(thread_id));
create policy dci_comment_company_view on public.collaboration_comments as restrictive for select to authenticated
using (public.qualisphere_dci_thread_visible(thread_id));

create or replace function public.qualisphere_guard_dci_collaboration()
returns trigger language plpgsql security definer set search_path='' as $$
declare t public.collaboration_threads; d public.document_change_initiations; actor text:=lower(trim(coalesce(auth.jwt()->>'email',''))); perms text[]; owner_ok boolean; assigned boolean; changed text[]; oldj jsonb; newj jsonb;
begin
 if auth.uid() is null then if tg_op='DELETE' then return old; else return new; end if; end if;
 if tg_op<>'INSERT' then oldj:=to_jsonb(old); end if;
 if tg_op<>'DELETE' then newj:=to_jsonb(new); end if;
 if tg_table_name='collaboration_threads' then
   if tg_op='UPDATE' and (oldj->>'module' is distinct from newj->>'module' or oldj->>'record_id' is distinct from newj->>'record_id') and ('document_change_initiation' in (oldj->>'module',newj->>'module')) then raise exception 'DCI collaboration identity cannot change.'; end if;
   if tg_op='INSERT' then t:=new; else t:=old; end if;
 else
   if tg_op='UPDATE' and oldj->>'thread_id' is distinct from newj->>'thread_id' and exists(select 1 from public.collaboration_threads x where x.id in ((oldj->>'thread_id')::uuid,(newj->>'thread_id')::uuid) and x.module='document_change_initiation') then raise exception 'DCI collaboration thread cannot change.'; end if;
   select * into t from public.collaboration_threads where id=coalesce(oldj->>'thread_id',newj->>'thread_id')::uuid;
 end if;
 if t.module is distinct from 'document_change_initiation' then if tg_op='DELETE' then return old; else return new; end if; end if;
 select * into d from public.document_change_initiations where id=t.record_id;
 if not public.qualisphere_document_can_view_tenant(d.tenant_id) then raise exception 'DCI company membership and view access required.'; end if;
 if not public.qualisphere_document_enforcement_enabled(d.tenant_id) then if tg_op='DELETE' then return old; else return new; end if; end if;
 perms:=public.qualisphere_document_permissions(d.tenant_id);
 owner_ok:='document.own'=any(perms) and actor=lower(trim(d.owner_email));
 assigned:='document.collaborate'=any(perms) and exists(select 1 from public.collaboration_participants p where p.thread_id=t.id and lower(trim(p.user_email))=actor and p.status='active');
 if d.status not in ('draft','collaboration') then raise exception 'DCI collaboration is read-only outside its collaboration stage.'; end if;
 if tg_op='UPDATE' then select coalesce(array_agg(key),array[]::text[]) into changed from jsonb_each(newj) n where n.value is distinct from oldj->n.key; end if;
 if tg_table_name='collaboration_threads' then
  if not owner_ok then raise exception 'Only the assigned DCI owner can manage collaboration.'; end if;
  if tg_op='INSERT' and new.status='open' and lower(trim(new.created_by))=actor then return new; end if;
  if tg_op='UPDATE' and old.status='open' and changed <@ array['due_date','updated_at','status','resolved_at','resolved_by','resolution_summary'] then
   if new.status='open' and changed <@ array['due_date','updated_at'] then return new; end if;
   if new.status='resolved' and lower(trim(new.resolved_by))=actor and new.resolved_at is not null and nullif(trim(new.resolution_summary),'') is not null
    and exists(select 1 from public.collaboration_participants p where p.thread_id=t.id and p.status='completed')
    and not exists(select 1 from public.collaboration_participants p where p.thread_id=t.id and p.status='active') then return new; end if;
  end if;
 elsif tg_table_name='collaboration_participants' then
  if t.status<>'open' then raise exception 'Resolved collaboration history is read-only.'; end if;
  if tg_op='INSERT' and owner_ok and new.status='active' and lower(trim(new.assigned_by))=actor
   and public.qualisphere_document_assignee_eligible(d.tenant_id,new.user_email,'document.view')
   and public.qualisphere_document_assignee_eligible(d.tenant_id,new.user_email,'document.collaborate') then return new; end if;
  if tg_op='UPDATE' and assigned and old.status='active' and lower(trim(old.user_email))=actor and new.status='completed'
   and new.completed_at is not null and changed <@ array['status','completed_at'] then return new; end if;
 elsif tg_table_name='collaboration_comments' then
  if tg_op='INSERT' and t.status='open' and (owner_ok or assigned) and lower(trim(new.created_by))=actor then return new; end if;
 end if;
 raise exception 'Only the assigned authorized DCI owner or collaborator may perform this action.';
end $$;
create trigger trg_zz_dci_functional_thread before insert or update or delete on public.collaboration_threads for each row execute function public.qualisphere_guard_dci_collaboration();
create trigger trg_zz_dci_functional_participant before insert or update or delete on public.collaboration_participants for each row execute function public.qualisphere_guard_dci_collaboration();
create trigger trg_zz_dci_functional_comment before insert or update or delete on public.collaboration_comments for each row execute function public.qualisphere_guard_dci_collaboration();

create or replace function public.qualisphere_guard_dci_review_task()
returns trigger language plpgsql security definer set search_path='' as $$
declare t public.approval_tasks; d public.document_change_initiations; actor text:=lower(trim(coalesce(auth.jwt()->>'email',''))); perms text[]; owner_ok boolean; coord boolean; assigned boolean; changed text[]; approved_actor boolean; rejected_actor boolean;
begin
 if auth.uid() is null then if tg_op='DELETE' then return old; else return new; end if; end if;
 if tg_op='UPDATE' and (old.entity_type='document_change_initiation' or new.entity_type='document_change_initiation') and (old.entity_type is distinct from new.entity_type or old.entity_id is distinct from new.entity_id or old.task_type is distinct from new.task_type) then raise exception 'DCI task identity cannot change.'; end if;
 if tg_op='INSERT' then t:=new; else t:=old; end if;
 if t.entity_type<>'document_change_initiation' then if tg_op='DELETE' then return old; else return new; end if; end if;
 select * into d from public.document_change_initiations where id=t.entity_id;
 if not public.qualisphere_document_can_view_tenant(d.tenant_id) then raise exception 'DCI company membership and view access required.'; end if;
 if not public.qualisphere_document_enforcement_enabled(d.tenant_id) or t.task_type not in ('collaboration_task','collaboration_resolution','dci_owner_finalization','dci_formal_approval') then if tg_op='DELETE' then return old; else return new; end if; end if;
 perms:=public.qualisphere_document_permissions(d.tenant_id);
 owner_ok:='document.own'=any(perms) and actor=lower(trim(d.owner_email));
 coord:='document.coordinate'=any(perms) and exists(select 1 from public.approval_tasks a where a.entity_type=t.entity_type and a.entity_id=t.entity_id and a.task_type='dci_administrative_review' and a.status in ('pending','completed','approved','rejected') and lower(trim(a.assigned_to_email))=actor);
 assigned:=lower(trim(coalesce(t.assigned_to_email,'')))=actor;
 approved_actor:='document.approve'=any(perms) and exists(select 1 from public.approval_tasks a where a.entity_type=t.entity_type and a.entity_id=t.entity_id and a.task_type='dci_formal_approval' and a.status='approved' and lower(trim(a.signed_by))=actor and lower(trim(a.assigned_to_email))=actor);
 rejected_actor:='document.approve'=any(perms) and exists(select 1 from public.approval_tasks a where a.entity_type=t.entity_type and a.entity_id=t.entity_id and a.task_type='dci_formal_approval' and a.status='rejected' and lower(trim(a.signed_by))=actor and lower(trim(a.assigned_to_email))=actor);
 if tg_op='DELETE' then raise exception 'DCI workflow tasks are retained for history.'; end if;
 if tg_op='UPDATE' then select coalesce(array_agg(key),array[]::text[]) into changed from jsonb_each(to_jsonb(new)) n where n.value is distinct from to_jsonb(old)->n.key; end if;
 if tg_op='INSERT' then
  if lower(trim(coalesce(new.assigned_by_email,'')))<>actor then raise exception 'DCI task assignment must identify the actual actor.'; end if;
  if new.signed_at is not null or new.completed_at is not null or new.signed_by is not null then raise exception 'New DCI tasks cannot be pre-completed.'; end if;
  if t.task_type='dci_formal_approval' and new.status='queued' and ((owner_ok and d.status='collaboration') or (coord and d.status='administrative_review'))
   and public.qualisphere_document_assignee_eligible(d.tenant_id,new.assigned_to_email,'document.view') and public.qualisphere_document_assignee_eligible(d.tenant_id,new.assigned_to_email,'document.approve') then return new; end if;
  if t.task_type='collaboration_task' and owner_ok and d.status in ('draft','collaboration') and new.status='pending'
   and public.qualisphere_document_assignee_eligible(d.tenant_id,new.assigned_to_email,'document.view') and public.qualisphere_document_assignee_eligible(d.tenant_id,new.assigned_to_email,'document.collaborate')
   and exists(select 1 from public.collaboration_threads x join public.collaboration_participants p on p.thread_id=x.id where x.module=t.entity_type and x.record_id=d.id and x.status='open' and p.status='active' and lower(trim(p.user_email))=lower(trim(new.assigned_to_email))) then return new; end if;
  if t.task_type in ('collaboration_resolution','dci_owner_finalization') and new.status='pending' and lower(trim(new.assigned_to_email))=lower(trim(d.owner_email))
   and public.qualisphere_document_assignee_eligible(d.tenant_id,new.assigned_to_email,'document.view') and public.qualisphere_document_assignee_eligible(d.tenant_id,new.assigned_to_email,'document.own') then
   if t.task_type='collaboration_resolution' and d.status='collaboration' and (owner_ok or 'document.collaborate'=any(perms)) and exists(select 1 from public.collaboration_threads x where x.module=t.entity_type and x.record_id=d.id and x.status='open' and exists(select 1 from public.collaboration_participants p where p.thread_id=x.id and p.status='completed' and (owner_ok or lower(trim(p.user_email))=actor)) and not exists(select 1 from public.collaboration_participants p where p.thread_id=x.id and p.status='active')) then return new; end if;
   if t.task_type='dci_owner_finalization' and d.status='collaboration' and (owner_ok or coord or rejected_actor) then return new; end if;
  end if;
 else
  if t.task_type='dci_formal_approval' then
   if old.status='pending' and d.status='formal_review' and assigned and 'document.approve'=any(perms) and new.status in ('approved','rejected') and lower(trim(new.signed_by))=actor and lower(trim(new.completed_by_email))=actor and new.signed_at is not null and new.completed_at is not null and nullif(trim(new.approver_comment),'') is not null and nullif(trim(new.signature_meaning),'') is not null and changed <@ array['status','approver_comment','signed_by','signed_at','signature_meaning','completed_at','completed_by_email'] then return new; end if;
   if old.status='queued' and coord and d.status='administrative_review' and new.status in ('queued','pending','cancelled') and changed <@ array['status','comments','due_date'] and (new.status<>'pending' or (public.qualisphere_document_assignee_eligible(d.tenant_id,new.assigned_to_email,'document.view') and public.qualisphere_document_assignee_eligible(d.tenant_id,new.assigned_to_email,'document.approve'))) then return new; end if;
   if old.status in ('queued','pending') and new.status='cancelled' and changed <@ array['status','comments'] and ((owner_ok and d.status in ('collaboration','withdrawn')) or (rejected_actor and d.status='formal_review')) then return new; end if;
  elsif old.status='pending' and new.status='completed' and assigned and new.completed_at is not null and lower(trim(new.completed_by_email))=actor and changed <@ array['status','completed_at','completed_by_email','comments'] then
   if t.task_type='collaboration_task' and 'document.collaborate'=any(perms) and d.status='collaboration' and exists(select 1 from public.collaboration_threads x join public.collaboration_participants p on p.thread_id=x.id where x.module=t.entity_type and x.record_id=d.id and x.status='open' and p.status='completed' and lower(trim(p.user_email))=actor) then return new; end if;
   if owner_ok and t.task_type in ('collaboration_resolution','dci_owner_finalization') and d.status in ('collaboration','administrative_review') then return new; end if;
  elsif owner_ok and d.status='withdrawn' and old.status='pending' and new.status='cancelled' and changed <@ array['status','comments'] then return new;
  end if;
 end if;
 raise exception 'DCI task requires the assigned authorized workflow actor and correct stage.';
end $$;
create trigger trg_zz_dci_functional_review_task before insert or update or delete on public.approval_tasks for each row execute function public.qualisphere_guard_dci_review_task();
create or replace function public.qualisphere_guard_dci_record()
returns trigger language plpgsql security definer set search_path=''
as $$
declare c public.document_change_initiations; perms text[]; actor text:=lower(trim(coalesce(auth.jwt()->>'email','')));
 owner_ok boolean; coord boolean; changed text[];
begin
 if tg_op='INSERT' then c:=new; else c:=old; end if;
 if auth.uid() is null or not public.qualisphere_document_enforcement_enabled(c.tenant_id) then
  if tg_op='DELETE' then return old; else return new; end if;
 end if;
 perms:=public.qualisphere_document_permissions(c.tenant_id);
 if not ('document.view'=any(perms)) then raise exception 'Document view permission is required.'; end if;
 if tg_op='INSERT' then
  if not (perms @> array['document.create','document.own']) then raise exception 'Document initiation and ownership permissions are required.'; end if;
  if lower(trim(coalesce(new.created_by,'')))<>actor or lower(trim(coalesce(new.owner_email,'')))<>actor
     or not public.qualisphere_document_assignee_eligible(new.tenant_id,new.owner_email,'document.own') then
   raise exception 'DCI owner must be the initiating active employee with document ownership permission.';
  end if;
  if new.status is distinct from 'draft' or new.withdrawn_at is not null or new.withdrawn_by is not null then raise exception 'New DCI must start as a draft.'; end if;
  return new;
 end if;
 if tg_op='DELETE' then raise exception 'DCI records must be withdrawn, not deleted.'; end if;
 if old.status in ('released','withdrawn') and (to_jsonb(new)-'updated_at') is distinct from (to_jsonb(old)-'updated_at') then raise exception 'Released or withdrawn DCI is read-only.'; end if;
 owner_ok:='document.own'=any(perms) and actor=lower(trim(coalesce(old.owner_email,'')));
 coord:='document.coordinate'=any(perms);
 if new.id is distinct from old.id or new.tenant_id is distinct from old.tenant_id or new.dci_number is distinct from old.dci_number
 or new.created_by is distinct from old.created_by or new.created_at is distinct from old.created_at then
   raise exception 'DCI identity cannot be modified.';
 end if;
 select coalesce(array_agg(key),array[]::text[]) into changed from jsonb_each(to_jsonb(new)-'updated_at') n
 where n.value is distinct from to_jsonb(old)->n.key;
 if cardinality(changed)=0 then return new; end if;
 if 'owner_email'=any(changed) then
  if not (owner_ok or coord) or not public.qualisphere_document_assignee_eligible(c.tenant_id,new.owner_email,'document.own')
     or not (changed <@ array['owner_email']) then raise exception 'DCI owner must be an active employee with document ownership permission; save ownership separately.'; end if;
  return new;
 end if;
 if changed && array['title','change_description','change_justification','release_strategy','originating_change_control_id'] then
  if not owner_ok or old.status<>'draft' or not (changed <@ array['title','change_description','change_justification','release_strategy','originating_change_control_id']) then
   raise exception 'Only the assigned authorized DCI owner may edit a draft package.';
  end if;
  return new;
 end if;
 -- Formal decisions must belong to the current assigned reviewer.
 if old.status='formal_review' and new.status in ('post_approval','collaboration') then
  if not ('document.approve'=any(perms)) or not exists(select 1 from public.approval_tasks a where a.entity_type='document_change_initiation' and a.entity_id=old.id and a.task_type='dci_formal_approval' and lower(trim(a.assigned_to_email))=actor and lower(trim(a.signed_by))=actor and a.signed_at is not null and a.status=case when new.status='post_approval' then 'approved' else 'rejected' end) then raise exception 'A signed assigned formal review decision is required.'; end if;
  if new.status='post_approval' and exists(select 1 from public.approval_tasks a where a.entity_type='document_change_initiation' and a.entity_id=old.id and a.task_type='dci_formal_approval' and a.status in ('pending','queued','rejected')) then raise exception 'All formal approvals must be complete.'; end if;
 end if;
 if owner_ok and old.status='collaboration' and new.status='administrative_review' and not exists(select 1 from public.collaboration_threads t where t.module='document_change_initiation' and t.record_id=old.id and t.status='resolved') then raise exception 'Resolve collaboration before formal review.'; end if;
 if owner_ok and ((old.status='draft' and new.status in ('collaboration','withdrawn'))
     or (old.status='collaboration' and new.status='administrative_review'))
 and changed <@ array['status','withdrawn_reason','withdrawn_by','withdrawn_at'] then
  if new.status='withdrawn' and (lower(trim(coalesce(new.withdrawn_by,'')))<>actor or nullif(trim(coalesce(new.withdrawn_reason,'')),'') is null) then raise exception 'Withdrawal reason and owner identity required.'; end if;
  return new;
 end if;
 if changed <@ array['status'] and
   ((coord and ((old.status='administrative_review' and new.status in ('formal_review','collaboration'))
      or (old.status in ('formal_review','post_approval') and new.status='release_ready') or (old.status='release_ready' and new.status='released')))
    or ('document.approve'=any(perms) and old.status='formal_review' and new.status in ('post_approval','collaboration'))) then return new; end if;
 raise exception 'Only the authorized assigned workflow actor may modify this DCI.';
end $$;

create or replace function public.qualisphere_guard_dci_impact()
returns trigger language plpgsql security definer set search_path='' as $$
declare c public.controlled_documents; d public.document_change_initiations; actor text:=lower(trim(coalesce(auth.jwt()->>'email',''))); perms text[]; v_doc uuid; v_tenant uuid;
begin
 if tg_op='INSERT' then v_doc:=new.document_id; v_tenant:=new.tenant_id; else v_doc:=old.document_id; v_tenant:=old.tenant_id; end if;
 select * into c from public.controlled_documents where id=v_doc;
 if auth.uid() is null then if tg_op='DELETE' then return old; else return new; end if; end if;
 if tg_op='UPDATE' and (new.document_id is distinct from old.document_id or new.tenant_id is distinct from old.tenant_id) then raise exception 'Document assessment identity cannot change.'; end if;
 if c.dci_id is null or not public.qualisphere_document_enforcement_enabled(c.tenant_id) then if tg_op='DELETE' then return old; else return new; end if; end if;
 select * into d from public.document_change_initiations where id=c.dci_id and tenant_id=c.tenant_id;
 perms:=public.qualisphere_document_permissions(c.tenant_id);
 if v_tenant is distinct from c.tenant_id or d.id is null or not ('document.view'=any(perms)) then raise exception 'Document assessment company mismatch or missing view permission.'; end if;
 if d.status in ('draft','collaboration') and (('document.own'=any(perms) and lower(trim(d.owner_email))=actor and (d.status='draft' or exists(select 1 from public.collaboration_threads t where t.module='document_change_initiation' and t.record_id=d.id and t.status='open'))) or ('document.collaborate'=any(perms) and d.status='collaboration' and exists(select 1 from public.collaboration_threads t join public.collaboration_participants p on p.thread_id=t.id where t.module='document_change_initiation' and t.record_id=d.id and t.status='open' and p.status='active' and lower(trim(p.user_email))=actor))) then
   if tg_op='DELETE' then return old; else return new; end if;
 end if;
 raise exception 'Only the authorized DCI owner or assigned active collaborator may edit impact assessments.';
end $$;
create trigger trg_zz_dci_functional_impact before insert or update or delete on public.document_impact_assessments for each row execute function public.qualisphere_guard_dci_impact();
commit;