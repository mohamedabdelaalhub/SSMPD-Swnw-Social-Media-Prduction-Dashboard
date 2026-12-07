-- Rollback of 20261206640000_intermediate_all_payouts.sql: the 5 saved definitions come back (register_direction, cash_line_guard,
-- intermediate_alert, intermediate_week, clinic_finance_intermediate), the supplier alert trigger and the generic check are dropped.
-- Money already posted stays booked as it is.
begin;
set local lock_timeout = '5s';
do $$ begin if to_regprocedure('clinic_finance.intermediate_any_pay_ok(uuid)') is null then raise exception 'الملف ده مش متطبّق'; end if; end $$;
drop trigger if exists intermediate_alert_supplier on clinic_finance.supplier_actions;
do $$
declare n text;
begin
  foreach n in array array['all_register_direction', 'all_cash_line_guard', 'all_intermediate_alert', 'all_intermediate_week', 'all_clinic_finance_intermediate'] loop
    execute (select def from clinic_finance.intermediate_saved_defs where name = n);
  end loop;
end $$;
drop function clinic_finance.intermediate_any_pay_ok(uuid);
delete from clinic_finance.intermediate_saved_defs where name like 'all\_%';
commit;
