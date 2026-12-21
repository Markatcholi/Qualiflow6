-- Controlled Documents stage 4: DCI coordination, completion, verification and release.
-- Still staged; no activation.
begin;
CREATE OR REPLACE FUNCTION public.qualisphere_can_coordinate_module(p_tenant_id uuid, p_module_code text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select case when p_module_code='controlled_documents' and public.qualisphere_document_enforcement_enabled(p_tenant_id)
 then public.qualisphere_document_permissions(p_tenant_id) @> array['document.view','document.coordinate']
 when p_module_code='ncmr' and public.qualisphere_ncmr_enforcement_enabled(p_tenant_id)
    then 'ncmr.coordinate'=any(public.qualisphere_ncmr_permissions(p_tenant_id))
    else exists (
    select 1 from public.tenants t
    where t.id=p_tenant_id and t.status='active'
      and (t.is_internal or public.qualisphere_tenant_module_enabled(t.id,p_module_code))
      and (
        public.qualisphere_has_qms_authority(t.id,'qms_administrator')
        or exists (
          select 1 from public.qualisphere_module_coordinator_assignments(t.id) a
          where a.user_email=lower(trim(auth.jwt()->>'email'))
            and public.qualisphere_qms_coordinator_module(a.role_code)=p_module_code
            and public.qualisphere_has_qms_authority(t.id,a.role_code)
        )
      )
  ) end;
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
 if public.qualisphere_document_enforcement_enabled(v_tenant) then v_authorized:=public.qualisphere_can_coordinate_module(v_tenant,'controlled_documents'); end if;
 if not v_authorized then raise exception 'Document Control Coordinator role required'; end if;
 update public.approval_tasks set assigned_to_email=v_email
 where id=p_task_id and status='pending' and assigned_to_email is null
 returning * into v_task;
 if v_task.id is null then raise exception 'This task has already been claimed'; end if;
 perform public.qualisphere_add_audit_log('document_change_initiation',v_task.entity_id,'administrative_review_claimed','Claimed by '||v_email);
 return v_task;
end; $function$;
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
 if public.qualisphere_document_enforcement_enabled(v_tenant) then v_authorized:=public.qualisphere_can_coordinate_module(v_tenant,'controlled_documents'); end if;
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
 if public.qualisphere_document_enforcement_enabled(v_dci.tenant_id) then v_authorized:=public.qualisphere_can_coordinate_module(v_dci.tenant_id,'controlled_documents'); end if;
 IF NOT v_authorized THEN RAISE EXCEPTION 'Document Control Coordinator role required'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.approval_tasks WHERE entity_type='document_change_initiation' AND entity_id=p_dci_id AND task_type='dci_formal_approval' AND status='approved') OR EXISTS(SELECT 1 FROM public.approval_tasks WHERE entity_type='document_change_initiation' AND entity_id=p_dci_id AND task_type='dci_formal_approval' AND status IN ('pending','queued','rejected')) THEN RAISE EXCEPTION 'Formal approvals incomplete'; END IF;
 IF EXISTS(SELECT 1 FROM public.approval_tasks WHERE entity_type='document_change_initiation' AND entity_id=p_dci_id AND task_type='dci_post_approval_action' AND status<>'cancelled' AND (status<>'completed' OR implementation_verification_status IS DISTINCT FROM 'verified')) THEN RAISE EXCEPTION 'Outstanding or unverified post-approval activities'; END IF;
 UPDATE public.approval_tasks SET status='completed',completion_comment=trim(p_comment),completed_by_email=v_email,completed_at=now() WHERE id=v_task.id;
 -- The DCI trigger resolves the active tenant from the authenticated coordinator context.
 UPDATE public.document_change_initiations SET status='release_ready',updated_at=now() WHERE id=p_dci_id;
 PERFORM public.qualisphere_add_audit_log('document_change_initiation',p_dci_id,'post_approval_closed','Post-approval verification completed by '||v_email||': '||trim(p_comment));
