insert into public.security_roles (code, label, category, description, is_assignable, is_active)
values
  ('supplier_user', 'Supplier User', 'Suppliers', 'Create supplier records pending qualification and view supplier monitoring.', true, true),
  ('supplier_coordinator', 'Supplier Coordinator', 'Suppliers', 'Manage qualification evidence, risk, requalification and monitoring settings.', true, true),
  ('supplier_approver', 'Supplier Approver', 'Suppliers', 'Sign qualification and Approved Supplier List decisions.', true, true)
on conflict (code) do nothing;

insert into public.customer_roles (tenant_id, role_name, description)
select t.id, r.label, r.description
from public.tenants t
cross join public.security_roles r
where not t.is_internal
  and r.code in ('supplier_user', 'supplier_coordinator', 'supplier_approver')
  and not exists (
    select 1 from public.customer_roles c
    where c.tenant_id = t.id and lower(trim(c.role_name)) = lower(r.label)
  )
on conflict do nothing;

create or replace function public.qualisphere_qms_coordinator_module(p_role_code text)
returns text language sql immutable set search_path = ''
as $$
  select roles.module_code
  from (values
      ('audit_coordinator', 'audit_management'),
      ('capa_coordinator', 'capa'),
      ('change_control_coordinator', 'change_control'),
      ('complaint_coordinator', 'complaints'),
      ('document_control_coordinator', 'controlled_documents'),
      ('equipment_coordinator', 'equipment'),
      ('ncmr_coordinator', 'ncmr'),
      ('oos_oot_coordinator', 'oos_oot'),
      ('scar_coordinator', 'scar'),
      ('supplier_coordinator', 'suppliers'),
      ('training_coordinator', 'training')
  ) as roles(role_code,module_code)
  where roles.role_code = p_role_code;
$$;

create function public.qualisphere_supplier_permissions(p_tenant_id uuid)
returns jsonb language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object(
    'create', coalesce(bool_or(c.can_coordinate or c.is_user), false),
    'coordinate', coalesce(bool_or(c.can_coordinate), false),
    'approve', coalesce(bool_or(c.is_approver), false)
  )
  from public.tenants t
  join auth.users u on u.id = auth.uid() and lower(trim(u.email)) = lower(trim(auth.jwt()->>'email'))
  join public.tenant_memberships m on m.tenant_id = t.id and lower(trim(m.user_email)) = lower(trim(u.email))
    and m.membership_status = 'active'
  cross join lateral (
    select public.qualisphere_can_coordinate_module(t.id, 'suppliers') as can_coordinate,
      coalesce(bool_or(r.code = 'supplier_user'), false) as is_user,
      coalesce(bool_or(r.code = 'supplier_approver'), false) as is_approver
    from public.security_roles r
    where r.is_active and r.code in ('supplier_user', 'supplier_approver') and (
      (t.is_internal and exists (
        select 1 from public.user_security_roles s
        join public.user_roles p on lower(trim(p.user_email)) = lower(trim(s.user_email)) and p.account_status = 'active'
        where lower(trim(s.user_email)) = lower(trim(u.email)) and s.role_code = r.code
      )) or (not t.is_internal and exists (
        select 1 from public.tenant_user_role_assignments a
        join public.customer_roles cr on cr.id = a.role_id and cr.tenant_id = a.tenant_id and cr.is_active
        where a.tenant_id = t.id and a.is_active and lower(trim(a.user_email)) = lower(trim(u.email))
          and lower(trim(cr.role_name)) = lower(trim(r.label))
      ))
    )
  ) c
  where t.id = p_tenant_id and t.status = 'active'
    and (t.is_internal or public.qualisphere_tenant_module_enabled(t.id, 'suppliers'));
$$;

revoke all on function public.qualisphere_supplier_permissions(uuid) from public, anon;
grant execute on function public.qualisphere_supplier_permissions(uuid) to authenticated;

alter table public.suppliers
  alter column supplier_status set default 'pending_qualification',
  alter column qualification_status set default 'pending',
  alter column asl_status set default 'pending_qualification';

