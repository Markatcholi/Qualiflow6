-- Final Equipment activation controls. Match existing module provisioning:
-- new company accounts inherit starter functional permissions and enforcement.
-- Existing companies remain inactive until a readiness-checked explicit activation.
begin;
create or replace function public.qualisphere_equipment_activation_readiness(p_tenant_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare
  company_active boolean;
  module_enabled boolean;
  owner_gaps integer;
  pending_gaps integer;
  coordinator_count integer;
  approver_count integer;
  independent_submission_pair boolean;
begin
  select t.status='active' into company_active from public.tenants t where t.id=p_tenant_id;
  if not found then raise exception 'Company Account not found'; end if;
  select exists(select 1 from public.tenant_module_access ma where ma.tenant_id=p_tenant_id and ma.module_code='equipment' and ma.is_enabled)
    into module_enabled;
  select count(*) into owner_gaps from public.equipment e where e.tenant_id=p_tenant_id
    and not public.qualisphere_equipment_assignee_eligible(p_tenant_id,e.owner_email,'equipment.own');
  select count(*) into pending_gaps from public.equipment_release_requests r
    left join public.equipment e on e.id=r.equipment_id and e.tenant_id=r.tenant_id
    where r.tenant_id=p_tenant_id and r.status='pending'
      and (e.id is null or not public.qualisphere_equipment_assignee_eligible(p_tenant_id,r.approver_email,'equipment.approve')
        or lower(trim(r.approver_email))=lower(trim(r.submitted_by))
        or lower(trim(r.approver_email))=lower(trim(e.owner_email)));
  select count(distinct lower(trim(m.user_email))) filter(where public.qualisphere_equipment_assignee_eligible(p_tenant_id,m.user_email,'equipment.coordinate')),
    count(distinct lower(trim(m.user_email))) filter(where public.qualisphere_equipment_assignee_eligible(p_tenant_id,m.user_email,'equipment.approve'))
    into coordinator_count,approver_count from public.tenant_memberships m where m.tenant_id=p_tenant_id and m.membership_status='active';
  select exists(
    select 1 from public.tenant_memberships s join public.tenant_memberships a on a.tenant_id=s.tenant_id
      and lower(trim(a.user_email))<>lower(trim(s.user_email))
    where s.tenant_id=p_tenant_id and s.membership_status='active' and a.membership_status='active'
      and public.qualisphere_equipment_assignee_eligible(p_tenant_id,s.user_email,'equipment.submit')
      and (public.qualisphere_equipment_assignee_eligible(p_tenant_id,s.user_email,'equipment.own')
        or public.qualisphere_equipment_assignee_eligible(p_tenant_id,s.user_email,'equipment.coordinate'))
      and public.qualisphere_equipment_assignee_eligible(p_tenant_id,a.user_email,'equipment.approve')
  ) into independent_submission_pair;
  return jsonb_build_object(
    'company_active',company_active,'module_enabled',module_enabled,
    'activated',public.qualisphere_equipment_enforcement_enabled(p_tenant_id),
    'owner_gaps',owner_gaps,'pending_approval_gaps',pending_gaps,
    'coordinators',coordinator_count,'approvers',approver_count,
    'independent_submission_pair',independent_submission_pair,
    'ready',company_active and module_enabled and owner_gaps=0 and pending_gaps=0
      and coordinator_count>0 and approver_count>0 and independent_submission_pair);
end $$;
revoke all on function public.qualisphere_equipment_activation_readiness(uuid) from public,anon,authenticated;
grant execute on function public.qualisphere_equipment_activation_readiness(uuid) to service_role;

create or replace function public.qualisphere_activate_existing_equipment_permissions(p_tenant_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare readiness jsonb;
begin
  -- The platform database operator activates each existing company explicitly.
  -- Lock the company and its existing equipment/requests during the preflight.
  perform 1 from public.tenants where id=p_tenant_id for update;
  if not found then raise exception 'Company Account not found'; end if;
  perform 1 from public.equipment where tenant_id=p_tenant_id for update;
  perform 1 from public.equipment_release_requests where tenant_id=p_tenant_id and status='pending' for update;
  readiness:=public.qualisphere_equipment_activation_readiness(p_tenant_id);
  if coalesce((readiness->>'activated')::boolean,false) then return readiness; end if;
  if not coalesce((readiness->>'ready')::boolean,false) then
    raise exception 'Equipment activation blocked: %',readiness;
  end if;
  insert into public.equipment_permission_activation(tenant_id) values(p_tenant_id) on conflict(tenant_id) do nothing;
  return public.qualisphere_equipment_activation_readiness(p_tenant_id);
end $$;
revoke all on function public.qualisphere_activate_existing_equipment_permissions(uuid) from public,anon,authenticated;
grant execute on function public.qualisphere_activate_existing_equipment_permissions(uuid) to service_role;

create or replace function public.qualisphere_activate_equipment_permissions_on_tenant_create()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
  insert into public.equipment_permission_activation(tenant_id) values(new.id) on conflict(tenant_id) do nothing;
  return new;
end $$;
revoke all on function public.qualisphere_activate_equipment_permissions_on_tenant_create() from public,anon,authenticated;
drop trigger if exists trg_activate_equipment_permissions_on_tenant_create on public.tenants;
create trigger trg_activate_equipment_permissions_on_tenant_create after insert on public.tenants
for each row execute function public.qualisphere_activate_equipment_permissions_on_tenant_create();
-- Existing companies deliberately not activated by this migration.
commit;
