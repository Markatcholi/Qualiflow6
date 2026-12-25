-- Add explicit personal trainee permission. No company-level permission is implied.
-- Keep existing assignments unchanged; administrators assign Training User where needed.
insert into public.functional_permissions(code,module_code,label) values
 ('training.complete_own','training','View, complete and electronically sign own assigned training')
on conflict(code) do nothing;
insert into public.starter_role_functional_permissions(role_code,permission_code)
select code,'training.complete_own' from public.security_roles where code in ('training_user','training_coordinator','training_administrator','document_control_coordinator') and is_active
on conflict(role_code,permission_code) do nothing;
insert into public.internal_role_functional_permissions(role_code,permission_code)
select role_code,permission_code from public.starter_role_functional_permissions where permission_code='training.complete_own'
on conflict(role_code,permission_code) do nothing;
insert into public.customer_role_permissions(tenant_id,role_id,permission_code)
select r.tenant_id,r.id,p.permission_code from public.customer_roles r
join public.tenants t on t.id=r.tenant_id and not t.is_internal
join public.security_roles s on s.label=r.role_name and s.category=r.category
join public.starter_role_functional_permissions p on p.role_code=s.code and p.permission_code='training.complete_own'
where s.is_active and r.is_active on conflict(role_id,permission_code) do nothing;

create or replace function public.qualisphere_training_can(p_tenant uuid,p_permission text)
returns boolean language sql stable security definer set search_path='' as $$
select coalesce(auth.uid() is not null and p_permission in ('training.view','training.assign','training.record','training.configure','training.complete_own') and
 case when public.qualisphere_training_enforcement_enabled(p_tenant)
 then case when p_permission='training.complete_own' then public.qualisphere_training_permissions(p_tenant) @> array[p_permission]
 else public.qualisphere_training_permissions(p_tenant) @> array['training.view',p_permission] end
 else case when p_permission='training.complete_own' then p_tenant=public.qualisphere_resolve_training_tenant()
 else public.qualisphere_training_is_coordinator(p_tenant) end end,false)
$$;

-- Manager access is pending direct reports only; company-wide view is explicit.
alter policy training_assignments_role_read on public.training_assignments using
 (tenant_id=public.qualisphere_resolve_training_tenant() and (
  public.qualisphere_training_can(tenant_id,'training.view')
  or (public.qualisphere_training_can(tenant_id,'training.complete_own') and public.qualisphere_training_is_assignee(assigned_to_email))
  or (public.qualisphere_training_is_direct_manager(tenant_id,assigned_to_email) and coalesce(status,'assigned') not in ('completed','waived','cancelled','withdrawn','effectiveness_complete'))));
alter policy training_assignments_coordinator_or_assignee_update on public.training_assignments using
 (tenant_id=public.qualisphere_resolve_training_tenant() and (public.qualisphere_training_can(tenant_id,'training.record') or (public.qualisphere_training_can(tenant_id,'training.complete_own') and public.qualisphere_training_is_assignee(assigned_to_email))))
 with check
 (tenant_id=public.qualisphere_resolve_training_tenant() and (public.qualisphere_training_can(tenant_id,'training.record') or (public.qualisphere_training_can(tenant_id,'training.complete_own') and public.qualisphere_training_is_assignee(assigned_to_email))));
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

    IF NOT v_is_assignee OR NOT public.qualisphere_training_can(OLD.tenant_id,'training.complete_own') OR OLD.training_category='certification' AND OLD.assignment_source='certification_register' THEN
      RAISE EXCEPTION 'Only the assigned employee with personal training permission may complete or acknowledge training';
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


create or replace function public.qualisphere_can_access_training_evidence(p_path text,p_write boolean default false)
returns boolean language sql stable security definer set search_path='' as $$
select auth.uid() is not null and split_part(p_path,'/',1)=public.qualisphere_resolve_training_tenant()::text
 and exists (select 1 from public.training_assignments a
 where a.tenant_id=public.qualisphere_resolve_training_tenant() and a.id::text=split_part(p_path,'/',2)
 and case when not public.qualisphere_training_enforcement_enabled(a.tenant_id)
 then public.qualisphere_training_is_coordinator(a.tenant_id) or public.qualisphere_training_is_assignee(a.assigned_to_email)
 when not p_write then public.qualisphere_training_can(a.tenant_id,'training.view') or (public.qualisphere_training_can(a.tenant_id,'training.complete_own') and public.qualisphere_training_is_assignee(a.assigned_to_email))
 else a.status not in ('completed','waived','cancelled','withdrawn','effectiveness_complete') and
 (case when a.training_category='certification' and a.assignment_source='certification_register'
 then public.qualisphere_training_can(a.tenant_id,'training.record') and lower(a.assigned_by_email)=lower(auth.jwt()->>'email')
 else public.qualisphere_training_can(a.tenant_id,'training.complete_own') and public.qualisphere_training_is_assignee(a.assigned_to_email) end) end)
