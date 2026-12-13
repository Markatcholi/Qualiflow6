-- Revert UI commit first. Preserve permission mappings.
begin;
drop function public.qualisphere_internal_permission_editor(uuid,text,text[]);
commit;
