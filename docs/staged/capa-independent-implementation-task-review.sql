-- Task-level review is independent of the existing formal implementation gate.
-- Apply after deployment; previous completed/locked CAPAs are not backfilled or reopened.
begin;
alter table public.capas add column if not exists implementation_task_review_required boolean not null default false;
update public.capas set implementation_task_review_required=true
where implemented_by is null and status not in ('closed','cancelled');
alter table public.capas alter column implementation_task_review_required set default true;

create table if not exists public.capa_implementation_task_reviews (
 assignment_id uuid primary key references public.approval_tasks(id),
 capa_id uuid not null references public.capas(id),
 tenant_id uuid not null references public.tenants(id),
 decision text not null check (decision in ('accepted','rejected')),
 review_comment text not null,
 reviewed_by text not null,
 reviewed_at timestamptz not null default now()
);
alter table public.capa_implementation_task_reviews enable row level security;
revoke all on public.capa_implementation_task_reviews from public,anon,authenticated;
grant select on public.capa_implementation_task_reviews to authenticated;
create policy capa_task_review_read on public.capa_implementation_task_reviews for select to authenticated
using (exists(select 1 from public.capas c where c.id=capa_id and c.tenant_id=capa_implementation_task_reviews.tenant_id
 and public.qualisphere_capa_can_view_tenant(c.tenant_id)));

