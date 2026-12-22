-- Rollback of 20261222310000_rx_form_context.sql. No data is touched. Without the function the dashboard opens the old prescription form by itself
-- (a prescription already written with lines then cannot be edited until the function is back: the server refuses the old form's text for it).
begin;
set local lock_timeout = '5s';
drop policy if exists "author update" on public.patient_prescriptions;
drop trigger if exists rx_author on public.patient_prescriptions;
drop function if exists public.rx_author();
drop function if exists public.rx_form_context(uuid, uuid);
commit;
