-- Exact rollback of 20261224270000_zero_count_confirm.sql. The confirmations stay in clinic_finance.audit.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$
declare x record;
begin
  if to_regclass('clinic_finance.zero_count_saved_defs') is null then raise exception 'الملف ده مش متطبق'; end if;
  for x in select * from clinic_finance.zero_count_saved_defs loop execute x.def; end loop;
end $$;
drop function clinic_finance.zero_count_check(uuid, jsonb, boolean, text);
drop table clinic_finance.zero_count_saved_defs;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
