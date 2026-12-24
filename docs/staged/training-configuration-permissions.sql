-- Training configuration permissions. Keep existing behavior until final activation.
create or replace function public.qualisphere_training_can(p_tenant uuid,p_permission text)
returns boolean language sql stable security definer set search_path=''
as $$
 select coalesce(auth.uid() is not null and p_permission in ('training.view','training.assign','training.record','training.configure') and
 case when public.qualisphere_training_enforcement_enabled(p_tenant)
 then public.qualisphere_training_permissions(p_tenant) @> array['training.view',p_permission]
 else public.qualisphere_training_is_coordinator(p_tenant) end,false)
$$;
revoke all on function public.qualisphere_training_can(uuid,text) from public,anon;
grant execute on function public.qualisphere_training_can(uuid,text) to authenticated;

create or replace function public.qualisphere_training_config_write_allowed(p_tenant uuid)
returns boolean language sql stable security definer set search_path=''
as $$ select auth.uid() is not null and (not public.qualisphere_training_enforcement_enabled(p_tenant) or public.qualisphere_training_can(p_tenant,'training.configure')) $$;
revoke all on function public.qualisphere_training_config_write_allowed(uuid) from public,anon;
grant execute on function public.qualisphere_training_config_write_allowed(uuid) to authenticated;

CREATE OR REPLACE FUNCTION public.qualisphere_save_training_matrix_audience(p_document_number text, p_targets jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO 'public', 'auth'
AS $function$
DECLARE v_tenant uuid; target record;
BEGIN
 v_tenant:=public.qualisphere_resolve_training_tenant();
 IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.qualisphere_training_can(v_tenant,'training.configure') THEN RAISE EXCEPTION 'Training configuration permission required'; END IF;
 IF nullif(btrim(p_document_number),'') IS NULL OR jsonb_typeof(p_targets)<>'array' OR p_targets IS NULL OR jsonb_array_length(p_targets)>1000 THEN RAISE EXCEPTION 'A procedure and valid audience are required'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.controlled_documents WHERE tenant_id=v_tenant AND lower(btrim(document_number))=lower(btrim(p_document_number))) THEN RAISE EXCEPTION 'Procedure is not in this company'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(v_tenant::text||':matrix:'||lower(btrim(p_document_number)),0));
 -- Disable old mappings instead of deleting them; only active requirements drive assignment.
 UPDATE public.training_matrix SET required_training=false WHERE tenant_id=v_tenant AND lower(btrim(document_number))=lower(btrim(p_document_number));
 FOR target IN SELECT DISTINCT nullif(btrim(x.department),'') AS department,nullif(btrim(x.role_name),'') AS role_name FROM jsonb_to_recordset(p_targets) AS x(department text,role_name text) LOOP
  UPDATE public.training_matrix SET required_training=true,effectiveness_required=false WHERE tenant_id=v_tenant AND lower(btrim(document_number))=lower(btrim(p_document_number)) AND lower(coalesce(btrim(department),''))=lower(coalesce(target.department,'')) AND lower(coalesce(btrim(role_name),''))=lower(coalesce(target.role_name,''));
  IF NOT FOUND THEN INSERT INTO public.training_matrix(tenant_id,document_number,department,role_name,required_training,effectiveness_required) VALUES(v_tenant,btrim(p_document_number),target.department,target.role_name,true,false); END IF;
 END LOOP;
END;
$function$;

CREATE OR REPLACE FUNCTION public.qualisphere_save_training_method(p_tenant uuid, p_id uuid, p_label text, p_release_blocking boolean, p_acknowledgement_required boolean, p_evidence_required boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'auth'
AS $function$
DECLARE old_method public.training_methods%ROWTYPE; new_id uuid; versioned boolean:=false; used boolean:=false;
BEGIN
 IF auth.uid() IS NULL OR NOT coalesce(public.qualisphere_training_can(p_tenant,'training.configure'),false) THEN RAISE EXCEPTION 'Training configuration permission required'; END IF;
 IF nullif(btrim(p_label),'') IS NULL THEN RAISE EXCEPTION 'Training method name is required'; END IF;
 IF p_release_blocking IS NULL OR p_acknowledgement_required IS NULL OR p_evidence_required IS NULL OR NOT(p_acknowledgement_required OR p_evidence_required) THEN RAISE EXCEPTION 'Choose acknowledgement, completion evidence, or both'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_tenant::text||':training_methods',0));
 IF EXISTS(SELECT 1 FROM public.training_methods WHERE tenant_id=p_tenant AND is_active=true AND lower(btrim(label))=lower(btrim(p_label)) AND (p_id IS NULL OR id<>p_id)) THEN RAISE EXCEPTION 'An active method already uses this name. Edit that method or use a different name.'; END IF;
 IF p_id IS NOT NULL THEN
  SELECT * INTO old_method FROM public.training_methods WHERE tenant_id=p_tenant AND id=p_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Training method not found in this company'; END IF;
  LOCK TABLE public.training_assignments,public.document_training_requirements IN SHARE MODE;
  used:=EXISTS(SELECT 1 FROM public.training_assignments WHERE training_method_id=p_id) OR EXISTS(SELECT 1 FROM public.document_training_requirements WHERE training_method_id=p_id);
  versioned:=used AND (p_release_blocking,p_acknowledgement_required,p_evidence_required) IS DISTINCT FROM (old_method.release_blocking,old_method.acknowledgement_required,old_method.evidence_required);
  IF NOT versioned THEN
   UPDATE public.training_methods SET label=btrim(p_label),release_blocking=p_release_blocking,acknowledgement_required=p_acknowledgement_required,evidence_required=p_evidence_required,updated_at=now() WHERE tenant_id=p_tenant AND id=p_id;
   RETURN jsonb_build_object('id',p_id,'versioned',false);
  END IF;
  UPDATE public.training_methods SET is_active=false,updated_at=now() WHERE tenant_id=p_tenant AND id=p_id;
 END IF;
 new_id:=gen_random_uuid();
 INSERT INTO public.training_methods(id,tenant_id,code,label,release_blocking,acknowledgement_required,evidence_required,is_active)
 VALUES(new_id,p_tenant,'METHOD_'||replace(new_id::text,'-',''),btrim(p_label),p_release_blocking,p_acknowledgement_required,p_evidence_required,true);
 RETURN jsonb_build_object('id',new_id,'versioned',versioned);
