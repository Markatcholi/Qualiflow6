begin;
alter table public.receiving_inspections add column inspection_recorded_by text, add column inspection_recorded_at timestamptz;
create function public.qualisphere_capture_receiving_personnel() returns trigger
language plpgsql set search_path to '' as $$
begin
  if auth.uid() is null then return new; end if;
  if tg_op = 'INSERT' then
    new.created_at := clock_timestamp();
    new.inspection_recorded_by := null;
    new.inspection_recorded_at := null;
    return new;
  end if;
  if new.inspection_recorded_by is distinct from old.inspection_recorded_by
    or new.inspection_recorded_at is distinct from old.inspection_recorded_at then
    raise exception 'Inspection recording identity is system controlled.';
  end if;
  if (to_jsonb(new) - array['approval_status','approved_by','approved_at','approval_signature_meaning','approval_notes','is_locked','locked_at','locked_by','automatic_ncmr_required','linked_ncmr_id','ncmr_created','inspection_recorded_by','inspection_recorded_at'])
    is distinct from
    (to_jsonb(old) - array['approval_status','approved_by','approved_at','approval_signature_meaning','approval_notes','is_locked','locked_at','locked_by','automatic_ncmr_required','linked_ncmr_id','ncmr_created','inspection_recorded_by','inspection_recorded_at'])
    or (new.automatic_ncmr_required is distinct from old.automatic_ncmr_required and new.linked_ncmr_id is not distinct from old.linked_ncmr_id)
  then
    new.inspection_recorded_by := lower(trim(auth.jwt()->>'email'));
    new.inspection_recorded_at := clock_timestamp();
  end if;
  return new;
end;
$$;
revoke execute on function public.qualisphere_capture_receiving_personnel() from public, anon, authenticated;
create trigger zzz_receiving_personnel before insert or update on public.receiving_inspections for each row execute function public.qualisphere_capture_receiving_personnel();
commit;