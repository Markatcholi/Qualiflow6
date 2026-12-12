insert into public.security_roles(code,label,category,description,is_assignable,is_active)
values
  ('supply_chain_specialist','Supply Chain Specialist','Receiving Inspection','Create receiving inspection requests and attach receiving documents.',true,true),
  ('receiving_inspector','Receiving Inspector','Receiving Inspection','Perform and submit receiving inspections with QA evidence.',true,true),
  ('receiving_inspection_approver','Receiving Inspection Approver','Receiving Inspection','Review, sign and lock submitted receiving inspections.',true,true)
on conflict(code) do nothing;

insert into public.customer_roles(tenant_id,role_name,description)
select t.id,r.label,r.description
from public.tenants t cross join public.security_roles r
where not t.is_internal and r.code in ('supply_chain_specialist','receiving_inspector','receiving_inspection_approver')
and not exists (
  select 1 from public.customer_roles c where c.tenant_id=t.id and lower(trim(c.role_name))=lower(r.label)
)
on conflict do nothing;

create function public.qualisphere_receiving_inspection_permissions()
returns jsonb language sql stable security definer set search_path = ''
as $$
  with company as (
    select t.id,t.is_internal,lower(trim(u.email)) as email
    from public.tenants t
    join auth.users u on u.id=auth.uid() and lower(trim(u.email))=lower(trim(auth.jwt()->>'email'))
    join public.tenant_memberships m on m.tenant_id=t.id and lower(trim(m.user_email))=lower(trim(u.email))
      and m.membership_status='active'
    where t.id=public.qualisphere_resolve_supplier_quality_tenant()
      and t.status='active'
      and (t.is_internal or public.qualisphere_tenant_module_enabled(t.id,'suppliers'))
      and (not t.is_internal or exists (
        select 1 from public.user_roles p where lower(trim(p.user_email))=lower(trim(u.email)) and p.account_status='active'
      ))
  ), roles as (
    select r.code
    from company c join public.security_roles r on r.is_active
    where (c.is_internal and exists (
      select 1 from public.user_security_roles a where lower(trim(a.user_email))=c.email and a.role_code=r.code
    )) or (not c.is_internal and exists (
      select 1 from public.tenant_user_role_assignments a
      join public.customer_roles cr on cr.id=a.role_id and cr.tenant_id=c.id
        and cr.is_active and lower(trim(cr.role_name))=lower(trim(r.label))
      where a.tenant_id=c.id and a.is_active and lower(trim(a.user_email))=c.email
    ))
  )
  select jsonb_build_object(
    'create', exists(select 1 from roles where code in ('supply_chain_specialist','supplier_coordinator')),
    'inspect', exists(select 1 from roles where code in ('receiving_inspector','supplier_coordinator')),
    'approve', exists(select 1 from roles where code='receiving_inspection_approver')
  );
$$;
revoke all on function public.qualisphere_receiving_inspection_permissions() from public, anon;
grant execute on function public.qualisphere_receiving_inspection_permissions() to authenticated;

insert into storage.buckets(id,name,public,file_size_limit)
values ('receiving-inspection-evidence','receiving-inspection-evidence',false,26214400);

create function public.qualisphere_receiving_evidence_access(p_name text,p_upload boolean)
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.receiving_inspections i
    cross join lateral (select storage.foldername(p_name) as folders) path
    where i.tenant_id=public.qualisphere_resolve_supplier_quality_tenant()
      and path.folders[1]=i.tenant_id::text
      and path.folders[2]=i.id::text
      and cardinality(path.folders)=3
      and path.folders[3] in ('receipt','inspection')
      and auth.uid() is not null
      and (not p_upload or (
        not coalesce(i.is_locked,false) and coalesce(i.approval_status,'draft')='draft'
        and (public.qualisphere_receiving_inspection_permissions()->>
          case when path.folders[3]='receipt' then 'create' else 'inspect' end)::boolean
      ))
  );
$$;
revoke all on function public.qualisphere_receiving_evidence_access(text,boolean) from public, anon;
grant execute on function public.qualisphere_receiving_evidence_access(text,boolean) to authenticated;

create policy receiving_evidence_read on storage.objects for select to authenticated
using (bucket_id='receiving-inspection-evidence' and public.qualisphere_receiving_evidence_access(name,false));
create policy receiving_evidence_upload on storage.objects for insert to authenticated
with check (bucket_id='receiving-inspection-evidence' and public.qualisphere_receiving_evidence_access(name,true));
create policy receiving_evidence_read_boundary on storage.objects as restrictive for select to authenticated
using (bucket_id<>'receiving-inspection-evidence' or public.qualisphere_receiving_evidence_access(name,false));
create policy receiving_evidence_upload_boundary on storage.objects as restrictive for insert to authenticated
with check (bucket_id<>'receiving-inspection-evidence' or public.qualisphere_receiving_evidence_access(name,true));
create policy receiving_evidence_immutable on storage.objects as restrictive for update to authenticated
using (bucket_id<>'receiving-inspection-evidence') with check (bucket_id<>'receiving-inspection-evidence');
create policy receiving_evidence_keep on storage.objects as restrictive for delete to authenticated
using (bucket_id<>'receiving-inspection-evidence');

