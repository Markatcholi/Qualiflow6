-- Consistent electronic signature confirmation on all internal V2 SCAR phases.
-- Does not modify ownership, authorization, supplier access, deadlines, existing
-- signed records, notifications or state transitions. The existing routines
-- remain authoritative, but their former employee-callable signatures are revoked.
begin;

create function qualisphere_supplier_portal.scar_validate_internal_signature(
 p_signature_email text,p_signature_date date,p_signature_timezone text,p_attested boolean)
returns text language plpgsql security invoker set search_path='' as $$
declare actor text;
begin
 select lower(trim(u.email)) into actor from auth.users u where u.id=auth.uid();
 if actor is null or actor='' or lower(trim(p_signature_email)) is distinct from actor or p_attested is distinct from true then
  raise exception 'Confirm your signed-in employee email and electronic signature.' using errcode='42501';
 end if;
 if p_signature_date is null or not isfinite(p_signature_date)
 or p_signature_timezone is null or length(p_signature_timezone)>100
 or not exists(select 1 from pg_catalog.pg_timezone_names z where z.name=p_signature_timezone) then
  raise exception 'Select the current approval date and a valid signing time zone.' using errcode='22023';
 end if;
 -- Use the trusted transaction clock. The signer selects the current civil
 -- date, not an effective date or a backdated actual signature timestamp.
 if p_signature_date is distinct from pg_catalog.timezone(p_signature_timezone,now())::date then
  raise exception 'Approval date must be today in the signing time zone.' using errcode='22023';
 end if;
 return actor;
end $$;
revoke all on function qualisphere_supplier_portal.scar_validate_internal_signature(text,date,text,boolean) from public,anon,authenticated,service_role;

-- Record the explicit confirmation in the same transaction as the immutable
-- decision. This audit-only event is not a workflow or notification event.
create function qualisphere_supplier_portal.scar_record_internal_signature(
 p_tenant_id uuid,p_scar_id uuid,p_actor text,p_action text,p_reference uuid,
 p_signature_date date,p_signature_timezone text,p_result jsonb)
returns void language sql security invoker set search_path='' as $$
 insert into qualisphere_supplier_portal.portal_events(scar_id,tenant_id,actor,event_type,details)
 values(p_scar_id,p_tenant_id,p_actor,'v2_internal_signature_confirmed',
 jsonb_build_object('action',p_action,'reference_id',p_reference,'approval_date',p_signature_date,
  'signing_timezone',p_signature_timezone,'signed_at',now(),'result',p_result))
$$;
revoke all on function qualisphere_supplier_portal.scar_record_internal_signature(uuid,uuid,text,text,uuid,date,text,jsonb) from public,anon,authenticated,service_role;

