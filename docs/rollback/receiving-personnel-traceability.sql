begin;
drop trigger if exists zzz_receiving_personnel on public.receiving_inspections;
drop function if exists public.qualisphere_capture_receiving_personnel();
-- Retain captured columns and historical evidence.
commit;