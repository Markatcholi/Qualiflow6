-- STAGED ONLY: reconcile outstanding assignments and role presets first.
-- Existing tenant and active-company restrictive policies remain in force.
create policy ncmrs_functional_read on public.ncmrs
as restrictive for select to authenticated
using (
 'ncmr.view'=any(public.qualisphere_ncmr_permissions(tenant_id))
 or public.qualisphere_has_qms_authority(tenant_id,'qms_administrator')
);
-- Existing affected-item and approval-task tenant policies query the parent
-- ncmrs table and therefore inherit its read restriction for direct API access.
-- Security-definer read RPCs and storage paths require separate review.
-- All task-capable roles should include view; validate custom configurations.
