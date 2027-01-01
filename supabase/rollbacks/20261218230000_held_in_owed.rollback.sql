-- Rollback of 20261218230000_held_in_owed.sql — exact: the owed RPC and visit_to_collect get their untouched bodies back under their own
-- names and grants; the two helpers are dropped. No data is touched (follow-up amounts already written stay as written).
begin;
set local lock_timeout = '5s';
drop function public.clinic_reception_owed(uuid, text, jsonb);
alter function clinic_reception.owed_before_held(uuid, text, jsonb) set schema public;
alter function public.owed_before_held(uuid, text, jsonb) rename to clinic_reception_owed;
revoke all on function public.clinic_reception_owed(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_owed(uuid, text, jsonb) to authenticated;
drop function clinic_reception.visit_to_collect(uuid);
alter function clinic_reception.visit_to_collect_before_held(uuid) rename to visit_to_collect;
revoke all on function clinic_reception.visit_to_collect(uuid) from public, anon, authenticated;
drop function clinic_reception.visit_held_by(uuid);
drop function clinic_reception.visit_held(uuid);
commit;