create or replace function public.qualisphere_capa_all_tasks_accepted(p_capa_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$
 select exists(select 1 from public.capa_tasks k where k.capa_id=p_capa_id)
 and not exists(
  select 1 from public.capa_tasks k
  left join lateral (
   select a.id,a.status,a.signed_by from public.approval_tasks a
   where a.entity_type='capa' and a.entity_id=k.capa_id and a.capa_task_id=k.id and a.task_type='capa_implementation_task'
   order by a.created_at desc nulls last,a.id desc limit 1
  ) a on true
  left join public.capa_implementation_task_reviews r on r.assignment_id=a.id and r.capa_id=k.capa_id
  where k.capa_id=p_capa_id and
   (k.status is distinct from 'complete' or a.status is null or a.status not in ('approved','complete','completed')
    or nullif(trim(a.signed_by),'') is null or r.decision is distinct from 'accepted')
 );
$$;
revoke all on function public.qualisphere_capa_all_tasks_accepted(uuid) from public,anon,authenticated;

-- Owner decision is atomic. A rejected submission retains its signed record
-- and evidence, and a new pending assignment is created only for that task.
create or replace function public.qualisphere_review_capa_implementation_task(
 p_assignment_id uuid,p_decision text,p_comment text,p_signature_email text)
returns uuid language plpgsql security definer set search_path=''
as $$
declare a public.approval_tasks; c public.capas; k public.capa_tasks; actor text:=lower(trim(coalesce(auth.jwt()->>'email','')));
 latest_id uuid; retry_id uuid; accepted_evidence text; decision text:=lower(trim(coalesce(p_decision,'')));
begin
 if auth.uid() is null or actor='' or lower(trim(coalesce(p_signature_email,'')))<>actor then raise exception 'CAPA owner electronic signature is required.'; end if;
 if decision not in ('accepted','rejected') then raise exception 'Invalid CAPA task decision.'; end if;
 if decision='rejected' and nullif(trim(coalesce(p_comment,'')),'') is null then raise exception 'Rejection rationale is required.'; end if;
 select * into a from public.approval_tasks where id=p_assignment_id and entity_type='capa' and task_type='capa_implementation_task';
 if a.id is null then raise exception 'CAPA implementation assignment not found.'; end if;
 select * into c from public.capas where id=a.entity_id for update;
 if c.id is null or not public.qualisphere_capa_enforcement_enabled(c.tenant_id)
  or not (public.qualisphere_capa_permissions(c.tenant_id) @> array['capa.view','capa.own'])
  or actor<>public.qualisphere_capa_owner_email(c) then raise exception 'Only the assigned authorized CAPA owner may review this task.'; end if;
 if not c.implementation_task_review_required or c.status<>'implementation' or c.implemented_by is not null or coalesce(c.is_locked,false) then raise exception 'CAPA task review is not active.'; end if;
 select * into a from public.approval_tasks where id=p_assignment_id for update;
 select * into k from public.capa_tasks where id=a.capa_task_id and capa_id=c.id for update;
 select id into latest_id from public.approval_tasks where entity_type='capa' and entity_id=c.id and capa_task_id=k.id and task_type='capa_implementation_task'
 order by created_at desc nulls last,id desc limit 1;
 if k.id is null or latest_id is distinct from a.id or k.status is distinct from 'complete' or a.status not in ('approved','complete','completed')
   or nullif(trim(a.signed_by),'') is null or a.signed_at is null
   or lower(trim(a.signed_by))<>lower(trim(a.assigned_to_email))
   or nullif(trim(coalesce(a.completion_comment,a.approver_comment,k.completion_evidence,'')),'') is null
   or exists(select 1 from public.capa_implementation_task_reviews r where r.assignment_id=a.id)
 then raise exception 'Only the latest signed, unreviewed task submission may be reviewed.'; end if;
 insert into public.capa_implementation_task_reviews(assignment_id,capa_id,tenant_id,decision,review_comment,reviewed_by)
 values(a.id,c.id,c.tenant_id,decision,trim(coalesce(p_comment,'')),actor);
 if decision='rejected' then
   insert into public.approval_tasks(entity_type,entity_id,record_number,task_type,task_title,required_function,due_date,assigned_to_email,assigned_by_email,status,required,comments,capa_task_id,created_at)
   values('capa',c.id,c.capa_number,'capa_implementation_task',a.task_title,a.required_function,a.due_date,a.assigned_to_email,actor,'pending',a.required,
    a.comments,k.id,clock_timestamp()) returning id into retry_id;
   update public.capa_tasks set status='open' where id=k.id;
 end if;
 if decision='accepted' and public.qualisphere_capa_all_tasks_accepted(c.id) then
   select string_agg(coalesce(kt.task_title,'Implementation Task')||' — '||coalesce(kt.completion_evidence,''), chr(10)||chr(10) order by kt.sequence_order,kt.id)
   into accepted_evidence from public.capa_tasks kt where kt.capa_id=c.id;
   -- The last accepted task advances the existing aggregate workflow, without
   -- requiring the owner to perform a separate implementation-completion action.
   update public.capas set implemented_by=actor,implemented_at=now(),implementation_details=accepted_evidence,
     implementation_evidence=accepted_evidence,implementation=accepted_evidence,
     implementation_approval_status='not_submitted',status='implementation_review'
   where id=c.id;
 end if;
 perform public.qualisphere_add_audit_log('capa',c.id,'implementation_task_'||decision,
  'Task: '||coalesce(k.task_title,k.id::text)||'; assignment: '||a.id::text||'; comment: '||trim(coalesce(p_comment,'')));
 return coalesce(retry_id,a.id);
end $$;
revoke all on function public.qualisphere_review_capa_implementation_task(uuid,text,text,text) from public,anon;
grant execute on function public.qualisphere_review_capa_implementation_task(uuid,text,text,text) to authenticated;

-- Keep the functional permission guard; enforce acceptance independently at
-- both the parent phase transition and the existing formal approval task.
create or replace function public.qualisphere_require_capa_task_acceptance()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
 if auth.uid() is null or not public.qualisphere_capa_enforcement_enabled(new.tenant_id) then return new; end if;
 if tg_op='INSERT' then new.implementation_task_review_required:=true; return new; end if;
 if new.implementation_task_review_required is distinct from old.implementation_task_review_required then raise exception 'CAPA task review requirement cannot be changed.'; end if;
 if old.implementation_task_review_required and (
  (old.implemented_by is null and new.implemented_by is not null)
  or (new.status is distinct from old.status and new.status in ('implementation_review','pending_implementation_approval','effectiveness_plan','effectiveness_verification','pending_effectiveness_plan_approval','pending_closure_approval','closed'))
  or (new.implementation_approval_status is distinct from old.implementation_approval_status and new.implementation_approval_status in ('pending','approved'))
 ) and not public.qualisphere_capa_all_tasks_accepted(old.id) then
  raise exception 'All assigned implementation tasks must be accepted by the CAPA owner before formal Implementation Approval.';
 end if;
 return new;
end $$;
create trigger trg_04_capa_require_task_acceptance before insert or update on public.capas for each row execute function public.qualisphere_require_capa_task_acceptance();

create or replace function public.qualisphere_guard_capa_formal_implementation()
returns trigger language plpgsql security definer set search_path=''
as $$
declare c public.capas;
begin
 if auth.uid() is null or new.entity_type<>'capa' or new.task_type not in ('capa_implementation_task','capa_implementation_approval') then return new; end if;
 select * into c from public.capas where id=new.entity_id;
 if not c.implementation_task_review_required or not public.qualisphere_capa_enforcement_enabled(c.tenant_id) then return new; end if;
 if new.task_type='capa_implementation_approval' and tg_op='INSERT'
   and (c.implemented_by is null or not public.qualisphere_capa_all_tasks_accepted(c.id)) then
   raise exception 'All implementation tasks must be accepted before formal Implementation Approval.';
 end if;
 if new.task_type='capa_implementation_task' and new.status in ('approved','complete','completed')
   and (tg_op='INSERT' or old.status is distinct from new.status) then
   if c.status<>'implementation' or c.implemented_by is not null or nullif(trim(coalesce(new.completion_comment,new.approver_comment,'')),'') is null then
    raise exception 'Signed implementation evidence is required for an active task.';
   end if;
   if jsonb_typeof(new.task_attachments)<>'array' or exists(
     select 1 from jsonb_array_elements(new.task_attachments) f
     where coalesce(f->>'path','') not like c.id::text||'/'||new.id::text||'/%'
       or not exists(select 1 from storage.objects o where o.bucket_id='capa-task-evidence' and o.name=f->>'path')
   ) then raise exception 'Implementation attachments must belong to this submission.'; end if;
 end if;
 return new;
end $$;
create trigger trg_capa_require_accepted_implementation before insert or update on public.approval_tasks for each row execute function public.qualisphere_guard_capa_formal_implementation();

CREATE OR REPLACE FUNCTION public.sync_capa_from_approval_tasks()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
declare
  v_gate text;
  v_pending_required_count integer;
  v_now timestamptz := now();
begin
  if new.entity_type <> 'capa' then
    return new;
  end if;

  -- Sync CAPA implementation task completion back to capa_tasks.
  if new.task_type = 'capa_implementation_task' and new.capa_task_id is not null then
    if new.status in ('approved', 'complete', 'completed') then
      update public.capa_tasks
      set
        status = 'complete',
        completion_evidence = coalesce(new.completion_comment, new.approver_comment, new.comments, completion_evidence),
        completed_by = coalesce(new.signed_by, new.assigned_to_email, completed_by),
        completed_at = coalesce(new.signed_at, v_now),
        signature_meaning = coalesce(new.signature_meaning, signature_meaning, 'CAPA implementation task completed.')
      where id = new.capa_task_id;
    elsif new.status = 'rejected' then
      update public.capa_tasks
      set status = 'blocked'
      where id = new.capa_task_id;
    end if;

    return new;
  end if;

  if new.task_type = 'capa_initiation_approval' then
    v_gate := 'initiation';
  elsif new.task_type = 'capa_investigation_approval' then
    v_gate := 'investigation';
  elsif new.task_type = 'capa_action_plan_approval' then
    v_gate := 'action_plan';
  elsif new.task_type = 'capa_closure_approval' then
    v_gate := 'closure';
  else
    return new;
  end if;

  if new.status = 'rejected' then
    if v_gate = 'initiation' then
      update public.capas
      set initiation_approval_status = 'rejected',
          initiation_rejected_by = coalesce(new.signed_by, new.assigned_to_email),
          initiation_rejected_at = coalesce(new.signed_at, v_now),
          initiation_rejection_comments = coalesce(new.approver_comment, new.comments),
          status = 'initiation'
      where id = new.entity_id::uuid;
    elsif v_gate = 'investigation' then
      update public.capas
      set investigation_approval_status = 'rejected',
          investigation_rejected_by = coalesce(new.signed_by, new.assigned_to_email),
          investigation_rejected_at = coalesce(new.signed_at, v_now),
          investigation_rejection_comments = coalesce(new.approver_comment, new.comments),
          status = 'investigation'
      where id = new.entity_id::uuid;
    elsif v_gate = 'action_plan' then
      update public.capas
      set action_plan_approval_status = 'rejected',
          action_plan_rejected_by = coalesce(new.signed_by, new.assigned_to_email),
          action_plan_rejected_at = coalesce(new.signed_at, v_now),
          action_plan_rejection_comments = coalesce(new.approver_comment, new.comments),
          status = 'action_plan'
      where id = new.entity_id::uuid;
    elsif v_gate = 'closure' then
      update public.capas
      set closure_approval_status = 'rejected',
          closure_rejected_by = coalesce(new.signed_by, new.assigned_to_email),
          closure_rejected_at = coalesce(new.signed_at, v_now),
          closure_rejection_comments = coalesce(new.approver_comment, new.comments),
          status = 'effectiveness_review'
      where id = new.entity_id::uuid;
    end if;

    return new;
  end if;

  if new.status not in ('approved', 'complete', 'completed') then
    return new;
  end if;

  select count(*)
  into v_pending_required_count
  from public.approval_tasks
  where entity_type = 'capa'
    and entity_id = new.entity_id
    and task_type = new.task_type
    and coalesce(required, true) = true
    and status = 'pending';

  if v_pending_required_count > 0 then
    return new;
  end if;

  if v_gate = 'initiation' then
    update public.capas
    set initiation_approval_status = 'approved',
        initiation_approved_by = coalesce(new.signed_by, new.assigned_to_email),
        initiation_approved_at = coalesce(new.signed_at, v_now),
        initiation_approval_comments = coalesce(new.approver_comment, new.comments),
        status = 'evaluation'
    where id = new.entity_id::uuid;
  elsif v_gate = 'investigation' then
    update public.capas
    set investigation_approval_status = 'approved',
        investigation_approved_by = coalesce(new.signed_by, new.assigned_to_email),
        investigation_approved_at = coalesce(new.signed_at, v_now),
        investigation_approval_comments = coalesce(new.approver_comment, new.comments),
        status = 'action_plan'
    where id = new.entity_id::uuid;
  elsif v_gate = 'action_plan' then
    update public.capas
    set action_plan_approval_status = 'approved',
        action_plan_approved_by = coalesce(new.signed_by, new.assigned_to_email),
        action_plan_approved_at = coalesce(new.signed_at, v_now),
        action_plan_approval_comments = coalesce(new.approver_comment, new.comments),
        status = 'implementation'
    where id = new.entity_id::uuid;
  elsif v_gate = 'closure' then
    update public.capas
    set closure_approval_status = 'approved',
        closure_approved_by = coalesce(new.signed_by, new.assigned_to_email),
        closure_approved_at = coalesce(new.signed_at, v_now),
        closure_approval_comments = coalesce(new.approver_comment, new.comments),
        approved_by = coalesce(new.signed_by, new.assigned_to_email),
        approved_at = coalesce(new.signed_at, v_now),
        signed_by = coalesce(new.signed_by, new.assigned_to_email),
        signed_at = coalesce(new.signed_at, v_now),
        signature_meaning = 'I approve final CAPA closure and confirm the CAPA record is complete.',
        capa_signature_meaning = 'I approve final CAPA closure and confirm the CAPA record is complete.',
        capa_closed_by = coalesce(new.signed_by, new.assigned_to_email),
        closed_at = coalesce(new.signed_at, v_now),
        status = 'closed',
        is_locked = true,
        locked_by = coalesce(new.signed_by, new.assigned_to_email),
        locked_at = coalesce(new.signed_at, v_now)
    where id = new.entity_id::uuid;
  end if;

  return new;
end;
$function$
;
revoke all on function public.qualisphere_require_capa_task_acceptance(), public.qualisphere_guard_capa_formal_implementation() from public,anon,authenticated;

-- Task attachments are private and stored per assignment/submission, not in the
-- existing public record evidence bucket. Readers must have CAPA view access.
insert into storage.buckets(id,name,public,file_size_limit) values('capa-task-evidence','capa-task-evidence',false,26214400)
on conflict(id) do nothing;
create policy capa_task_evidence_read on storage.objects for select to authenticated
using (bucket_id='capa-task-evidence' and exists(
 select 1 from public.approval_tasks a join public.capas c on c.id=a.entity_id
 where a.entity_type='capa' and a.task_type='capa_implementation_task'
 and c.id::text=(storage.foldername(name))[1] and a.id::text=(storage.foldername(name))[2]
 and public.qualisphere_capa_can_view_tenant(c.tenant_id)));
create policy capa_task_evidence_upload on storage.objects for insert to authenticated
with check (bucket_id='capa-task-evidence' and exists(
 select 1 from public.approval_tasks a join public.capas c on c.id=a.entity_id
 where a.entity_type='capa' and a.task_type='capa_implementation_task' and a.status='pending'
 and c.id::text=(storage.foldername(name))[1] and a.id::text=(storage.foldername(name))[2]
 and lower(a.assigned_to_email)=lower(auth.jwt()->>'email') and c.status='implementation' and not coalesce(c.is_locked,false)
 and public.qualisphere_capa_enforcement_enabled(c.tenant_id)
 and public.qualisphere_capa_permissions(c.tenant_id) @> array['capa.view','capa.task.complete']));
-- Submitted files cannot be changed or removed. Pending uploads may be cleaned up.
create policy capa_task_evidence_pending_delete on storage.objects for delete to authenticated
using (bucket_id='capa-task-evidence' and exists(
 select 1 from public.approval_tasks a join public.capas c on c.id=a.entity_id
 where a.entity_type='capa' and a.task_type='capa_implementation_task' and a.status='pending'
 and c.id::text=(storage.foldername(name))[1] and a.id::text=(storage.foldername(name))[2]
 and lower(a.assigned_to_email)=lower(auth.jwt()->>'email') and c.status='implementation' and not coalesce(c.is_locked,false)
 and public.qualisphere_capa_enforcement_enabled(c.tenant_id)
 and public.qualisphere_capa_permissions(c.tenant_id) @> array['capa.view','capa.task.complete']));
create policy capa_task_evidence_read_boundary on storage.objects as restrictive for select to authenticated
using (bucket_id <> 'capa-task-evidence' or (bucket_id='capa-task-evidence' and exists(
 select 1 from public.approval_tasks a join public.capas c on c.id=a.entity_id
 where a.entity_type='capa' and a.task_type='capa_implementation_task'
 and c.id::text=(storage.foldername(name))[1] and a.id::text=(storage.foldername(name))[2]
 and public.qualisphere_capa_can_view_tenant(c.tenant_id))));
create policy capa_task_evidence_upload_boundary on storage.objects as restrictive for insert to authenticated
with check (bucket_id <> 'capa-task-evidence' or (bucket_id='capa-task-evidence' and exists(
 select 1 from public.approval_tasks a join public.capas c on c.id=a.entity_id
 where a.entity_type='capa' and a.task_type='capa_implementation_task' and a.status='pending'
 and c.id::text=(storage.foldername(name))[1] and a.id::text=(storage.foldername(name))[2]
 and lower(a.assigned_to_email)=lower(auth.jwt()->>'email') and c.status='implementation' and not coalesce(c.is_locked,false)
 and public.qualisphere_capa_enforcement_enabled(c.tenant_id)
 and public.qualisphere_capa_permissions(c.tenant_id) @> array['capa.view','capa.task.complete'])));
create policy capa_task_evidence_pending_delete_boundary on storage.objects as restrictive for delete to authenticated
using (bucket_id <> 'capa-task-evidence' or (bucket_id='capa-task-evidence' and exists(
 select 1 from public.approval_tasks a join public.capas c on c.id=a.entity_id
 where a.entity_type='capa' and a.task_type='capa_implementation_task' and a.status='pending'
 and c.id::text=(storage.foldername(name))[1] and a.id::text=(storage.foldername(name))[2]
 and lower(a.assigned_to_email)=lower(auth.jwt()->>'email') and c.status='implementation' and not coalesce(c.is_locked,false)
 and public.qualisphere_capa_enforcement_enabled(c.tenant_id)
 and public.qualisphere_capa_permissions(c.tenant_id) @> array['capa.view','capa.task.complete'])));
create policy capa_task_evidence_immutable on storage.objects as restrictive for update to authenticated
using (bucket_id <> 'capa-task-evidence') with check (bucket_id <> 'capa-task-evidence');
commit;