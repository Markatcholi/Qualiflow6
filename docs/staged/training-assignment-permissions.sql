-- Training assignment and company-wide read access; enforcement remains staged.
-- Existing tenant boundary and assignee/direct-manager access remain in force.
alter policy training_assignments_role_read on public.training_assignments
using (tenant_id=public.qualisphere_resolve_training_tenant() and
 (public.qualisphere_training_can(tenant_id,'training.view') or public.qualisphere_training_is_assignee(assigned_to_email) or public.qualisphere_training_is_direct_manager(tenant_id,assigned_to_email)));
alter policy training_assignments_coordinator_insert on public.training_assignments
with check (tenant_id=public.qualisphere_resolve_training_tenant() and public.qualisphere_training_can(tenant_id,'training.assign'));

CREATE OR REPLACE FUNCTION public.qualisphere_assign_training_matrix(p_targets jsonb, p_method uuid, p_due date, p_months integer DEFAULT NULL::integer, p_basis text DEFAULT 'completion'::text)
 RETURNS integer
 LANGUAGE plpgsql
 SET search_path TO 'public', 'auth'
AS $function$
DECLARE v_tenant uuid; target record; doc public.controlled_documents%ROWTYPE; employee public.employee_profiles%ROWTYPE; method public.training_methods%ROWTYPE; created integer:=0; mode text;
BEGIN
 v_tenant:=public.qualisphere_resolve_training_tenant();
 IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.qualisphere_training_can(v_tenant,'training.assign') THEN RAISE EXCEPTION 'Training assignment permission required'; END IF;
 IF p_due IS NULL OR p_targets IS NULL OR jsonb_typeof(p_targets)<>'array' OR jsonb_array_length(p_targets)>1000 THEN RAISE EXCEPTION 'Select a due date and at most 1000 assignments'; END IF;
 IF p_months IS NOT NULL AND (p_months<1 OR p_months>120 OR p_basis NOT IN ('completion','calendar') OR p_basis IS NULL) THEN RAISE EXCEPTION 'Invalid recurrence settings'; END IF;
 SELECT * INTO method FROM public.training_methods WHERE id=p_method AND tenant_id=v_tenant AND is_active=true;
 IF NOT FOUND THEN RAISE EXCEPTION 'Select an active training method in this company'; END IF;
 mode:=CASE WHEN method.evidence_required THEN CASE WHEN method.acknowledgement_required THEN 'both' ELSE 'attachment' END ELSE 'signature' END;
 -- Serialize matrix assignment requests within one tenant, including repeat clicks.
 PERFORM pg_advisory_xact_lock(hashtextextended(v_tenant::text||':matrix_assign',0));
 FOR target IN SELECT DISTINCT x.document_id,lower(btrim(x.user_email)) AS email FROM jsonb_to_recordset(p_targets) AS x(document_id uuid,user_email text) ORDER BY x.document_id,lower(btrim(x.user_email)) LOOP
  SELECT * INTO doc FROM public.controlled_documents WHERE id=target.document_id AND tenant_id=v_tenant AND lower(status) IN ('effective','release') FOR SHARE;
  IF NOT FOUND THEN CONTINUE; END IF;
  SELECT * INTO employee FROM public.employee_profiles WHERE tenant_id=v_tenant AND lower(btrim(user_email))=target.email AND active=true FOR SHARE;
  IF NOT FOUND THEN CONTINUE; END IF;
  IF NOT EXISTS(SELECT 1 FROM public.training_matrix m WHERE m.tenant_id=v_tenant AND m.required_training=true AND lower(btrim(m.document_number))=lower(btrim(doc.document_number)) AND (nullif(btrim(m.department),'') IS NULL OR lower(btrim(m.department))=lower(btrim(employee.department))) AND (nullif(btrim(m.role_name),'') IS NULL OR lower(btrim(m.role_name))=lower(btrim(employee.role_name)))) THEN CONTINUE; END IF;
  IF EXISTS(SELECT 1 FROM public.training_assignments a WHERE a.tenant_id=v_tenant AND a.document_id=doc.id AND lower(btrim(a.assigned_to_email))=target.email AND (a.source_document_revision IS NULL OR a.source_document_revision=doc.revision) AND coalesce(a.status,'assigned') NOT IN ('cancelled','withdrawn')) THEN CONTINUE; END IF;
  INSERT INTO public.training_assignments(tenant_id,document_id,source_document_revision,assigned_to_email,assigned_by_email,assignment_source,role_name,department,training_title,training_description,due_date,status,training_method_id,training_category,recurrence_months,recurrence_basis,recurring_evidence_mode,acknowledgement_required,effectiveness_required,effectiveness_status,supervisor_verification_required,release_blocking)
  VALUES(v_tenant,doc.id,doc.revision,target.email,auth.jwt()->>'email','training_matrix_document_effective',employee.role_name,employee.department,method.label||' — '||doc.document_number||' Rev '||doc.revision,'Assigned from the procedure training matrix.',p_due,'assigned',method.id,CASE WHEN p_months IS NULL THEN 'standard' ELSE 'recurring' END,p_months,CASE WHEN p_months IS NOT NULL THEN p_basis END,mode,mode IN ('signature','both'),false,'not_required',false,false);
  created:=created+1;
 END LOOP;
 RETURN created;
END;
$function$;

CREATE OR REPLACE FUNCTION public.qualisphere_generate_recurring_training_cycles(p_as_of date DEFAULT CURRENT_DATE)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
declare
  r record;
  v_due date;
  v_base date;
  v_count integer := 0;
  v_tenant uuid;
