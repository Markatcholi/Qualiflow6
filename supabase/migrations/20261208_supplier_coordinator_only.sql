update public.security_roles set is_active = false, is_assignable = false
where code in ('supplier_user', 'supplier_approver');

update public.customer_roles set is_active = false
where lower(trim(role_name)) in ('supplier user', 'supplier approver');

create or replace function public.qualisphere_supplier_permissions(p_tenant_id uuid)
returns jsonb language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object('create', allowed, 'coordinate', allowed, 'approve', false)
  from (
    select coalesce(public.qualisphere_has_qms_authority(p_tenant_id, 'supplier_coordinator'), false)
      and exists (
        select 1 from public.tenants t where t.id = p_tenant_id and t.status = 'active'
          and (t.is_internal or public.qualisphere_tenant_module_enabled(t.id, 'suppliers'))
      ) as allowed
  ) permissions;
$$;

create or replace function public.qualisphere_guard_supplier_roles()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  company_id uuid;
  actor text := lower(trim(auth.jwt()->>'email'));
begin
  if auth.uid() is null and coalesce(auth.jwt()->>'role', '') not in ('authenticated', 'anon')
    and current_setting('role', true) not in ('authenticated', 'anon')
  then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;

  company_id := case when tg_op = 'DELETE' then old.tenant_id else new.tenant_id end;
  if not (public.qualisphere_supplier_permissions(company_id)->>'coordinate')::boolean then
    raise exception 'Supplier Coordinator access is required.';
  end if;

  if tg_op = 'DELETE' then
    if exists (select 1 from public.supplier_documents where supplier_id = old.id)
      or exists (select 1 from public.supplier_audits where supplier_id = old.id)
      or exists (select 1 from public.receiving_inspections where supplier_id = old.id)
      or exists (select 1 from public.ncmrs where supplier_id = old.id)
      or exists (select 1 from public.scars where supplier_id = old.id)
    then raise exception 'This supplier has linked records. Change its ASL status to retain the supplier history.'; end if;

    insert into public.audit_logs (tenant_id, entity_type, entity_id, action, details, user_email)
    values (old.tenant_id, 'supplier', old.id, 'supplier_removed', old.supplier_name, actor);
    return old;
  end if;

  if tg_op = 'UPDATE' then
    if new.tenant_id is distinct from old.tenant_id then raise exception 'Supplier company cannot change.'; end if;
    if row(new.asl_status, new.supplier_status, new.qualification_status, new.asl_approved_at)
      is distinct from row(old.asl_status, old.supplier_status, old.qualification_status, old.asl_approved_at)
    then
      new.asl_approved_by := actor;
      new.asl_approved_at := clock_timestamp();
      insert into public.audit_logs (tenant_id, entity_type, entity_id, action, details, user_email)
      values (new.tenant_id, 'supplier', new.id, 'supplier_asl_decision_recorded',
        format('ASL status: %s to %s. Qualification: %s to %s.',
          old.asl_status, new.asl_status, old.qualification_status, new.qualification_status), actor);
    end if;
  end if;
  return new;
end;
$$;

create function public.qualisphere_guard_supplier_document_changes()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  company_id uuid;
begin
  if auth.uid() is not null or coalesce(auth.jwt()->>'role', '') in ('authenticated', 'anon')
    or current_setting('role', true) in ('authenticated', 'anon')
  then
    company_id := case when tg_op = 'DELETE' then old.tenant_id else new.tenant_id end;
    if not (public.qualisphere_supplier_permissions(company_id)->>'coordinate')::boolean then
      raise exception 'Supplier Coordinator access is required.';
    end if;
    if tg_op = 'UPDATE' and (new.tenant_id, new.supplier_id) is distinct from (old.tenant_id, old.supplier_id) then
      raise exception 'The supplier document cannot be moved to another supplier.';
    end if;
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$$;
revoke all on function public.qualisphere_guard_supplier_document_changes() from public, anon, authenticated;
create trigger zz_supplier_documents_guard_coordinator
before insert or update or delete on public.supplier_documents
for each row execute function public.qualisphere_guard_supplier_document_changes();

create policy supplier_document_coordinator_upload on storage.objects
as restrictive for insert to authenticated
with check (
  bucket_id <> 'supplier-documents' or (
    (storage.foldername(name))[2] = public.qualisphere_resolve_supplier_quality_tenant()::text
    and (public.qualisphere_supplier_permissions(public.qualisphere_resolve_supplier_quality_tenant())->>'coordinate')::boolean
  )
);
