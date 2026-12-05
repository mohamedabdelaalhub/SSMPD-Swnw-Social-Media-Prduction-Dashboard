-- Rollback of 20261205470000_instapay_shift_deposit.sql. Refuses if any deposit was recorded (money would be orphaned in 1116):
-- those must be confirmed / settled first. Restores clinic_finance.post, cash_line_guard, the notification kinds and the review inbox.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.instapay_deposits') is null then raise exception 'الملف مش متطبق'; end if;
  if exists (select 1 from clinic_finance.instapay_deposits) then raise exception 'فيه توريدات متسجلة — مينفعش الرجوع من غير تسويتها'; end if;
  if exists (select 1 from clinic_finance.lines where account = '1116') then raise exception 'فيه حركات على 1116'; end if;
  if exists (select 1 from public.staff_notifications where kind = 'instapay_owner') then
    delete from public.staff_notifications where kind = 'instapay_owner'; end if;
end $$;
drop function public.clinic_review_inbox();
alter function clinic_finance.review_inbox_before_instapay() rename to clinic_review_inbox;
alter function clinic_finance.clinic_review_inbox() set schema public;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
drop function public.clinic_finance_instapay(text, jsonb, uuid);
do $$ begin
  execute (select def from clinic_finance.instapay_saved_defs where name = 'post');
  execute (select def from clinic_finance.instapay_saved_defs where name = 'cash_line_guard');
  alter table public.staff_notifications drop constraint staff_notifications_kind_check;
  execute 'alter table public.staff_notifications add constraint staff_notifications_kind_check '
    || (select def from clinic_finance.instapay_saved_defs where name = 'staff_notifications_kind_check');
end $$;
drop function clinic_finance.instapay_row(clinic_finance.instapay_deposits);
drop function clinic_finance.instapay_reviewer(); drop function clinic_finance.instapay_mask(text);
drop function clinic_finance.instapay_deposit_ok(uuid, uuid, numeric); drop function clinic_finance.instapay_ref_used(text); drop function clinic_finance.instapay_ref_key(text);
drop table clinic_finance.instapay_deposits; drop table clinic_finance.transfer_accounts;
delete from clinic_finance.account_config where code = '1116'; delete from clinic_finance.accounts where code = '1116';
drop table clinic_finance.instapay_saved_defs;
commit;
