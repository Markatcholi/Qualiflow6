-- SCAR phase 1: configurable internal permissions and dormant, private supplier portal storage.
-- No workflow enforcement or external invitations are enabled by this migration.
-- Apply once after review; preserve all existing SCARs, role assignments and legacy role codes.
begin;

insert into public.functional_permissions(code,module_code,label) values
 ('scar.view','scar','View SCAR records'),
 ('scar.coordinate','scar','Coordinate SCAR workflow'),
 ('scar.create','scar','Initiate SCAR'),
 ('scar.own','scar','Manage assigned SCAR'),
 ('scar.issue','scar','Issue SCAR to supplier'),
 ('scar.review','scar','Review supplier response'),
 ('scar.verify','scar','Complete assigned effectiveness verification'),
 ('scar.approve','scar','Review, approve and close assigned SCAR')
on conflict(code) do nothing;

insert into public.security_roles(code,label,category,description,is_assignable,is_active,is_system_role,permission_key) values
 ('scar_owner','SCAR Owner','SCAR','Initiate and manage assigned SCARs, issue to supplier, review responses and complete assigned effectiveness verification.',true,true,true,'scar_owner'),
 ('scar_viewer','SCAR Viewer','SCAR','View SCAR records.',true,true,true,'scar_viewer')
on conflict(code) do nothing;

-- SCAR User is retained as a legacy read-only preset; SCAR Administrator is not
-- retired until legacy users and workflows have been assessed.
insert into public.starter_role_functional_permissions(role_code,permission_code) values
 ('scar_coordinator','scar.view'),
 ('scar_coordinator','scar.coordinate'),
 ('scar_coordinator','scar.create'),
 ('scar_coordinator','scar.own'),
 ('scar_coordinator','scar.issue'),
 ('scar_coordinator','scar.review'),
 ('scar_coordinator','scar.verify'),
 ('scar_owner','scar.view'),
 ('scar_owner','scar.create'),
 ('scar_owner','scar.own'),
 ('scar_owner','scar.issue'),
 ('scar_owner','scar.review'),
 ('scar_owner','scar.verify'),
 ('scar_approver','scar.view'),
 ('scar_approver','scar.approve'),
 ('scar_viewer','scar.view'),
 ('scar_user','scar.view')
on conflict(role_code,permission_code) do nothing;

insert into public.internal_role_functional_permissions(role_code,permission_code)
select role_code,permission_code from public.starter_role_functional_permissions
where permission_code like 'scar.%' on conflict(role_code,permission_code) do nothing;

-- Seed missing presets, not employee assignments. Do not overwrite customer custom role definitions.
insert into public.customer_roles(tenant_id,role_name,description,is_active,category)
select t.id,r.label,r.description,true,r.category from public.tenants t
cross join public.security_roles r
where not t.is_internal and r.code in ('scar_owner','scar_viewer','scar_coordinator','scar_approver','scar_user')
on conflict(tenant_id,role_name) do nothing;

-- First SCAR catalogue installation. Only recognizable, active SCAR presets with no SCAR permissions
-- receive their defaults. Other module permissions and renamed/custom roles remain untouched.
with eligible as (
 select cr.id,cr.tenant_id,sr.code
 from public.customer_roles cr join public.security_roles sr on sr.label=cr.role_name
 where cr.is_active and lower(trim(cr.category))='scar'
 and sr.code in ('scar_owner','scar_viewer','scar_coordinator','scar_approver','scar_user')
 and not exists(select 1 from public.customer_role_permissions cp where cp.tenant_id=cr.tenant_id and cp.role_id=cr.id and cp.permission_code like 'scar.%')
)
insert into public.customer_role_permissions(tenant_id,role_id,permission_code)
select e.tenant_id,e.id,p.permission_code from eligible e
join public.starter_role_functional_permissions p on p.role_code=e.code
where p.permission_code like 'scar.%'
on conflict(role_id,permission_code) do nothing;

-- Activation is deliberately deferred to the completed workflow rollout.
create table if not exists public.scar_permission_activation(
 tenant_id uuid primary key references public.tenants(id),
 activated_at timestamptz not null default now()
);
alter table public.scar_permission_activation enable row level security;
revoke all on public.scar_permission_activation from public,anon,authenticated;

