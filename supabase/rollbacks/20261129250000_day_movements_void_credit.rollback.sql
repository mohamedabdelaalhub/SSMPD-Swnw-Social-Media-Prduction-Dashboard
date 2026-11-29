-- Rollback of 20261129250000_day_movements_void_credit.sql: the saved definition of public.clinic_finance_day_movements comes back
-- (cancelled services hidden again, no credit trail). Read-only RPC — no data to undo.
begin;
do $$ begin
  if to_regclass('clinic_finance.day_movements_saved_defs') is null then raise exception 'الملف ده مش متطبق'; end if;
  execute (select def from clinic_finance.day_movements_saved_defs where name = 'clinic_finance_day_movements');
end $$;
revoke all on function public.clinic_finance_day_movements(uuid, date, date, uuid) from public, anon;
grant execute on function public.clinic_finance_day_movements(uuid, date, date, uuid) to authenticated;
drop table clinic_finance.day_movements_saved_defs;
commit;