END $function$;
CREATE OR REPLACE FUNCTION public.qualisphere_verify_dci_pdf(p_dci_id uuid, p_document_id uuid, p_pdf_path text, p_comment text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_email text:=lower(coalesce(auth.jwt()->>'email','')); v_dci public.document_change_initiations; v_doc public.controlled_documents; v_allowed boolean;
BEGIN
 IF v_email='' THEN RAISE EXCEPTION 'Authentication required'; END IF;
 IF length(trim(coalesce(p_comment,'')))<8 THEN RAISE EXCEPTION 'Describe the PDF review (minimum 8 characters)'; END IF;
 SELECT * INTO v_dci FROM public.document_change_initiations WHERE id=p_dci_id FOR UPDATE;
 IF NOT FOUND OR v_dci.status<>'release_ready' THEN RAISE EXCEPTION 'DCI must be release ready'; END IF;
 SELECT * INTO v_doc FROM public.controlled_documents WHERE id=p_document_id AND tenant_id=v_dci.tenant_id FOR UPDATE;
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM public.document_change_initiation_documents l WHERE l.dci_id=p_dci_id AND l.document_id=p_document_id AND l.tenant_id=v_dci.tenant_id) THEN RAISE EXCEPTION 'Document does not belong to this DCI'; END IF;
 IF v_doc.release_pdf_file_path IS NULL OR v_doc.release_pdf_file_path<>p_pdf_path THEN RAISE EXCEPTION 'PDF has changed. Refresh and review the current PDF'; END IF;
 IF v_doc.file_path IS NULL AND v_doc.file_url IS NULL THEN RAISE EXCEPTION 'Approved working master missing'; END IF;
 SELECT EXISTS(
 SELECT 1 FROM public.tenant_memberships m WHERE m.tenant_id=v_dci.tenant_id AND lower(m.user_email)=v_email AND m.membership_status='active'
 AND (EXISTS(SELECT 1 FROM public.tenant_user_role_assignments a JOIN public.customer_roles r ON r.id=a.role_id WHERE a.tenant_id=v_dci.tenant_id AND lower(a.user_email)=v_email AND a.is_active AND r.is_active AND lower(trim(r.role_name))='document control coordinator')
 OR EXISTS(SELECT 1 FROM public.user_security_roles u JOIN public.security_roles s ON s.code=u.role_code WHERE lower(u.user_email)=v_email AND u.role_code='document_control_coordinator' AND s.is_active))
 ) INTO v_allowed;
 if public.qualisphere_document_enforcement_enabled(v_dci.tenant_id) then v_allowed:=public.qualisphere_can_coordinate_module(v_dci.tenant_id,'controlled_documents'); end if;
 IF NOT v_allowed THEN RAISE EXCEPTION 'Document Control Coordinator role required'; END IF;
 INSERT INTO public.dci_pdf_verifications(tenant_id,dci_id,document_id,pdf_storage_path,verified_by_email,verification_comment)
 VALUES(v_dci.tenant_id,p_dci_id,p_document_id,p_pdf_path,v_email,trim(p_comment))
 ON CONFLICT(document_id,pdf_storage_path) DO NOTHING;
 PERFORM public.qualisphere_add_audit_log('controlled_document',p_document_id,'dci_final_pdf_verified','DCI '||v_dci.dci_number||' PDF path '||p_pdf_path||' reviewed by '||v_email||': '||trim(p_comment));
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
 if public.qualisphere_document_enforcement_enabled(v_dci.tenant_id) and not public.qualisphere_can_coordinate_module(v_dci.tenant_id,'controlled_documents') then raise exception 'Document coordination permission required'; end if;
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
CREATE OR REPLACE FUNCTION public.qualisphere_complete_dci_formal_approval(p_dci_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_dci public.document_change_initiations; v_email text := lower(coalesce(auth.jwt()->>'email',''));
BEGIN
 IF v_email='' THEN RAISE EXCEPTION 'Authentication required'; END IF;
 SELECT * INTO v_dci FROM public.document_change_initiations WHERE id=p_dci_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'DCI not found'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.tenant_memberships WHERE tenant_id=v_dci.tenant_id AND lower(user_email)=v_email AND membership_status='active') THEN RAISE EXCEPTION 'Tenant membership required'; END IF;
 IF public.qualisphere_document_enforcement_enabled(v_dci.tenant_id) AND (NOT (public.qualisphere_document_permissions(v_dci.tenant_id) @> array['document.view','document.approve']) OR NOT EXISTS(SELECT 1 FROM public.approval_tasks WHERE entity_type='document_change_initiation' AND entity_id=p_dci_id AND task_type='dci_formal_approval' AND status='approved' AND lower(trim(assigned_to_email))=v_email AND lower(trim(signed_by))=v_email AND signed_at IS NOT NULL)) THEN RAISE EXCEPTION 'Assigned signed formal approver required'; END IF;
 IF EXISTS(SELECT 1 FROM public.approval_tasks WHERE entity_type='document_change_initiation' AND entity_id=p_dci_id AND task_type='dci_formal_approval' AND status IN ('pending','queued','rejected')) THEN RAISE EXCEPTION 'Formal approvals are incomplete or rejected'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.approval_tasks WHERE entity_type='document_change_initiation' AND entity_id=p_dci_id AND task_type='dci_formal_approval' AND status='approved') THEN RAISE EXCEPTION 'No formal approvals found'; END IF;
 IF v_dci.status NOT IN ('formal_review','post_approval') THEN RAISE EXCEPTION 'DCI is not in formal review'; END IF;
 UPDATE public.document_change_initiations SET status='post_approval',updated_at=now() WHERE id=p_dci_id AND status='formal_review';
 IF NOT EXISTS(SELECT 1 FROM public.approval_tasks WHERE entity_type='document_change_initiation' AND entity_id=p_dci_id AND task_type='dci_post_approval_coordination' AND status IN ('pending','completed')) THEN
  INSERT INTO public.approval_tasks(entity_type,entity_id,task_type,task_title,required_function,assigned_to_email,status,record_number,comments)
  VALUES('document_change_initiation',p_dci_id,'dci_post_approval_coordination','Coordinate post-approval activities for '||v_dci.dci_number,'Document Control Coordinator',NULL,'pending',v_dci.dci_number,'Claim this task to coordinate required post-approval activities.');
 END IF;
 PERFORM public.qualisphere_add_audit_log('document_change_initiation',p_dci_id,'post_approval_handoff','All formal approvals complete; sent to Document Control');
