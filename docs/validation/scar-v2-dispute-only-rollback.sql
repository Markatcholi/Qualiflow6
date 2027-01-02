-- Internal-tenant-only post-migration acceptance. Requires an existing eligible
-- internal owner, approved supplier and enabled V2. No mail or storage calls.
-- All fixture changes (including numbering, outbox, audit and sessions) roll
-- back using the deliberate sentinel; unexpected errors roll back the DO block.
DO $accept$
declare
 t uuid; sp uuid; own_id uuid; own_email text; claims text;
 counter_before bigint; cases_before bigint; withdrawn_before int;
 s uuid; g uuid; invite text; sess text; reply jsonb; sid uuid;
 a jsonb; d jsonb; email text; metrics jsonb; checks int:=0;
begin
 select ten.id into strict t from public.tenants ten join qualisphere_supplier_portal.scar_v2_activation act on act.tenant_id=ten.id
 where ten.is_internal and ten.status='active';
 select c.owner_email,u.id into strict own_email,own_id from qualisphere_supplier_portal.scar_cases c
 join public.scars p on p.id=c.scar_id and p.tenant_id=c.tenant_id
 join auth.users u on lower(u.email)=c.owner_email
 where c.tenant_id=t and p.scar_number='SCAR0000008';
 claims:=jsonb_build_object('sub',own_id,'email',own_email,'role','authenticated')::text;
 select last_number into strict counter_before from public.scar_tenant_number_counters where tenant_id=t;
 select count(*) into cases_before from public.scars where tenant_id=t;
 begin
  perform set_config('request.jwt.claim.sub',own_id::text,true);
  perform set_config('request.jwt.claims',claims,true);
  perform set_config('request.jwt.claim',claims,true);
  if auth.uid() is distinct from own_id or not (public.qualisphere_scar_permissions(t) @> array['scar.view','scar.create','scar.own','scar.issue','scar.review','scar.approve']::text[]) then raise exception 'Eligible internal tester required';end if;
  select id into strict sp from public.suppliers where tenant_id=t and supplier_status='approved' limit 1;
  metrics:=public.qualisphere_scar_v2_metrics(t);withdrawn_before:=(metrics->>'withdrawn_count')::int;
  for i in 1..2 loop
   email:='scar-dispute-rollback-'||replace(gen_random_uuid()::text,'-','')||'@example.invalid';
   a:=jsonb_build_object('supplier_decision','accepted','supplier_owner_name','Test Supplier Owner','supplier_owner_email','different-owner@example.invalid','containment','Hold stock','immediate_correction','Sort affected lot','affected_scope','Test lot');
   d:=jsonb_build_object('supplier_decision','disputed','dispute_rationale','Documented test dispute');
   -- Also prove stale hidden acceptance fields are discarded on a dispute.
   if i=2 then d:=d||jsonb_build_object('supplier_owner_name','Stale owner','supplier_owner_email','not-an-email','containment','Stale containment','immediate_correction','Stale correction','affected_scope','Stale scope');end if;
   insert into public.scars(tenant_id,supplier_id,title,description,issue_summary,issue_description,severity,risk_level,status)
    values(t,sp,'ROLLBACK dispute test','ROLLBACK ONLY','ROLLBACK ONLY','ROLLBACK ONLY','major','medium','draft') returning id into s;
   perform public.qualisphere_scar_assign_owner(t,s,own_email);
   invite:=replace(gen_random_uuid()::text,'-','')||replace(gen_random_uuid()::text,'-','');
   sess:=replace(gen_random_uuid()::text,'-','')||replace(gen_random_uuid()::text,'-','');
   reply:=public.qualisphere_scar_prepare_invitation(t,s,own_email,email,'Test Supplier Contact',current_date+7,invite);
   if reply->>'stage' is distinct from 'v2_initial_pending' then raise exception 'V2 initiation failed';end if;
   if public.qualisphere_supplier_exchange(invite,sess) is distinct from true then raise exception 'Session exchange failed';end if;
   select id into strict g from qualisphere_supplier_portal.recipient_grants where scar_id=s and tenant_id=t and revoked_at is null;
   begin
    perform public.qualisphere_supplier_write_v2_response(sess,'initial_response',1,d-'dispute_rationale',true,'Fixture Supplier Contact',true);
    raise exception 'Dispute without rationale was allowed';
   exception when sqlstate '22023' then null;end;
   begin
    perform public.qualisphere_supplier_write_v2_response(sess,'initial_response',1,a-'containment',true,'Fixture Supplier Contact',true);
    raise exception 'Acceptance without containment was allowed';
   exception when sqlstate '22023' then null;end;
   begin
    perform public.qualisphere_supplier_write_v2_response(sess,'initial_response',1,a-'supplier_owner_email',true,'Fixture Supplier Contact',true);
    raise exception 'Acceptance without owner was allowed';
   exception when sqlstate '22023' then null;end;
   perform public.qualisphere_supplier_write_v2_response(sess,'initial_response',1,d-'dispute_rationale',false,null,false);
   reply:=public.qualisphere_supplier_v2_response_state(sess);
   if reply->'draft'->>'supplier_decision' is distinct from 'disputed' then raise exception 'Dispute draft not saved';end if;
   reply:=public.qualisphere_supplier_write_v2_response(sess,'initial_response',1,d,true,'Fixture Supplier Contact',true);
   sid:=(reply->>'submission_id')::uuid;
   if reply->>'stage' is distinct from 'v2_initial_review' then raise exception 'Dispute did not route for review';end if;
   if not exists(select 1 from qualisphere_supplier_portal.supplier_submissions where id=sid and grant_id=g and signed_by=email and response_snapshot->>'dispute_rationale'='Documented test dispute') then raise exception 'Signed dispute not preserved';end if;
   if exists(select 1 from qualisphere_supplier_portal.supplier_submissions x
      where x.id=sid and (coalesce(x.response_snapshot->>'supplier_owner_name','')<>'' or coalesce(x.response_snapshot->>'supplier_owner_email','')<>'' or coalesce(x.response_snapshot->>'containment','')<>'' or coalesce(x.response_snapshot->>'immediate_correction','')<>'' or coalesce(x.response_snapshot->>'affected_scope','')<>'')) then raise exception 'Dispute retained acceptance-only fields';end if;
   if (select count(*) from qualisphere_supplier_portal.recipient_grants where scar_id=s and tenant_id=t and revoked_at is null)<>1
     or not exists(select 1 from qualisphere_supplier_portal.recipient_grants where id=g and recipient_email=email and revoked_at is null) then raise exception 'Owner entry altered recipient authorization';end if;
   begin
    perform public.qualisphere_scar_review_v2_response(t,s,sid,'accepted',current_date+10,null,null,true);
    raise exception 'Dispute advanced to investigation';
   exception when sqlstate '55000' then null;end;
   checks:=checks+1;
   if i=1 then
    reply:=public.qualisphere_scar_review_v2_response(t,s,sid,'returned',current_date+10,'Uphold documented defect',null,true);
    if reply->>'stage' is distinct from 'v2_initial_pending' then raise exception 'Uphold did not return initial response';end if;
    reply:=public.qualisphere_supplier_write_v2_response(sess,'initial_response',2,a,true,'Fixture Supplier Contact',true);sid:=(reply->>'submission_id')::uuid;
    begin
     perform public.qualisphere_scar_review_v2_response(t,s,sid,'withdrawn',null,'Invalid withdrawal of accepted response',null,true);
     raise exception 'Withdrawal allowed without dispute';
    exception when sqlstate '42501' then null;end;
    reply:=public.qualisphere_scar_review_v2_response(t,s,sid,'accepted',current_date+20,null,null,true);
    if reply->>'stage' is distinct from 'v2_investigation_pending' then raise exception 'Accepted response failed to advance';end if;
   else
    begin
     perform public.qualisphere_scar_review_v2_response(t,s,sid,'withdrawn',null,null,null,true);
     raise exception 'Withdrawal without justification allowed';
    exception when sqlstate '22023' then null;end;
    reply:=public.qualisphere_scar_review_v2_response(t,s,sid,'withdrawn',null,'Dispute accepted — fixture','Confidential test note',true);
    if reply->>'stage' is distinct from 'closed' then raise exception 'Withdrawal not terminal';end if;
    if not exists(select 1 from qualisphere_supplier_portal.scar_cases where scar_id=s and withdrawal_submission_id=sid and stage='closed' and investigation_due_date is null and implementation_due_date is null and agreed_effectiveness_id is null) then raise exception 'Withdrawal marker or deadlines incorrect';end if;
    if not exists(select 1 from public.scars where id=s and status='closed' and scar_status='closed') then raise exception 'Register not atomically finalized';end if;
    reply:=public.qualisphere_supplier_session_view(sess);
    if (reply->>'withdrawn')::boolean is distinct from true or (reply->>'supplier_action_pending')::boolean is distinct from false then raise exception 'Supplier terminal projection wrong';end if;
    reply:=public.qualisphere_supplier_v2_response_state(sess);
    if reply::text like '%Confidential test note%' or not exists(select 1 from jsonb_array_elements(reply->'history') x where x->>'decision'='withdrawn' and x->>'supplier_feedback'='Dispute accepted — fixture') then raise exception 'Supplier decision visibility wrong';end if;
    if not exists(select 1 from qualisphere_supplier_portal.supplier_notifications n where n.scar_id=s and n.kind='withdrawn' and qualisphere_supplier_portal.notification_current(n)) then raise exception 'Withdrawal notification absent';end if;
    if exists(select 1 from jsonb_array_elements(public.qualisphere_scar_workspace(t)->'tasks') x where x->>'entity_id'=s::text) then raise exception 'Withdrawn SCAR retained task';end if;
    if not exists(select 1 from jsonb_array_elements(public.qualisphere_scar_register_state(t)) x where x->>'id'=s::text and x->>'stage'='withdrawn' and x->>'responsible'='none') then raise exception 'Withdrawn register label wrong';end if;
    begin
     perform public.qualisphere_supplier_write_v2_response(sess,'initial_response',1,a,true,'Fixture Supplier Contact',true);
     raise exception 'Withdrawn record still editable';
    exception when sqlstate '55000' then null;end;
    reply:=public.qualisphere_scar_v2_metrics(t);
    if (reply->>'withdrawn_count')::int is distinct from withdrawn_before+1 or reply->>'closed_count' is distinct from metrics->>'closed_count' then raise exception 'Withdrawal incorrectly counted as effective closure';end if;
   end if;
   checks:=checks+1;
  end loop;
  raise exception using errcode='P7777',message='Rollback successful dispute-only fixtures';
 exception when sqlstate 'P7777' then
  if (select count(*) from public.scars where tenant_id=t) is distinct from cases_before
   or (select last_number from public.scar_tenant_number_counters where tenant_id=t) is distinct from counter_before then raise exception 'Fixture rollback failed';end if;
  perform set_config('qualisphere.scar_dispute_only_acceptance',jsonb_build_object('passed',true,'checks',checks,'rolled_back',true)::text,true);
 end;
end;
$accept$;
select current_setting('qualisphere.scar_dispute_only_acceptance',true)::jsonb as acceptance;
