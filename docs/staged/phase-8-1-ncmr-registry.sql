-- Phase 8B staged seed. DO NOT execute until NCMR enforcement and grouped editor are ready.
-- Existing role assignments and workflow records are intentionally untouched.
begin;
insert into public.functional_permissions (code,module_code,label) values
 ('ncmr.view','ncmr','View NCMR records'),
 ('ncmr.create','ncmr','Initiate NCMR'),
 ('ncmr.own','ncmr','Manage assigned NCMR'),
 ('ncmr.coordinate','ncmr','Coordinate NCMR workflow'),
 ('ncmr.task.operational','ncmr','Complete assigned operational tasks'),
 ('ncmr.task.technical','ncmr','Complete assigned technical tasks'),
 ('ncmr.mrb.approve','ncmr','Review and approve assigned NCMR/MRB')
on conflict (code) do nothing;
insert into public.security_roles (code,label,category,description,is_assignable,is_active,is_system_role,permission_key)
values ('ncmr_owner','NCMR Owner','NCMR','Manage assigned NCMR records through closure.',true,true,true,'ncmr_owner')
on conflict (code) do nothing;
insert into public.starter_role_functional_permissions (role_code,permission_code) values
 ('ncmr_initiator','ncmr.view'),('ncmr_initiator','ncmr.create'),('ncmr_initiator','ncmr.task.operational'),
 ('ncmr_owner','ncmr.view'),('ncmr_owner','ncmr.own'),('ncmr_owner','ncmr.task.technical'),
 ('ncmr_coordinator','ncmr.view'),('ncmr_coordinator','ncmr.coordinate'),
 ('ncmr_approver','ncmr.view'),('ncmr_approver','ncmr.mrb.approve')
on conflict do nothing;
-- Internal defaults: do not overwrite existing selections.
insert into public.internal_role_functional_permissions (role_code,permission_code)
select role_code,permission_code from public.starter_role_functional_permissions
where permission_code like 'ncmr.%' on conflict do nothing;
-- Existing customer mappings require explicit reconciliation before activation.
-- Never infer authority from a customer-defined role name.
commit;
