-- Stage Training record and evidence permissions; tenant activation is a separate migration.
alter policy training_assignments_coordinator_insert on public.training_assignments
with check (tenant_id=public.qualisphere_resolve_training_tenant() and public.qualisphere_training_can(tenant_id,
  case when training_category='certification' and assignment_source='certification_register' then 'training.record' else 'training.assign' end));
alter policy training_assignments_coordinator_or_assignee_update on public.training_assignments
using (tenant_id=public.qualisphere_resolve_training_tenant() and (public.qualisphere_training_can(tenant_id,'training.record') or public.qualisphere_training_is_assignee(assigned_to_email)))
with check (tenant_id=public.qualisphere_resolve_training_tenant() and (public.qualisphere_training_can(tenant_id,'training.record') or public.qualisphere_training_is_assignee(assigned_to_email)));

create or replace function public.qualisphere_guard_training_assignment_insert()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null or not public.qualisphere_training_enforcement_enabled(public.qualisphere_resolve_training_tenant()) then return new; end if;
  if new.tenant_id is distinct from public.qualisphere_resolve_training_tenant()
    or not public.qualisphere_training_can(new.tenant_id,case when new.training_category='certification' and new.assignment_source='certification_register' then 'training.record' else 'training.assign' end) then
    raise exception 'Training assignment or certification recording permission required in this company';
  end if;
  if (new.training_category='certification') is distinct from (new.assignment_source='certification_register') then
    raise exception 'Register certifications only through the certification register';
  end if;
  if new.training_category='certification' and (new.document_id is null or new.acknowledgement_required is distinct from false or new.supervisor_verification_required is distinct from false) then
    raise exception 'Externally approved certification requires a released document and no employee acknowledgement';
  end if;
  if lower(trim(coalesce(new.assigned_by_email,''))) <> lower(trim(coalesce(auth.jwt()->>'email','')))
    or new.status is distinct from 'assigned'
    or new.completed_at is not null or new.completed_by is not null
    or new.acknowledged_at is not null or new.acknowledged_by is not null or new.signature_id is not null
    or new.supervisor_verified_at is not null or new.supervisor_verified_by is not null
    or new.training_completed_on is not null or new.training_evidence_file_name is not null or new.training_evidence_storage_path is not null then
    raise exception 'New assignments must be assigned by the signed-in user without completion evidence';
  end if;
  if new.assignment_source is distinct from 'recurring' and not exists (
    select 1 from public.employee_profiles p where p.tenant_id=new.tenant_id and p.active
      and lower(trim(p.user_email))=lower(trim(new.assigned_to_email))
  ) and not exists (
    select 1 from public.tenant_memberships m where m.tenant_id=new.tenant_id and m.membership_status='active'
      and lower(trim(m.user_email))=lower(trim(new.assigned_to_email))
  ) then raise exception 'Select an active employee in this company'; end if;
  if new.document_id is not null and not exists(select 1 from public.controlled_documents d where d.id=new.document_id and d.tenant_id=new.tenant_id
    and (new.assignment_source not in ('manual','certification_register') or lower(d.status) in ('release','effective'))) then
    raise exception 'Select an eligible document in this company';
  end if;
  if new.training_method_id is not null and not exists(select 1 from public.training_methods m where m.id=new.training_method_id and m.tenant_id=new.tenant_id) then
    raise exception 'Training method is not in this company';
  end if;
  if new.training_group_id is not null and not exists(select 1 from public.training_groups g where g.id=new.training_group_id and g.tenant_id=new.tenant_id) then
    raise exception 'Training group is not in this company';
  end if;
  if new.training_requirement_id is not null and not exists(select 1 from public.document_training_requirements r where r.id=new.training_requirement_id and r.tenant_id=new.tenant_id and r.document_id=new.document_id) then
    raise exception 'Training requirement is not for this document and company';
  end if;
  return new;
end $$;

CREATE OR REPLACE FUNCTION public.qualisphere_guard_training_assignment_update()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
DECLARE
  v_is_assignee boolean;
  v_is_coordinator boolean;
  v_actor text := lower(coalesce(auth.jwt()->>'email',''));
