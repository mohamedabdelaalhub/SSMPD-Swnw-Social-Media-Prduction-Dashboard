-- Rollback of 20261218460000_open_waiting_visits — removes the read-only function only (nothing else was created or changed).
begin;
drop function if exists public.clinic_reception_open_waiting_visits(uuid);
commit;
