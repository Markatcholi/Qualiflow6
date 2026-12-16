-- PROPOSED mapping for review; not an active migration.
-- Snapshot of existing preset candidates; confirm provenance before executing.
-- No custom Investigator or legacy Administrator grants; no user assignments changed.
begin;
insert into public.customer_role_permissions(tenant_id,role_id,permission_code)
select v.tenant_id,v.role_id,v.permission_code
from (values
('442683ad-8734-42f4-8639-10e3b83a193a'::uuid,'6f2b1e51-e39c-4c5b-ad11-609580641e5f'::uuid,'ncmr.view'),
('442683ad-8734-42f4-8639-10e3b83a193a'::uuid,'6f2b1e51-e39c-4c5b-ad11-609580641e5f'::uuid,'ncmr.mrb.approve'),
('442683ad-8734-42f4-8639-10e3b83a193a'::uuid,'2fd6ae40-adaf-4c80-876a-c2e07255d6ea'::uuid,'ncmr.view'),
('442683ad-8734-42f4-8639-10e3b83a193a'::uuid,'2fd6ae40-adaf-4c80-876a-c2e07255d6ea'::uuid,'ncmr.coordinate'),
('442683ad-8734-42f4-8639-10e3b83a193a'::uuid,'37c5155e-d46d-4955-95a3-1eabf9cf5fce'::uuid,'ncmr.view'),
('442683ad-8734-42f4-8639-10e3b83a193a'::uuid,'37c5155e-d46d-4955-95a3-1eabf9cf5fce'::uuid,'ncmr.create'),
('442683ad-8734-42f4-8639-10e3b83a193a'::uuid,'37c5155e-d46d-4955-95a3-1eabf9cf5fce'::uuid,'ncmr.task.operational'),
('8a95ac0d-6595-429b-be9e-5fa6b32160dc'::uuid,'5d20882a-03f8-448a-ac38-0dd167a734c0'::uuid,'ncmr.view'),
('8a95ac0d-6595-429b-be9e-5fa6b32160dc'::uuid,'5d20882a-03f8-448a-ac38-0dd167a734c0'::uuid,'ncmr.mrb.approve'),
('8a95ac0d-6595-429b-be9e-5fa6b32160dc'::uuid,'d96ff221-3049-461f-be01-dac85ad0e831'::uuid,'ncmr.view'),
('8a95ac0d-6595-429b-be9e-5fa6b32160dc'::uuid,'d96ff221-3049-461f-be01-dac85ad0e831'::uuid,'ncmr.coordinate'),
('8a95ac0d-6595-429b-be9e-5fa6b32160dc'::uuid,'049a9e8a-b22b-4f72-a05b-21dd532b7ce8'::uuid,'ncmr.view'),
('8a95ac0d-6595-429b-be9e-5fa6b32160dc'::uuid,'049a9e8a-b22b-4f72-a05b-21dd532b7ce8'::uuid,'ncmr.create'),
('8a95ac0d-6595-429b-be9e-5fa6b32160dc'::uuid,'049a9e8a-b22b-4f72-a05b-21dd532b7ce8'::uuid,'ncmr.task.operational'),
('11101371-cb5d-4a7b-a46e-f0aff3acead1'::uuid,'19807604-42b4-49f6-8660-bdb50b56317e'::uuid,'ncmr.view'),
('11101371-cb5d-4a7b-a46e-f0aff3acead1'::uuid,'19807604-42b4-49f6-8660-bdb50b56317e'::uuid,'ncmr.mrb.approve'),
('11101371-cb5d-4a7b-a46e-f0aff3acead1'::uuid,'5c83c842-a1ae-4c5d-8fed-82c46ce129b7'::uuid,'ncmr.view'),
('11101371-cb5d-4a7b-a46e-f0aff3acead1'::uuid,'5c83c842-a1ae-4c5d-8fed-82c46ce129b7'::uuid,'ncmr.coordinate'),
('11101371-cb5d-4a7b-a46e-f0aff3acead1'::uuid,'08cf7ebf-16f3-4975-8933-643f07824461'::uuid,'ncmr.view'),
('11101371-cb5d-4a7b-a46e-f0aff3acead1'::uuid,'08cf7ebf-16f3-4975-8933-643f07824461'::uuid,'ncmr.create'),
('11101371-cb5d-4a7b-a46e-f0aff3acead1'::uuid,'08cf7ebf-16f3-4975-8933-643f07824461'::uuid,'ncmr.task.operational')
) v(tenant_id,role_id,permission_code)
join public.customer_roles r on r.id=v.role_id and r.tenant_id=v.tenant_id
join public.functional_permissions f on f.code=v.permission_code and f.module_code='ncmr'
on conflict(role_id,permission_code) do nothing;
commit;