BEGIN
  IF auth.uid() IS NULL THEN
    RETURN NEW;
  END IF;

  v_is_assignee := public.qualisphere_training_is_assignee(OLD.assigned_to_email);
  v_is_coordinator := public.qualisphere_training_is_coordinator(OLD.tenant_id);


  -- Externally signed certification is a recorded result, not employee acknowledgement.
  IF OLD.training_category='certification' AND OLD.assignment_source='certification_register'
     AND public.qualisphere_training_can(OLD.tenant_id,'training.record')
     AND lower(coalesce(OLD.assigned_by_email,''))=v_actor
     AND OLD.status='assigned' AND NEW.status='completed' THEN
    IF (to_jsonb(NEW)-ARRAY['status','training_completed_on','training_evidence_storage_path','training_evidence_file_name','completed_at','completed_by'])
       IS DISTINCT FROM (to_jsonb(OLD)-ARRAY['status','training_completed_on','training_evidence_storage_path','training_evidence_file_name','completed_at','completed_by'])
       OR lower(coalesce(NEW.completed_by,''))<>v_actor OR NEW.completed_at IS NULL
       OR NEW.training_completed_on IS NULL OR NEW.training_completed_on>current_date
       OR (NEW.training_valid_until IS NOT NULL AND NEW.training_valid_until<NEW.training_completed_on)
       OR NEW.acknowledgement_required IS DISTINCT FROM false OR NEW.signature_id IS NOT NULL
       OR NEW.acknowledged_by IS NOT NULL OR NEW.acknowledged_at IS NOT NULL THEN
      RAISE EXCEPTION 'Certification must preserve assignment details and identify the recorder without an employee signature';
    END IF;
    RETURN NEW;
  END IF;

  IF public.qualisphere_training_enforcement_enabled(OLD.tenant_id) THEN
    IF NEW.tenant_id IS DISTINCT FROM OLD.tenant_id OR OLD.tenant_id IS DISTINCT FROM public.qualisphere_resolve_training_tenant() THEN
      RAISE EXCEPTION 'Training company cannot be changed';
    END IF;
    IF NEW IS NOT DISTINCT FROM OLD THEN RETURN NEW; END IF;
    IF OLD.status IN ('completed','waived','cancelled','withdrawn','effectiveness_complete') THEN
      RAISE EXCEPTION 'Closed training records are read-only';
    END IF;

    IF public.qualisphere_training_can(OLD.tenant_id,'training.record') AND NEW.status IN ('waived','cancelled','withdrawn') THEN
      IF (to_jsonb(NEW)-ARRAY['status','training_comments']) IS DISTINCT FROM (to_jsonb(OLD)-ARRAY['status','training_comments'])
        OR nullif(trim(NEW.training_comments),'') IS NULL OR NEW.training_comments IS NOT DISTINCT FROM OLD.training_comments THEN
        RAISE EXCEPTION 'Administrative disposition requires a reason and cannot alter completion history';
      END IF;
      RETURN NEW;
    END IF;

    IF public.qualisphere_training_can(OLD.tenant_id,'training.record') AND OLD.supervisor_verification_required
      AND OLD.supervisor_verified_at IS NULL AND NEW.supervisor_verified_at IS NOT NULL THEN
      IF (to_jsonb(NEW)-ARRAY['supervisor_verified_at','supervisor_verified_by']) IS DISTINCT FROM (to_jsonb(OLD)-ARRAY['supervisor_verified_at','supervisor_verified_by'])
        OR lower(coalesce(NEW.supervisor_verified_by,''))<>v_actor THEN
          RAISE EXCEPTION 'Supervisor verification must identify the authorized verifier';
      END IF;
      RETURN NEW;
    END IF;

    IF NOT v_is_assignee OR OLD.training_category='certification' AND OLD.assignment_source='certification_register' THEN
      RAISE EXCEPTION 'Only the assigned employee may complete or acknowledge training';
    END IF;
    IF (to_jsonb(NEW)-ARRAY['status','completed_at','completed_by','acknowledged_at','acknowledged_by','signature_id','training_comments','training_evidence_storage_path','training_evidence_file_name','training_valid_until','retraining_due_date','training_completed_on'])
      IS DISTINCT FROM (to_jsonb(OLD)-ARRAY['status','completed_at','completed_by','acknowledged_at','acknowledged_by','signature_id','training_comments','training_evidence_storage_path','training_evidence_file_name','training_valid_until','retraining_due_date','training_completed_on']) THEN
      RAISE EXCEPTION 'Training assignment requirements and ownership cannot be changed by the trainee';
    END IF;
    IF NEW.status IS DISTINCT FROM OLD.status AND NEW.status NOT IN ('in_progress','completed') THEN
      RAISE EXCEPTION 'Employee may only start or complete assigned training';
    END IF;
    IF NEW.status='completed' THEN
      IF lower(coalesce(NEW.completed_by,''))<>v_actor OR NEW.completed_at IS NULL OR NEW.training_completed_on IS NULL THEN
        RAISE EXCEPTION 'Training completion must identify the assigned employee';
      END IF;
      IF coalesce(NEW.recurring_evidence_mode,CASE WHEN NEW.training_category='recurring' THEN 'attachment' ELSE 'signature' END) IN ('signature','both') THEN
        IF lower(coalesce(NEW.acknowledged_by,''))<>v_actor OR NEW.acknowledged_at IS NULL OR NOT EXISTS(
          SELECT 1 FROM public.electronic_signatures s WHERE s.id=NEW.signature_id AND s.record_id=OLD.id
           AND lower(s.module_name)='training' AND s.action_type='training_acknowledgement' AND lower(s.signed_by)=v_actor
        ) THEN RAISE EXCEPTION 'Assigned employee electronic acknowledgement is required'; END IF;
      END IF;
    ELSIF NEW.completed_at IS DISTINCT FROM OLD.completed_at OR NEW.completed_by IS DISTINCT FROM OLD.completed_by
      OR NEW.acknowledged_at IS DISTINCT FROM OLD.acknowledged_at OR NEW.acknowledged_by IS DISTINCT FROM OLD.acknowledged_by
      OR NEW.signature_id IS DISTINCT FROM OLD.signature_id THEN
      RAISE EXCEPTION 'Completion signature can only be recorded on completion';
    END IF;
    RETURN NEW;
  END IF;

  -- Completion and acknowledgment are personal acts, even when the actor
  -- also holds a coordinator or manager role.
  IF NOT v_is_assignee AND (
       (NEW.status IS DISTINCT FROM OLD.status AND NEW.status = 'completed')
       OR NEW.completed_at IS DISTINCT FROM OLD.completed_at
       OR NEW.completed_by IS DISTINCT FROM OLD.completed_by
       OR NEW.acknowledged_at IS DISTINCT FROM OLD.acknowledged_at
       OR NEW.acknowledged_by IS DISTINCT FROM OLD.acknowledged_by
       OR NEW.signature_id IS DISTINCT FROM OLD.signature_id
  ) THEN
    RAISE EXCEPTION 'Only the assigned employee may complete or acknowledge training';
  END IF;

  IF v_is_coordinator THEN
    RETURN NEW;
  END IF;

  IF NOT v_is_assignee THEN
    RAISE EXCEPTION 'Only the assigned employee or an authorized training coordinator may update training';
  END IF;

  IF (to_jsonb(NEW) - ARRAY[
    'status','completed_at','completed_by','acknowledged_at','acknowledged_by',
    'signature_id','training_comments','training_evidence_storage_path',
    'training_evidence_file_name','training_valid_until','retraining_due_date',
    'training_completed_on'
  ]::text[]) IS DISTINCT FROM (to_jsonb(OLD) - ARRAY[
    'status','completed_at','completed_by','acknowledged_at','acknowledged_by',
    'signature_id','training_comments','training_evidence_storage_path',
    'training_evidence_file_name','training_valid_until','retraining_due_date',
    'training_completed_on'
  ]::text[]) THEN
    RAISE EXCEPTION 'Training assignment requirements and ownership are coordinator-controlled';
  END IF;

  IF NEW.status IS DISTINCT FROM OLD.status
     AND NEW.status NOT IN ('completed','in_progress') THEN
    RAISE EXCEPTION 'Employee may only start or complete assigned training';
  END IF;

  IF NEW.completed_by IS DISTINCT FROM OLD.completed_by
     AND lower(coalesce(NEW.completed_by,'')) <> lower(coalesce(auth.jwt()->>'email','')) THEN
    RAISE EXCEPTION 'Training completion must identify the assigned employee';
  END IF;

  IF NEW.acknowledged_by IS DISTINCT FROM OLD.acknowledged_by
     AND lower(coalesce(NEW.acknowledged_by,'')) <> lower(coalesce(auth.jwt()->>'email','')) THEN
    RAISE EXCEPTION 'Training acknowledgement must identify the assigned employee';
  END IF;

  RETURN NEW;
