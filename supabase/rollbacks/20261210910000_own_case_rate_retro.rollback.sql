-- Rollback for 20261210910000_own_case_rate_retro.sql: fee_rate gets back its EXACT previous body (the 20261210900000 one, saved in
-- clinic_finance.own_case_retro_saved_defs, md5 prefix 30c7653c checked); the RPC and helpers are dropped. The request table
-- clinic_finance.own_case_rate_retro and the per-order rows clinic_reception.own_case_retro_fees STAY (records of decisions and of posted
-- journal corrections — the corrections themselves are normal entries and stay too; referrers set by approved requests stay too). Run BEFORE the 20261210900000 rollback.
begin;
set local lock_timeout = '5s';
do $$ declare d text;
begin
  if to_regclass('clinic_finance.own_case_retro_saved_defs') is null then raise exception 'الملف ده مش متطبق'; end if;
  select def into d from clinic_finance.own_case_retro_saved_defs where name = 'fee_rate';
  if d is null or left(md5(d), 8) <> '30c7653c' then raise exception 'نسخة fee_rate المحفوظة مش هي المتوقعة'; end if;
  execute d;
end $$;
revoke all on function clinic_reception.fee_rate(uuid, uuid, numeric) from public, anon, authenticated;
drop function public.clinic_finance_own_case_retro(text, jsonb, uuid);
drop function clinic_finance.own_case_retro_preview(uuid, numeric, date, uuid, uuid[]);
drop function clinic_finance.own_case_retro_candidates(uuid, date);
drop function clinic_finance.own_case_retro_mark(uuid, uuid[], uuid);
drop function clinic_finance.own_case_retro_check_orders(uuid, date, uuid[]);
drop function clinic_finance.own_case_retro_orders(uuid, date);
drop function clinic_finance.own_case_order_paid_out(uuid);
drop function clinic_finance.own_case_retro_rate(uuid, timestamptz);
drop table clinic_finance.own_case_retro_saved_defs;
notify pgrst, 'reload schema';
commit;
