CREATE OR REPLACE FUNCTION public.qualisphere_claim_dci_post_approval(p_task_id uuid)
 RETURNS approval_tasks
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_email text:=lower(coalesce(auth.jwt()->>'email','')); v_task public.approval_tasks; v_tenant uuid; v_authorized boolean;
BEGIN
 IF v_email='' THEN RAISE EXCEPTION 'Authentication required'; END IF;
 SELECT d.tenant_id INTO v_tenant FROM public.approval_tasks t JOIN public.document_change_initiations d ON d.id=t.entity_id WHERE t.id=p_task_id AND t.entity_type='document_change_initiation' AND t.task_type='dci_post_approval_coordination' AND t.status='pending';
 IF v_tenant IS NULL THEN RAISE EXCEPTION 'Post-approval task not found'; END IF;
 SELECT EXISTS(SELECT 1 FROM public.tenant_memberships m WHERE m.tenant_id=v_tenant AND lower(m.user_email)=v_email AND m.membership_status='active' AND
 (public.qualisphere_can_coordinate_module(v_tenant,'controlled_documents') OR EXISTS(SELECT 1 FROM public.tenant_user_role_assignments a JOIN public.customer_roles r ON r.id=a.role_id WHERE a.tenant_id=v_tenant AND lower(a.user_email)=v_email AND a.is_active AND r.is_active AND lower(trim(r.role_name))='document control coordinator')
 OR EXISTS(SELECT 1 FROM public.user_security_roles u JOIN public.security_roles s ON s.code=u.role_code WHERE lower(u.user_email)=v_email AND u.role_code='document_control_coordinator' AND s.is_active))) INTO v_authorized;
 IF NOT v_authorized THEN RAISE EXCEPTION 'Document Control Coordinator role required'; END IF;
 UPDATE public.approval_tasks SET assigned_to_email=v_email WHERE id=p_task_id AND status='pending' AND assigned_to_email IS NULL RETURNING * INTO v_task;
 IF v_task.id IS NULL THEN RAISE EXCEPTION 'This task has already been claimed'; END IF;
 PERFORM public.qualisphere_add_audit_log('document_change_initiation',v_task.entity_id,'post_approval_claimed','Claimed by '||v_email);
 RETURN v_task;
END $function$;

CREATE OR REPLACE FUNCTION public.qualisphere_close_dci_post_approval(p_dci_id uuid, p_comment text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_email text:=lower(coalesce(auth.jwt()->>'email','')); v_dci public.document_change_initiations; v_task public.approval_tasks; v_authorized boolean;
BEGIN
 IF v_email='' THEN RAISE EXCEPTION 'Authentication required'; END IF;
 IF length(trim(coalesce(p_comment,'')))<3 THEN RAISE EXCEPTION 'Closure verification summary required'; END IF;
 SELECT * INTO v_dci FROM public.document_change_initiations WHERE id=p_dci_id FOR UPDATE;
 IF NOT FOUND OR v_dci.status NOT IN ('formal_review','post_approval') THEN RAISE EXCEPTION 'DCI is not awaiting post-approval closure'; END IF;
 SELECT * INTO v_task FROM public.approval_tasks WHERE entity_type='document_change_initiation' AND entity_id=p_dci_id AND task_type='dci_post_approval_coordination' AND status='pending' AND lower(assigned_to_email)=v_email FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Claimed coordinator task required'; END IF;
 SELECT EXISTS(SELECT 1 FROM public.tenant_memberships m WHERE m.tenant_id=v_dci.tenant_id AND lower(m.user_email)=v_email AND m.membership_status='active' AND
 (public.qualisphere_can_coordinate_module(v_dci.tenant_id,'controlled_documents') OR EXISTS(SELECT 1 FROM public.tenant_user_role_assignments a JOIN public.customer_roles r ON r.id=a.role_id WHERE a.tenant_id=v_dci.tenant_id AND lower(a.user_email)=v_email AND a.is_active AND r.is_active AND lower(trim(r.role_name))='document control coordinator')
 OR EXISTS(SELECT 1 FROM public.user_security_roles u JOIN public.security_roles s ON s.code=u.role_code WHERE lower(u.user_email)=v_email AND u.role_code='document_control_coordinator' AND s.is_active))) INTO v_authorized;
 IF NOT v_authorized THEN RAISE EXCEPTION 'Document Control Coordinator role required'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.approval_tasks WHERE entity_type='document_change_initiation' AND entity_id=p_dci_id AND task_type='dci_formal_approval' AND status='approved') OR EXISTS(SELECT 1 FROM public.approval_tasks WHERE entity_type='document_change_initiation' AND entity_id=p_dci_id AND task_type='dci_formal_approval' AND status IN ('pending','queued','rejected')) THEN RAISE EXCEPTION 'Formal approvals incomplete'; END IF;
 IF EXISTS(SELECT 1 FROM public.approval_tasks WHERE entity_type='document_change_initiation' AND entity_id=p_dci_id AND task_type='dci_post_approval_action' AND status<>'cancelled' AND (status<>'completed' OR implementation_verification_status IS DISTINCT FROM 'verified')) THEN RAISE EXCEPTION 'Outstanding or unverified post-approval activities'; END IF;
 UPDATE public.approval_tasks SET status='completed',completion_comment=trim(p_comment),completed_by_email=v_email,completed_at=now() WHERE id=v_task.id;
 -- The DCI trigger resolves the active tenant from the authenticated coordinator context.
 UPDATE public.document_change_initiations SET status='release_ready',updated_at=now() WHERE id=p_dci_id;
 PERFORM public.qualisphere_add_audit_log('document_change_initiation',p_dci_id,'post_approval_closed','Post-approval verification completed by '||v_email||': '||trim(p_comment));
