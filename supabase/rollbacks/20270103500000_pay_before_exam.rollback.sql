-- Rollback of 20270103500000_pay_before_exam: drops only what that file created. No existing function was changed by it, so there is nothing to put back.
-- Refused while a branch has the setting on (turn it off first) or once an emergency is recorded (its record would be lost; turning the setting off is enough).
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_reception.pay_first_settings') is null then raise exception 'الملف ده مش متطبّق'; end if;
  if exists (select 1 from clinic_reception.pay_first_settings where scope <> 'off') then raise exception 'اقفل «السداد قبل الفحص» في كل الفروع الأول'; end if;
  if exists (select 1 from clinic_reception.pay_first_emergencies) then raise exception 'فيه حالات طارئة متسجلة: قفل الإعداد كفاية، والسجل يفضل موجود'; end if;
end $$;
drop trigger pay_first_gate on clinic_reception.orders;
drop trigger pay_first_start on clinic_reception.queue_entries;
drop trigger pay_first_start on clinic_reception.dept_tickets;
drop function public.clinic_reception_pay_first(text, jsonb);
drop function clinic_reception.pay_first_gate();
drop function clinic_reception.pay_first_start();
drop function clinic_reception.pay_first_state(uuid);
drop function clinic_reception.pay_first_paid(uuid);
drop function clinic_reception.pay_first_kind(text);
drop function clinic_reception.pay_first_open_account(uuid);
drop function clinic_reception.pay_first_may_record(uuid);
drop function clinic_reception.pay_first_more(uuid);
drop table clinic_reception.pay_first_emergencies;
drop table clinic_reception.pay_first_log;
drop table clinic_reception.pay_first_settings;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
