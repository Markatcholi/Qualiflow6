-- Staged closure audit tenant fix. Existing closure, signature and freeze logic unchanged.
begin;
CREATE OR REPLACE FUNCTION public.close_ncmr_with_snapshot(p_ncmr_id uuid, p_signature_meaning text, p_signature_email text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_record public.ncmrs%rowtype;
  v_user_email text;
  v_now timestamptz := now();
  v_snapshot_id uuid;
  v_affected_items jsonb := '[]'::jsonb;
  v_approval_tasks jsonb := '[]'::jsonb;
  v_audit_trail jsonb := '[]'::jsonb;
  v_payload jsonb;
begin
  v_user_email := lower(coalesce(auth.jwt() ->> 'email', ''));

  if v_user_email = '' then
    raise exception 'An authenticated user is required to close an NCMR.';
  end if;

  select *
    into v_record
  from public.ncmrs
  where id = p_ncmr_id
  for update;

  if not found then
    raise exception 'NCMR record not found.';
  end if;

  if lower(coalesce(v_record.status, '')) = 'closed' then
    raise exception 'This NCMR is already closed.';
  end if;

  if lower(coalesce(v_record.owner, '')) <> v_user_email then
    raise exception 'Only the current NCMR owner can close this NCMR.';
  end if;

  if lower(trim(coalesce(p_signature_email, ''))) <> v_user_email then
    raise exception 'Closure electronic signature email does not match the authenticated user.';
  end if;

  update public.ncmrs
  set
    status = 'closed',
    review_status = 'completed',
    closed_at = v_now,
    ncmr_closed_by = v_user_email,
    ncmr_signature_meaning = p_signature_meaning,
    ncmr_signature_email_entered = p_signature_email,
    investigation_completed_at = v_now,
    is_locked = true,
    locked_at = v_now,
    locked_by = v_user_email
  where id = p_ncmr_id
  returning * into v_record;

  -- Use the governed audit writer to resolve the record's company and actor.
  perform public.qualisphere_add_audit_log(
    'ncmr',
    p_ncmr_id,
    'ncmr_closed_signature',
    'NCMR closed with e-signature. Meaning: ' || coalesce(p_signature_meaning, '')
  );

  select coalesce(jsonb_agg(to_jsonb(ai) order by ai.created_at), '[]'::jsonb)
    into v_affected_items
  from public.ncmr_affected_items ai
  where ai.ncmr_id = p_ncmr_id;

  select coalesce(jsonb_agg(to_jsonb(t) order by t.created_at), '[]'::jsonb)
    into v_approval_tasks
  from public.approval_tasks t
  where lower(coalesce(t.entity_type, '')) = 'ncmr'
    and t.entity_id = p_ncmr_id;

  select coalesce(jsonb_agg(to_jsonb(a) order by a.created_at), '[]'::jsonb)
    into v_audit_trail
  from public.audit_logs a
  where lower(coalesce(a.entity_type, '')) = 'ncmr'
    and a.entity_id = p_ncmr_id;

  v_payload := jsonb_build_object(
    'record',
      to_jsonb(v_record)
        - 'workflow_version_id'
        - 'workflow_version_code',
    'affected_items', v_affected_items,
    'approval_tasks', v_approval_tasks,
    'audit_trail', v_audit_trail,
    'snapshot_created_at', v_now
  );

  insert into public.qms_record_snapshots (
    module_code,
    record_id,
    record_number,
    snapshot_type,
    record_status,
    snapshot_payload,
    snapshot_origin,
    created_by,
    created_at
  )
  values (
    'NCMR',
    p_ncmr_id,
    v_record.ncmr_number,
    'closure',
    'closed',
    v_payload,
    'system_closure',
    v_user_email,
    v_now
  )
  returning id into v_snapshot_id;

  return v_snapshot_id;
end;
$function$
;
commit;
