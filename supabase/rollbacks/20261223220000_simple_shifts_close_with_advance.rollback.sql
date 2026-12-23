-- Rollback of 20261223220000_simple_shifts_close_with_advance.sql: puts back the exact bodies saved before the patch. No hold, shift or entry changes.
-- Cash already left on a name stays pending in «تحصيل قبل إجراء الخدمة معايا» and its aging report, and can still be returned, converted or handed over.
-- Refused while a reception copy has not followed its closed shift yet: the old guard would refuse it on every opening of the reception screen. Open that screen once, then run again.
begin;
set local lock_timeout = '5s';
do $$ declare r record; begin
  if to_regclass('clinic_finance.advance_saved_defs') is null then raise exception 'الملف ده مش متطبق'; end if;
  if exists (select 1 from clinic_reception.shifts s join clinic_finance.shifts f on f.id = s.finance_shift_id
              where s.status = 'open' and f.status <> 'open' and clinic_reception.holds_of(s.cashier_id) > 0) then
    raise exception 'فيه وردية اتقفلت ولسه نسخة الاستقبال ما اتحدّثتش — افتح شاشة الاستقبال مرة وبعدها كمّل'; end if;
  for r in select sig, def from clinic_finance.advance_saved_defs loop execute r.def; end loop;
end $$;
drop function clinic_reception.advance_shift(uuid);
drop function clinic_finance.advance_list();
drop function clinic_finance.advance_mine(uuid);
drop function clinic_finance.advance_carried();
drop table clinic_finance.advance_saved_defs;
notify pgrst, 'reload schema';
commit;
