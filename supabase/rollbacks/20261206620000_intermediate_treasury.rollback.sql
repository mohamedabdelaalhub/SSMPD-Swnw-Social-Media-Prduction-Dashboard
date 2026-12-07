-- Rollback of 20261206620000_intermediate_treasury.sql («الخزينة الوسيطة» — خزينة مريم).
-- Restores the 7 saved function definitions and the notification kinds, drops the schedule, triggers, helpers and tables.
-- Refuses if a «إيداع نقدي في البنك» deposit already exists (its method would be lost) or a treasury notification can't be dropped.
-- Money already posted through the three payout kinds / deposits stays booked exactly as it is (nothing is reversed here).
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.intermediate_saved_defs') is null then raise exception 'الملف ده مش متطبّق'; end if;
  if exists (select 1 from clinic_finance.instapay_deposits where method = 'bank_cash') then
    raise exception 'فيه إيداعات نقدية في البنك متسجّلة — الرجوع هيضيّع نوعها؛ راجع قبل الرجوع'; end if;
end $$;

select cron.unschedule(jobname) from cron.job where jobname in ('ssmpd-intermediate-float-tuesday', 'ssmpd-intermediate-review-wednesday');

drop trigger if exists intermediate_alert_doctor on clinic_finance.doctor_payouts;
drop trigger if exists intermediate_alert_request on clinic_finance.requests;
drop trigger if exists intermediate_alert_settlement on clinic_finance.month_end_settlements;

do $$
declare n text;
begin
  foreach n in array array['post', 'cash_line_guard', 'doctor_command_before_departments', 'request_base', 'clinic_finance_month_end',
                           'clinic_finance_instapay', 'instapay_row'] loop
    execute (select def from clinic_finance.intermediate_saved_defs where name = n);
  end loop;
end $$;

delete from public.staff_notifications where kind in ('treasury_reminder', 'treasury_alert');
do $$
declare d text := (select def from clinic_finance.intermediate_saved_defs where name = 'staff_notifications_kind_check');
begin
  alter table public.staff_notifications drop constraint staff_notifications_kind_check;
  execute 'alter table public.staff_notifications add constraint staff_notifications_kind_check ' || d;
end $$;

drop function public.clinic_finance_intermediate(text, jsonb, uuid);
drop function clinic_finance.intermediate_remind(text, date);
drop function clinic_finance.intermediate_money(numeric);
drop function clinic_finance.intermediate_week(uuid, date, date);
drop function clinic_finance.intermediate_alert();
drop function clinic_finance.intermediate_approver_ids();
drop function clinic_finance.intermediate_pay_ok(text, uuid, uuid, numeric);
drop function clinic_finance.intermediate_own_shift(uuid);
drop function clinic_finance.intermediate_open_shift(uuid);
drop function clinic_finance.intermediate_approver();
drop function clinic_finance.intermediate_register_of(uuid);

alter table clinic_finance.instapay_deposits drop column method;
drop table clinic_finance.intermediate_reminders;
drop table clinic_finance.intermediate_contacts;
drop table clinic_finance.intermediate_registers;
drop table clinic_finance.intermediate_saved_defs;

commit;