$$;

alter policy training_personal_signature_insert on public.electronic_signatures with check
 (lower(module_name)<>'training' or exists (select 1 from public.training_assignments a
 where a.id=record_id and a.tenant_id=public.qualisphere_resolve_training_tenant()
 and public.qualisphere_training_can(a.tenant_id,'training.complete_own')
 and public.qualisphere_training_is_assignee(a.assigned_to_email)
 and coalesce(a.status,'assigned') not in ('completed','waived','cancelled','withdrawn','effectiveness_complete')
 and not (coalesce(a.training_category,'')='certification' and coalesce(a.assignment_source,'')='certification_register')
 and action_type='training_acknowledgement'));
alter policy training_certifications_read on public.training_certifications using
 (tenant_id=public.qualisphere_resolve_training_tenant() and (
 public.qualisphere_training_can(tenant_id,'training.view') or
 (public.qualisphere_training_can(tenant_id,'training.complete_own') and public.qualisphere_training_is_assignee(employee_email))));

-- Historical legacy document-training register must obey the same viewing boundary.
-- Active training uses training_assignments; retain all historical records.
alter policy "Authenticated users can view training assignments" on public.document_training_assignments using (
 exists(select 1 from public.controlled_documents d where d.id=document_training_assignments.document_id and d.tenant_id=public.qualisphere_resolve_training_tenant() and (
 public.qualisphere_training_can(d.tenant_id,'training.view')
 or (public.qualisphere_training_can(d.tenant_id,'training.complete_own') and public.qualisphere_training_is_assignee(document_training_assignments.user_email))
 or (public.qualisphere_training_is_direct_manager(d.tenant_id,document_training_assignments.user_email) and coalesce(document_training_assignments.status,'assigned') not in ('completed','waived','cancelled','withdrawn','effectiveness_complete')))));
-- Keep legacy assignment creation restricted to assign authority and personal completion to the assigned trainee.
alter policy "Authenticated users can insert training assignments" on public.document_training_assignments with check (
 exists(select 1 from public.controlled_documents d where d.id=document_training_assignments.document_id and d.tenant_id=public.qualisphere_resolve_training_tenant() and public.qualisphere_training_can(d.tenant_id,'training.assign'))
 and coalesce(status,'assigned')='assigned' and completed_at is null and completed_by is null);
alter policy "Authenticated users can update training assignments" on public.document_training_assignments using (
 exists(select 1 from public.controlled_documents d where d.id=document_training_assignments.document_id and d.tenant_id=public.qualisphere_resolve_training_tenant() and public.qualisphere_training_can(d.tenant_id,'training.complete_own'))
 and public.qualisphere_training_is_assignee(document_training_assignments.user_email) and coalesce(status,'assigned') not in ('completed','waived','cancelled','withdrawn','effectiveness_complete'))
 with check (exists(select 1 from public.controlled_documents d where d.id=document_training_assignments.document_id and d.tenant_id=public.qualisphere_resolve_training_tenant() and public.qualisphere_training_can(d.tenant_id,'training.complete_own'))
 and public.qualisphere_training_is_assignee(document_training_assignments.user_email));
create or replace function public.qualisphere_guard_legacy_training_update()
returns trigger language plpgsql set search_path='' as $$
begin
 if auth.uid() is null then return new; end if;
 if (to_jsonb(new)-array['status','completed_at','completed_by','training_meaning']) is distinct from
    (to_jsonb(old)-array['status','completed_at','completed_by','training_meaning'])
 or new.status is distinct from 'completed' or new.completed_at is null or not public.qualisphere_training_is_assignee(new.completed_by)
 then raise exception 'Legacy training may only be completed by the assigned employee; assignment details are immutable'; end if;
 return new;
end $$;
revoke all on function public.qualisphere_guard_legacy_training_update() from public,anon,authenticated;
create trigger guard_legacy_training_update before update on public.document_training_assignments
for each row execute function public.qualisphere_guard_legacy_training_update();
