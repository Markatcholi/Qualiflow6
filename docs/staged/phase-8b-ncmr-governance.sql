-- Staged integration, not an executable migration.
-- Requires reconciled open-record owners and task assignments before activation.
-- Preserve existing access boundary and task engine.
create or replace function public.qualisphere_can_govern_ncmr_tasks(p_ncmr_id uuid)
returns boolean
language sql stable security definer set search_path to ''
as $$
 select coalesce((
   select
     public.qualisphere_can_access_ncmr(n.id)
     and (
       ('ncmr.own'=any(p.codes) and lower(trim(coalesce(n.owner,'')))=lower(trim(auth.jwt()->>'email')))
       or 'ncmr.coordinate'=any(p.codes)
       or public.qualisphere_has_qms_authority(n.tenant_id,'qms_administrator')
     )
   from public.ncmrs n
   cross join lateral (select public.qualisphere_ncmr_permissions(n.tenant_id) as codes) p
   where n.id=p_ncmr_id and auth.uid() is not null
 ),false);
$$;
revoke all on function public.qualisphere_can_govern_ncmr_tasks(uuid) from public,anon;
grant execute on function public.qualisphere_can_govern_ncmr_tasks(uuid) to authenticated;
