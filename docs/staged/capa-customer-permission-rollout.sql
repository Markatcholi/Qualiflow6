-- Expand the validated CAPA functional permission and task verification
-- controls to existing customer accounts and future Company Accounts.
-- Role assignment stays under the company administrator's control.
begin;
create table if not exists public.capa_permission_rollout_holds (
 tenant_id uuid primary key references public.tenants(id) on delete cascade,
 created_at timestamptz not null default now()
);
alter table public.capa_permission_rollout_holds enable row level security;
revoke all on public.capa_permission_rollout_holds from public,anon,authenticated;

-- Same default-on, company-scoped hold model as NCMR. The original
-- activation table is retained; absence from it no longer disables CAPA.
create or replace function public.qualisphere_capa_enforcement_enabled(p_tenant_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$
 select exists(select 1 from public.tenants t where t.id=p_tenant_id and
 (t.is_internal or not exists(select 1 from public.capa_permission_rollout_holds h where h.tenant_id=t.id)));
$$;

-- Do not change existing role permissions, role assignments, or workflow
-- stages. Only enroll pre-implementation customer records in the two new
-- task-level and verification controls. Preserve historical/submitted records.
update public.capas c set implementation_task_review_required=true,
 implementation_verification_required=true
from public.tenants t
where c.tenant_id=t.id and not t.is_internal
 and public.qualisphere_capa_enforcement_enabled(c.tenant_id)
 and not coalesce(c.is_locked,false)
 and c.status not in ('closed','cancelled')
 and c.status in ('open','initiation','pending_initiation_approval','evaluation','investigation','pending_investigation_approval','action_plan','pending_action_plan_approval','implementation_task_assignment')
 and c.implemented_by is null
 and coalesce(c.implementation_approval_status,'not_submitted')='not_submitted'
 and not exists(select 1 from public.approval_tasks a where a.entity_type='capa' and a.entity_id=c.id
   and a.task_type in ('capa_implementation_task','capa_implementation_approval'));

-- Customer starter roles are already cloned on tenant creation by
-- qualisphere_provision_starter_roles_on_tenant_create; this migration
-- deliberately never overwrites tenant-selected permissions.
commit;