END $function$;

create or replace function public.qualisphere_guard_dci_coordination_task()
returns trigger language plpgsql security definer set search_path='' as $$
declare t public.approval_tasks; d public.document_change_initiations; actor text:=lower(trim(coalesce(auth.jwt()->>'email',''))); perms text[]; owner_ok boolean; coord boolean; claimed boolean; changed text[];
begin
 if auth.uid() is null then if tg_op='DELETE' then return old; else return new; end if; end if;
 if tg_op='INSERT' then t:=new; else t:=old; end if;
 if t.entity_type<>'document_change_initiation' or t.task_type not in ('dci_administrative_review','dci_post_approval_coordination','dci_post_approval_action') then if tg_op='DELETE' then return old; else return new; end if; end if;
 select * into d from public.document_change_initiations where id=t.entity_id;
 if not public.qualisphere_document_enforcement_enabled(d.tenant_id) then if tg_op='DELETE' then return old; else return new; end if; end if;
 perms:=public.qualisphere_document_permissions(d.tenant_id);
 if not ('document.view'=any(perms)) then raise exception 'Document view permission required.'; end if;
 owner_ok:='document.own'=any(perms) and actor=lower(trim(d.owner_email));
 coord:='document.coordinate'=any(perms);
 claimed:=coord and exists(select 1 from public.approval_tasks a where a.entity_type=t.entity_type and a.entity_id=t.entity_id and a.task_type='dci_post_approval_coordination' and a.status='pending' and lower(trim(a.assigned_to_email))=actor);
 if tg_op='DELETE' then raise exception 'DCI task history cannot be deleted.'; end if;
 if tg_op='INSERT' then
  if new.status<>'pending' or new.completed_at is not null or new.signed_at is not null or new.signed_by is not null or new.completed_by_email is not null or new.implementation_verified_by is not null or new.implementation_verified_at is not null or new.implementation_verification_status='verified' then raise exception 'New workflow tasks must be pending.'; end if;
  if t.task_type='dci_administrative_review' and owner_ok and d.status='collaboration' and new.assigned_to_email is null and lower(trim(new.assigned_by_email))=actor and exists(select 1 from public.collaboration_threads x where x.module=t.entity_type and x.record_id=d.id and x.status='resolved') and not exists(select 1 from public.approval_tasks a where a.entity_type=t.entity_type and a.entity_id=t.entity_id and a.task_type=t.task_type and a.status='pending') then return new; end if;
  if t.task_type='dci_post_approval_coordination' and d.status='post_approval' and new.assigned_to_email is null and 'document.approve'=any(perms) and exists(select 1 from public.approval_tasks a where a.entity_type=t.entity_type and a.entity_id=t.entity_id and a.task_type='dci_formal_approval' and a.status='approved' and lower(trim(a.assigned_to_email))=actor and lower(trim(a.signed_by))=actor) and not exists(select 1 from public.approval_tasks a where a.entity_type=t.entity_type and a.entity_id=t.entity_id and a.task_type='dci_formal_approval' and a.status not in ('approved','cancelled')) and not exists(select 1 from public.approval_tasks a where a.entity_type=t.entity_type and a.entity_id=t.entity_id and a.task_type=t.task_type and a.status in ('pending','completed')) then return new; end if;
  if t.task_type='dci_post_approval_action' and claimed and d.status in ('formal_review','post_approval') and lower(trim(new.assigned_by_email))=actor and public.qualisphere_document_assignee_eligible(d.tenant_id,new.assigned_to_email,'document.view') and public.qualisphere_document_assignee_eligible(d.tenant_id,new.assigned_to_email,'document.task.complete') and exists(select 1 from public.approval_tasks a where a.entity_type=t.entity_type and a.entity_id=t.entity_id and a.task_type='dci_formal_approval' and a.status='approved') and not exists(select 1 from public.approval_tasks a where a.entity_type=t.entity_type and a.entity_id=t.entity_id and a.task_type='dci_formal_approval' and a.status not in ('approved','cancelled')) then return new; end if;
 else
  select coalesce(array_agg(key),array[]::text[]) into changed from jsonb_each(to_jsonb(new)) n where n.value is distinct from to_jsonb(old)->n.key;
  if t.task_type in ('dci_administrative_review','dci_post_approval_coordination') then
   if (t.task_type='dci_administrative_review' and d.status='administrative_review') or (t.task_type='dci_post_approval_coordination' and d.status in ('formal_review','post_approval')) then
    if coord and old.status='pending' and old.assigned_to_email is null and lower(trim(new.assigned_to_email))=actor and changed <@ array['assigned_to_email'] then return new; end if;
    if coord and old.status='pending' and lower(trim(old.assigned_to_email))=actor and new.status='completed' and lower(trim(new.completed_by_email))=actor and new.completed_at is not null and nullif(trim(new.completion_comment),'') is not null and changed <@ array['status','completed_at','completed_by_email','completion_comment'] then
     if t.task_type='dci_post_approval_coordination' and (not exists(select 1 from public.approval_tasks a where a.entity_type=t.entity_type and a.entity_id=t.entity_id and a.task_type='dci_formal_approval' and a.status='approved') or exists(select 1 from public.approval_tasks a where a.entity_type=t.entity_type and a.entity_id=t.entity_id and ((a.task_type='dci_formal_approval' and a.status not in ('approved','cancelled')) or (a.task_type='dci_post_approval_action' and a.status<>'cancelled' and (a.status<>'completed' or a.implementation_verification_status is distinct from 'verified'))))) then raise exception 'Formal approval and post-approval verification must be complete.'; end if;
     return new;
    end if;
   end if;
   if t.task_type='dci_administrative_review' and owner_ok and d.status in ('collaboration','withdrawn') and old.status='pending' and new.status='cancelled' and changed <@ array['status','comments'] then return new; end if;
  elsif d.status in ('formal_review','post_approval') then
   if 'document.task.complete'=any(perms) and old.status='pending' and lower(trim(old.assigned_to_email))=actor and new.status='completed' and lower(trim(new.completed_by_email))=actor and new.completed_at is not null and nullif(trim(new.completion_comment),'') is not null and new.implementation_verification_status='pending' and changed <@ array['status','completion_comment','completed_by_email','completed_at','implementation_verification_status'] then return new; end if;
   if claimed and old.status='completed' and old.implementation_verification_status='pending' and new.implementation_verification_status='verified' and lower(trim(new.implementation_verified_by))=actor and new.implementation_verified_at is not null and nullif(trim(new.implementation_verification_comment),'') is not null and changed <@ array['implementation_verification_status','implementation_verification_comment','implementation_verified_by','implementation_verified_at'] then return new; end if;
  end if;
 end if;
 raise exception 'DCI coordination or task completion requires the assigned authorized workflow actor.';