-- Preserve the existing exact workflow/permission checks inside the original routine.
revoke all on function public.qualisphere_scar_review_v2_response(uuid,uuid,uuid,text,date,text,text,boolean) from public,anon,authenticated,service_role;
create function public.qualisphere_scar_review_v2_response(
 p_tenant_id uuid,p_scar_id uuid,p_submission_id uuid,p_decision text,p_next_due_date date,p_supplier_feedback text,p_internal_notes text,p_attested boolean,p_signature_email text,p_signature_date date,p_signature_timezone text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare actor text; result jsonb;
begin
 actor:=qualisphere_supplier_portal.scar_validate_internal_signature(p_signature_email,p_signature_date,p_signature_timezone,p_attested);
 result:=public.qualisphere_scar_review_v2_response(p_tenant_id,p_scar_id,p_submission_id,p_decision,p_next_due_date,p_supplier_feedback,p_internal_notes,p_attested);
 perform qualisphere_supplier_portal.scar_record_internal_signature(p_tenant_id,p_scar_id,actor,'response_review',p_submission_id,p_signature_date,p_signature_timezone,result);
 return result;
end $$;
revoke all on function public.qualisphere_scar_review_v2_response(uuid,uuid,uuid,text,date,text,text,boolean,text,date,text) from public,anon,authenticated,service_role;
grant execute on function public.qualisphere_scar_review_v2_response(uuid,uuid,uuid,text,date,text,text,boolean,text,date,text) to authenticated;

-- Preserve the existing exact workflow/permission checks inside the original routine.
revoke all on function public.qualisphere_scar_sign_v2_effectiveness_agreement(uuid,uuid,uuid,integer,uuid,jsonb,text,text,boolean) from public,anon,authenticated,service_role;
create function public.qualisphere_scar_sign_v2_effectiveness_agreement(
 p_tenant_id uuid,p_scar_id uuid,p_proposal_id uuid,p_version integer,p_previous_agreement_id uuid,p_protocol jsonb,p_owner_summary text,p_internal_notes text,p_attested boolean,p_signature_email text,p_signature_date date,p_signature_timezone text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare actor text; result jsonb;
begin
 actor:=qualisphere_supplier_portal.scar_validate_internal_signature(p_signature_email,p_signature_date,p_signature_timezone,p_attested);
 result:=public.qualisphere_scar_sign_v2_effectiveness_agreement(p_tenant_id,p_scar_id,p_proposal_id,p_version,p_previous_agreement_id,p_protocol,p_owner_summary,p_internal_notes,p_attested);
 perform qualisphere_supplier_portal.scar_record_internal_signature(p_tenant_id,p_scar_id,actor,'effectiveness_agreement',p_proposal_id,p_signature_date,p_signature_timezone,result);
 return result;
end $$;
revoke all on function public.qualisphere_scar_sign_v2_effectiveness_agreement(uuid,uuid,uuid,integer,uuid,jsonb,text,text,boolean,text,date,text) from public,anon,authenticated,service_role;
grant execute on function public.qualisphere_scar_sign_v2_effectiveness_agreement(uuid,uuid,uuid,integer,uuid,jsonb,text,text,boolean,text,date,text) to authenticated;

-- Preserve the existing exact workflow/permission checks inside the original routine.
revoke all on function public.qualisphere_scar_review_v2_implementation(uuid,uuid,uuid,text,text,date,text,text,boolean) from public,anon,authenticated,service_role;
create function public.qualisphere_scar_review_v2_implementation(
 p_tenant_id uuid,p_scar_id uuid,p_submission_id uuid,p_decision text,p_return_to text,p_next_due_date date,p_supplier_feedback text,p_internal_notes text,p_attested boolean,p_signature_email text,p_signature_date date,p_signature_timezone text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare actor text; result jsonb;
begin
 actor:=qualisphere_supplier_portal.scar_validate_internal_signature(p_signature_email,p_signature_date,p_signature_timezone,p_attested);
 result:=public.qualisphere_scar_review_v2_implementation(p_tenant_id,p_scar_id,p_submission_id,p_decision,p_return_to,p_next_due_date,p_supplier_feedback,p_internal_notes,p_attested);
 perform qualisphere_supplier_portal.scar_record_internal_signature(p_tenant_id,p_scar_id,actor,'implementation_review',p_submission_id,p_signature_date,p_signature_timezone,result);
 return result;
end $$;
revoke all on function public.qualisphere_scar_review_v2_implementation(uuid,uuid,uuid,text,text,date,text,text,boolean,text,date,text) from public,anon,authenticated,service_role;
grant execute on function public.qualisphere_scar_review_v2_implementation(uuid,uuid,uuid,text,text,date,text,text,boolean,text,date,text) to authenticated;

-- Preserve the existing exact workflow/permission checks inside the original routine.
revoke all on function public.qualisphere_scar_complete_v2_effectiveness(uuid,uuid,integer,uuid,uuid,date,text,text,text,text,text,text,text,date,text,text,boolean) from public,anon,authenticated,service_role;
create function public.qualisphere_scar_complete_v2_effectiveness(
 p_tenant_id uuid,p_scar_id uuid,p_cycle integer,p_agreement_id uuid,p_supplier_result_id uuid,p_verified_on date,p_supplier_result_review text,p_customer_outcome text,p_customer_findings text,p_customer_evidence_reference text,p_customer_na_reason text,p_outcome text,p_return_to text,p_revised_due_date date,p_supplier_feedback text,p_signature_email text,p_attested boolean,p_signature_date date,p_signature_timezone text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare actor text; result jsonb;
begin
 actor:=qualisphere_supplier_portal.scar_validate_internal_signature(p_signature_email,p_signature_date,p_signature_timezone,p_attested);
 result:=public.qualisphere_scar_complete_v2_effectiveness(p_tenant_id,p_scar_id,p_cycle,p_agreement_id,p_supplier_result_id,p_verified_on,p_supplier_result_review,p_customer_outcome,p_customer_findings,p_customer_evidence_reference,p_customer_na_reason,p_outcome,p_return_to,p_revised_due_date,p_supplier_feedback,p_signature_email,p_attested);
 perform qualisphere_supplier_portal.scar_record_internal_signature(p_tenant_id,p_scar_id,actor,'effectiveness_verification',p_supplier_result_id,p_signature_date,p_signature_timezone,result);
 return result;
end $$;
revoke all on function public.qualisphere_scar_complete_v2_effectiveness(uuid,uuid,integer,uuid,uuid,date,text,text,text,text,text,text,text,date,text,text,boolean,date,text) from public,anon,authenticated,service_role;
grant execute on function public.qualisphere_scar_complete_v2_effectiveness(uuid,uuid,integer,uuid,uuid,date,text,text,text,text,text,text,text,date,text,text,boolean,date,text) to authenticated;

-- Preserve the existing exact workflow/permission checks inside the original routine.
revoke all on function public.qualisphere_scar_decide_v2_closure(uuid,uuid,integer,uuid,text,text,text,text,date,text,boolean) from public,anon,authenticated,service_role;
create function public.qualisphere_scar_decide_v2_closure(
 p_tenant_id uuid,p_scar_id uuid,p_cycle integer,p_verification_id uuid,p_decision text,p_comments text,p_return_to text,p_supplier_feedback text,p_revised_due_date date,p_signature_email text,p_attested boolean,p_signature_date date,p_signature_timezone text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare actor text; result jsonb;
begin
 actor:=qualisphere_supplier_portal.scar_validate_internal_signature(p_signature_email,p_signature_date,p_signature_timezone,p_attested);
 result:=public.qualisphere_scar_decide_v2_closure(p_tenant_id,p_scar_id,p_cycle,p_verification_id,p_decision,p_comments,p_return_to,p_supplier_feedback,p_revised_due_date,p_signature_email,p_attested);
 perform qualisphere_supplier_portal.scar_record_internal_signature(p_tenant_id,p_scar_id,actor,'closure_decision',p_verification_id,p_signature_date,p_signature_timezone,result);
 return result;
end $$;
revoke all on function public.qualisphere_scar_decide_v2_closure(uuid,uuid,integer,uuid,text,text,text,text,date,text,boolean,date,text) from public,anon,authenticated,service_role;
grant execute on function public.qualisphere_scar_decide_v2_closure(uuid,uuid,integer,uuid,text,text,text,text,date,text,boolean,date,text) to authenticated;

commit;