CREATE OR REPLACE FUNCTION public.qualisphere_scar_assignee_eligible(p_tenant_id uuid, p_email text, p_permission text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 with candidate as (
  select t.id,t.is_internal,lower(trim(u.email)) email
  from public.tenants t
  join public.tenant_memberships m on m.tenant_id=t.id and m.membership_status='active'
  join auth.users u on lower(trim(u.email))=lower(trim(m.user_email))
  where t.id=p_tenant_id and t.status='active'
    and lower(trim(u.email))=lower(trim(p_email))
    and exists(select 1 from public.tenant_module_access ma where ma.tenant_id=t.id and ma.module_code='scar' and ma.is_enabled)
   and (t.is_internal or exists(select 1 from public.tenant_user_profiles p where p.tenant_id=t.id and lower(trim(p.user_email))=lower(trim(u.email)) and p.account_status='active'))
    and (not t.is_internal or exists (
      select 1 from public.user_roles r where lower(trim(r.user_email))=lower(trim(u.email))
        and r.account_status='active'))
 ), permissions as (
  select p.permission_code from candidate c
  join public.user_security_roles a on lower(trim(a.user_email))=c.email
  join public.security_roles r on r.code=a.role_code and r.is_active and r.is_assignable
  join public.internal_role_functional_permissions p on p.role_code=r.code
  where c.is_internal
  union
  select p.permission_code from candidate c
  join public.tenant_user_role_assignments a on a.tenant_id=c.id and a.is_active
    and lower(trim(a.user_email))=c.email
  join public.customer_roles r on r.id=a.role_id and r.tenant_id=c.id and r.is_active
  join public.customer_role_permissions p on p.role_id=r.id and p.tenant_id=c.id
  where not c.is_internal
 )
 select exists(select 1 from permissions p join public.functional_permissions f on f.code=p.permission_code
 where f.module_code='scar' and p.permission_code=p_permission)
 and exists(select 1 from permissions where permission_code='scar.view');
$function$;

CREATE OR REPLACE FUNCTION public.qualisphere_scar_permissions(p_tenant_id uuid)
 RETURNS text[]
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
with actor as (
 select t.id,t.is_internal,lower(trim(u.email)) as email
 from public.tenants t
 join auth.users u on u.id=auth.uid()
 join public.tenant_memberships m on m.tenant_id=t.id
   and lower(trim(m.user_email))=lower(trim(u.email))
 where t.id=p_tenant_id and t.status='active'
   and m.membership_status='active'
   and lower(trim(u.email))=lower(trim(auth.jwt()->>'email'))
   and public.qualisphere_tenant_module_enabled(t.id,'scar')
   and (t.is_internal or exists(select 1 from public.tenant_user_profiles p where p.tenant_id=t.id and lower(trim(p.user_email))=lower(trim(u.email)) and p.account_status='active'))
   and (not t.is_internal or exists (
     select 1 from public.user_roles r where lower(trim(r.user_email))=lower(trim(u.email))
       and r.account_status='active'))
), permissions as (
 select p.permission_code from actor a
 join public.user_security_roles s on lower(trim(s.user_email))=a.email
 join public.security_roles r on r.code=s.role_code and r.is_active and r.is_assignable
 join public.internal_role_functional_permissions p on p.role_code=r.code
 where a.is_internal
 union
 select p.permission_code from actor a
 join public.tenant_user_role_assignments s on s.tenant_id=a.id and s.is_active
   and lower(trim(s.user_email))=a.email
 join public.customer_roles r on r.id=s.role_id and r.tenant_id=a.id and r.is_active
 join public.customer_role_permissions p on p.role_id=r.id and p.tenant_id=a.id
 where not a.is_internal
)
select coalesce(array_agg(distinct p.permission_code order by p.permission_code),array[]::text[])
from permissions p join public.functional_permissions f on f.code=p.permission_code
where f.module_code='scar';
$function$;

create or replace function public.qualisphere_scar_access(p_tenant_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or p_tenant_id is null or not public.qualisphere_is_active_tenant_member(p_tenant_id)
 or not public.qualisphere_tenant_module_enabled(p_tenant_id,'scar') then
  return jsonb_build_object('enforced',true,'permissions',array[]::text[]);
 end if;
 return jsonb_build_object('enforced',exists(select 1 from public.scar_permission_activation a where a.tenant_id=p_tenant_id),
 'permissions',public.qualisphere_scar_permissions(p_tenant_id));
end $$;
revoke all on function public.qualisphere_scar_permissions(uuid) from public,anon,authenticated;
revoke all on function public.qualisphere_scar_assignee_eligible(uuid,text,text) from public,anon,authenticated;
revoke all on function public.qualisphere_scar_access(uuid) from public,anon,authenticated;
grant execute on function public.qualisphere_scar_access(uuid) to authenticated;

-- Private, deny-by-default storage. No supplier has a Supabase employee membership
-- or direct database access. Later server-only commands will be the sole access path.
create schema qualisphere_supplier_portal;
revoke all on schema qualisphere_supplier_portal from public,anon,authenticated,service_role;

-- Explicit tenant/record relationship prevents referencing another company's SCAR.
create unique index scar_id_tenant_id_portal_key on public.scars(id,tenant_id);
create table qualisphere_supplier_portal.scar_cases(
 scar_id uuid primary key,
 tenant_id uuid not null,
 owner_email text not null check(owner_email=lower(trim(owner_email)) and length(owner_email)>0),
 stage text not null default 'draft' check(stage in ('draft','plan_pending','plan_review','implementation_pending','implementation_review','effectiveness_pending','closure_review','closed')),
 plan_due_date date,
 implementation_due_date date,
 issued_at timestamptz,
 issued_by text,
 created_at timestamptz not null default now(),
 unique(scar_id,tenant_id),
 foreign key(scar_id,tenant_id) references public.scars(id,tenant_id)
);
create table qualisphere_supplier_portal.recipient_grants(
 id uuid primary key default gen_random_uuid(),
 tenant_id uuid not null,
 scar_id uuid not null,
 recipient_email text not null check(recipient_email=lower(trim(recipient_email)) and length(recipient_email)>0),
 recipient_name text,
 granted_at timestamptz not null default now(),
 granted_by text not null,
 revoked_at timestamptz,
 revoked_by text,
 unique(id,scar_id,tenant_id),
 foreign key(scar_id,tenant_id) references qualisphere_supplier_portal.scar_cases(scar_id,tenant_id)
);
create unique index one_active_scar_recipient on qualisphere_supplier_portal.recipient_grants(scar_id) where revoked_at is null;
create table qualisphere_supplier_portal.access_challenges(
 id uuid primary key default gen_random_uuid(),
 grant_id uuid not null references qualisphere_supplier_portal.recipient_grants(id),
 token_digest text not null unique check(token_digest ~ '^[0-9a-f]{64}$'),
 expires_at timestamptz not null,
 consumed_at timestamptz,
 created_at timestamptz not null default now(),
 check(expires_at>created_at)
);
create table qualisphere_supplier_portal.sessions(
 id uuid primary key default gen_random_uuid(),
 grant_id uuid not null references qualisphere_supplier_portal.recipient_grants(id),
 token_digest text not null unique check(token_digest ~ '^[0-9a-f]{64}$'),
 created_at timestamptz not null default now(),
 expires_at timestamptz not null,
 revoked_at timestamptz,
 check(expires_at>created_at)
);
-- Drafts separate from immutable submitted response snapshots.
create table qualisphere_supplier_portal.supplier_drafts(
 scar_id uuid not null,
 tenant_id uuid not null,
 grant_id uuid not null,
 phase text not null check(phase in ('plan','implementation')),
 cycle integer not null check(cycle>0),
 response jsonb not null default '{}'::jsonb check(jsonb_typeof(response)='object'),
 updated_at timestamptz not null default now(),
 primary key(scar_id,phase,cycle),
 foreign key(grant_id,scar_id,tenant_id) references qualisphere_supplier_portal.recipient_grants(id,scar_id,tenant_id)
);
create table qualisphere_supplier_portal.supplier_submissions(
 id uuid primary key default gen_random_uuid(),
 scar_id uuid not null,
 tenant_id uuid not null,
 grant_id uuid not null,
 phase text not null check(phase in ('plan','implementation')),
 cycle integer not null check(cycle>0),
 response_snapshot jsonb not null check(jsonb_typeof(response_snapshot)='object'),
 signed_by text not null,
 signature_meaning text not null,
 submitted_at timestamptz not null default now(),
 unique(scar_id,phase,cycle),
 unique(id,scar_id,tenant_id),
 foreign key(grant_id,scar_id,tenant_id) references qualisphere_supplier_portal.recipient_grants(id,scar_id,tenant_id)
);
create table qualisphere_supplier_portal.submission_reviews(
 submission_id uuid primary key,
 scar_id uuid not null,
 tenant_id uuid not null,
 decision text not null check(decision in ('accepted','returned')),
 supplier_feedback text,
 internal_notes text,
 reviewed_by text not null,
 reviewed_at timestamptz not null default now(),
 check(decision<>'returned' or nullif(trim(supplier_feedback),'') is not null),
 foreign key(submission_id,scar_id,tenant_id) references qualisphere_supplier_portal.supplier_submissions(id,scar_id,tenant_id)
);
-- No RLS policies yet: even accidentally granting table privileges does not authorize API access.
alter table qualisphere_supplier_portal.scar_cases enable row level security;
alter table qualisphere_supplier_portal.recipient_grants enable row level security;
alter table qualisphere_supplier_portal.access_challenges enable row level security;
alter table qualisphere_supplier_portal.sessions enable row level security;
alter table qualisphere_supplier_portal.supplier_drafts enable row level security;
alter table qualisphere_supplier_portal.supplier_submissions enable row level security;
alter table qualisphere_supplier_portal.submission_reviews enable row level security;
revoke all on all tables in schema qualisphere_supplier_portal from public,anon,authenticated,service_role;

commit;