create function public.qualisphere_guard_receiving_inspection()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  actor text := lower(trim(auth.jwt()->>'email'));
  permissions jsonb;
  old_status text;
  approval_fields text[] := array['approval_status','approved_by','approved_at','approval_signature_meaning','approval_notes','is_locked','locked_at','locked_by'];
  intake_fields text[] := array['id','tenant_id','supplier_id','inspection_number','part_number','lot_number','work_order','receipt_date','quantity_received','created_by','created_at'];
begin
  if auth.uid() is null and coalesce(auth.jwt()->>'role','') not in ('authenticated','anon')
    and current_setting('role',true) not in ('authenticated','anon') then
    if tg_op='DELETE' then return old; end if;
    return new;
  end if;
  if tg_op='DELETE' then raise exception 'Receiving inspection records are retained.'; end if;

  permissions := public.qualisphere_receiving_inspection_permissions();
  if new.tenant_id is distinct from public.qualisphere_resolve_supplier_quality_tenant()
    or not exists(select 1 from public.suppliers s where s.id=new.supplier_id and s.tenant_id=new.tenant_id)
  then raise exception 'Receiving inspection company or supplier does not match.'; end if;

  if tg_op='INSERT' then
    if not (permissions->>'create')::boolean then raise exception 'Supply Chain Specialist or Supplier Coordinator access is required.'; end if;
    if not exists(select 1 from public.suppliers s where s.id=new.supplier_id and s.receiving_inspection_enabled) then
      raise exception 'Receiving inspection is not enabled for this supplier.';
    end if;
    if coalesce(new.inspection_result,'pending')<>'pending' or coalesce(new.approval_status,'draft')<>'draft'
      or coalesce(new.is_locked,false) or coalesce(new.coa_verified,false) or coalesce(new.documents_verified,false)
      or coalesce(new.automatic_ncmr_required,false) or coalesce(new.ncmr_created,false)
      or (jsonb_strip_nulls(to_jsonb(new)) - (intake_fields || array[
        'inspection_result','approval_status','is_locked','coa_verified','documents_verified',
        'automatic_ncmr_required','ncmr_created','part_revision','part_description',
        'receiving_inspection_procedure','receiving_inspection_procedure_revision'
      ])) <> '{}'::jsonb
    then raise exception 'New receiving inspections must be pending requests.'; end if;
    new.created_by := actor;
    return new;
  end if;

  if exists(select 1 from unnest(intake_fields) k where to_jsonb(new)->k is distinct from to_jsonb(old)->k) then
    raise exception 'Receipt and lot details cannot change after the request is created.';
  end if;
  old_status := coalesce(old.approval_status,'draft');
  if coalesce(old.is_locked,false) or old_status='approved' then raise exception 'This inspection is locked.'; end if;

  if old_status='pending_approval' and new.approval_status='approved' then
    if not (permissions->>'approve')::boolean then raise exception 'Receiving Inspection Approver access is required.'; end if;
    if (to_jsonb(new)-approval_fields) is distinct from (to_jsonb(old)-approval_fields)
      or new.is_locked is distinct from true or nullif(trim(new.approval_signature_meaning),'') is null
      or coalesce(old.inspection_result,'pending')='pending'
      or ((old.inspection_result ilike '%reject%' or coalesce(old.quantity_rejected,0)>0 or old.automatic_ncmr_required) and old.linked_ncmr_id is null)
    then raise exception 'Complete the disposition and any required NCMR before approving.'; end if;
    new.approved_by := actor;
    new.locked_by := actor;
    new.approved_at := clock_timestamp();
    new.locked_at := new.approved_at;
    return new;
  end if;

  if not (permissions->>'inspect')::boolean then raise exception 'Receiving Inspector or Supplier Coordinator access is required.'; end if;
  if old_status='pending_approval' then
    if old.linked_ncmr_id is null and new.linked_ncmr_id is not null
      and (to_jsonb(new)-array['automatic_ncmr_required','linked_ncmr_id','ncmr_created'])
        is not distinct from (to_jsonb(old)-array['automatic_ncmr_required','linked_ncmr_id','ncmr_created'])
    then return new; end if;
    raise exception 'This inspection has been submitted for approval.';
  end if;
  if exists(select 1 from unnest(approval_fields) k where k<>'approval_status' and to_jsonb(new)->k is distinct from to_jsonb(old)->k)
  then raise exception 'Approval details require the approval action.'; end if;
  if new.approval_status is distinct from old.approval_status then
    if new.approval_status is distinct from 'pending_approval' then raise exception 'Invalid inspection status transition.'; end if;
    if coalesce(new.inspection_result,'pending')='pending' or new.inspection_date is null
      or coalesce(new.quantity_inspected,0)<=0 or nullif(trim(new.inspector),'') is null
      or (new.inspection_result='rejected' and (coalesce(new.quantity_rejected,0)<=0 or nullif(trim(new.defect_category),'') is null))
    then raise exception 'Complete the inspection result, date, quantity and inspector before submission.'; end if;
    if not exists (
      select 1 from storage.objects o where o.bucket_id='receiving-inspection-evidence'
        and storage.foldername(o.name)=array[new.tenant_id::text,new.id::text,'inspection']
    ) then raise exception 'Attach the completed QA inspection record before submitting.'; end if;
  end if;
  return new;
end;
$$;
revoke all on function public.qualisphere_guard_receiving_inspection() from public, anon, authenticated;
create trigger zz_receiving_inspections_guard_roles
before insert or update or delete on public.receiving_inspections
for each row execute function public.qualisphere_guard_receiving_inspection();
