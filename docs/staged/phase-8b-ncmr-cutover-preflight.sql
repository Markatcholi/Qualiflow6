-- Read-only preflight; no grants, assignments or historical changes.
-- Resolve every exception before enabling functional authorization.
select n.tenant_id,n.id,n.ncmr_number,n.owner,n.status
from public.ncmrs n
where lower(n.status) not in ('closed','cancelled','canceled','completed')
and not exists (
 select 1 from public.tenant_memberships m
 where m.tenant_id=n.tenant_id and lower(trim(m.user_email))=lower(trim(n.owner))
 and m.membership_status='active'
);
-- Review open owner identities for explicit role assignment.
select distinct n.tenant_id,n.owner
from public.ncmrs n
where lower(n.status) not in ('closed','cancelled','canceled','completed');
-- Review outstanding task eligibility without altering historical classifications.
select n.tenant_id,a.id,a.entity_id,a.task_type,a.assigned_to_email,a.status
from public.approval_tasks a join public.ncmrs n on n.id=a.entity_id
where lower(a.entity_type)='ncmr' and lower(a.status) in ('pending','returned');
-- Review customer role IDs before mapping starter permissions.
-- Names are displayed for human review only; never used as runtime authority.
select r.tenant_id,r.id,r.role_name,r.is_active
from public.customer_roles r
where lower(r.category)='ncmr'
order by r.tenant_id,r.role_name;
