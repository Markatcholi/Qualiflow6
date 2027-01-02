-- Internal tenant only: test all six actual approval phases using a synthetic
-- SCAR, including invalid input, permission checks, exact audit, and rollback.
-- No mail dispatch or storage API calls. Evidence metadata is synthetic and
-- cannot survive the transaction.
DO $accept$
declare
 t uuid; own_id uuid; own_email text; sp uuid; claims text; s uuid; g uuid; email text; invite text; sess text;
 sid uuid; aid uuid; vid uuid; eid uuid; reply jsonb; protocol jsonb; stmt text; expected text; before_stage text;
 cases_before bigint; counter_before bigint; events_before bigint; checks int:=0; n int; phase int; date_today date;
begin
 select ten.id into strict t from public.tenants ten join qualisphere_supplier_portal.scar_v2_activation act on act.tenant_id=ten.id
 where ten.is_internal and ten.status='active';
 select c.owner_email,u.id into strict own_email,own_id from qualisphere_supplier_portal.scar_cases c
 join public.scars p on p.id=c.scar_id and p.tenant_id=c.tenant_id join auth.users u on lower(u.email)=c.owner_email
 where c.tenant_id=t and p.scar_number='SCAR0000008';
 claims:=jsonb_build_object('sub',own_id,'email',own_email,'role','authenticated')::text;
 select count(*) into cases_before from public.scars where tenant_id=t;
 select last_number into strict counter_before from public.scar_tenant_number_counters where tenant_id=t;
 select count(*) into events_before from qualisphere_supplier_portal.portal_events where tenant_id=t;
 begin
  perform set_config('TimeZone','UTC',true);date_today:=current_date;
  perform set_config('request.jwt.claim.sub',own_id::text,true);
  perform set_config('request.jwt.claims',claims,true);perform set_config('request.jwt.claim',claims,true);
  if auth.uid() is distinct from own_id or not (public.qualisphere_scar_permissions(t) @> array['scar.view','scar.create','scar.own','scar.issue','scar.review','scar.verify','scar.approve']::text[]) then raise exception 'Eligible internal tester required';end if;
  -- All five new endpoints are callable only by authenticated employees.
  -- Former overloads cannot be invoked by authenticated, anon, or service_role.
  select count(*) into n from pg_proc p join pg_namespace ns on ns.oid=p.pronamespace
  where ns.nspname='public' and p.proname in ('qualisphere_scar_review_v2_response','qualisphere_scar_sign_v2_effectiveness_agreement','qualisphere_scar_review_v2_implementation','qualisphere_scar_complete_v2_effectiveness','qualisphere_scar_decide_v2_closure')
   and p.proargnames @> array['p_signature_email','p_signature_date','p_signature_timezone']::text[]
   and has_function_privilege('authenticated',p.oid,'EXECUTE') and not has_function_privilege('anon',p.oid,'EXECUTE') and not has_function_privilege('service_role',p.oid,'EXECUTE');
  if n<>5 then raise exception 'New signature RPC privileges incorrect: %',n;end if;
  select count(*) into n from pg_proc p join pg_namespace ns on ns.oid=p.pronamespace
  where ns.nspname='public' and p.proname in ('qualisphere_scar_review_v2_response','qualisphere_scar_sign_v2_effectiveness_agreement','qualisphere_scar_review_v2_implementation','qualisphere_scar_complete_v2_effectiveness','qualisphere_scar_decide_v2_closure')
   and not (p.proargnames @> array['p_signature_date']::text[])
   and not has_function_privilege('authenticated',p.oid,'EXECUTE') and not has_function_privilege('anon',p.oid,'EXECUTE') and not has_function_privilege('service_role',p.oid,'EXECUTE');
  if n<>5 then raise exception 'Earlier RPC signatures still available or missing: %',n;end if;
  checks:=checks+1;
  select id into strict sp from public.suppliers where tenant_id=t and supplier_status='approved' limit 1;
  email:='scar-signature-rollback-'||replace(gen_random_uuid()::text,'-','')||'@example.invalid';
  invite:=replace(gen_random_uuid()::text,'-','')||replace(gen_random_uuid()::text,'-','');
  sess:=replace(gen_random_uuid()::text,'-','')||replace(gen_random_uuid()::text,'-','');
  insert into public.scars(tenant_id,supplier_id,title,description,issue_summary,issue_description,severity,risk_level,status)
   values(t,sp,'ROLLBACK signature test','ROLLBACK ONLY','ROLLBACK ONLY','ROLLBACK ONLY','major','medium','draft') returning id into s;
  perform public.qualisphere_scar_assign_owner(t,s,own_email);
  reply:=public.qualisphere_scar_prepare_invitation(t,s,own_email,email,'Test Supplier Contact',date_today+7,invite);
  if reply->>'stage' is distinct from 'v2_initial_pending' or public.qualisphere_supplier_exchange(invite,sess) is distinct from true then raise exception 'Fixture initiation failed';end if;
  select id into strict g from qualisphere_supplier_portal.recipient_grants where scar_id=s and tenant_id=t and revoked_at is null;
  for phase in 1..6 loop
   if phase=1 then
    reply:=public.qualisphere_supplier_write_v2_response(sess,'initial_response',1,jsonb_build_object('supplier_decision','accepted','supplier_owner_name','Fixture SQE','supplier_owner_email','sqe@example.invalid','containment','Hold stock','immediate_correction','Sort test lot','affected_scope','Fixture lot'),true,'Fixture Supplier Contact',true);
    sid:=(reply->>'submission_id')::uuid;
    stmt:=format('select public.qualisphere_scar_review_v2_response(%L::uuid,%L::uuid,%L::uuid,%L,%L::date,null,null,$4,$1,$2,$3)',t,s,sid,'accepted',date_today+14);
    expected:='v2_investigation_pending';
   elsif phase=2 then
    reply:=public.qualisphere_supplier_write_v2_response(sess,'investigation',1,jsonb_build_object('investigation','Fixture investigation','root_cause','Fixture cause','corrective_actions','Fixture action','proposed_completion_date',(date_today+21)::text),true,'Fixture Supplier Contact',true);
    sid:=(reply->>'submission_id')::uuid;
    stmt:=format('select public.qualisphere_scar_review_v2_response(%L::uuid,%L::uuid,%L::uuid,%L,%L::date,null,null,$4,$1,$2,$3)',t,s,sid,'accepted',date_today+21);
    expected:='v2_effectiveness_proposal_pending';
   elsif phase=3 then
    protocol:=jsonb_build_object('supplier_method','Fixture monitor','supplier_criteria','Zero repeat defect','supplier_scope','Fixture lot','supplier_evidence','Fixture inspection evidence','check_due_date',(date_today+30)::text);
    reply:=public.qualisphere_supplier_write_v2_effectiveness_proposal(sess,1,protocol,true,'Fixture Supplier Contact',true);
    sid:=(reply->>'submission_id')::uuid;
    protocol:=protocol||jsonb_build_object('customer_required',false,'customer_na_reason','Fixture only: customer-side check not applicable');
    stmt:=format('select public.qualisphere_scar_sign_v2_effectiveness_agreement(%L::uuid,%L::uuid,%L::uuid,1,null,%L::jsonb,null,null,$4,$1,$2,$3)',t,s,sid,protocol::text);
    expected:='v2_effectiveness_agreement_pending';
   elsif phase=4 then
    aid:=(reply->>'agreement_id')::uuid;
    reply:=public.qualisphere_supplier_sign_v2_effectiveness_agreement(sess,aid,1,'accepted',null,'Fixture Supplier Contact',true);
    if reply->>'stage' is distinct from 'v2_implementation_pending' then raise exception 'Supplier agreement failed';end if;
    eid:=gen_random_uuid();
    insert into qualisphere_supplier_portal.supplier_attachments(id,scar_id,tenant_id,grant_id,phase,cycle,original_name,media_type,byte_size,sha256,object_key,state,uploaded_at)
     values(eid,s,t,g,'v2_implementation',1,'ROLLBACK.pdf','application/pdf',1,repeat('0',64),'rollback-only/'||eid,'ready',now());
    reply:=public.qualisphere_supplier_write_v2_delivery(sess,'v2_implementation',1,jsonb_build_object('implemented_actions','Fixture completed action','actual_completion_date',date_today::text,'evidence_summary','Fixture metadata only'),true,'Fixture Supplier Contact',true);
    sid:=(reply->>'submission_id')::uuid;
    stmt:=format('select public.qualisphere_scar_review_v2_implementation(%L::uuid,%L::uuid,%L::uuid,%L,null,null,null,null,$4,$1,$2,$3)',t,s,sid,'accepted');
    expected:='v2_supplier_effectiveness_pending';
   elsif phase=5 then
    eid:=gen_random_uuid();
    insert into qualisphere_supplier_portal.supplier_attachments(id,scar_id,tenant_id,grant_id,phase,cycle,original_name,media_type,byte_size,sha256,object_key,state,uploaded_at)
     values(eid,s,t,g,'supplier_effectiveness',1,'ROLLBACK.pdf','application/pdf',1,repeat('0',64),'rollback-only/'||eid,'ready',now());
    reply:=public.qualisphere_supplier_write_v2_delivery(sess,'supplier_effectiveness',1,jsonb_build_object('actual_check_date',date_today::text,'measured_results','Fixture zero repeat defect','outcome','effective','evidence_summary','Fixture metadata only'),true,'Fixture Supplier Contact',true);
    sid:=(reply->>'submission_id')::uuid;
    perform public.qualisphere_scar_assign_finalization(t,s,'effectiveness',1,own_email,date_today+30,'Fixture verification deadline',own_email);
    stmt:=format('select public.qualisphere_scar_complete_v2_effectiveness(%L::uuid,%L::uuid,1,%L::uuid,%L::uuid,%L::date,%L,%L,null,null,%L,%L,null,null,null,$1,$4,$2,$3)',t,s,aid,sid,date_today,'Fixture review','not_applicable','Fixture customer N/A','effective');
    expected:='v2_closure_review';
   else
    vid:=(reply->>'verification_id')::uuid;
    perform public.qualisphere_scar_assign_finalization(t,s,'closure',1,own_email,date_today+35,'Fixture closure deadline',own_email);
    stmt:=format('select public.qualisphere_scar_decide_v2_closure(%L::uuid,%L::uuid,1,%L::uuid,%L,null,null,null,null,$1,$4,$2,$3)',t,s,vid,'approved');
    expected:='closed';
   end if;
   select stage into strict before_stage from qualisphere_supplier_portal.scar_cases where scar_id=s and tenant_id=t;
   -- The exact same public operation must fail for invalid email, unsigned,
   -- missing date, yesterday, tomorrow, or invalid time zone.
   begin execute stmt using 'other@example.invalid',date_today,'UTC',true;raise exception 'Wrong email accepted at phase %',phase;exception when sqlstate '42501' then null;end;
   begin execute stmt using own_email,date_today,'UTC',false;raise exception 'Missing attestation accepted at phase %',phase;exception when sqlstate '42501' then null;end;
   begin execute stmt using own_email,null::date,'UTC',true;raise exception 'Missing date accepted at phase %',phase;exception when sqlstate '22023' then null;end;
   begin execute stmt using own_email,date_today-1,'UTC',true;raise exception 'Past date accepted at phase %',phase;exception when sqlstate '22023' then null;end;
   begin execute stmt using own_email,date_today+1,'UTC',true;raise exception 'Future date accepted at phase %',phase;exception when sqlstate '22023' then null;end;
   begin execute stmt using own_email,date_today,'INVALID_ZONE',true;raise exception 'Invalid zone accepted at phase %',phase;exception when sqlstate '22023' then null;end;
   if (select stage from qualisphere_supplier_portal.scar_cases where scar_id=s and tenant_id=t) is distinct from before_stage then raise exception 'Invalid signature changed stage';end if;
   if (select count(*) from qualisphere_supplier_portal.portal_events where scar_id=s and tenant_id=t and event_type='v2_internal_signature_confirmed')<>phase-1 then raise exception 'Invalid signature created audit record';end if;
   execute stmt into reply using own_email,date_today,'UTC',true;
   if reply->>'stage' is distinct from expected or (select stage from qualisphere_supplier_portal.scar_cases where scar_id=s and tenant_id=t) is distinct from expected then raise exception 'Unexpected transition at phase %: %',phase,reply;end if;
   if (select count(*) from qualisphere_supplier_portal.portal_events where scar_id=s and tenant_id=t and event_type='v2_internal_signature_confirmed' and actor=own_email and details->>'approval_date'=date_today::text and details->>'signing_timezone'='UTC' and (details->>'signed_at')::timestamptz=now())<>phase then raise exception 'Exact signature audit missing at phase %',phase;end if;
   checks:=checks+7;
  end loop;
  if not exists(select 1 from public.scars where id=s and tenant_id=t and status='closed' and scar_status='closed') then raise exception 'Fixture did not close';end if;
  raise exception using errcode='P7777',message='Rollback successful signature alignment fixture';
 exception when sqlstate 'P7777' then
  if (select count(*) from public.scars where tenant_id=t) is distinct from cases_before
   or (select last_number from public.scar_tenant_number_counters where tenant_id=t) is distinct from counter_before
   or (select count(*) from qualisphere_supplier_portal.portal_events where tenant_id=t) is distinct from events_before then raise exception 'Fixture rollback failed';end if;
  perform set_config('qualisphere.scar_signature_acceptance',jsonb_build_object('passed',true,'checks',checks,'phases',6,'rolled_back',true)::text,true);
 end;
end;
$accept$;
select current_setting('qualisphere.scar_signature_acceptance',true)::jsonb as acceptance;
