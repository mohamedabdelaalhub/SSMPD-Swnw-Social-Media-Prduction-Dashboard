-- Rollback of 20261206350000_reception_drawer_float.sql. Refuses once the float has ledger movements (the money must be returned /
-- settled first). Restores clinic_finance.post and clinic_finance.cash_line_guard from the saved bodies, then removes the float.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.drawer_floats') is null then raise exception 'الملف مش متطبق'; end if;
  if exists (select 1 from clinic_finance.lines where account = '01020812') then raise exception 'فيه حركات على حساب العهدة — مينفعش الرجوع من غير تسويتها'; end if;
  execute (select def from clinic_finance.float_saved_defs where name = 'post');
  execute (select def from clinic_finance.float_saved_defs where name = 'cash_line_guard');
  execute (select def from clinic_finance.float_saved_defs where name = 'doctor_payout_before_review');
  execute (select def from clinic_finance.float_saved_defs where name = 'desk_payout_json');
end $$;
drop function public.clinic_finance_drawer_float(text, jsonb, uuid);
drop function clinic_finance.float_doctor_pay(uuid);
drop function clinic_finance.float_row(clinic_finance.float_moves);
drop function clinic_finance.float_my_shift();
drop function clinic_finance.float_refill_ok(uuid, uuid, numeric);
drop function clinic_finance.float_refill_approver();
drop function clinic_finance.float_balance(uuid);
drop table clinic_finance.float_moves;
drop table clinic_finance.drawer_floats;
delete from clinic_finance.account_config where code = '01020812';
delete from clinic_finance.accounts where code = '01020812';
drop table clinic_finance.float_saved_defs;
commit;
