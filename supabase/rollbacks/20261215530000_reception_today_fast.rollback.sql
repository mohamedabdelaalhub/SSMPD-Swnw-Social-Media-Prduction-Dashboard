-- Exact rollback of 20261215530000_reception_today_fast: business_day / today / training_reset get their saved bodies back (SECURITY
-- DEFINER and SET search_path included), the cache function, trigger, purge function, indexes and saved-defs table go.
-- Rows already purged from archived training spaces are NOT restored (training data, by design — see the backfill's own log).
begin;
set local lock_timeout = '5s';
do $$ declare r record; begin
  if to_regclass('clinic_reception.today_fast_saved_defs') is null then raise exception 'الملف مش متطبق'; end if;
  if position('today_fast' in pg_get_functiondef('clinic_reception.training_reset(uuid,uuid)'::regprocedure)) = 0 then
    raise exception 'training_reset اتغيّرت بعد الملف ده — راجع'; end if;
  for r in select def from clinic_reception.today_fast_saved_defs loop execute r.def; end loop;
end $$;
drop trigger business_day_cutoff_forget on clinic_reception.settings;
drop function clinic_reception.business_day_cutoff_forget();
drop function clinic_reception.training_purge(uuid);
drop function clinic_reception.business_day_cutoff_cached();
drop index if exists clinic_reception.doctor_agreements_ws_provider;
drop index if exists clinic_reception.availability_ws_starts;
drop table clinic_reception.today_fast_saved_defs;
notify pgrst, 'reload schema';
commit;