END;
$function$;

-- Company-wide viewers may read evidence; only the trainee or the authorized certification recorder may upload.
create or replace function public.qualisphere_can_access_training_evidence(p_path text,p_write boolean default false)
returns boolean language sql stable security definer set search_path='' as $$
select auth.uid() is not null and split_part(p_path,'/',1)=public.qualisphere_resolve_training_tenant()::text
 and exists (select 1 from public.training_assignments a
 where a.tenant_id=public.qualisphere_resolve_training_tenant() and a.id::text=split_part(p_path,'/',2)
 and case when not public.qualisphere_training_enforcement_enabled(a.tenant_id)
 then public.qualisphere_training_is_coordinator(a.tenant_id) or public.qualisphere_training_is_assignee(a.assigned_to_email)
 when not p_write then public.qualisphere_training_can(a.tenant_id,'training.view') or public.qualisphere_training_is_assignee(a.assigned_to_email)
 else a.status not in ('completed','waived','cancelled','withdrawn','effectiveness_complete') and
 (case when a.training_category='certification' and a.assignment_source='certification_register'
 then public.qualisphere_training_can(a.tenant_id,'training.record') and lower(a.assigned_by_email)=lower(auth.jwt()->>'email')
 else public.qualisphere_training_is_assignee(a.assigned_to_email) end) end)
