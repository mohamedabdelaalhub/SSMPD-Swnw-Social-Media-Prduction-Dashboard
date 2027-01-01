-- Rollback of 20261223200000_simple_shifts_switch.sql. Turn the switch OFF first: that is what puts the blind count back. No money row is touched.
begin;
set local lock_timeout = '5s';
do $$ declare d text := pg_get_functiondef('clinic_finance.requests_follow_shift()'::regprocedure);
  a constant text := 'or new.is_main or not'; b constant text := '
     and (clinic_finance.simple_shifts_on() or exists (select 1 from clinic_finance.hand_ins h where h.shift_id = s.id) or exists (select 1 from clinic_finance.uncounted_closes u where u.shift_id = s.id));';
begin
  if to_regprocedure('public.clinic_finance_simple_shifts_switch(text)') is null then raise exception 'الملف ده مش متطبّق'; end if;
  if clinic_finance.simple_shifts_on() then raise exception 'اقفل الورديات البسيطة الأول'; end if;
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 or (length(d) - length(replace(d, b, ''))) / length(b) <> 1 then raise exception 'ملف أحدث عدّل requests_follow_shift — رجّعه الأول'; end if;
  execute replace(replace(d, b, ';'), a, 'or new.is_main or not clinic_finance.simple_shifts_on() or not');
end $$;
drop function public.clinic_finance_simple_shifts_switch(text);
drop function public.clinic_finance_cash_on_way();
drop function clinic_finance.simple_shifts_checks();
drop trigger simple_shifts_blind on clinic_finance.simple_shift_settings;
drop function clinic_finance.simple_shifts_blind();
alter table clinic_finance.simple_shift_settings drop column blind_before;
notify pgrst, 'reload schema';
commit;
