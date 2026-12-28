-- Audit evidence access. Applies functional limits only after tenant activation.
begin;
create or replace function public.qualisphere_audit_evidence_allowed(p_name text,p_operation text)
returns boolean language plpgsql stable security definer set search_path=''
as $$
declare
 parts text[]:=string_to_array(p_name,'/');
 tenant uuid;
 audit_id uuid;
 finding_id uuid;
 a public.audits;
 f public.audit_findings;
 uuid_pattern constant text:='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
begin
 if auth.uid() is null or p_operation not in ('read','insert','update','delete') or parts[1] is distinct from 'tenant'
   or not coalesce(parts[2] ~ uuid_pattern,false) then return false; end if;
 tenant:=parts[2]::uuid;
 -- Preserve the established behavior until functional enforcement is activated.
 if not public.qualisphere_audit_enforcement_enabled(tenant) then
   return public.qualisphere_can_access_audit_evidence_object(p_name);
 end if;
 if not (public.qualisphere_audit_permissions(tenant) @> array['audit.view']::text[])
    or parts[3] is distinct from 'audits' or not coalesce(parts[4] ~ uuid_pattern,false) then return false; end if;
 audit_id:=parts[4]::uuid;
 select * into a from public.audits where id=audit_id and tenant_id=tenant;
 if not found then return false; end if;
 if parts[5]='execution' and cardinality(parts)=6 and nullif(parts[6],'') is not null then
   if p_operation='read' then return true; end if;
   return p_operation='insert' and not coalesce(a.is_locked,false) and a.status is distinct from 'closed'
      and a.closure_approval_status is distinct from 'pending' and public.qualisphere_audit_can_manage(tenant,a.id);
 end if;
 if parts[5] is distinct from 'findings' or cardinality(parts)<>8 or not coalesce(parts[6] ~ uuid_pattern,false)
    or parts[7] not in ('objective','response') or nullif(parts[8],'') is null then return false; end if;
 finding_id:=parts[6]::uuid;
 select af.* into f from public.audit_findings af where af.id=finding_id and af.audit_id=a.id and af.tenant_id=tenant;
 if not found then return false; end if;
 if p_operation='read' then return true; end if;
 if p_operation<>'insert' or coalesce(a.is_locked,false) or a.status='closed' or a.closure_approval_status='pending' then return false; end if;
 if parts[7]='objective' then
   return f.finding_status='open' and public.qualisphere_audit_can_manage(tenant,a.id);
 end if;
 return public.qualisphere_audit_can_respond(tenant,f.id);
end $$;
revoke all on function public.qualisphere_audit_evidence_allowed(text,text) from public,anon;
grant execute on function public.qualisphere_audit_evidence_allowed(text,text) to authenticated;

-- Retain only the existing Audit policy names; other buckets are unaffected.
drop policy if exists "Audit evidence tenant read" on storage.objects;
create policy "Audit evidence tenant read" on storage.objects for select to authenticated
 using (bucket_id='audit-evidence' and public.qualisphere_audit_evidence_allowed(name,'read'));
drop policy if exists "Audit evidence tenant insert" on storage.objects;
create policy "Audit evidence tenant insert" on storage.objects for insert to authenticated
 with check (bucket_id='audit-evidence' and public.qualisphere_audit_evidence_allowed(name,'insert'));
drop policy if exists "Audit evidence tenant update" on storage.objects;
create policy "Audit evidence tenant update" on storage.objects for update to authenticated
 using (bucket_id='audit-evidence' and public.qualisphere_audit_evidence_allowed(name,'update'))
 with check (bucket_id='audit-evidence' and public.qualisphere_audit_evidence_allowed(name,'update'));
drop policy if exists "Audit evidence tenant delete" on storage.objects;
create policy "Audit evidence tenant delete" on storage.objects for delete to authenticated
 using (bucket_id='audit-evidence' and public.qualisphere_audit_evidence_allowed(name,'delete'));
-- Restrictive companions prevent another permissive Storage policy from widening Audit access.
drop policy if exists audit_evidence_functional_read on storage.objects;
create policy audit_evidence_functional_read on storage.objects as restrictive for select to authenticated
 using (bucket_id<>'audit-evidence' or public.qualisphere_audit_evidence_allowed(name,'read'));
drop policy if exists audit_evidence_functional_insert on storage.objects;
create policy audit_evidence_functional_insert on storage.objects as restrictive for insert to authenticated
 with check (bucket_id<>'audit-evidence' or public.qualisphere_audit_evidence_allowed(name,'insert'));