end $$;
create trigger trg_zz_dci_functional_coordination_task before insert or update or delete on public.approval_tasks for each row execute function public.qualisphere_guard_dci_coordination_task();

create policy dci_pdf_functional_view on public.dci_pdf_verifications as restrictive for select to authenticated using (public.qualisphere_document_can_view_tenant(tenant_id));
CREATE OR REPLACE FUNCTION public.qualisphere_guard_dci_record()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.document_change_initiations; perms text[]; actor text:=lower(trim(coalesce(auth.jwt()->>'email','')));
 owner_ok boolean; coord boolean; changed text[];
begin
 if tg_op='INSERT' then c:=new; else c:=old; end if;
 if auth.uid() is null or not public.qualisphere_document_enforcement_enabled(c.tenant_id) then
  if tg_op='DELETE' then return old; else return new; end if;
 end if;
 perms:=public.qualisphere_document_permissions(c.tenant_id);
 if not ('document.view'=any(perms)) then raise exception 'Document view permission is required.'; end if;
 if tg_op='INSERT' then
  if not (perms @> array['document.create','document.own']) then raise exception 'Document initiation and ownership permissions are required.'; end if;
  if lower(trim(coalesce(new.created_by,'')))<>actor or lower(trim(coalesce(new.owner_email,'')))<>actor
     or not public.qualisphere_document_assignee_eligible(new.tenant_id,new.owner_email,'document.own') then
   raise exception 'DCI owner must be the initiating active employee with document ownership permission.';
  end if;
  if new.status is distinct from 'draft' or new.withdrawn_at is not null or new.withdrawn_by is not null then raise exception 'New DCI must start as a draft.'; end if;
  return new;
 end if;
 if tg_op='DELETE' then raise exception 'DCI records must be withdrawn, not deleted.'; end if;
 if old.status in ('released','withdrawn') and (to_jsonb(new)-'updated_at') is distinct from (to_jsonb(old)-'updated_at') then raise exception 'Released or withdrawn DCI is read-only.'; end if;
 owner_ok:='document.own'=any(perms) and actor=lower(trim(coalesce(old.owner_email,'')));
 coord:='document.coordinate'=any(perms);
 if new.id is distinct from old.id or new.tenant_id is distinct from old.tenant_id or new.dci_number is distinct from old.dci_number
 or new.created_by is distinct from old.created_by or new.created_at is distinct from old.created_at then
   raise exception 'DCI identity cannot be modified.';
 end if;
 select coalesce(array_agg(key),array[]::text[]) into changed from jsonb_each(to_jsonb(new)-'updated_at') n
 where n.value is distinct from to_jsonb(old)->n.key;
 if cardinality(changed)=0 then return new; end if;
 if 'owner_email'=any(changed) then
  if not (owner_ok or coord) or not public.qualisphere_document_assignee_eligible(c.tenant_id,new.owner_email,'document.own')
     or not (changed <@ array['owner_email']) then raise exception 'DCI owner must be an active employee with document ownership permission; save ownership separately.'; end if;
  return new;
 end if;
 if changed && array['title','change_description','change_justification','release_strategy','originating_change_control_id'] then
  if not owner_ok or old.status<>'draft' or not (changed <@ array['title','change_description','change_justification','release_strategy','originating_change_control_id']) then
   raise exception 'Only the assigned authorized DCI owner may edit a draft package.';
  end if;
  return new;
 end if;
 -- Formal decisions must belong to the current assigned reviewer.
 if old.status='formal_review' and new.status in ('post_approval','collaboration') then
  if not ('document.approve'=any(perms)) or not exists(select 1 from public.approval_tasks a where a.entity_type='document_change_initiation' and a.entity_id=old.id and a.task_type='dci_formal_approval' and lower(trim(a.assigned_to_email))=actor and lower(trim(a.signed_by))=actor and a.signed_at is not null and a.status=case when new.status='post_approval' then 'approved' else 'rejected' end) then raise exception 'A signed assigned formal review decision is required.'; end if;
  if new.status='post_approval' and exists(select 1 from public.approval_tasks a where a.entity_type='document_change_initiation' and a.entity_id=old.id and a.task_type='dci_formal_approval' and a.status in ('pending','queued','rejected')) then raise exception 'All formal approvals must be complete.'; end if;
 end if;
 if owner_ok and old.status='collaboration' and new.status='administrative_review' and not exists(select 1 from public.collaboration_threads t where t.module='document_change_initiation' and t.record_id=old.id and t.status='resolved') then raise exception 'Resolve collaboration before formal review.'; end if;
 if owner_ok and ((old.status='draft' and new.status in ('collaboration','withdrawn'))
     or (old.status='collaboration' and new.status='administrative_review'))
 and changed <@ array['status','withdrawn_reason','withdrawn_by','withdrawn_at'] then
  if new.status='withdrawn' and (lower(trim(coalesce(new.withdrawn_by,'')))<>actor or nullif(trim(coalesce(new.withdrawn_reason,'')),'') is null) then raise exception 'Withdrawal reason and owner identity required.'; end if;
  return new;
 end if;
 if old.status='administrative_review' and new.status in ('formal_review','collaboration') then
  if not coord or not exists(select 1 from public.approval_tasks a where a.entity_type='document_change_initiation' and a.entity_id=old.id and a.task_type='dci_administrative_review' and a.status='completed' and lower(trim(a.assigned_to_email))=actor and lower(trim(a.completed_by_email))=actor) then raise exception 'Assigned administrative check must be completed.'; end if;
  if new.status='formal_review' and (not exists(select 1 from public.approval_tasks a where a.entity_type='document_change_initiation' and a.entity_id=old.id and a.task_type='dci_formal_approval' and a.status='pending') or exists(select 1 from public.approval_tasks a where a.entity_type='document_change_initiation' and a.entity_id=old.id and a.task_type='dci_formal_approval' and a.status='queued')) then raise exception 'Release queued formal approvers before moving to formal review.'; end if;
 end if;
 if new.status='release_ready' and old.status<>new.status then
  if not coord or not exists(select 1 from public.approval_tasks a where a.entity_type='document_change_initiation' and a.entity_id=old.id and a.task_type='dci_post_approval_coordination' and a.status='completed' and lower(trim(a.assigned_to_email))=actor and lower(trim(a.completed_by_email))=actor) or not exists(select 1 from public.approval_tasks a where a.entity_type='document_change_initiation' and a.entity_id=old.id and a.task_type='dci_formal_approval' and a.status='approved') or exists(select 1 from public.approval_tasks a where a.entity_type='document_change_initiation' and a.entity_id=old.id and ((a.task_type='dci_formal_approval' and a.status not in ('approved','cancelled')) or (a.task_type='dci_post_approval_action' and a.status<>'cancelled' and (a.status<>'completed' or a.implementation_verification_status is distinct from 'verified')))) then raise exception 'Authorized coordinator closure and all verified activities are required.'; end if;
 end if;
 if changed <@ array['status'] and
   ((coord and ((old.status='administrative_review' and new.status in ('formal_review','collaboration'))
      or (old.status in ('formal_review','post_approval') and new.status='release_ready') or (old.status='release_ready' and new.status='released')))
    or ('document.approve'=any(perms) and old.status='formal_review' and new.status in ('post_approval','collaboration'))) then return new; end if;
 raise exception 'Only the authorized assigned workflow actor may modify this DCI.';