$$;
-- Cleanup is limited to the recorder's own incomplete certification registration.
create policy training_certification_pending_cleanup on public.training_assignments for delete to authenticated
using (tenant_id=public.qualisphere_resolve_training_tenant() and public.qualisphere_training_can(tenant_id,'training.record')
 and training_category='certification' and assignment_source='certification_register' and status='assigned'
 and lower(assigned_by_email)=lower(auth.jwt()->>'email') and completed_at is null and signature_id is null and training_evidence_storage_path is null);
create policy training_certification_pending_evidence_cleanup on storage.objects for delete to authenticated
using (bucket_id='training-completion-evidence' and split_part(name,'/',1)=public.qualisphere_resolve_training_tenant()::text
 and exists (select 1 from public.training_assignments a where a.id::text=split_part(name,'/',2) and a.tenant_id=public.qualisphere_resolve_training_tenant()
 and public.qualisphere_training_can(a.tenant_id,'training.record') and a.training_category='certification' and a.assignment_source='certification_register'
 and a.status='assigned' and lower(a.assigned_by_email)=lower(auth.jwt()->>'email') and a.completed_at is null and a.training_evidence_storage_path is null));

-- Protect training signatures without altering signature rules for other modules.
create policy training_personal_signature_insert on public.electronic_signatures as restrictive for insert to authenticated
with check (lower(module_name)<>'training' or (public.qualisphere_training_access(public.qualisphere_resolve_training_tenant())->>'enforced')='false'
 or exists (select 1 from public.training_assignments a where a.id=record_id and a.tenant_id=public.qualisphere_resolve_training_tenant()
 and public.qualisphere_training_is_assignee(a.assigned_to_email) and a.status not in ('completed','waived','cancelled','withdrawn','effectiveness_complete')
 and not (coalesce(a.training_category,'')='certification' and coalesce(a.assignment_source,'')='certification_register')
 and action_type='training_acknowledgement'));
alter policy training_certifications_read on public.training_certifications using
 ((public.qualisphere_training_access(tenant_id)->>'enforced')='false' or public.qualisphere_training_can(tenant_id,'training.view')
 or public.qualisphere_training_is_assignee(employee_email) or public.qualisphere_training_is_direct_manager(tenant_id,employee_email));

-- The shared employee profile table retains its existing company-administrator policies.
-- The Training-specific profile management path uses configuration permission instead of role names.
alter policy employee_profiles_coordinator_insert on public.employee_profiles with check
 (tenant_id=public.qualisphere_resolve_training_tenant() and public.qualisphere_training_can(tenant_id,'training.configure'));
alter policy employee_profiles_coordinator_update on public.employee_profiles using
 (tenant_id=public.qualisphere_resolve_training_tenant() and public.qualisphere_training_can(tenant_id,'training.configure'))
 with check (tenant_id=public.qualisphere_resolve_training_tenant() and public.qualisphere_training_can(tenant_id,'training.configure'));
alter policy employee_profiles_coordinator_delete on public.employee_profiles using
 (tenant_id=public.qualisphere_resolve_training_tenant() and public.qualisphere_training_can(tenant_id,'training.configure'));