begin
  v_tenant := public.qualisphere_resolve_training_tenant();
  if auth.uid() is null or v_tenant is null
     or not public.qualisphere_training_can(v_tenant,'training.assign') then
    raise exception 'Training assignment permission required';
  end if;
  if p_as_of > current_date then
    raise exception 'Future cycle generation is not permitted';
  end if;
  for r in
    select a.* from public.training_assignments a
    where a.tenant_id=v_tenant
      and a.training_category='recurring'
      and a.status='completed'
      and a.recurrence_months between 1 and 120
      and not exists(select 1 from public.training_assignments child
                     where child.recurring_parent_assignment_id=a.id)
    order by a.created_at,a.id
    for update of a skip locked
  loop
    if r.recurrence_basis='calendar' then
      v_base := coalesce(r.due_date::date,r.training_completed_on,r.completed_at::date);
    else
      v_base := coalesce(r.training_completed_on,r.completed_at::date);
    end if;
    if v_base is null then continue; end if;
    v_due := (v_base + make_interval(months => r.recurrence_months))::date;
    -- Calendar schedule does not drift when a cycle is completed late.
    -- Never generate an additional cycle ahead of its scheduled due date.
    if v_due > p_as_of then continue; end if;
    insert into public.training_assignments(
      tenant_id,document_id,assigned_to_email,assigned_by_email,assignment_source,
      role_name,department,training_title,training_description,due_date,status,
      effectiveness_required,effectiveness_status,supervisor_verification_required,
      acknowledgement_required,originating_change_control_id,retraining_assignment,
      source_document_revision,previous_training_assignment_id,training_requirement_id,
      training_group_id,training_method_id,release_blocking,training_category,
      recurrence_months,recurrence_basis,recurring_evidence_mode,
      recurring_next_due_date,recurring_parent_assignment_id)
    values(
      r.tenant_id,r.document_id,r.assigned_to_email,auth.jwt()->>'email','recurring',
      r.role_name,r.department,r.training_title,r.training_description,v_due,'assigned',
      r.effectiveness_required,case when r.effectiveness_required then 'effectiveness_pending' else null end,
      r.supervisor_verification_required,r.acknowledgement_required,
      r.originating_change_control_id,true,r.source_document_revision,r.id,
      r.training_requirement_id,r.training_group_id,r.training_method_id,
      r.release_blocking,'recurring',r.recurrence_months,r.recurrence_basis,
      r.recurring_evidence_mode,null,r.id)
    on conflict (recurring_parent_assignment_id) where recurring_parent_assignment_id is not null
      do nothing;
    if found then v_count := v_count + 1; end if;
  end loop;
  return v_count;
end;
$function$;

CREATE OR REPLACE FUNCTION public.qualisphere_send_training_due_notices(p_as_of date DEFAULT CURRENT_DATE)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
declare r record; v_count integer:=0; v_key text; v_kind text;
begin
 if auth.uid() is null or not public.qualisphere_training_can(public.qualisphere_resolve_training_tenant(),'training.assign') then
   raise exception 'Training assignment permission required';
 end if;
 if p_as_of<>current_date then raise exception 'Notices must use the current date'; end if;
 for r in select id,assigned_to_email,training_title,due_date,tenant_id
          from public.training_assignments
          where tenant_id=public.qualisphere_resolve_training_tenant()
            and status not in ('completed','waived','effectiveness_complete')
            and due_date is not null and due_date::date <= p_as_of + 7
 loop
   v_kind:=case when r.due_date::date < p_as_of then 'overdue' else 'due_soon' end;
   -- A due-soon notice is once per due date; overdue reminder at most once per 7-day window.
   v_key:='training:'||r.id::text||':'||v_kind||':'||
     case when v_kind='overdue' then (date_trunc('week',p_as_of::timestamp))::date::text
          else r.due_date::date::text end;
   insert into public.notifications(
     user_email,title,message,notification_type,severity,related_record_id,
     related_module,related_url,is_read,read_status,created_by,deduplication_key)
   values(lower(r.assigned_to_email),
     case when v_kind='overdue' then 'Training overdue' else 'Training due soon' end,
     coalesce(r.training_title,'Training')||' is '||
       case when v_kind='overdue' then 'overdue.' else 'due on '||r.due_date::date::text||'.' end,
     'training_'||v_kind,case when v_kind='overdue' then 'warning' else 'info' end,
     r.id,'training','/training/'||r.id::text,false,false,'training_system',v_key)
   on conflict do nothing;
   if found then v_count:=v_count+1; end if;
 end loop;
 return v_count;
end;
$function$;

-- Protect direct table inserts and authenticated SECURITY DEFINER assignment RPCs.
-- Run after the existing tenant-resolution trigger. Trusted scheduler retains its current behavior.
create or replace function public.qualisphere_guard_training_assignment_insert()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null or not public.qualisphere_training_enforcement_enabled(public.qualisphere_resolve_training_tenant()) then return new; end if;
  if new.tenant_id is distinct from public.qualisphere_resolve_training_tenant()
    or not public.qualisphere_training_can(new.tenant_id,'training.assign') then
    raise exception 'Training assignment permission required in this company';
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
    and (new.assignment_source is distinct from 'manual' or lower(d.status) in ('release','effective'))) then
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
revoke all on function public.qualisphere_guard_training_assignment_insert() from public,anon,authenticated;
drop trigger if exists zz_guard_training_assignment_insert on public.training_assignments;
create trigger zz_guard_training_assignment_insert before insert on public.training_assignments for each row execute function public.qualisphere_guard_training_assignment_insert();
