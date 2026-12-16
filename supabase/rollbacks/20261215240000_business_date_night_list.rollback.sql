-- Exact rollback of 20261215240000_business_date_night_list: public.clinic_finance_business_date back to its saved text (same signature →
-- grants kept), the saved-defs table dropped. Roll back newer files that patched the same function first (LIFO).
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.business_date_night_saved_defs') is null then raise exception 'الملف 20261215240000 مش متطبّق'; end if;
end $$;
do $$ begin execute (select def from clinic_finance.business_date_night_saved_defs where name = 'public.clinic_finance_business_date(text,jsonb)'); end $$;
drop table clinic_finance.business_date_night_saved_defs;
notify pgrst, 'reload schema';
commit;
