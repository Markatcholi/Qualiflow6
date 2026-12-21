-- Controlled Documents implementation stage 2: initiation and ownership.
-- Keep activation empty until collaboration, approval, coordination and release
-- enforcement is complete. Do not enable this partial implementation.
begin;
create table if not exists public.document_permission_activation (
 tenant_id uuid primary key references public.tenants(id) on delete cascade
);
alter table public.document_permission_activation enable row level security;
revoke all on public.document_permission_activation from public,anon,authenticated;

create or replace function public.qualisphere_document_enforcement_enabled(p_tenant_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$ select exists(select 1 from public.document_permission_activation where tenant_id=p_tenant_id) $$;
revoke all on function public.qualisphere_document_enforcement_enabled(uuid) from public,anon;
grant execute on function public.qualisphere_document_enforcement_enabled(uuid) to authenticated;

create or replace function public.qualisphere_document_access(p_tenant_id uuid default null)
returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare v_tenant uuid:=coalesce(p_tenant_id,public.qualisphere_current_controlled_documents_tenant());
begin
 if auth.uid() is null or v_tenant is null or not public.qualisphere_is_active_tenant_member(v_tenant)
 or not public.qualisphere_tenant_module_enabled(v_tenant,'controlled_documents') then
  return jsonb_build_object('enforced',true,'permissions',array[]::text[]);
 end if;
 return jsonb_build_object('enforced',public.qualisphere_document_enforcement_enabled(v_tenant),
 'permissions',public.qualisphere_document_permissions(v_tenant));
end $$;
revoke all on function public.qualisphere_document_access(uuid) from public,anon;
grant execute on function public.qualisphere_document_access(uuid) to authenticated;

create or replace function public.qualisphere_document_can_view_tenant(p_tenant_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$
 select public.qualisphere_is_active_tenant_member(p_tenant_id)
 and public.qualisphere_tenant_module_enabled(p_tenant_id,'controlled_documents')
 and (not public.qualisphere_document_enforcement_enabled(p_tenant_id)
  or 'document.view'=any(public.qualisphere_document_permissions(p_tenant_id)));
$$;
revoke all on function public.qualisphere_document_can_view_tenant(uuid) from public,anon;
grant execute on function public.qualisphere_document_can_view_tenant(uuid) to authenticated;

-- Scope workflow records to view permission. Released documents remain available
-- through existing tenant-scoped read paths (e.g. training and manufacturing).
create policy dci_functional_view on public.document_change_initiations as restrictive for select to authenticated
using (public.qualisphere_document_can_view_tenant(tenant_id));
create policy dci_links_functional_view on public.document_change_initiation_documents as restrictive for select to authenticated
using (public.qualisphere_document_can_view_tenant(tenant_id));
create policy dci_files_functional_view on public.document_change_document_files as restrictive for select to authenticated
using (public.qualisphere_document_can_view_tenant(tenant_id));
create policy controlled_document_functional_view on public.controlled_documents as restrictive for select to authenticated
using (status in ('release','effective','superseded','obsolete') or public.qualisphere_document_can_view_tenant(tenant_id));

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
 -- The next enforcement migration will require the corresponding signed and
 -- assigned workflow task for each coordinator/approver transition.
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
create trigger trg_zz_dci_functional_record before insert or update or delete on public.document_change_initiations
for each row execute function public.qualisphere_guard_dci_record();

create or replace function public.qualisphere_guard_document_record()
returns trigger language plpgsql security definer set search_path=''
as $$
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
 if changed && array['document_number','title','document_type','revision','department','process_area','file_name','file_path','file_url','change_summary','change_rationale','owner_email','revision_change_description','revision_change_justification','is_initial_release'] then
  if not owner_ok or (d.id is not null and d.status<>'draft') or old.status not in ('draft','rejected','collaboration') or coalesce(old.collaboration_completed,false) then raise exception 'Only the assigned authorized owner may edit document initiation details.'; end if;
  if not (changed <@ array['document_number','title','document_type','revision','department','process_area','file_name','file_path','file_url','change_summary','change_rationale','owner_email','revision_change_description','revision_change_justification','is_initial_release']) then raise exception 'Save document initiation details separately from workflow decisions.'; end if;
  return new;
 end if;
 -- Workflow-only writes are tightened in the final task/coordination migration.
 if not (owner_ok or coord or 'document.approve'=any(perms)) then raise exception 'Document workflow permission is required.'; end if;
 return new;
end $$;
create trigger trg_zz_document_functional_record before insert or update or delete on public.controlled_documents
for each row execute function public.qualisphere_guard_document_record();

create or replace function public.qualisphere_guard_dci_draft_child()
returns trigger language plpgsql security definer set search_path=''
as $$
declare d public.document_change_initiations; c public.controlled_documents; v_id uuid; v_document uuid; v_tenant uuid;
 actor text:=lower(trim(coalesce(auth.jwt()->>'email','')));
begin
 if tg_op='INSERT' then v_id:=new.dci_id; v_document:=new.document_id; v_tenant:=new.tenant_id;
 else v_id:=old.dci_id; v_document:=old.document_id; v_tenant:=old.tenant_id; end if;
 select * into d from public.document_change_initiations where id=v_id;
 if auth.uid() is null or not public.qualisphere_document_enforcement_enabled(d.tenant_id) then
  if tg_op='DELETE' then return old; else return new; end if;
 end if;
 select * into c from public.controlled_documents where id=v_document and tenant_id=d.tenant_id and dci_id=d.id;
 if (c.id is null and tg_op<>'DELETE') or v_tenant is distinct from d.tenant_id then raise exception 'DCI document link company mismatch.'; end if;
 if tg_op<>'DELETE' and nullif(to_jsonb(new)->>'source_document_id','') is not null and not exists(select 1 from public.controlled_documents src where src.id=(to_jsonb(new)->>'source_document_id')::uuid and src.tenant_id=d.tenant_id) then raise exception 'Source document must belong to the same company.'; end if;
 if d.status<>'draft' or actor<>lower(trim(coalesce(d.owner_email,''))) or not (public.qualisphere_document_permissions(d.tenant_id) @> array['document.view','document.own']) then raise exception 'Only the assigned authorized DCI owner may manage affected documents or attachments in draft.'; end if;
 if tg_op='UPDATE' and (new.dci_id is distinct from old.dci_id or new.document_id is distinct from old.document_id or new.tenant_id is distinct from old.tenant_id or new.id is distinct from old.id) then raise exception 'DCI child identity cannot be changed.'; end if;
 if tg_op='DELETE' then return old; else return new; end if;
end $$;
create trigger trg_zz_dci_functional_link before insert or update or delete on public.document_change_initiation_documents
for each row execute function public.qualisphere_guard_dci_draft_child();
create trigger trg_zz_dci_functional_file before insert or update or delete on public.document_change_document_files
for each row execute function public.qualisphere_guard_dci_draft_child();
commit;