create function public.qualisphere_guard_supplier_roles()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  permissions jsonb;
  coordinator_fields text[] := array[
    'supplier_risk_level', 'qualification_expiration_date', 'requalification_due_date',
    'qualification_rationale', 'qualification_updated_by', 'qualification_updated_at',
    'receiving_inspection_enabled', 'updated_at'
  ];
  approval_fields text[] := array[
    'supplier_status', 'qualification_status', 'asl_status', 'approved_commodities',
    'approved_services', 'qualification_date', 'critical_supplier', 'quality_agreement_approved',
    'asl_approved_by', 'asl_approved_at', 'probation_reason', 'disqualification_reason',
    'qualification_decision', 'qualification_decision_justification', 'asl_approval_scope',
    'asl_qualification_basis', 'supplier_criticality'
  ];
begin
  -- Server-side maintenance runs without an end-user JWT.
  if auth.uid() is null and coalesce(auth.jwt()->>'role', '') not in ('authenticated', 'anon') then
    if current_setting('role', true) not in ('authenticated', 'anon') then
      if tg_op = 'DELETE' then return old; end if;
      return new;
    end if;
  end if;
  if tg_op = 'DELETE' then raise exception 'Supplier records cannot be deleted through module access.'; end if;

  permissions := public.qualisphere_supplier_permissions(new.tenant_id);
  if tg_op = 'INSERT' then
    if not (permissions->>'create')::boolean then raise exception 'Supplier User or Supplier Coordinator access is required.'; end if;
    if new.supplier_status is distinct from 'pending_qualification'
      or new.qualification_status is distinct from 'pending'
      or new.asl_status is distinct from 'pending_qualification'
      or new.critical_supplier is distinct from false or new.quality_agreement_approved is distinct from false
      or new.approved_products_services is not null or new.quality_agreement_signed is distinct from false
      or (jsonb_strip_nulls(to_jsonb(new)) - array['supplier_status','qualification_status','asl_status','critical_supplier','quality_agreement_approved']) ?| approval_fields
    then raise exception 'New supplier records must start pending qualification.'; end if;
    return new;
  end if;

  if new.tenant_id is distinct from old.tenant_id then raise exception 'Supplier company cannot change.'; end if;
  if (to_jsonb(new) - coordinator_fields) is not distinct from (to_jsonb(old) - coordinator_fields) then
    if not (permissions->>'coordinate')::boolean then raise exception 'Supplier Coordinator access is required.'; end if;
    return new;
  end if;

  if not (permissions->>'approve')::boolean then raise exception 'Supplier Approver access is required.'; end if;
  if (to_jsonb(new) - (coordinator_fields || approval_fields))
    is distinct from (to_jsonb(old) - (coordinator_fields || approval_fields))
  then raise exception 'An approval can only change supplier qualification and monitoring fields.'; end if;
  if lower(trim(new.asl_approved_by)) is distinct from lower(trim(auth.jwt()->>'email'))
    or new.asl_approved_at is null or new.asl_approved_at is not distinct from old.asl_approved_at
  then raise exception 'A new electronic signature from the Supplier Approver is required.'; end if;
  new.asl_approved_by := lower(trim(auth.jwt()->>'email'));
  new.asl_approved_at := clock_timestamp();
  insert into public.audit_logs (tenant_id, entity_type, entity_id, action, details, user_email)
  values (new.tenant_id, 'supplier', new.id, 'asl_governance_approved',
    format('Supplier status: %s to %s. ASL: %s to %s. Qualification: %s to %s.',
      old.supplier_status, new.supplier_status, old.asl_status, new.asl_status,
      old.qualification_status, new.qualification_status), new.asl_approved_by);
  return new;
end;
$$;

revoke all on function public.qualisphere_guard_supplier_roles() from public, anon, authenticated;
create trigger zz_suppliers_guard_module_roles
before insert or update or delete on public.suppliers
for each row execute function public.qualisphere_guard_supplier_roles();