drop policy if exists audit_evidence_functional_update on storage.objects;
create policy audit_evidence_functional_update on storage.objects as restrictive for update to authenticated
 using (bucket_id<>'audit-evidence' or public.qualisphere_audit_evidence_allowed(name,'update'))
 with check (bucket_id<>'audit-evidence' or public.qualisphere_audit_evidence_allowed(name,'update'));
drop policy if exists audit_evidence_functional_delete on storage.objects;
create policy audit_evidence_functional_delete on storage.objects as restrictive for delete to authenticated
 using (bucket_id<>'audit-evidence' or public.qualisphere_audit_evidence_allowed(name,'delete'));

-- Attachment arrays must preserve all prior evidence, and newly referenced files
-- must be real uploads by the acting user in this record's authorized folder.
create or replace function public.qualisphere_validate_audit_evidence_append(p_old jsonb,p_new jsonb,p_prefix text,p_category text)
returns void language plpgsql security definer set search_path=''
as $$
declare item jsonb; i integer; old_count integer; new_count integer; path text;
begin
 if p_new is not distinct from p_old then return; end if;
 if jsonb_typeof(p_new) is distinct from 'array' or jsonb_typeof(p_old) is distinct from 'array' then
   raise exception 'Audit evidence must be an attachment array.';
 end if;
 old_count:=jsonb_array_length(p_old); new_count:=jsonb_array_length(p_new);
 if new_count<old_count then raise exception 'Existing Audit evidence cannot be removed.' using errcode='42501'; end if;
 for i in 0..old_count-1 loop
   if p_old->i is distinct from p_new->i then raise exception 'Existing Audit evidence cannot be replaced.' using errcode='42501'; end if;
 end loop;
 for i in old_count..new_count-1 loop
   item:=p_new->i; path:=item->>'storage_path';
   if jsonb_typeof(item) is distinct from 'object' or nullif(trim(item->>'file_name'),'') is null
     or item->>'category' is distinct from p_category
     or lower(trim(item->>'uploaded_by')) is distinct from lower(trim(auth.jwt()->>'email'))
     or not coalesce(left(path,length(p_prefix))=p_prefix,false)
     or not public.qualisphere_audit_evidence_allowed(path,'insert')
     or not exists(select 1 from storage.objects o where o.bucket_id='audit-evidence' and o.name=path and (o.owner_id=auth.uid()::text or o.owner=auth.uid()))
     or exists(select 1 from jsonb_array_elements(p_new) with ordinality x(value,n) where x.n<>i+1 and x.value->>'storage_path'=path)
   then raise exception 'Select evidence uploaded to the authorized Audit record folder.' using errcode='42501'; end if;
 end loop;
end $$;
revoke all on function public.qualisphere_validate_audit_evidence_append(jsonb,jsonb,text,text) from public,anon,authenticated;

create or replace function public.qualisphere_guard_audit_evidence_metadata()
returns trigger language plpgsql security definer set search_path=''
as $$
declare prefix text;
begin
 if auth.uid() is null or not public.qualisphere_audit_enforcement_enabled(old.tenant_id) then return new; end if;
 if tg_table_name='audits' then
   prefix:='tenant/'||old.tenant_id||'/audits/'||old.id||'/execution/';
   perform public.qualisphere_validate_audit_evidence_append(old.execution_attachments,new.execution_attachments,prefix,'audit_execution');
 else
   prefix:='tenant/'||old.tenant_id||'/audits/'||old.audit_id||'/findings/'||old.id||'/';
   perform public.qualisphere_validate_audit_evidence_append(old.finding_attachments,new.finding_attachments,prefix||'objective/','finding_objective');
   perform public.qualisphere_validate_audit_evidence_append(old.response_attachments,new.response_attachments,prefix||'response/','finding_response');
 end if;
 return new;
end $$;
revoke all on function public.qualisphere_guard_audit_evidence_metadata() from public,anon,authenticated;
drop trigger if exists guard_audit_evidence_metadata on public.audits;
create trigger guard_audit_evidence_metadata before update of execution_attachments on public.audits
 for each row execute function public.qualisphere_guard_audit_evidence_metadata();
drop trigger if exists guard_audit_evidence_metadata on public.audit_findings;
create trigger guard_audit_evidence_metadata before update of finding_attachments,response_attachments on public.audit_findings
 for each row execute function public.qualisphere_guard_audit_evidence_metadata();
commit;
