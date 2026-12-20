-- Applies after the interface deployment. Preserve the meaning of legacy
-- procedure_updated/training_required/validation_required answers.
begin;
alter table public.capas
 add column implementation_verification_required boolean not null default false,
 add column implementation_procedure_verified text check (implementation_procedure_verified in ('yes','no','not_applicable')),
 add column implementation_training_verified text check (implementation_training_verified in ('yes','no','not_applicable')),
 add column implementation_validation_verified text check (implementation_validation_verified in ('yes','no','not_applicable'));

-- Do not reopen or reinterpret records already submitted for formal approval.
update public.capas set implementation_verification_required=true
where implementation_task_review_required
 and public.qualisphere_capa_enforcement_enabled(tenant_id)
 and not coalesce(is_locked,false)
 and status not in ('closed','cancelled')
 and coalesce(implementation_approval_status,'not_submitted') in ('not_submitted','rejected')
 and (implemented_by is null or status in ('implementation','implementation_review'))
 and not exists (select 1 from public.approval_tasks t where t.entity_type='capa' and t.entity_id=capas.id
   and t.task_type='capa_implementation_approval' and t.status='pending');

create function public.qualisphere_capa_implementation_verified(c public.capas)
returns boolean language sql immutable set search_path='' as $$
 select coalesce(c.implementation_procedure_verified in ('yes','not_applicable')
  and c.implementation_training_verified in ('yes','not_applicable')
  and c.implementation_validation_verified in ('yes','not_applicable'),false);
$$;
revoke all on function public.qualisphere_capa_implementation_verified(public.capas) from public,anon,authenticated;

create function public.qualisphere_guard_capa_implementation_verification()
returns trigger language plpgsql security definer set search_path='' as $$
declare changed boolean;
begin
 if tg_op='INSERT' then
   new.implementation_verification_required:=public.qualisphere_capa_enforcement_enabled(new.tenant_id);
   new.implementation_procedure_verified:=null;
   new.implementation_training_verified:=null;
   new.implementation_validation_verified:=null;
   return new;
 end if;
 if auth.uid() is null then return new; end if;
 if new.implementation_verification_required is distinct from old.implementation_verification_required then
   raise exception 'CAPA implementation verification requirement cannot be changed.';
 end if;
 if not old.implementation_verification_required or not public.qualisphere_capa_enforcement_enabled(old.tenant_id) then return new; end if;

 changed:=row(new.implementation_procedure_verified,new.implementation_training_verified,new.implementation_validation_verified)
   is distinct from row(old.implementation_procedure_verified,old.implementation_training_verified,old.implementation_validation_verified);
 if changed then
   if not (public.qualisphere_capa_permissions(old.tenant_id) @> array['capa.view','capa.own'])
     or lower(trim(coalesce(auth.jwt()->>'email','')))<>public.qualisphere_capa_owner_email(old)
     or coalesce(old.is_locked,false) or old.implemented_by is null
     or old.status not in ('implementation','implementation_review')
     or coalesce(old.implementation_approval_status,'not_submitted') not in ('not_submitted','rejected')
     or not public.qualisphere_capa_all_tasks_accepted(old.id)
     or exists(select 1 from public.approval_tasks t where t.entity_type='capa' and t.entity_id=old.id
          and t.task_type='capa_implementation_approval' and t.status='pending') then
     raise exception 'Only the CAPA owner may verify implementation after all tasks are accepted and before formal approval submission.';
   end if;
 end if;
 -- Controlled return that reopens implementation invalidates the prior confirmation.
 if (old.implemented_by is not null and new.implemented_by is null)
    or (new.workflow_returned_at is distinct from old.workflow_returned_at
        and new.status in ('initiation','evaluation','investigation','action_plan','implementation_task_assignment','implementation')) then
   new.implementation_procedure_verified:=null;
   new.implementation_training_verified:=null;
   new.implementation_validation_verified:=null;
 end if;
 -- The automatic transition after the final task acceptance remains unchanged.
 -- Verification is mandatory at the existing formal approval submission gate.
 if (
   (new.implementation_approval_status is distinct from old.implementation_approval_status and new.implementation_approval_status in ('pending','approved'))
   or (new.status is distinct from old.status and new.status in ('pending_implementation_approval','effectiveness_plan','effectiveness_verification','pending_effectiveness_plan_approval','pending_closure_approval','closed'))
 ) and (not public.qualisphere_capa_implementation_verified(new) or not public.qualisphere_capa_all_tasks_accepted(old.id)) then
   raise exception 'All implementation tasks must be accepted and all verification items must be Yes or N/A before formal Implementation Approval.';
 end if;
 return new;
end $$;
create trigger trg_05_capa_implementation_verification before insert or update on public.capas
for each row execute function public.qualisphere_guard_capa_implementation_verification();

create function public.qualisphere_guard_capa_verification_approval_task()
returns trigger language plpgsql security definer set search_path='' as $$
declare c public.capas;
begin
 if auth.uid() is null or new.entity_type<>'capa' or new.task_type<>'capa_implementation_approval' then return new; end if;
 if tg_op='UPDATE' and new.status is not distinct from old.status then return new; end if;
 if tg_op='UPDATE' and new.status not in ('pending','approved') then return new; end if;
 -- Serialize approval creation with verification edits on the same CAPA.
 select * into c from public.capas where id=new.entity_id for update;
 if c.implementation_verification_required and public.qualisphere_capa_enforcement_enabled(c.tenant_id)
 and (c.implemented_by is null or not public.qualisphere_capa_all_tasks_accepted(c.id)
      or not public.qualisphere_capa_implementation_verified(c)) then
   raise exception 'All implementation tasks must be accepted and all verification items must be Yes or N/A before formal Implementation Approval.';
 end if;
 return new;
end $$;
create trigger trg_zz_capa_verification_approval_task before insert or update on public.approval_tasks
for each row execute function public.qualisphere_guard_capa_verification_approval_task();
commit;