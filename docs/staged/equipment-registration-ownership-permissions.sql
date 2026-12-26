-- Phase 2: Equipment registration and ownership. No activation in this migration.
begin;
create or replace function public.qualisphere_equipment_can_view(p_tenant_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$
  select not public.qualisphere_equipment_enforcement_enabled(p_tenant_id)
    or 'equipment.view' = any(public.qualisphere_equipment_permissions(p_tenant_id));
$$;
revoke all on function public.qualisphere_equipment_can_view(uuid) from public,anon;
grant execute on function public.qualisphere_equipment_can_view(uuid) to authenticated;

create or replace function public.qualisphere_equipment_owner_assignment_allowed(p_tenant_id uuid,p_email text)
returns boolean language plpgsql stable security definer set search_path=''
as $$
declare permissions text[] := public.qualisphere_equipment_permissions(p_tenant_id);
begin
  if not ('equipment.view' = any(permissions)) or not (permissions && array['equipment.create','equipment.own','equipment.coordinate']::text[]) then
    return false;
  end if;
  return public.qualisphere_equipment_assignee_eligible(p_tenant_id,p_email,'equipment.own');
end $$;
revoke all on function public.qualisphere_equipment_owner_assignment_allowed(uuid,text) from public,anon;
grant execute on function public.qualisphere_equipment_owner_assignment_allowed(uuid,text) to authenticated;

create or replace function public.qualisphere_equipment_guard_registration_ownership()
returns trigger language plpgsql security definer set search_path=''
as $$
declare
  permissions text[];
  coordinator boolean;
  own_record boolean;
  actor_email text;
begin
  -- System maintenance operates without an end-user JWT. Existing legacy
  -- companies remain unchanged until a separately reviewed activation.
  if auth.uid() is null then return new; end if;
  if tg_op = 'UPDATE' then
    if not (public.qualisphere_equipment_enforcement_enabled(old.tenant_id)
       or public.qualisphere_equipment_enforcement_enabled(new.tenant_id)) then return new; end if;
    if new.tenant_id is distinct from old.tenant_id or new.id is distinct from old.id
       or new.created_by is distinct from old.created_by or new.created_at is distinct from old.created_at then
      raise exception 'Equipment identity and registration history cannot be changed.' using errcode='42501';
    end if;
  elsif not public.qualisphere_equipment_enforcement_enabled(new.tenant_id) then
    return new;
  end if;
  permissions := public.qualisphere_equipment_permissions(new.tenant_id);
  actor_email := lower(trim(auth.jwt()->>'email'));
  if tg_op = 'INSERT' then
    if not (permissions @> array['equipment.view','equipment.create']::text[]) then
      raise exception 'Equipment registration permission is required.' using errcode='42501';
    end if;
    if lower(trim(new.created_by)) is distinct from actor_email
       or new.record_status is distinct from 'draft'
       or new.released_at is not null or new.released_by is not null
       or new.retired_at is not null or new.retired_by is not null then
      raise exception 'Equipment must be registered under the authenticated user as a draft.' using errcode='42501';
    end if;
    if not public.qualisphere_equipment_assignee_eligible(new.tenant_id,new.owner_email,'equipment.own') then
      raise exception 'Equipment owner must be an active employee with Equipment ownership permission in this company.' using errcode='42501';
    end if;
    return new;
  end if;
  -- Master data only. Status transitions, document links, service events and
  -- release requests are covered by later phases before activation.
  if row(new.owner_email,new.equipment_number,new.number_source,new.equipment_name,
    new.equipment_type,new.manufacturer,new.model_number,new.serial_number,new.asset_number,
    new.department,new.site_location,new.description,new.calibration_required,
    new.preventive_maintenance_required,new.qualification_required,new.post_unplanned_maintenance_assessment)
    is distinct from
    row(old.owner_email,old.equipment_number,old.number_source,old.equipment_name,
    old.equipment_type,old.manufacturer,old.model_number,old.serial_number,old.asset_number,
    old.department,old.site_location,old.description,old.calibration_required,
    old.preventive_maintenance_required,old.qualification_required,old.post_unplanned_maintenance_assessment) then
    coordinator := permissions @> array['equipment.view','equipment.coordinate']::text[];
    own_record := permissions @> array['equipment.view','equipment.own']::text[]
      and lower(trim(old.owner_email)) = actor_email and old.record_status = 'draft';
    if not (coordinator or coalesce(own_record,false))
       or old.record_status = 'pending_release'
       or exists(select 1 from public.equipment_release_requests r where r.equipment_id=old.id and r.status='pending') then
      raise exception 'Equipment master is read-only for this user or workflow stage.' using errcode='42501';
    end if;
    if new.owner_email is distinct from old.owner_email
       and not public.qualisphere_equipment_assignee_eligible(new.tenant_id,new.owner_email,'equipment.own') then
      raise exception 'Equipment owner must be an active employee with Equipment ownership permission in this company.' using errcode='42501';
    end if;
  end if;
  return new;
end $$;
revoke all on function public.qualisphere_equipment_guard_registration_ownership() from public,anon,authenticated;
drop trigger if exists trg_zz_equipment_registration_ownership on public.equipment;
create trigger trg_zz_equipment_registration_ownership before insert or update on public.equipment
for each row execute function public.qualisphere_equipment_guard_registration_ownership();

drop policy if exists equipment_functional_view on public.equipment;
create policy equipment_functional_view on public.equipment as restrictive for select to authenticated
using (public.qualisphere_equipment_can_view(tenant_id));
commit;
