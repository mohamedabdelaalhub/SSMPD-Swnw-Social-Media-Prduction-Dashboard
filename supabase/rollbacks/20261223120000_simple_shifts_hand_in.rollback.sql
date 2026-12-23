-- Rollback of 20261223120000_simple_shifts_hand_in.sql («سلّمت الفلوس», server). Everything in it is new, so it is only dropped.
-- Refuses once a hand-in exists: its ledger rows must stay explained. To stop using it then, switch it off (settings_save enabled=false).
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.hand_ins') is null then raise exception 'ملف «سلّمت الفلوس» (20261223120000) مش متطبّق'; end if;
  if exists (select 1 from clinic_finance.hand_ins) then raise exception 'فيه تسليمات متسجلة بـ«سلّمت الفلوس» — اقفل المفتاح بدل الرجوع'; end if;
end $$;
drop function public.clinic_finance_hand_in(text, jsonb, uuid);
drop function clinic_finance.hand_in_clear(uuid);
drop function clinic_finance.hand_in_mine(clinic_finance.hand_ins);
drop function clinic_finance.hand_in_register(clinic_finance.hand_ins, uuid);
drop function clinic_finance.hand_in_amount(jsonb);
drop function clinic_finance.hand_in_post(text, uuid, text, uuid, text, text, numeric, timestamptz);
drop function clinic_finance.hand_in_receiver_shift(uuid);
drop function clinic_finance.hand_in_drawer(uuid);
drop function clinic_finance.hand_in_due(timestamptz);
drop function clinic_finance.hand_in_name(uuid);
drop function clinic_finance.simple_shifts_on();
drop table clinic_finance.hand_in_counts;
drop table clinic_finance.hand_ins;
drop table clinic_finance.hand_in_receivers;
drop table clinic_finance.simple_shift_settings;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