END $function$;

CREATE OR REPLACE FUNCTION public.qualisphere_release_dci_coordinated(p_dci_id uuid, p_effective_date date, p_manifest jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare v_dci record; v_doc record; v_item jsonb; v_count integer; v_email text;
begin
 v_email:=lower(coalesce(auth.jwt()->>'email',''));
 if auth.uid() is null or v_email='' then raise exception 'Authentication required'; end if;
 if p_effective_date is null or p_effective_date<current_date then raise exception 'Choose a current or future effective date'; end if;
 select * into v_dci from public.document_change_initiations where id=p_dci_id for update;
 if not found or v_dci.status<>'release_ready' or v_dci.release_strategy<>'coordinated' then raise exception 'DCI not eligible for coordinated release'; end if;
 if not public.qualisphere_is_active_tenant_member(v_dci.tenant_id) or not public.qualisphere_tenant_module_enabled(v_dci.tenant_id,'controlled_documents') then raise exception 'Company Account access denied'; end if;
 if not public.qualisphere_can_coordinate_module(v_dci.tenant_id,'controlled_documents')
 and not exists(select 1 from public.tenant_user_role_assignments a join public.customer_roles r on r.id=a.role_id where a.tenant_id=v_dci.tenant_id and lower(a.user_email)=v_email and a.is_active and r.is_active and lower(r.role_name)='document control coordinator')
 and not exists(select 1 from public.user_security_roles where lower(user_email)=v_email and role_code='document_control_coordinator') then raise exception 'Document Control Coordinator role required'; end if;
 if jsonb_typeof(p_manifest) is distinct from 'array' then raise exception 'Controlled-copy manifest required'; end if;
 if not exists(select 1 from public.approval_tasks where entity_type='document_change_initiation' and entity_id=p_dci_id and task_type='dci_formal_approval' and status='approved')
 or exists(select 1 from public.approval_tasks where entity_type='document_change_initiation' and entity_id=p_dci_id and task_type='dci_formal_approval' and status not in ('approved','cancelled')) then raise exception 'Formal approvals incomplete'; end if;
 if not exists(select 1 from public.approval_tasks where entity_type='document_change_initiation' and entity_id=p_dci_id and task_type='dci_post_approval_coordination' and status='completed')
 or exists(select 1 from public.approval_tasks where entity_type='document_change_initiation' and entity_id=p_dci_id and task_type='dci_post_approval_action' and status not in ('cancelled') and (status<>'completed' or implementation_verification_status is distinct from 'verified')) then raise exception 'Post-approval tasks incomplete'; end if;
 select count(*) into v_count from public.document_change_initiation_documents where dci_id=p_dci_id and tenant_id=v_dci.tenant_id;
 if v_count=0 or jsonb_array_length(p_manifest)<>v_count then raise exception 'Manifest must include every linked document exactly once'; end if;
 perform 1 from public.controlled_documents cd join public.document_change_initiation_documents l on l.document_id=cd.id where l.dci_id=p_dci_id order by cd.id for update of cd;
 for v_doc in select cd.* from public.controlled_documents cd join public.document_change_initiation_documents l on l.document_id=cd.id where l.dci_id=p_dci_id and l.tenant_id=v_dci.tenant_id order by cd.id loop
  if v_doc.tenant_id is distinct from v_dci.tenant_id or coalesce(v_doc.file_path,v_doc.file_url) is null or v_doc.release_pdf_file_path is null then raise exception 'Document master or final PDF missing: %',v_doc.document_number; end if;
  if not exists(select 1 from public.dci_pdf_verifications where dci_id=p_dci_id and document_id=v_doc.id and tenant_id=v_dci.tenant_id and pdf_storage_path=v_doc.release_pdf_file_path) then raise exception 'PDF verification missing: %',v_doc.document_number; end if;
  if exists(select 1 from public.document_training_requirements r join public.training_methods m on m.id=r.training_method_id where r.document_id=v_doc.id and m.release_blocking and not exists(select 1 from public.training_assignments a where a.training_requirement_id=r.id and a.document_id=v_doc.id and a.tenant_id=v_dci.tenant_id and a.release_blocking))
  or exists(select 1 from public.training_assignments a where a.document_id=v_doc.id and a.tenant_id=v_dci.tenant_id and a.release_blocking and a.status not in ('completed','waived')) then raise exception 'Blocking training incomplete: %',v_doc.document_number; end if;
  select value into v_item from jsonb_array_elements(p_manifest) where value->>'document_id'=v_doc.id::text;
  if v_item is null or (select count(*) from jsonb_array_elements(p_manifest) where value->>'document_id'=v_doc.id::text)<>1 then raise exception 'Controlled-copy manifest mismatch: %',v_doc.document_number; end if;
  if v_item->>'source_path' is distinct from v_doc.release_pdf_file_path or v_item->>'document_number' is distinct from v_doc.document_number or v_item->>'revision' is distinct from v_doc.revision then raise exception 'Controlled-copy identity mismatch: %',v_doc.document_number; end if;
  if coalesce(v_item->>'path','') not like 'tenant/'||v_dci.tenant_id::text||'/%/controlled-copies/%' then raise exception 'Invalid controlled-copy path: %',v_doc.document_number; end if;
  if not exists(select 1 from storage.objects where bucket_id='controlled-documents' and name=v_item->>'path') then raise exception 'Controlled-copy object missing: %',v_doc.document_number; end if;
  if v_doc.superseded_document_id is not null and not exists(select 1 from public.controlled_documents where id=v_doc.superseded_document_id and tenant_id=v_dci.tenant_id and document_number=v_doc.document_number) then raise exception 'Previous revision mismatch: %',v_doc.document_number; end if;
 end loop;
 for v_doc in select cd.* from public.controlled_documents cd join public.document_change_initiation_documents l on l.document_id=cd.id where l.dci_id=p_dci_id and l.tenant_id=v_dci.tenant_id order by cd.id loop
  select value into v_item from jsonb_array_elements(p_manifest) where value->>'document_id'=v_doc.id::text;
  update public.controlled_documents set status='release',effective_date=p_effective_date,controlled_copy_file_name=v_item->>'file_name',controlled_copy_file_path=v_item->>'path',controlled_copy_file_url=null,controlled_copy_generated_at=now(),controlled_copy_generated_by=v_email,release_approved_by=v_email,release_approved_at=now(),updated_at=now() where id=v_doc.id and tenant_id=v_dci.tenant_id;
  if v_doc.superseded_document_id is not null then update public.controlled_documents set status='superseded',superseded_by_document_id=v_doc.id,updated_at=now() where id=v_doc.superseded_document_id and tenant_id=v_dci.tenant_id; end if;
  perform public.qualisphere_add_audit_log('controlled_document',v_doc.id,'dci_coordinated_release','Released by '||v_email||' effective '||p_effective_date::text);
 end loop;
 update public.document_change_initiations set status='released',updated_at=now() where id=p_dci_id and tenant_id=v_dci.tenant_id;
 perform public.qualisphere_add_audit_log('document_change_initiation',p_dci_id,'dci_coordinated_release','Coordinated release of '||v_count||' documents by '||v_email);
end $function$;

CREATE OR REPLACE FUNCTION public.qualisphere_can_govern_ncmr_tasks(p_ncmr_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
    v_email text := public.qualisphere_current_user_email();
    v_owner text := '';
    v_authority jsonb := '{}'::jsonb;
begin
    if v_email = '' or p_ncmr_id is null then return false; end if;
    if not public.qualisphere_can_access_ncmr(p_ncmr_id) then return false; end if;
    select lower(trim(coalesce(owner, ''))) into v_owner from public.ncmrs where id = p_ncmr_id;
    if found and v_owner = v_email then return true; end if;
    if exists (
      select 1 from public.ncmrs n
      where n.id=p_ncmr_id and public.qualisphere_can_coordinate_module(n.tenant_id,'ncmr')
    ) then return true; end if;
    begin
        v_authority := coalesce(public.get_qualisphere_enterprise_authority(v_email), '{}'::jsonb);
    exception when others then
        v_authority := '{}'::jsonb;
    end;
    return coalesce((v_authority ->> 'is_admin')::boolean, false)
        or public.is_qms_governance_admin()
        or public.is_qualisphere_role_administrator();
end;
$function$;

CREATE OR REPLACE FUNCTION public.qualisphere_claim_dci_administrative_review(p_task_id uuid)
 RETURNS approval_tasks
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
 v_email text := lower(coalesce(auth.jwt()->>'email',''));
 v_task public.approval_tasks;
 v_tenant uuid;
 v_authorized boolean := false;
begin
 if v_email='' then raise exception 'Authentication required'; end if;
 select d.tenant_id into v_tenant from public.approval_tasks t
 join public.document_change_initiations d on d.id=t.entity_id
 where t.id=p_task_id and t.entity_type='document_change_initiation'
 and t.task_type='dci_administrative_review' and t.status='pending';
 if v_tenant is null then raise exception 'Administrative review task not found'; end if;
 select exists(
 select 1 from public.tenant_memberships m
 where m.tenant_id=v_tenant and lower(m.user_email)=v_email and m.membership_status='active'
 and (
 public.qualisphere_can_coordinate_module(v_tenant,'controlled_documents')
 or exists(select 1 from public.tenant_user_role_assignments a join public.customer_roles r on r.id=a.role_id
 where a.tenant_id=v_tenant and lower(a.user_email)=v_email and a.is_active=true and r.is_active=true
 and lower(trim(r.role_name))='document control coordinator')
 or exists(select 1 from public.user_security_roles u join public.security_roles s on s.code=u.role_code
 where lower(u.user_email)=v_email and u.role_code='document_control_coordinator' and s.is_active=true)
 )
 ) into v_authorized;
 if not v_authorized then raise exception 'Document Control Coordinator role required'; end if;
 update public.approval_tasks set assigned_to_email=v_email
 where id=p_task_id and status='pending' and assigned_to_email is null
 returning * into v_task;
 if v_task.id is null then raise exception 'This task has already been claimed'; end if;
 perform public.qualisphere_add_audit_log('document_change_initiation',v_task.entity_id,'administrative_review_claimed','Claimed by '||v_email);
 return v_task;
end; $function$;

notify pgrst, 'reload schema';