END;
$function$;

alter policy training_methods_coordinator_delete_guard on public.training_methods using (public.qualisphere_training_can(tenant_id,'training.configure')) ;
alter policy training_methods_coordinator_insert_guard on public.training_methods with check (public.qualisphere_training_can(tenant_id,'training.configure'));
alter policy training_methods_coordinator_update_guard on public.training_methods using (public.qualisphere_training_can(tenant_id,'training.configure')) with check (public.qualisphere_training_can(tenant_id,'training.configure'));
alter policy training_matrix_coordinator_insert on public.training_matrix with check (tenant_id=public.qualisphere_resolve_training_tenant() and public.qualisphere_training_can(tenant_id,'training.configure'));
alter policy training_matrix_coordinator_update on public.training_matrix using (tenant_id=public.qualisphere_resolve_training_tenant() and public.qualisphere_training_can(tenant_id,'training.configure')) with check (tenant_id=public.qualisphere_resolve_training_tenant() and public.qualisphere_training_can(tenant_id,'training.configure'));
alter policy training_settings_coordinator_insert on public.training_compliance_settings with check (tenant_id=public.qualisphere_resolve_training_tenant() and public.qualisphere_training_can(tenant_id,'training.configure'));
alter policy training_settings_coordinator_select on public.training_compliance_settings using (tenant_id=public.qualisphere_resolve_training_tenant() and public.qualisphere_training_can(tenant_id,'training.configure')) ;
alter policy training_settings_coordinator_update on public.training_compliance_settings using (tenant_id=public.qualisphere_resolve_training_tenant() and public.qualisphere_training_can(tenant_id,'training.configure')) with check (tenant_id=public.qualisphere_resolve_training_tenant() and public.qualisphere_training_can(tenant_id,'training.configure'));
create policy training_groups_functional_config_insert on public.training_groups as restrictive for insert to authenticated with check (public.qualisphere_training_config_write_allowed(tenant_id));
create policy training_groups_functional_config_update on public.training_groups as restrictive for update to authenticated using (public.qualisphere_training_config_write_allowed(tenant_id)) with check (public.qualisphere_training_config_write_allowed(tenant_id));
create policy training_groups_functional_config_delete on public.training_groups as restrictive for delete to authenticated using (public.qualisphere_training_config_write_allowed(tenant_id)) ;
create policy training_group_members_functional_config_insert on public.training_group_members as restrictive for insert to authenticated with check (public.qualisphere_training_config_write_allowed(tenant_id));
create policy training_group_members_functional_config_update on public.training_group_members as restrictive for update to authenticated using (public.qualisphere_training_config_write_allowed(tenant_id)) with check (public.qualisphere_training_config_write_allowed(tenant_id));
create policy training_group_members_functional_config_delete on public.training_group_members as restrictive for delete to authenticated using (public.qualisphere_training_config_write_allowed(tenant_id)) ;
create policy training_retraining_rules_functional_config_insert on public.training_retraining_rules as restrictive for insert to authenticated with check (public.qualisphere_training_config_write_allowed(tenant_id));
create policy training_retraining_rules_functional_config_update on public.training_retraining_rules as restrictive for update to authenticated using (public.qualisphere_training_config_write_allowed(tenant_id)) with check (public.qualisphere_training_config_write_allowed(tenant_id));
create policy training_retraining_rules_functional_config_delete on public.training_retraining_rules as restrictive for delete to authenticated using (public.qualisphere_training_config_write_allowed(tenant_id)) ;
