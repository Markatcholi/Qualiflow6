-- Disputes require only acknowledgement, rationale and signature; no acceptance
-- commitments. New writes only; no changes to issued cases, signed history,
-- supplier access, existing deadlines, review authority or notification rules.
begin;
create or replace function public.qualisphere_supplier_write_v2_response(p_session_digest text,p_phase text,p_cycle integer,p_response jsonb,p_submit boolean,p_signer_name text,p_attested boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare x record; c qualisphere_supplier_portal.scar_cases; fields text[]; field text;
 cleaned jsonb:='{}'::jsonb; value text; due date; proposed date; signer text:=nullif(trim(p_signer_name),''); sid uuid; next_stage text;
begin
 select * into x from qualisphere_supplier_portal.lock_response_context(p_session_digest);
 select * into c from qualisphere_supplier_portal.scar_cases where scar_id=x.out_scar and tenant_id=x.out_tenant;
 if not qualisphere_supplier_portal.v2_response_editable(c.scar_id,c.tenant_id,p_phase,p_cycle) then
  raise exception 'Response is no longer editable. Refresh the SCAR.' using errcode='55000'; end if;
 if p_phase='initial_response' then
  fields:=array['supplier_decision','supplier_owner_name','supplier_owner_email','dispute_rationale','containment','immediate_correction','affected_scope']; due:=c.initial_response_due_date; next_stage:='v2_initial_review';
 elsif p_phase='investigation' then
  fields:=array['investigation','root_cause','corrective_actions','proposed_completion_date']; due:=c.investigation_due_date; next_stage:='v2_investigation_review';
 else raise exception 'Unknown response phase.' using errcode='22023'; end if;
 if p_submit is null or p_response is null or jsonb_typeof(p_response)<>'object' or octet_length(p_response::text)>50000
 or exists(select 1 from jsonb_object_keys(p_response) k(key) where not(key=any(fields))) then
  raise exception 'Valid response fields required.' using errcode='22023'; end if;
 foreach field in array fields loop
  if p_response ? field and jsonb_typeof(p_response->field)<>'string' then raise exception 'Response fields must be text.' using errcode='22023'; end if;
  value:=trim(coalesce(p_response->>field,''));
  if length(value)>6000 or (p_submit and p_phase='investigation' and value='') then raise exception 'Complete required response fields.' using errcode='22023'; end if;
  cleaned:=cleaned||jsonb_build_object(field,value);
 end loop;
 if p_phase='initial_response' then
  if cleaned->>'supplier_decision' not in ('','accepted','disputed') then
   raise exception 'Valid supplier decision required.' using errcode='22023';end if;
  if cleaned->>'supplier_decision'='disputed' then
   -- Do not require or record acceptance-only details for a dispute. Existing
   -- signed responses are untouched; this applies only to new writes.
   cleaned:=cleaned||jsonb_build_object('supplier_owner_name','','supplier_owner_email','','containment','','immediate_correction','','affected_scope','');
  else
   if length(cleaned->>'supplier_owner_name')>200 or length(cleaned->>'supplier_owner_email')>254
    or (cleaned->>'supplier_owner_email'<>'' and cleaned->>'supplier_owner_email' !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$') then
    raise exception 'Valid supplier owner contact required.' using errcode='22023';end if;
   cleaned:=jsonb_set(cleaned,'{supplier_owner_email}',to_jsonb(lower(cleaned->>'supplier_owner_email')));
   if cleaned->>'supplier_decision'='accepted' then cleaned:=jsonb_set(cleaned,'{dispute_rationale}','""'::jsonb);end if;
  end if;
  if p_submit and (cleaned->>'supplier_decision'=''
    or (cleaned->>'supplier_decision'='disputed' and cleaned->>'dispute_rationale'='')
    or (cleaned->>'supplier_decision'='accepted' and (cleaned->>'supplier_owner_name'='' or cleaned->>'supplier_owner_email'=''
     or cleaned->>'containment'='' or cleaned->>'immediate_correction'='' or cleaned->>'affected_scope'=''))) then
   raise exception 'Complete the accepted response or the dispute rationale.' using errcode='22023';end if;
 end if;
 if p_phase='investigation' and cleaned->>'proposed_completion_date'<>'' then
  if (cleaned->>'proposed_completion_date') !~ '^\d{4}-\d{2}-\d{2}$' then raise exception 'Valid proposed completion date required.' using errcode='22023'; end if;
  proposed:=(cleaned->>'proposed_completion_date')::date;
  if p_submit and proposed<current_date then raise exception 'Proposed completion date must be current or future.' using errcode='22023'; end if;
 end if;
 if not p_submit then
  insert into qualisphere_supplier_portal.supplier_drafts(scar_id,tenant_id,grant_id,phase,cycle,response,updated_at)
  values(c.scar_id,c.tenant_id,x.out_grant,p_phase,p_cycle,cleaned,now())
  on conflict(scar_id,phase,cycle) do update set grant_id=excluded.grant_id,response=excluded.response,updated_at=excluded.updated_at
  where supplier_drafts.tenant_id=excluded.tenant_id;
  return jsonb_build_object('saved',true,'stage',c.stage,'cycle',p_cycle);
 end if;
 if p_attested is distinct from true or signer is null or length(signer)>200 then
  raise exception 'Signer name and electronic signature confirmation required.' using errcode='22023'; end if;
 -- Late responses are allowed. Preserve the due date in the signed record.
 -- Existing triggers serialize evidence, reject incomplete uploads and link
 -- ready attachments to the immutable snapshot in this same transaction.
 insert into qualisphere_supplier_portal.supplier_submissions(scar_id,tenant_id,grant_id,phase,cycle,response_snapshot,signed_by,signer_name,signature_meaning,response_due_date)
 values(c.scar_id,c.tenant_id,x.out_grant,p_phase,p_cycle,cleaned,x.out_email,signer,
 case when p_phase='initial_response' and cleaned->>'supplier_decision'='disputed' then 'Electronically dispute SCAR with documented justification' when p_phase='initial_response' then 'Accept SCAR and submit initial supplier response' else 'Submit investigation and corrective action proposal' end,due) returning id into sid;
 delete from qualisphere_supplier_portal.supplier_drafts where scar_id=c.scar_id and tenant_id=c.tenant_id and grant_id=x.out_grant and phase=p_phase and cycle=p_cycle;
 update qualisphere_supplier_portal.scar_cases set stage=next_stage where scar_id=c.scar_id and tenant_id=c.tenant_id;
 insert into qualisphere_supplier_portal.portal_events(scar_id,tenant_id,actor,event_type,details)
 values(c.scar_id,c.tenant_id,x.out_email,'v2_'||p_phase||'_submitted',jsonb_build_object('submission_id',sid,'cycle',p_cycle,'due_date',due));
 return jsonb_build_object('saved',true,'stage',next_stage,'cycle',p_cycle,'submission_id',sid);
end $$;
revoke all on function public.qualisphere_supplier_write_v2_response(text,text,integer,jsonb,boolean,text,boolean) from public,anon,authenticated,service_role;
grant execute on function public.qualisphere_supplier_write_v2_response(text,text,integer,jsonb,boolean,text,boolean) to service_role;
commit;
