-- Exact rollback of 20261214110000_prev_services_full: the one new read-only function goes; nothing else was touched.
begin;
drop function if exists public.clinic_reception_previous_services_full(uuid, uuid);
notify pgrst, 'reload schema';
commit;