end $function$;

-- SECURITY INVOKER intentionally distinguishes direct authenticated table writes
-- from the existing transactional release RPC (security definer).
create or replace function public.qualisphere_guard_dci_direct_release()
returns trigger language plpgsql security invoker set search_path='' as $$
declare changed text[]; d_status text;
begin
 if current_user not in ('authenticated','anon') or not public.qualisphere_document_enforcement_enabled(old.tenant_id) then return new; end if;
 if tg_table_name='document_change_initiations' then
  if new.status='released' and old.status is distinct from new.status then raise exception 'Use the coordinated release action.'; end if;
 else
  select coalesce(array_agg(key),array[]::text[]) into changed from jsonb_each(to_jsonb(new)-'updated_at') n where n.value is distinct from to_jsonb(old)->n.key;
  if old.dci_id is not null then
   select status into d_status from public.document_change_initiations where id=old.dci_id;
   if changed && array['status','effective_date','controlled_copy_file_name','controlled_copy_file_path','controlled_copy_file_url','controlled_copy_generated_at','controlled_copy_generated_by','release_approved_at','release_approved_by','superseded_by_document_id'] then raise exception 'Use the coordinated release action for DCI documents.'; end if;
   if changed && array['release_pdf_file_name','release_pdf_file_path','release_pdf_file_url'] then
    if d_status is distinct from 'release_ready' or not public.qualisphere_can_coordinate_module(old.tenant_id,'controlled_documents') or not (changed <@ array['release_pdf_file_name','release_pdf_file_path','release_pdf_file_url']) then raise exception 'Only authorized Document Control may prepare the final PDF at release readiness.'; end if;
   end if;
  end if;
 end if;
 return new;
end $$;
create trigger trg_zz_dci_direct_release before update on public.document_change_initiations for each row execute function public.qualisphere_guard_dci_direct_release();
create trigger trg_zz_dci_document_direct_release before update on public.controlled_documents for each row execute function public.qualisphere_guard_dci_direct_release();
commit;